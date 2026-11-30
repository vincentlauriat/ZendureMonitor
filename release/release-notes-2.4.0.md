## Day curves, and a history that no longer depends on your Mac

### New: the **Day** tab in the History window

Next to the daily bar charts, a **Day** tab draws today's curves (or any of the last 15 days, with ‹ date › navigation), each with the day's total on top:

- **Battery** — discharge above zero, charge below, with *Discharged* / *Charged* totals in kWh.
- **Battery level** — 0 to 100 %, with the day's minimum and maximum.
- **Consumption** — the home's power over the day, total and change vs. yesterday.
- **Grid** — what the house draws from the grid (Smart CT), the SolarFlow's own AC charging deducted.
- **24 h solar forecast** — measured production up to a *Now* marker, then a dotted forecast (clear-sky model × hourly cloud cover from Open-Meteo) and the kWh expected.

Curves are 5-minute averages. When nothing was measured, the curve breaks instead of falling to zero.

### New: Raspberry Pi collector

`Scripts/collector/` now ships a collector meant for an always-on Raspberry Pi: it polls **every SolarFlow and the Smart CT** every 15 s, keeps daily energy and 5-minute curves, and runs as an unprivileged systemd service (`deploy-raspberry.sh`). Point *Settings → Network → History server* at it and the Day tab fills the gaps of the periods your Mac was asleep; the collector's days also join the date navigation.

### Fixed

- Plain HTTP to a Tailscale host (`*.ts.net`) was refused by macOS (App Transport Security), so a history server or fallback host reached over Tailscale never answered. It is now allowed for `ts.net` only — that traffic is already encrypted by the tunnel.
