#!/usr/bin/env python3
"""Zendure SolarFlow 24/7 collector.

Polls the local zenSDK API of one or more SolarFlow units (GET /properties/report)
and, optionally, a Zendure Smart CT meter, then records into SQLite:

- today's energy totals (solar, home, battery charged/discharged, grid draw);
- 5-minute curves (sum and sample count per slot), the same model as the app's
  `DayCurves`, so the app's "Day" tab stays complete while the Mac is off.

It serves a tiny JSON API for ZendureMonitor (read-only but for /settings):

    GET /health            -> {"ok": true, "devices": [...], "lastSample": ts}
    GET /today             -> {"day": "2026-08-04", "wh": 5123}
    GET /daily?days=90     -> [{"day": "...", "wh": ...}, ...] oldest first
    GET /now               -> last sample (ts, age, solar, home, battery, soc,
                              gridToHome, ct, outputHome, gridIn, packs, devices,
                              lastError); 503 before the first sample
    GET /days              -> ["2026-11-29", "2026-11-30"] days with curves
    GET /curves?day=YYYY-MM-DD -> DayCurves JSON (404 if nothing recorded)
    GET /settings          -> installation settings pushed by the Mac app (opaque
                              JSON object with a "version"); 404 until pushed
    PUT /settings          <- same object, at most 64 KiB; replaces the stored one
    GET /totals?from=YYYY-MM-DD&to=YYYY-MM-DD
                           -> [{"day", solarWh, homeWh, chargedWh, dischargedWh,
                               gridToHomeWh, homeSlots, gridSamples}, ...] oldest first;
                              homeSlots = 5-min slots measured, gridSamples = 0
                              when no Smart CT answered (grid energy unknown)

When COLLECTOR_TOKEN is set, every route (/health included) requires
`Authorization: Bearer <token>`, otherwise 401.

Stdlib only, Python 3.9+. Runs as a systemd service on a Raspberry Pi
(deploy-raspberry.sh) or as a LaunchAgent on an always-on Mac.

Configuration (environment):
    ZENDURE_HOSTS     comma-separated SolarFlow addresses (ZENDURE_HOST still accepted)
    ZENDURE_CT_HOST   Smart CT address (optional), read directly
    HOME_ASSISTANT_TOKEN   long-lived token: the Smart CT is then read through Home
                      Assistant and the meter is never contacted (it serves a single
                      HTTP client, so two readers lock each other out)
    HOME_ASSISTANT_URL     default http://127.0.0.1:8123
    HOME_ASSISTANT_CT_ENTITY  default sensor.smart_ct_reseau (W or kW, draw positive)
    COLLECTOR_PORT    default 8899
    COLLECTOR_BIND    default 0.0.0.0
    COLLECTOR_DB      SQLite path
    POLL_SECONDS      default 15
    COLLECTOR_TOKEN   optional shared secret (empty: open, as before)
"""

import hmac
import json
import math
import os
import re
import sqlite3
import threading
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

DEVICE_HOSTS = [h.strip() for h in os.environ.get(
    "ZENDURE_HOSTS", os.environ.get("ZENDURE_HOST", "")).split(",") if h.strip()]
CT_HOST = os.environ.get("ZENDURE_CT_HOST", "").strip()
HA_TOKEN = os.environ.get("HOME_ASSISTANT_TOKEN", "").strip()
HA_URL = os.environ.get("HOME_ASSISTANT_URL", "").strip().rstrip("/") or "http://127.0.0.1:8123"
if "://" not in HA_URL:
    HA_URL = "http://" + HA_URL
HA_ENTITY = os.environ.get("HOME_ASSISTANT_CT_ENTITY", "").strip().lower() or "sensor.smart_ct_reseau"
# Au-delà, la valeur de HA est figée (compteur perdu de son côté) : pas de mesure.
HA_MAX_AGE_SECONDS = 180
PORT = int(os.environ.get("COLLECTOR_PORT", "8899"))
BIND = os.environ.get("COLLECTOR_BIND", "0.0.0.0")
DB_PATH = os.environ.get(
    "COLLECTOR_DB",
    os.path.expanduser("~/Library/Application Support/ZendureCollector/data.sqlite"),
)
POLL_SECONDS = float(os.environ.get("POLL_SECONDS", "15"))
TOKEN = os.environ.get("COLLECTOR_TOKEN", "").strip()
CURVE_RETENTION_DAYS = 400
DAILY_RETENTION_DAYS = 730

BUCKET_MINUTES = 5
BUCKET_COUNT = 24 * 60 // BUCKET_MINUTES
SERIES = ("solar", "home", "battery", "soc", "grid")
TOTALS = ("solarWh", "homeWh", "chargedWh", "dischargedWh", "gridToHomeWh")
SETTINGS_MAX_BYTES = 64 * 1024

_lock = threading.Lock()
_status = {"lastSample": None, "lastError": None, "lastCtError": None}
# Dernier échantillon complet (sample, devices, ct, ts), servi tel quel par /now
# sans lecture SQLite ; remplacé d'un bloc, jamais modifié sur place.
_latest = None
# Dernière requête servie hors /health — pour vérifier qu'une app lit bien le collecteur.
_last_request = {"lastRequestAt": None, "lastRequestFrom": None, "lastRequestPath": None}


# ---------------------------------------------------------------- calcul (pur)

def _num(value):
    """Nombre fini, ou None : NaN et l'infini ne sont pas du JSON valide."""
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if math.isfinite(number) else None


def _int(value):
    number = _num(value)
    return int(number) if number is not None else None


def parse_device(payload):
    """Champs utiles d'un rapport SolarFlow (mêmes clés que DeviceState.swift)."""
    props = payload.get("properties", payload)
    level = _num(props.get("electricLevel"))
    if level is None:
        level = _num(props.get("socLevel"))
    packs = payload.get("packData")
    packs = packs if isinstance(packs, list) else []
    soc_min = _num(props.get("minSoc"))
    soc_max = _num(props.get("socSet"))
    return {
        "solar": _num(props.get("solarInputPower")) or 0.0,
        "outputHome": _num(props.get("outputHomePower")) or 0.0,
        "gridIn": _num(props.get("gridInputPower")) or 0.0,
        "packIn": _num(props.get("packInputPower")) or 0.0,
        "packOut": _num(props.get("outputPackPower")) or 0.0,
        "soc": level,
        "packs": len(packs),
        # Réglages de la batterie, pour les projections de l'iPhone : réserve
        # et plafond en %, (minSoc et socSet sont en 0,1 %), limite de sortie
        # en W, type de chaque pack (capacité, cf. BatteryPack.swift).
        "socMin": soc_min / 10 if soc_min is not None else None,
        "socMax": soc_max / 10 if soc_max is not None else None,
        "outputLimit": _num(props.get("outputLimit")),
        "packTypes": [_int(p.get("packType")) if isinstance(p, dict) else None for p in packs],
    }


def parse_ct(payload):
    """Puissance totale au point de comptage (SmartCT.swift)."""
    props = payload.get("properties", payload)
    total = _num(props.get("total_power"))
    if total is None:
        phases = [_num(props.get(k)) for k in ("a_aprt_power", "b_aprt_power", "c_aprt_power")]
        phases = [p for p in phases if p is not None]
        total = sum(phases) if phases else None
    return total


def parse_ha_ct(payload, now):
    """Puissance du Smart CT relayée par Home Assistant (HomeAssistantCT.parse
    dans SmartCT.swift). ValueError plutôt qu'un zéro ou une valeur figée."""
    watts = _num(payload.get("state"))
    if watts is None:
        raise ValueError("Home Assistant state is not a number: %r" % payload.get("state"))
    unit = ((payload.get("attributes") or {}).get("unit_of_measurement") or "w").strip().lower()
    if unit == "kw":
        watts *= 1000
    elif unit != "w":
        raise ValueError("unexpected Home Assistant unit: %r" % unit)
    stamp = payload.get("last_reported") or payload.get("last_updated")
    if stamp:
        # Python < 3.11 ne lit pas le suffixe « Z ».
        reported = datetime.fromisoformat(re.sub(r"[zZ]$", "+00:00", stamp))
        if reported.tzinfo is None:
            reported = reported.replace(tzinfo=timezone.utc)
        age = now - reported.timestamp()
        if age > HA_MAX_AGE_SECONDS:
            raise ValueError("Home Assistant reading is stale (%d s)" % age)
    return watts


def combine(devices, ct_total):
    """Un échantillon de l'installation, avec les règles de l'app :
    puissances additionnées, SOC pondéré par le nombre de packs, maison =
    sortie SolarFlow + bilan CT − charge secteur (EnergyMath.homeTotal : en
    injection le CT est négatif, la part exportée n'est pas consommée),
    batterie signée (décharge > 0, charge < 0), réseau absent sans compteur."""
    solar = sum(d["solar"] for d in devices)
    output_home = sum(d["outputHome"] for d in devices)
    grid_in = sum(d["gridIn"] for d in devices)
    battery = sum(d["packIn"] - d["packOut"] for d in devices)
    weighted = [(d["soc"], max(d["packs"], 1)) for d in devices if d["soc"] is not None]
    soc = (sum(l * w for l, w in weighted) / sum(w for _, w in weighted)) if weighted else None
    grid_to_home = max(0.0, ct_total - grid_in) if ct_total is not None else None
    home = max(0.0, output_home + ct_total - grid_in) if ct_total is not None else output_home
    return {"solar": solar, "home": home, "battery": battery, "soc": soc, "grid": grid_to_home}


def now_payload(sample, devices, ct_total, ts, now, last_error):
    """Réponse de /now : l'échantillon et ce qu'il faut pour redessiner les
    flux comme le Mac (sortie, charge secteur, CT signé, détail par appareil)."""
    return {
        "ts": ts,
        "age": max(0, now - ts),
        "solar": sample["solar"],
        "home": sample["home"],
        "battery": sample["battery"],
        "soc": sample["soc"],
        "gridToHome": sample["grid"],
        "ct": ct_total,
        "outputHome": sum(d["outputHome"] for d in devices),
        "gridIn": sum(d["gridIn"] for d in devices),
        "packs": sum(d["packs"] for d in devices),
        "devices": [dict(d) for d in devices],
        "lastError": last_error,
    }


def authorized(header, token):
    """Vrai sans jeton configuré, sinon seulement pour `Bearer <jeton>` exact."""
    if not token:
        return True
    scheme, _, credential = (header or "").partition(" ")
    if scheme.lower() != "bearer":
        return False
    return hmac.compare_digest(credential.strip().encode("latin-1", "replace"),
                               token.encode("latin-1", "replace"))


def bucket_of(moment):
    return min((moment.hour * 60 + moment.minute) // BUCKET_MINUTES, BUCKET_COUNT - 1)


def energy_increments(sample, dt):
    """Wh crédités pour un pas `dt` (s) au niveau de `sample`."""
    hours = dt / 3600.0
    battery = sample["battery"]
    return {
        "solarWh": sample["solar"] * hours,
        "homeWh": sample["home"] * hours,
        "dischargedWh": max(battery, 0.0) * hours,
        "chargedWh": max(-battery, 0.0) * hours,
        "gridToHomeWh": (sample["grid"] or 0.0) * hours,
    }


# ---------------------------------------------------------------- stockage

def db():
    conn = sqlite3.connect(DB_PATH)
    conn.execute("CREATE TABLE IF NOT EXISTS daily (day TEXT PRIMARY KEY, wh REAL)")
    conn.execute(
        "CREATE TABLE IF NOT EXISTS slots (day TEXT, bucket INTEGER, series TEXT,"
        " sum REAL, count INTEGER, PRIMARY KEY (day, bucket, series))")
    conn.execute(
        "CREATE TABLE IF NOT EXISTS totals (day TEXT PRIMARY KEY, solarWh REAL DEFAULT 0,"
        " homeWh REAL DEFAULT 0, chargedWh REAL DEFAULT 0, dischargedWh REAL DEFAULT 0,"
        " gridToHomeWh REAL DEFAULT 0)")
    conn.execute(
        "CREATE TABLE IF NOT EXISTS settings (id INTEGER PRIMARY KEY CHECK (id = 1), json TEXT NOT NULL)")
    return conn


def parse_settings(body):
    """Objet JSON des réglages poussés par le Mac, ou ValueError. Le collecteur
    ne l'interprète pas : il vérifie seulement qu'il est lisible et versionné."""
    def reject_constant(name):
        raise ValueError(name)

    try:
        settings = json.loads(body.decode("utf-8"), parse_constant=reject_constant)
    except (UnicodeDecodeError, ValueError):
        raise ValueError("invalid JSON")
    if not isinstance(settings, dict):
        raise ValueError("settings must be a JSON object")
    version = settings.get("version")
    if not isinstance(version, int) or isinstance(version, bool) or version < 1:
        raise ValueError("settings need an integer version")
    return settings


def store_settings(conn, settings):
    conn.execute("INSERT INTO settings (id, json) VALUES (1, ?)"
                 " ON CONFLICT(id) DO UPDATE SET json = excluded.json", (json.dumps(settings),))


def load_settings(conn):
    row = conn.execute("SELECT json FROM settings WHERE id = 1").fetchone()
    return json.loads(row[0]) if row else None


def record(conn, sample, moment, dt):
    day = moment.strftime("%Y-%m-%d")
    bucket = bucket_of(moment)
    for series in SERIES:
        value = sample[series]
        if value is None:
            continue
        conn.execute(
            "INSERT INTO slots VALUES (?, ?, ?, ?, 1) ON CONFLICT(day, bucket, series)"
            " DO UPDATE SET sum = sum + excluded.sum, count = count + 1",
            (day, bucket, series, value))
    if dt is not None and dt > 0:
        inc = energy_increments(sample, dt)
        conn.execute("INSERT OR IGNORE INTO totals (day) VALUES (?)", (day,))
        conn.execute(
            "UPDATE totals SET " + ", ".join("%s = %s + ?" % (k, k) for k in TOTALS)
            + " WHERE day = ?", tuple(inc[k] for k in TOTALS) + (day,))
        conn.execute(
            "INSERT INTO daily VALUES (?, ?) ON CONFLICT(day) DO UPDATE SET wh = wh + excluded.wh",
            (day, inc["solarWh"]))


def curves(conn, day):
    """Courbes d'un jour au format JSON de `DayCurves` (Swift, Codable)."""
    rows = conn.execute("SELECT bucket, series, sum, count FROM slots WHERE day = ?", (day,)).fetchall()
    if not rows:
        return None
    result = {"day": day}
    for series in SERIES:
        result[series] = {"sum": [0.0] * BUCKET_COUNT, "count": [0] * BUCKET_COUNT}
    for bucket, series, total, count in rows:
        if series in result and 0 <= bucket < BUCKET_COUNT:
            result[series]["sum"][bucket] = total
            result[series]["count"][bucket] = count
    row = conn.execute("SELECT " + ", ".join(TOTALS) + " FROM totals WHERE day = ?", (day,)).fetchone()
    for key, value in zip(TOTALS, row or [0.0] * len(TOTALS)):
        result[key] = value or 0.0
    return result


def period_totals(conn, start, end):
    """Énergies par jour entre `start` et `end` inclus, avec leur couverture :
    le nombre de tranches 5 min mesurées et d'échantillons Smart CT — un total
    nul ne dit pas, seul, si rien n'a été consommé ou si rien n'a été mesuré."""
    coverage = {}
    for day, series, value in conn.execute(
            "SELECT day, series, CASE series WHEN 'home' THEN SUM(count > 0) ELSE SUM(count) END"
            " FROM slots WHERE day BETWEEN ? AND ? AND series IN ('home', 'grid')"
            " GROUP BY day, series", (start, end)):
        coverage.setdefault(day, {})[series] = int(value or 0)
    # Maison et réseau sur les tranches où les deux sont mesurés : sans Smart CT,
    # « maison » ne compte que la sortie SolarFlow et l'autosuffisance serait 100 %.
    # Le compteur doit couvrir 90 % des mesures de la tranche (cf. DayCurves.swift).
    hours = BUCKET_MINUTES / 60.0
    matched = {row[0]: row[1:] for row in conn.execute(
        "SELECT h.day, SUM(h.sum / h.count) * ?, SUM(g.sum / g.count) * ?, COUNT(*)"
        " FROM slots h JOIN slots g ON g.day = h.day AND g.bucket = h.bucket AND g.series = 'grid'"
        " WHERE h.series = 'home' AND h.count > 0 AND g.count > 0"
        " AND g.count * 10 >= h.count * 9 AND h.day BETWEEN ? AND ?"
        " GROUP BY h.day", (hours, hours, start, end))}
    energies = {row[0]: row[1:] for row in conn.execute(
        "SELECT day, " + ", ".join(TOTALS) + " FROM totals WHERE day BETWEEN ? AND ?", (start, end))}
    result = []
    for day in sorted(set(coverage) | set(energies)):
        row = {"day": day}
        for key, value in zip(TOTALS, energies.get(day, [0.0] * len(TOTALS))):
            row[key] = value or 0.0
        row["homeSlots"] = coverage.get(day, {}).get("home", 0)
        row["gridSamples"] = coverage.get(day, {}).get("grid", 0)
        row["matchedHomeWh"], row["matchedGridWh"], row["matchedSlots"] = matched.get(day, (0.0, 0.0, 0))
        result.append(row)
    return result


def prune(conn, now):
    conn.execute("DELETE FROM slots WHERE day < ?",
                 ((now - timedelta(days=CURVE_RETENTION_DAYS)).strftime("%Y-%m-%d"),))
    conn.execute("DELETE FROM totals WHERE day < ?",
                 ((now - timedelta(days=CURVE_RETENTION_DAYS)).strftime("%Y-%m-%d"),))
    conn.execute("DELETE FROM daily WHERE day < ?",
                 ((now - timedelta(days=DAILY_RETENTION_DAYS)).strftime("%Y-%m-%d"),))


# ---------------------------------------------------------------- collecte

def fetch_json(host):
    with urllib.request.urlopen("http://%s/properties/report" % host, timeout=8) as resp:
        return json.load(resp)


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    """Une redirection est une erreur : le jeton n'est jamais envoyé ailleurs."""

    def redirect_request(self, *args, **kwargs):
        return None


_ha_opener = urllib.request.build_opener(_NoRedirect)


def fetch_ha_ct():
    # Sinon l'erreur de http.client citerait l'en-tête, donc le jeton, dans /health.
    if not re.fullmatch(r"[!-~]+", HA_TOKEN):
        raise ValueError("HOME_ASSISTANT_TOKEN has unexpected characters")
    request = urllib.request.Request("%s/api/states/%s" % (HA_URL, HA_ENTITY), headers={
        "Authorization": "Bearer " + HA_TOKEN, "Accept": "application/json"})
    with _ha_opener.open(request, timeout=8) as resp:
        return parse_ha_ct(json.load(resp), time.time())


def ct_source():
    """« homeAssistant » dès qu'un jeton est posé, sinon le compteur en direct."""
    if HA_TOKEN:
        return "homeAssistant"
    return "direct" if CT_HOST else None


def read_ct():
    """Puissance au compteur, ou None. Compteur facultatif : sans lui le
    réseau reste « non mesuré »."""
    source = ct_source()
    if source is None:
        return None
    try:
        total = fetch_ha_ct() if source == "homeAssistant" else parse_ct(fetch_json(CT_HOST))
        _status["lastCtError"] = None
        return total
    except Exception as exc:
        _status["lastCtError"] = repr(exc)
        print("ct error (%s): %r" % (source, exc), flush=True)
        return None


def poll_once(pool):
    """(échantillon, appareils, CT) complet, ou une exception si un appareil ne
    répond pas : une installation partielle n'est pas enregistrée (trou plutôt
    que faux total)."""
    devices = [parse_device(p) for p in pool.map(fetch_json, DEVICE_HOSTS)]
    ct_total = read_ct()
    return combine(devices, ct_total), devices, ct_total


def poll_loop():
    global _latest
    last_ts = None
    with ThreadPoolExecutor(max_workers=max(len(DEVICE_HOSTS), 1) + 1) as pool:
        while True:
            try:
                sample, devices, ct_total = poll_once(pool)
                now_ts = time.time()
                moment = datetime.fromtimestamp(now_ts)
                dt = min(now_ts - last_ts, POLL_SECONDS * 3) if last_ts is not None else None
                with _lock:
                    conn = db()
                    record(conn, sample, moment, dt)
                    prune(conn, moment)
                    conn.commit()
                    conn.close()
                last_ts = now_ts
                _latest = (sample, devices, ct_total, int(now_ts))
                _status.update(lastSample=int(now_ts), lastError=None)
            except Exception as exc:
                last_ts = None  # trou : pas de crédit d'énergie à travers la panne
                _status["lastError"] = repr(exc)
                print("poll error: %r" % exc, flush=True)
            time.sleep(POLL_SECONDS)


# ---------------------------------------------------------------- API

class Handler(BaseHTTPRequestHandler):
    # Un envoi interrompu (Mac mis en veille) ne bloque pas un fil indéfiniment.
    timeout = 10

    def log_message(self, *args):
        pass

    def _json(self, payload, code=200):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _refuse_unauthorized(self):
        """Répond 401 et renvoie vrai quand le jeton manque ou ne correspond pas."""
        if authorized(self.headers.get("Authorization"), TOKEN):
            return False
        self.send_response(401)
        self.send_header("WWW-Authenticate", "Bearer")
        body = b'{"error": "unauthorized"}'
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
        return True

    def do_PUT(self):
        parsed = urlparse(self.path)
        declared = self.headers.get("Content-Length", "")
        length = int(declared) if declared.isdigit() else None
        # Un corps raisonnable est lu même quand la requête est refusée : fermer
        # le socket avec des octets non lus enverrait un RST qui peut effacer la réponse.
        body = self.rfile.read(length) if length is not None and length <= SETTINGS_MAX_BYTES else None
        if self._refuse_unauthorized():
            return
        if parsed.path != "/settings":
            self._json({"error": "not found"}, 404)
            return
        if length is None:
            self._json({"error": "Content-Length required"}, 411)
            return
        if body is None:
            self.close_connection = True
            self._json({"error": "settings too large"}, 413)
            return
        try:
            settings = parse_settings(body)
        except ValueError as exc:
            self._json({"error": str(exc)}, 400)
            return
        _last_request.update(lastRequestAt=int(time.time()),
                             lastRequestFrom=self.client_address[0],
                             lastRequestPath=parsed.path)
        try:
            with _lock:
                conn = db()
                try:
                    store_settings(conn, settings)
                    conn.commit()
                finally:
                    conn.close()
        except Exception as exc:
            self._json({"error": repr(exc)}, 500)
            return
        self._json({"ok": True})

    def do_GET(self):
        parsed = urlparse(self.path)
        query = parse_qs(parsed.query)
        if self._refuse_unauthorized():
            return
        if parsed.path != "/health":
            _last_request.update(lastRequestAt=int(time.time()),
                                 lastRequestFrom=self.client_address[0],
                                 lastRequestPath=parsed.path)
        if parsed.path == "/now":
            latest = _latest
            if latest is None:
                self._json({"error": "no sample yet", "lastError": _status["lastError"]}, 503)
            else:
                sample, devices, ct_total, ts = latest
                self._json(now_payload(sample, devices, ct_total, ts, int(time.time()),
                                       _status["lastError"]))
            return
        try:
            with _lock:
                conn = db()
                try:
                    if parsed.path == "/health":
                        self._json({"ok": True, "devices": DEVICE_HOSTS, "ct": HA_ENTITY if HA_TOKEN else CT_HOST or None,
                                    "ctSource": ct_source(),
                                    "features": ["now", "settings"],
                                    **_status, **_last_request})
                    elif parsed.path == "/today":
                        day = datetime.now().strftime("%Y-%m-%d")
                        row = conn.execute("SELECT wh FROM daily WHERE day = ?", (day,)).fetchone()
                        self._json({"day": day, "wh": row[0] if row else 0})
                    elif parsed.path == "/daily":
                        days = int(query.get("days", ["90"])[0])
                        since = (datetime.now() - timedelta(days=days)).strftime("%Y-%m-%d")
                        rows = conn.execute(
                            "SELECT day, wh FROM daily WHERE day >= ? ORDER BY day", (since,)).fetchall()
                        self._json([{"day": d, "wh": w} for d, w in rows])
                    elif parsed.path == "/days":
                        rows = conn.execute("SELECT DISTINCT day FROM slots ORDER BY day").fetchall()
                        self._json([d for (d,) in rows])
                    elif parsed.path == "/totals":
                        today = datetime.now().strftime("%Y-%m-%d")
                        start = query.get("from", [today])[0]
                        end = query.get("to", [today])[0]
                        self._json(period_totals(conn, start, end))
                    elif parsed.path == "/settings":
                        settings = load_settings(conn)
                        if settings is None:
                            self._json({"error": "no settings"}, 404)
                        else:
                            self._json(settings)
                    elif parsed.path == "/curves":
                        day = query.get("day", [datetime.now().strftime("%Y-%m-%d")])[0]
                        result = curves(conn, day)
                        if result is None:
                            self._json({"error": "no data"}, 404)
                        else:
                            self._json(result)
                    else:
                        self._json({"error": "not found"}, 404)
                finally:
                    conn.close()
        except Exception as exc:
            self._json({"error": repr(exc)}, 500)


def main():
    if not DEVICE_HOSTS:
        raise SystemExit("ZENDURE_HOSTS is not set")
    os.makedirs(os.path.dirname(DB_PATH) or ".", exist_ok=True)
    db().close()
    threading.Thread(target=poll_loop, daemon=True).start()
    print("zendure-collector: devices %s, ct %s, http://%s:%d, token %s" % (
        ",".join(DEVICE_HOSTS), "%s via %s" % (HA_ENTITY, HA_URL) if HA_TOKEN else CT_HOST or "-", BIND, PORT, "on" if TOKEN else "off"), flush=True)
    ThreadingHTTPServer((BIND, PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
