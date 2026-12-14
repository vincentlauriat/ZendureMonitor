# The History window

> **3.0:** the History window is now two sections of the main window: **Measurements** (⌘2: Day, Week, Month, Year) and **History** (⌘4: your Zendure account, up to 365 days). Day curves and totals are kept on your Mac for two years. The Zendure account sign-in is also available in **Settings → Advanced**. "Open it with the purple clock" below now means selecting the section in the sidebar. The screenshots on this page are from 2.6 and will be refreshed.

*New in 1.12.*

Until now the app only knew what it had seen itself (or through the 24/7 collector). The **History window** fetches your daily energy **from Zendure's servers** — up to **365 days** back, including periods when your Mac was off.

Open it with the **purple clock** in the panel header.

## The Measurements tab — day curves and period totals

*Since 2.4.* The window opens on the **Measurements** tab (the daily history from Zendure's servers, described below, is in the **History** tab). A **Day | Week | Month | Year** picker sets the scale.

### Day

‹ › move to the previous or next measured day; click the date (calendar icon) to open a **calendar** and jump straight to a day. One card per curve, averaged over 5-minute slots — measured values only (forecasts are in **Projections**, below):

- **Solar production** — the day's measured production and its total;
- **Battery** — charge above zero, discharge below, with the day's *Charged* and *Discharged* totals;
- **Battery level** — 0–100 %, with the day's minimum and maximum;
- **Consumption** — the home's total draw, with the change from the previous day;
- **Grid** — what the home draws from the grid (Smart CT required; the SolarFlow's own AC charging is not counted);

These curves are **recorded by the app itself**: they fill in while it runs (the last 15 days are kept on the Mac). With a [24/7 collector](remote-access.md) (a Raspberry Pi, for example), its measurements fill the gaps and its days — up to 400 — join the calendar. When nothing was measuring, the curve simply stops — a break, never a fake zero.

### Week, Month, Year

*Since 2.5.* One bar per day (per month over a year), with the period's total on top: **Battery** (charged above, discharged below), **Consumption**, **Grid** (Smart CT) and **Solar production**. ‹ › move between periods; weeks run Monday to Sunday.

- A day without measurements has **no bar**: it is never counted as zero.
- The line "*N* days measured out of *M* · *P* partial" tells you what the totals are worth: a **partial** day was measured over less than 90% of the day (Mac asleep, collector stopped…).
- Days without a reachable Smart CT have no Grid bar.

Totals combine the app's and the collector's: for each day, the larger value of each source.

## Projections — the next 24 hours

*New.* The **Projections** section (⌘3) looks ahead, from now to the same time tomorrow, in two parts.

**Production and consumption.** Expected solar (the clear-sky output of your panel arrays, attenuated by Open-Meteo's hourly cloud cover) against **typical consumption** — the quarter-hour mean of the last 7 measured days. The totals give the expected production, the typical consumption and the 24 h **surplus** or **shortfall**.

**Storage.** What that balance does to the battery, in hours:

- **Autonomy** — how long the battery covers the home before reaching its reserve, after which the grid takes over;
- **Battery full** — around what time it reaches its charge ceiling, or "not expected" when the sun is not enough;
- **Reserve** — the energy stored above the reserve, in kWh, and how many hours it lasts at typical consumption without sun;
- **Expected grid** — the kWh to draw from the grid and when.

Below the markers, the projected level between reserve and ceiling. The estimate runs every quarter hour: the solar surplus charges the battery up to the ceiling, the shortfall is covered by the battery within the output limit down to the reserve, the rest comes from the grid. The ratio between energy and state of charge is **learnt from your measurements** (shown at the bottom of the screen) rather than taken from the nominal capacity, which ignores losses. It is an estimate: on real days the projected level is usually within 2–10 points of the measured one. When the weather forecast or the typical consumption is missing beyond some hour, the markers say so ("at least until…") instead of claiming 24 h. Charging from the grid below the reserve is not modelled.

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
