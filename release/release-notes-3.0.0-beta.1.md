# Zendure Monitor 3.0 beta 1

**Beta channel only.** Stable users stay on 2.6.0. Requires **macOS 26** or later.

To join the beta from 2.6.0: `defaults write fr.lauriat.ZendureMonitor betaUpdates -bool true`, then *Check for Updates…*. From 3.0 on, the switch is in Settings → Advanced.

## A real Mac app
- **One main window** with a sidebar: **Now**, **Energy**, **Sun** and **Devices**. It replaces the separate Dashboard, History and SunRoad windows and reopens on the last section you used.
- **Dock icon and menus.** Zendure Monitor is now a regular app: Dock, ⌘-Tab, a *Go* menu (⌘1–⌘4), ⌘0 to bring the window back. Launched at login, it stays silent in the menu bar.
- **Deep links** `zendure-monitor://dashboard`, `history`, `history/day?date=YYYY-MM-DD` and `sunroad` open the matching section in the same window.

## Now
- The proportional energy ribbon as the hero, four tiles (Solar, Battery ring with the reserve, Home, Grid), today's curve with the forecast, and the day's savings in your locale's currency format.
- A status pill that reports the real connection, cloud mode included, with Retry.

## Devices and battery limits
- Installation diagram, one card per SolarFlow, a Smart CT card and a Connection card.
- **Adjust Limits…** replaces Settings → Control. Same safety rules as 2.x: one Apply per setting, the same three confirmations (grid recharge, feed-in, 0 W), the 2-second double-send guard, read-only in cloud mode.
- **New: a dated log of every write**, with *Restore previous values*.

## Menu bar
- A compact panel styled like a system menu: value rows you choose, a mini flow, warnings, then Open, Settings, Check for Updates and Quit.
- The sun is now monochrome; a green leaf or an orange bolt shows whether the house runs on its own energy or draws from the grid (with a Smart CT).

## Settings
- Six panes: General, Menu Bar, Connection, Installation, Notifications, Advanced. The pane you used last reopens.
- The Theme setting is gone: the app follows macOS light and dark mode.

## Known limits of this beta
- The Zendure account sign-in still lives in Energy → History.
- Widgets keep their 2.x look; they are redesigned in a later beta.
