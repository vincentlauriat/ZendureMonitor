# The History window

> **3.0:** the History window is now two sections of the main window: **Measurements** (⌘2: Day, Week, Month, Year) and **History** (⌘4: your Zendure account, up to 365 days). Day curves and totals are kept on your Mac for two years. The Zendure account sign-in is also available in **Settings → Advanced**. "Open it with the purple clock" below now means selecting the section in the sidebar. The screenshots on this page are from 2.6 and will be refreshed.

*New in 1.12.*

Until now the app only knew what it had seen itself (or through the 24/7 collector). The **History window** fetches your daily energy **from Zendure's servers** — up to **365 days** back, including periods when your Mac was off.

Open it with the **purple clock** in the panel header.

## The Measurements tab — day curves and period totals

*Since 2.4.* The window opens on the **Measurements** tab (the daily history from Zendure's servers, described below, is in the **History** tab). A **Day | Week | Month | Year** picker sets the scale.

### Day

‹ › move to the previous or next measured day; click the date (calendar icon) to open a **calendar** and jump straight to a day. One card per curve, averaged over 5-minute slots — measured up to now. **Today**, each card continues with a **dashed forecast** after a *Now* marker: solar over the whole day (with *Still expected today* and *Expected tomorrow*), the others to midnight from typical consumption and the current battery settings. Past days show measured values only:

- **Solar production** — the day's measured production and its total;
- **Battery** — charge above zero, discharge below, with the day's *Charged* and *Discharged* totals;
- **Battery level** — 0–100 %, with the day's minimum and maximum;
- **Consumption** — the home's total draw, with the change from the previous day;
- **Grid** — what the home draws from the grid (Smart CT required; the SolarFlow's own AC charging is not counted);
- **Self-sufficiency** — the share of consumption covered without the grid, for the day and slot by slot (Smart CT required). Only the moments when the Smart CT answers count; if it covers less than half of the measured time, the day's rate shows "—".

These curves are **recorded by the app itself**: they fill in while it runs (the last 15 days are kept on the Mac). With a [24/7 collector](remote-access.md) (a Raspberry Pi, for example), its measurements fill the gaps and its days — up to 400 — join the calendar. When nothing was measuring, the curve simply stops — a break, never a fake zero.

### Week, Month, Year

*Since 2.5.* One bar per day (per month over a year), with the period's total on top: **Battery** (charged above, discharged below), **Consumption**, **Grid** (Smart CT) and **Solar production**. ‹ › move between periods; weeks run Monday to Sunday.

- A day without measurements has **no bar**: it is never counted as zero.
- The line "*N* days measured out of *M* · *P* partial" tells you what the totals are worth: a **partial** day was measured less than 90% of the time (Mac asleep, collector stopped…). Today is judged on the time elapsed so far.
- A partial day or month has a **faded bar**: its value is incomplete. For grid and self-sufficiency, what counts is how long the Smart CT responded. In Day view, a line under the date gives the measured time.
- Days without a reachable Smart CT have no Grid bar.
- The **Self-sufficiency** card gives the rate of each day (or month) and of the period, weighted by energy. A day the Smart CT barely covered has no bar. Days measured only by the collector need an up-to-date collector.

Totals combine the app's and the collector's: for each day, the larger value of each source.

## Projections

The next-24-hour projections (autonomy, battery full, grid, "What if…" scenarios) have their own page: [Projections](projections.md).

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

[← The dashboard](dashboard.md) | [Index](../README.md) | [Projections →](projections.md)
