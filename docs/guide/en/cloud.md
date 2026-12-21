# Cloud mode and the Smart CT meter

*New in 1.10.*

## The Zendure Cloud mode

By default the app reads the SolarFlow **locally** (zenSDK API on your network) — the recommended mode: faster, and independent of the Internet. Cloud mode is a second path, useful when the local API is unreachable (device dropped off the Wi-Fi, Mac away from home without a VPN).

### Enabling Cloud mode

1. In the Zendure mobile app, with the **main account**: *Profile → "Authorization Cloud Key"* (depending on the version: *Settings → Developer*). Copy the key.
2. In Zendure Monitor: *Settings → Connection*, switch "Data source" to **Zendure Cloud**.
3. Paste the key, "Test the key" (your device list shows up), then "Save and connect".
4. The status goes through "Connecting to the Zendure account…" → "Connecting to the real-time feed…" → **"Connected — real-time data"**.

Data then arrives in **real time over MQTT** from Zendure's servers, wherever you are — no VPN needed. History, daily counters, outage alerts and widgets work exactly as in local mode. The bottom of the panel always shows which path is in use (local — primary / fallback host, or Cloud).

### Automatic switching (new in 1.11)

No need to change the source by hand anymore: in *Settings → Connection → Data source*, enable **"Basculer automatiquement"**. Then:

- **In local mode**, after **2 consecutive failed polls** (fallback host included) and with a Cloud Key saved, the app switches itself to Cloud mode — typically when your Mac leaves the house.
- **In Cloud mode**, it probes the local host every 60 seconds and **switches back to local** as soon as the SolarFlow answers again.
- When the Cloud mode results from an automatic switch, the panel footer says so: "Connection: Zendure Cloud — **bascule auto**".

The option is off by default. Two failures (about ten seconds) are needed to switch, so a brief Wi-Fi hiccup does not usually trigger a round trip.

### Worth knowing

- **The key stays on your Mac**: it is kept in the macOS Keychain and only serves to obtain the MQTT credentials from Zendure. The raw token never leaves the machine.
- **Read-only**: Adjust Limits is disabled in Cloud mode. Since 3.5, a **« Cloud: read-only »** badge says so on *Now* and *Devices*; click it for what Cloud mode cannot do. To drive the battery (AC mode, limits), switch back to the Local API mode.
- A **shared** account does not work (empty device list): use the main account's key.
- If the feed drops, the app reconnects by itself (a full new session in ~15 s).

## The Smart CT meter

If a **Zendure SmartMeter3CT** sits in your electrical panel, the app can show what the SolarFlow cannot know: the home's **real draw from the public grid** and its **total consumption**.

1. *Settings → Installation → "Smart CT meter"*: click **"Detect on the network"** (the meter advertises over Bonjour, like the SolarFlow), then "Use" and "Test".
2. In the **Now** and **Devices** sections, the **Grid → Home** flow becomes a real measured flow (animated, with its wattage), and the Home node shows the total consumption (grid + SolarFlow output). The note under the diagram details the three phases.

The Smart CT is queried **locally only** — the Zendure cloud does not relay its readings. Away from home (without a VPN), the arc honestly falls back to "not measured" rather than freezing a stale number.

### Reading the Smart CT through Home Assistant (option)

The meter serves **one client at a time**: if Home Assistant already polls it, the app and HA fight over the connection and one of them stays "unreachable". In that case pick **Source → "Via Home Assistant"** in *Settings → Installation → "Smart CT meter"*:

1. **Home Assistant URL** (e.g. `http://192.168.1.10:8123`);
2. **Smart CT entity** — the HA sensor relaying `total_power` in W, positive when the house draws from the grid (default `sensor.smart_ct_reseau`);
3. **Long-lived access token**, created in HA (*Profile → Security → Long-lived access tokens*) then "Save": it goes to the Mac's Keychain, never to the preferences;
4. "Test".

The app then never touches the meter; per-phase readings are not available in this mode.

---

← [Remote access](remote-access.md) · [FAQ and troubleshooting](faq.md) →
