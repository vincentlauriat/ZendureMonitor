# The History window

*New in 1.12.*

Until now the app only knew what it had seen itself (or through the 24/7 collector). The **History window** fetches your daily energy **from Zendure's servers** — up to **365 days** back, including periods when your Mac was off.

Open it with the **purple clock** in the panel header.

## The Day tab — curves of the day

*Coming in 2.4.* The window opens on a **Day** tab (the daily history below moves to the **History** tab). Use ‹ › to move between the days recorded (the last 15). One card per curve, averaged over 5-minute slots:

- **Battery** — discharge above zero, charge below, with the day's *Discharged* and *Charged* totals;
- **Battery level** — 0–100 %, with the day's minimum and maximum;
- **Consumption** — the home's total draw, with the change from the previous day;
- **Grid** — what the home draws from the grid (Smart CT required; the SolarFlow's own AC charging is not counted);
- **Solar forecast** (today only) — measured production up to *Now*, then the forecast as a dotted line, and the kWh expected over the next 24 h. The forecast is the clear-sky output of your panel arrays (SunRoad settings) attenuated by the hourly cloud cover from Open-Meteo: keep the arrays up to date, it is only as good as they are.

These curves are **recorded by the app itself**: they fill in while it runs. When the Mac sleeps the curve simply stops — a break, never a fake zero.

## Signing in with your Zendure account

The history comes from the private API of the Zendure mobile app — the only known path to this data. It requires the **e-mail and password of your main Zendure account** (the ones you use in the phone app): the Cloud Key from [Cloud mode](cloud.md) is not enough.

- Credentials are stored **only in the macOS Keychain**, on a path fully separate from the Cloud Key.
- The **Sign out** button wipes them from the Keychain at any time.
- Cloud mode is not required: the history works in **local mode** just as well.

## What the window shows

One card per device on the account (SolarFlow Hub, Hyper…), each with:

- a **bar chart** of the daily energy (kWh) over **7 / 30 / 90 / 365 days** (selector at the top of the window);
- a **per-device metric list**: each product reports its own set of fields (solar, home, battery charge/discharge, grid, AC/DC output…) — the picker only offers what *your* device actually returns, and the choice is remembered per device;
- **period total, daily average and best day** under the chart;
- the device's **lifetime totals**.

## Local cache and request pacing

Past days are immutable: once fetched they are **cached on your Mac** and never downloaded again — only the current day is refreshed. The first 365-day load takes about a minute (requests are deliberately spaced out to go easy on Zendure's servers); after that, refreshing is near-instant.

## The Debug card

At the bottom of the window, the **Debug card** lists the last HTTP exchanges with the API (password redacted): status, request and raw response, expandable and copyable. It is the first place to look if the connection fails.

## Good to know

This API is **not contractual**: field names and units (assumed Wh) come from community observations (the FHEM Zendure module, solarflow-statuspage). Zendure may change it without notice — the Debug card is there to understand what changed if it ever does.

---

[← The dashboard](dashboard.md) | [Index](../README.md) | [The SunRoad window →](sunroad.md)
