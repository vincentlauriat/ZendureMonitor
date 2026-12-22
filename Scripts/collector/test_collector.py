"""Tests of the collector's pure logic: python3 -m unittest Scripts/collector/test_collector.py"""

import importlib.util
import json
import os
import sqlite3
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("collector", os.path.join(HERE, "zendure-collector.py"))
collector = importlib.util.module_from_spec(spec)
sys.modules["collector"] = collector
spec.loader.exec_module(collector)


def device(solar=0, home=0, grid_in=0, pack_in=0, pack_out=0, soc=None, packs=1):
    payload = {"properties": {"solarInputPower": solar, "outputHomePower": home,
                              "gridInputPower": grid_in, "packInputPower": pack_in,
                              "outputPackPower": pack_out},
               "packData": [{"sn": str(i)} for i in range(packs)]}
    if soc is not None:
        payload["properties"]["electricLevel"] = soc
    return collector.parse_device(payload)


class CombineTests(unittest.TestCase):
    def test_powers_are_summed_and_soc_weighted_by_packs(self):
        sample = collector.combine([device(solar=300, soc=40, packs=1),
                                    device(solar=500, soc=70, packs=2)], None)
        self.assertEqual(sample["solar"], 800)
        self.assertAlmostEqual(sample["soc"], (40 + 140) / 3)

    def test_battery_is_signed_discharge_positive(self):
        sample = collector.combine([device(pack_in=600), device(pack_out=200)], None)
        self.assertEqual(sample["battery"], 400)

    def test_home_adds_ct_draw_minus_ac_charging(self):
        sample = collector.combine([device(home=250, grid_in=780)], 800)
        self.assertEqual(sample["grid"], 20)
        self.assertEqual(sample["home"], 270)

    def test_export_is_not_counted_as_home(self):
        # Le CT est négatif en injection : 300 W des 800 W sortis partent au réseau.
        sample = collector.combine([device(home=800)], -300)
        self.assertEqual(sample["home"], 500)
        self.assertEqual(sample["grid"], 0)

    def test_home_never_negative(self):
        sample = collector.combine([device(home=100, grid_in=0)], -400)
        self.assertEqual(sample["home"], 0)

    def test_grid_is_none_without_meter(self):
        sample = collector.combine([device(home=250)], None)
        self.assertIsNone(sample["grid"])
        self.assertEqual(sample["home"], 250)

    def test_ct_total_falls_back_to_phases(self):
        self.assertEqual(collector.parse_ct({"a_aprt_power": 10, "b_aprt_power": 5}), 15)
        self.assertEqual(collector.parse_ct({"total_power": 2089}), 2089)


class StorageTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.NamedTemporaryFile(suffix=".sqlite", delete=False)
        collector.DB_PATH = self.tmp.name
        self.conn = collector.db()

    def tearDown(self):
        self.conn.close()
        self.tmp.close()
        os.unlink(self.tmp.name)

    def test_curves_match_daycurves_shape_with_means_and_gaps(self):
        moment = datetime(2026, 11, 30, 10, 2)
        a = collector.combine([device(solar=400, pack_in=600, soc=50)], 120)
        b = collector.combine([device(solar=600, pack_out=200, soc=52)], 120)
        collector.record(self.conn, a, moment, None)
        collector.record(self.conn, b, moment.replace(minute=3), 10)
        result = collector.curves(self.conn, "2026-11-30")
        self.assertEqual(set(result), {"day", *collector.SERIES, *collector.TOTALS})
        self.assertEqual(len(result["solar"]["sum"]), 288)
        self.assertEqual(result["solar"]["count"][120], 2)
        self.assertEqual(result["solar"]["sum"][120], 1000)
        self.assertEqual(result["battery"]["sum"][120], 400)  # 600 puis −200
        self.assertEqual(result["solar"]["count"][119], 0)    # trou
        # Le pas de 10 s crédite le second échantillon.
        self.assertAlmostEqual(result["solarWh"], 600 * 10 / 3600)
        self.assertAlmostEqual(result["chargedWh"], 200 * 10 / 3600)
        self.assertAlmostEqual(result["dischargedWh"], 0)

    def test_grid_series_absent_without_meter(self):
        collector.record(self.conn, collector.combine([device(solar=10)], None),
                         datetime(2026, 11, 30, 0, 0), None)
        result = collector.curves(self.conn, "2026-11-30")
        self.assertEqual(sum(result["grid"]["count"]), 0)

    def test_export_lowers_recorded_home_energy(self):
        exporting = collector.combine([device(home=800)], -300)
        collector.record(self.conn, exporting, datetime(2026, 11, 29, 12, 0), None)
        collector.record(self.conn, exporting, datetime(2026, 11, 29, 12, 1), 60)
        row = collector.period_totals(self.conn, "2026-11-29", "2026-11-29")[0]
        self.assertAlmostEqual(row["homeWh"], 500 * 60 / 3600)
        self.assertAlmostEqual(row["matchedHomeWh"], 500 * 5 / 60)
        self.assertAlmostEqual(row["matchedGridWh"], 0)

    def test_unknown_day_returns_none(self):
        self.assertIsNone(collector.curves(self.conn, "2026-01-01"))

    def test_period_totals_carry_energies_and_coverage(self):
        with_ct = collector.combine([device(solar=600, home=300, pack_out=100)], 50)
        collector.record(self.conn, with_ct, datetime(2026, 11, 29, 10, 0), None)
        collector.record(self.conn, with_ct, datetime(2026, 11, 29, 10, 1), 60)
        collector.record(self.conn, with_ct, datetime(2026, 11, 29, 10, 7), 60)
        no_ct = collector.combine([device(solar=10, home=20)], None)
        collector.record(self.conn, no_ct, datetime(2026, 11, 30, 20, 0), None)
        collector.record(self.conn, no_ct, datetime(2026, 11, 30, 20, 1), 60)
        collector.record(self.conn, no_ct, datetime(2026, 12, 2, 8, 0), None)

        rows = collector.period_totals(self.conn, "2026-11-29", "2026-11-30")
        self.assertEqual([r["day"] for r in rows], ["2026-11-29", "2026-11-30"])
        first, second = rows
        self.assertEqual(set(first), {"day", *collector.TOTALS, "homeSlots", "gridSamples",
                                      "matchedHomeWh", "matchedGridWh", "matchedSlots"})
        self.assertAlmostEqual(first["solarWh"], 600 * 2 * 60 / 3600)
        self.assertAlmostEqual(first["chargedWh"], 100 * 2 * 60 / 3600)
        self.assertEqual(first["homeSlots"], 2)     # tranches 120 et 121
        self.assertEqual(first["gridSamples"], 3)
        self.assertEqual(second["gridSamples"], 0)  # pas de Smart CT : réseau inconnu
        self.assertEqual(second["homeSlots"], 1)
        self.assertEqual(first["matchedSlots"], 2)
        self.assertAlmostEqual(first["matchedHomeWh"], 350 * 2 * 5 / 60)
        self.assertAlmostEqual(first["matchedGridWh"], 50 * 2 * 5 / 60)
        self.assertEqual((second["matchedHomeWh"], second["matchedSlots"]), (0.0, 0))

    def test_slot_with_unstable_meter_is_not_matched(self):
        for second in range(0, 40, 2):
            ct = 300 if second % 4 == 0 else None
            collector.record(self.conn, collector.combine([device(home=100)], ct),
                             datetime(2026, 11, 29, 10, 0, second), None)
        row = collector.period_totals(self.conn, "2026-11-29", "2026-11-29")[0]
        self.assertEqual(row["homeSlots"], 1)
        self.assertEqual(row["matchedSlots"], 0)

    def test_slot_coverage_limit_is_ninety_percent(self):
        for day, answered in ((28, 18), (29, 17)):
            for second in range(20):
                collector.record(self.conn, collector.combine([device(home=100)], 300 if second < answered else None),
                                 datetime(2026, 11, day, 10, 0, second), None)
        rows = collector.period_totals(self.conn, "2026-11-28", "2026-11-29")
        self.assertEqual([r["matchedSlots"] for r in rows], [1, 0])

    def test_period_totals_empty_range(self):
        self.assertEqual(collector.period_totals(self.conn, "2025-01-01", "2025-01-31"), [])


class NowTests(unittest.TestCase):
    def test_now_payload_carries_flows_devices_and_age(self):
        devices = [device(solar=300, home=200, grid_in=0, pack_in=0, pack_out=100, soc=40, packs=1),
                   device(solar=500, home=400, soc=70, packs=2)]
        sample = collector.combine(devices, -150)
        payload = collector.now_payload(sample, devices, -150, ts=1000, now=1012, last_error=None)
        self.assertEqual(payload["ts"], 1000)
        self.assertEqual(payload["age"], 12)
        self.assertEqual(payload["solar"], 800)
        self.assertEqual(payload["outputHome"], 600)
        self.assertEqual(payload["ct"], -150)
        self.assertEqual(payload["home"], 450)
        self.assertEqual(payload["gridToHome"], 0)
        self.assertEqual(payload["packs"], 3)
        self.assertEqual(len(payload["devices"]), 2)
        self.assertEqual(payload["devices"][1]["soc"], 70)
        self.assertIsNone(payload["lastError"])

    def test_now_without_meter_has_null_grid(self):
        devices = [device(solar=10, home=5)]
        payload = collector.now_payload(collector.combine(devices, None), devices, None,
                                        ts=1, now=1, last_error="boom")
        self.assertIsNone(payload["ct"])
        self.assertIsNone(payload["gridToHome"])
        self.assertEqual(payload["lastError"], "boom")


class BatterySettingsTests(unittest.TestCase):
    def test_device_carries_floor_ceiling_limit_and_pack_types(self):
        parsed = collector.parse_device({
            "properties": {"minSoc": 100, "socSet": 950, "outputLimit": 800},
            "packData": [{"packType": 350}, {"packType": "500"}, {}]})
        self.assertEqual(parsed["socMin"], 10)
        self.assertEqual(parsed["socMax"], 95)
        self.assertEqual(parsed["outputLimit"], 800)
        self.assertEqual(parsed["packTypes"], [350, 500, None])

    def test_malformed_packs_and_infinite_numbers_do_not_break_the_sample(self):
        parsed = collector.parse_device({
            "properties": {"minSoc": "inf", "outputLimit": "nan"},
            "packData": [1, "abc", {"packType": "1e999"}, {"packType": "nan"}, {"packType": 350}]})
        self.assertEqual(parsed["packs"], 5)
        self.assertEqual(parsed["packTypes"], [None, None, None, None, 350])
        self.assertIsNone(parsed["socMin"])
        self.assertIsNone(parsed["outputLimit"])
        self.assertEqual(collector.parse_device({"packData": {"a": 1}})["packs"], 0)

    def test_missing_battery_settings_are_null(self):
        parsed = collector.parse_device({"properties": {}})
        self.assertIsNone(parsed["socMin"])
        self.assertIsNone(parsed["socMax"])
        self.assertIsNone(parsed["outputLimit"])
        self.assertEqual(parsed["packTypes"], [])


class SettingsTests(unittest.TestCase):
    def test_settings_need_a_versioned_object(self):
        self.assertEqual(collector.parse_settings(b'{"version": 1, "arrays": []}')["version"], 1)
        for body in (b"nope", b"[1]", b"{}", b'{"version": "1"}', b'{"version": 0}',
                     b'{"version": true}', b"\xff",
                     b'{"version": 1, "gain": NaN}', b'{"version": 1, "gain": Infinity}'):
            with self.assertRaises(ValueError, msg=body):
                collector.parse_settings(body)

    def test_store_replaces_previous_settings(self):
        conn = sqlite3.connect(":memory:")
        conn.execute("CREATE TABLE settings (id INTEGER PRIMARY KEY CHECK (id = 1), json TEXT NOT NULL)")
        self.assertIsNone(collector.load_settings(conn))
        collector.store_settings(conn, {"version": 1, "a": 1})
        collector.store_settings(conn, {"version": 2, "a": 2})
        self.assertEqual(collector.load_settings(conn), {"version": 2, "a": 2})


class AuthTests(unittest.TestCase):
    def test_no_token_configured_accepts_everything(self):
        self.assertTrue(collector.authorized(None, ""))
        self.assertTrue(collector.authorized("Bearer x", ""))

    def test_bearer_must_match(self):
        self.assertTrue(collector.authorized("Bearer s3cret", "s3cret"))
        self.assertFalse(collector.authorized("Bearer wrong", "s3cret"))
        self.assertFalse(collector.authorized(None, "s3cret"))
        self.assertFalse(collector.authorized("s3cret", "s3cret"))
        self.assertFalse(collector.authorized("Basic s3cret", "s3cret"))
        self.assertTrue(collector.authorized("bearer s3cret", "s3cret"))


class HTTPTests(unittest.TestCase):
    """Serveur réel sur un port libre : jeton, /health protégé, /now avant et après mesure."""

    def setUp(self):
        self.saved = (collector.TOKEN, collector._latest, collector.DB_PATH)
        self.tmp = tempfile.NamedTemporaryFile(suffix=".sqlite", delete=False)
        collector.DB_PATH = self.tmp.name
        collector.db().close()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), collector.Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = "http://127.0.0.1:%d" % self.server.server_address[1]

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        collector.TOKEN, collector._latest, collector.DB_PATH = self.saved
        self.tmp.close()
        os.unlink(self.tmp.name)

    def get(self, path, token=None):
        request = urllib.request.Request(self.base + path)
        if token:
            request.add_header("Authorization", "Bearer " + token)
        try:
            with urllib.request.urlopen(request, timeout=5) as resp:
                return resp.status, json.load(resp)
        except urllib.error.HTTPError as err:
            with err:
                return err.code, json.load(err)

    def put(self, path, body, token=None):
        request = urllib.request.Request(self.base + path, data=body, method="PUT")
        request.add_header("Content-Type", "application/json")
        if token:
            request.add_header("Authorization", "Bearer " + token)
        try:
            with urllib.request.urlopen(request, timeout=5) as resp:
                return resp.status, json.load(resp)
        except urllib.error.HTTPError as err:
            with err:
                return err.code, json.load(err)

    def test_settings_are_404_until_pushed_then_served(self):
        collector.TOKEN = ""
        self.assertEqual(self.get("/settings")[0], 404)
        settings = {"version": 1, "latitude": 1.23, "arrays": [{"peakWatts": 400}]}
        self.assertEqual(self.put("/settings", json.dumps(settings).encode())[0], 200)
        self.assertEqual(self.get("/settings"), (200, settings))

    def test_settings_put_rejects_bad_or_large_bodies(self):
        collector.TOKEN = ""
        self.assertEqual(self.put("/settings", b"not json")[0], 400)
        self.assertEqual(self.put("/settings", b'{"no": "version"}')[0], 400)
        large = json.dumps({"version": 1, "pad": "x" * collector.SETTINGS_MAX_BYTES}).encode()
        self.assertEqual(self.put("/settings", large)[0], 413)
        self.assertEqual(self.put("/now", b'{"version": 1}')[0], 404)
        self.assertEqual(self.put("/settings", b"")[0], 400)
        self.assertEqual(self.get("/settings")[0], 404)

    def test_token_protects_settings_both_ways(self):
        collector.TOKEN = "s3cret"
        body = b'{"version": 1}'
        self.assertEqual(self.put("/settings", body)[0], 401)
        self.assertEqual(self.put("/settings", body, "bad")[0], 401)
        self.assertEqual(self.put("/settings", body, "s3cret")[0], 200)
        self.assertEqual(self.get("/settings")[0], 401)
        self.assertEqual(self.get("/settings", "s3cret"), (200, {"version": 1}))

    def test_open_collector_serves_health(self):
        collector.TOKEN = ""
        status, body = self.get("/health")
        self.assertEqual(status, 200)
        self.assertTrue(body["ok"])
        self.assertIn("settings", body["features"])

    def test_token_protects_every_route_including_health(self):
        collector.TOKEN = "s3cret"
        for path in ("/health", "/today", "/now", "/curves", "/nope"):
            self.assertEqual(self.get(path)[0], 401, path)
            self.assertEqual(self.get(path, "bad")[0], 401, path)
        self.assertEqual(self.get("/health", "s3cret")[0], 200)

    def test_now_is_503_before_first_sample_then_200(self):
        collector.TOKEN = ""
        collector._latest = None
        self.assertEqual(self.get("/now")[0], 503)
        devices = [device(solar=120, soc=55)]
        collector._latest = (collector.combine(devices, 40), devices, 40, int(collector.time.time()))
        status, body = self.get("/now")
        self.assertEqual(status, 200)
        self.assertEqual(body["solar"], 120)
        self.assertEqual(body["gridToHome"], 40)


class HomeAssistantCTTests(unittest.TestCase):
    NOW = 1797929400  # 2026-12-22T08:50:00Z

    def state(self, value="-12.5", unit="W", stamp="2026-12-22T08:49:30.123456+00:00"):
        return {"state": value, "attributes": {"unit_of_measurement": unit}, "last_reported": stamp}

    def test_signed_watts_and_kilowatts(self):
        self.assertEqual(collector.parse_ha_ct(self.state(), self.NOW), -12.5)
        self.assertEqual(collector.parse_ha_ct(self.state("1.5", "kW"), self.NOW), 1500)
        self.assertEqual(collector.parse_ha_ct(self.state(stamp="2026-12-22T08:49:30Z"), self.NOW), -12.5)

    def test_unusable_states_are_errors_not_zero(self):
        for bad in (self.state("unavailable"), self.state("unknown"), self.state("nan"),
                    self.state(unit="kWh"), self.state(stamp="2026-12-22T08:46:00+00:00"), {}):
            with self.assertRaises(ValueError):
                collector.parse_ha_ct(bad, self.NOW)

    def serve(self, status=200, headers=(), body=None):
        """Faux Home Assistant ; renvoie la liste des requêtes reçues."""
        seen = []

        class Fake(BaseHTTPRequestHandler):
            def do_GET(self):
                seen.append((self.path, self.headers.get("Authorization")))
                self.send_response(status)
                for name, value in headers:
                    self.send_header(name, value)
                self.end_headers()
                if body is not None:
                    self.wfile.write(json.dumps(body).encode())

            def log_message(self, *args):
                pass

        server = ThreadingHTTPServer(("127.0.0.1", 0), Fake)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        url = "http://127.0.0.1:%d" % server.server_port
        patch = mock.patch.multiple(collector, HA_TOKEN="t0k", HA_URL=url, CT_HOST="meter.invalid")
        patch.start()
        self.addCleanup(patch.stop)
        return seen

    def test_token_reads_home_assistant_and_never_the_meter(self):
        seen = self.serve(body={"state": "42", "attributes": {"unit_of_measurement": "W"}})
        with mock.patch.object(collector, "fetch_json") as meter:
            self.assertEqual(collector.read_ct(), 42)
        meter.assert_not_called()
        self.assertEqual(seen, [("/api/states/sensor.smart_ct_reseau", "Bearer t0k")])
        self.assertIsNone(collector._status["lastCtError"])

    def test_failure_leaves_the_grid_unmeasured_without_leaking_the_token(self):
        self.serve(status=401)
        with mock.patch.object(collector, "fetch_json") as meter, mock.patch("builtins.print"):
            self.assertIsNone(collector.read_ct())
        meter.assert_not_called()
        self.assertIn("401", collector._status["lastCtError"])
        self.assertNotIn("t0k", collector._status["lastCtError"])

    def test_malformed_token_is_never_quoted_in_the_error(self):
        for token in ("t0k\u20ac", "t0k\nx"):
            with mock.patch.object(collector, "HA_TOKEN", token), mock.patch("builtins.print"):
                self.assertIsNone(collector.read_ct())
            self.assertNotIn("t0k", collector._status["lastCtError"])

    def test_redirects_are_not_followed(self):
        seen = self.serve(status=302, headers=[("Location", "/elsewhere")])
        with mock.patch("builtins.print"):
            self.assertIsNone(collector.read_ct())
        self.assertEqual(len(seen), 1)

    def test_without_token_the_meter_is_read_directly(self):
        with mock.patch.multiple(collector, HA_TOKEN="", CT_HOST="meter"), \
                mock.patch.object(collector, "fetch_json", return_value={"total_power": 7}) as meter:
            self.assertEqual(collector.read_ct(), 7)
            self.assertEqual(collector.ct_source(), "direct")
        meter.assert_called_once_with("meter")


if __name__ == "__main__":
    unittest.main()
