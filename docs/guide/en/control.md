---
title: Battery control
---

[🇫🇷 Version française](../fr/controle.md)

# Battery control

> **3.0:** the Control tab of Settings is replaced by the **Adjust Limits…** sheet of the Devices section. Same safety rules (one Apply per setting, confirmations for a grid recharge, surplus feed-in and a 0 W limit, a 2-second double-send guard, read-only in Cloud mode), plus a **dated log of every write** with **Restore previous values**. Battery control is never available from Shortcuts, Siri or widgets.

**Adjust Limits…** (in the **Devices** section) lets you drive a few SolarFlow settings straight from the Mac.

> ⚠️ **These commands really act on the battery.** They are sent to the device through its local API (`POST /properties/write`), exactly like the Zendure app would. Change these settings knowingly.

![The Adjust Limits sheet](../images/adjust-limits.png)

*The Adjust Limits… sheet in the Devices section: pick the device, then one Apply button per setting.*

## AC mode

Two modes, confirmed with **Apply mode**:

- **Charge (from the mains)** — the battery charges from the grid (useful during off-peak hours);
- **Discharge (to the home)** — the battery powers the home (the usual solar operation).

## Power limits

- **Output limit** — cap on the power the battery delivers, adjustable from 0 to 2400 W in 50 W steps;
- **Charge limit** — cap on the charging power, adjustable from 0 to 2400 W in 100 W steps.

Each slider has its own **Apply** button. The sliders are pre-filled with the device's current values when the sheet opens.

## Safeguards

- Applying a **0 W limit completely cuts that flow** (no more output, or no more charging): the app asks for an explicit confirmation before sending the command.
- After each send, the buttons stay disabled for 2 seconds to prevent double sends.
- The commands are disabled while the app has no connection to the battery. They go to the currently active host (the local one, or the fallback host when you are away).

Outside this sheet, the app is strictly **read-only**: monitoring never writes anything to the battery.

---

[← Widgets](widgets.md) | [Index](../README.md) | [Alerts and savings →](alerts.md)
