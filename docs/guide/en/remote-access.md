---
title: Remote access
---

[🇫🇷 Version française](../fr/acces-distant.md)

# Remote access (away from home)

The SolarFlow's local API only exists on your home network, and it has **no authentication whatsoever**.

> ⚠️ **Never expose the SolarFlow's port 80 directly to the internet** (no port forwarding on the router): anyone could read the battery's state and send it commands. The safe pattern is a VPN into your home.

## The recommended pattern: Tailscale or WireGuard VPN

1. Install [Tailscale](https://tailscale.com) (or WireGuard) on a machine that stays home — a Mac, a NAS, a Raspberry Pi or the router — and enable **subnet routing** for your LAN (e.g. `192.168.68.0/24`).
2. Install Tailscale on your Mac. When away, the SolarFlow's LAN IP stays reachable through the tunnel.
3. In **Settings → Connection → Advanced options** (collapsed by default), set that reachable address as the **fallback host** (e.g. the battery's LAN IP routed by the subnet router, or a Tailscale `100.x.y.z` IP if you expose the device another way).

![Remote access and collector in Settings → Connection](../images/settings-remote.png)

*Settings → Connection → Advanced options: the fallback host (remote access) and the 24/7 collector. When collapsed, the section summarises the active options (e.g. "Fallback · Collector · 5 s").*

## How the fallback host is used

- The app polls the **primary (local) address** first. If it does not answer, the app switches to the fallback host automatically — the panel shows "Connected via the fallback host" and the dashboard shows "Connection: fallback host".
- Once switched, the app **stays** on the fallback and only retests the primary address **every 2 minutes**: refreshes do not pay a timeout on every poll while you are away.

## Limitation: `.local` names do not cross the tunnel

Bonjour/mDNS names (`Zendure-….local`) only resolve on the local network: **through a VPN, use the battery's IP address**, not its `.local` name. That is also why the fallback host is usually entered as an IP. A DHCP reservation on the router guarantees that IP never changes.

## The optional 24/7 collector

Today's energy and the history are normally accumulated by the app: when the Mac is off or asleep, those hours are missing. For a complete history, a small **collector** (the project's `Scripts/collector` folder) can run on an always-on machine:

- a Python script (standard library only, Python 3.9+) that polls **every SolarFlow and the Smart CT** continuously, records daily energy **and the 5-minute day curves** in a SQLite database, and serves a tiny read-only JSON API;
- **on a Raspberry Pi** (new in 2.4, recommended): `Scripts/collector/deploy-raspberry.sh <pi>` installs it as a systemd service — copy `zendure-collector.env.example` to fill in your addresses and port (e.g. 8897). The Pi must be on the same local network as the batteries; to read it while away, open its port in your VPN (for Tailscale, in the ACL) and use its **MagicDNS name** (`pi.your-tailnet.ts.net:8897`): macOS refuses plain HTTP to a Tailscale `100.x` address, but the app allows it for `*.ts.net`, whose traffic is already encrypted by the tunnel;
- **if Home Assistant already reads your Smart CT** (new in 3.5.1): the meter answers one reader at a time, so let the collector read it from Home Assistant. Create a long-lived access token in your Home Assistant profile, then run `Scripts/collector/set-ha-token.sh <pi>`, which asks for it without showing it. The default address is Home Assistant on the same machine and the default entity `sensor.smart_ct_reseau`; `zendure-collector.env.example` shows how to change both;
- **on an always-on Mac**: the LaunchAgent `fr.lauriat.zendure-collector.plist` does the same job;
- in **Settings → Connection**, fill in **24/7 history server** as `host:port` (e.g. `raspberrypi.local:8897`);
- the app then displays the collector's history (green "24/7 collector" badge), keeps the best of both counts for each day, and fills the gaps of the **Day** curves of the Measurements section with the collector's measurements.

## What if the VPN goes down?

Since 1.11, the [Cloud mode](cloud.md#automatic-switching-new-in-111) can take over **automatically**: with the "Basculer automatiquement" option enabled and a Cloud Key saved, the app switches itself to Cloud when the SolarFlow stops answering locally (VPN down, gateway asleep…) and comes back to local as soon as it answers again. The VPN remains useful for battery control and the Smart CT, both local-only.

---

[← Alerts and savings](alerts.md) | [Index](../README.md) | [FAQ and troubleshooting →](faq.md)
