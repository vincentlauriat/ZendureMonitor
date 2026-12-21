---
title: Getting started
---

[🇫🇷 Version française](../fr/demarrage.md)

# Getting started

> **3.0:** the six Settings panes are General, Menu Bar, Connection, Installation, Notifications and Advanced. The old *Device*, *Network* and *Remote* tabs are now **Connection** (data source, SolarFlow addresses, fallback host, 24/7 collector, refresh) and **Installation** (position, panel arrays, Smart CT).

On first launch the menu bar shows `☀️ — W`: the app does not yet know your SolarFlow's address. Setup takes a minute.

## Finding the SolarFlow on the network

1. On first run, the **welcome** sheet can find the SolarFlow for you (network search or Cloud Key). Otherwise click the ☀️ icon, then **Settings…**, **Connection** pane.
2. Click **Search on the network**. The app browses the network over Bonjour/mDNS and lists the Zendure devices it finds (names like `Zendure-solarFlow2400Pro-…`).
3. Click **Use** next to the discovered device, then **Test connection**. On success, the green line shows "Connected", the current production, the battery level and the serial number.

![The Connection settings pane](../images/settings-connection.png)

*The 2.x Device tab (now the Connection pane): network discovery, connection test and refresh interval.*

### Manual entry

If you know the battery's address, type it directly into the **IP address or hostname** field: an IP (`192.168.1.xx`) or a Bonjour name (`Zendure-….local`). A fixed IP (a DHCP reservation on your router) is recommended for stability.

### Discovery finds nothing?

- Check that the Mac and the SolarFlow are on the **same network** (beware of guest networks and Wi-Fi isolation).
- The local API may be disabled on your unit. In the Zendure mobile app, add a **HEMS** integration and then quit it: this is the documented way to persistently enable the local API.

## The macOS "local network" permission

macOS gates access to the local network: Zendure Monitor must be allowed in **System Settings → Privacy & Security → Local Network**. The app checks this and shows an orange "Local network access blocked?" banner in the panel when connection failures look like a denial, with an **Open settings…** button and a **Retry** button.

If the block persists after toggling the switch off and on, restart the Mac. The specific case of the permission getting lost after an **app update** is covered in the [FAQ](faq.md#the-local-network-permission-disappeared-after-an-update).

> Good to know: this permission does not apply to VPN interfaces. If the battery answers over Tailscale but not over local Wi-Fi, this permission is the likely culprit.

## Refresh interval

Still in the **Connection** pane, under **Advanced options** (collapsed by default), the **Refresh** slider sets how often the battery is polled, from **2 to 60 seconds** (default 5 s). Each poll transfers only about 2 KB of JSON, so the default suits most setups.

Once connected, the menu bar shows the live production (e.g. `☀️ 842 W`) and the panel fills up. Menu bar display options are described in [The panel](panel.md#menu-bar-options).

---

[← Installation](installation.md) | [Index](../README.md) | [The panel →](panel.md)
