---
title: Alerts and savings
---

[🇫🇷 Version française](../fr/alertes.md)

# Alerts and savings

## Low battery alert

In **Settings → Notifications**, the **low battery alert** (on by default) sends a macOS notification when the state of charge drops below a threshold adjustable from **5 to 50%** in steps of 5 (default 15%). The alert does not repeat in a loop: it re-arms once the battery climbs at least 5 points above the threshold.

![Notification settings tab](../images/settings-notifications.png)

*The Notifications pane: low battery alert, optional notifications and fault alerts.*

## Optional notifications

Three extra notifications, off by default (opt-in):

- **Battery full** — when the level reaches the charge ceiling configured on the device (the upper bound of the SOC range);
- **Grid draw while solar is producing** — when the SolarFlow draws more than 50 W from the grid while solar produces more than 100 W, a sign of an unexpected setting; at most one notification per hour;
- **Production record beaten** — as soon as today's production exceeds the best known day in the history (a few days of history are needed for the comparison to make sense).

The first time you enable an alert, macOS asks for permission to send notifications. If they are denied, the panel says so with a banner and an **Allow…** button that opens System Settings.

## Savings: € and CO₂

In **Settings → General**, **Savings** section:

- **kWh price (€)** — default 0.20 €;
- **CO₂ factor (g/kWh)** — default 55 g (roughly the French electricity mix; adjust it to your country).

These two parameters feed **Today's savings** (on the Now section) and the 14-day cumulated estimate "**≈ X € · Y kg CO₂ avoided**" (on the Now section).

### Off-peak hours

The **Off-peak hours** section, just below, is off by default: the kWh price stays single and no number changes. Turn on **Peak / off-peak tariff** and:

- the *kWh price* field becomes **Peak-hour price (€/kWh)**;
- **Off-peak price (€/kWh)** — set to the current kWh price the first time you turn the tariff on: enter your contract's price;
- **Range 1** (22:00 → 06:00 by default) and, with **Add a second time range**, a **Range 2** (suggested in the evening, 20:00 → 22:00, or at a time that does not overlap the first one: replace it with your contract's hours). Times are picked by the quarter hour. A range may cross midnight; its start time is included, its end time is not. Ranges are read on the wall clock, daylight-saving days included.

[Projections](projections.md) then cost grid energy at the price of its hour, and offer charging the battery from the grid during off-peak hours. Today's savings, the 14-day estimate and the widget stay at the **peak-hour price**: they are totals without timestamps, and solar mostly replaces daytime electricity.

---

[← Battery control](control.md) | [Index](../README.md) | [Remote access →](remote-access.md)
