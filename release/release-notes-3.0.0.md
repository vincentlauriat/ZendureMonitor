# Zendure Monitor 3.0

A new Mac app, built around one main window. Requires **macOS 26** or later. Macs on an older macOS stay on **2.6.0**, which remains available.

## One main window
- A sidebar with five sections: **Now**, **Measurements**, **History**, **Sun** and **Devices**. It replaces the separate Dashboard, History and SunRoad windows and reopens on the last section you used.
- Zendure Monitor is now a regular app: Dock icon, ⌘-Tab, a *Go* menu (⌘1 to ⌘5) and ⌘0 to bring the window back. Launched at login, it stays silent in the menu bar.
- `zendure-monitor://` links still work and open the matching section in the same window.

## Now
- The energy flow as a proportional **Sankey** ribbon is the hero, with four tiles under it: Solar, Battery (a ring with the reserve), Home and Grid.
- Today's curve with the forecast, and the day's savings in your locale's currency.
- A status pill reports the real connection, cloud mode included, with Retry.

## Measurements and History
- **Measurements**: Day, Week, Month and Year, from the app and the 24/7 collector. Your day curves and daily totals are kept on your Mac for **two years**.
- **History**: your Zendure account, up to 365 days.

## Sun
- The 3D scene fills the window. The side panel is a standard **inspector** (toolbar button) grouped into Forecast, Sun and Panel arrays.
- A **Layers** menu in the toolbar replaces the six checkboxes, next to the house menu and the hide-overlay button. Floating readouts and the ±48 h timeline use Liquid Glass.

## Devices and battery limits
- The installation diagram, one card per SolarFlow, a Smart CT card and a Connection card.
- **Adjust Limits…** replaces Settings → Control, with the same safety rules as 2.x: one Apply per setting, the same three confirmations (grid recharge, feed-in, 0 W), the 2-second double-send guard, and read-only in cloud mode.
- **New: a dated log of every write**, with *Restore previous values*.

## Menu bar
- A compact panel styled like a system menu: the value rows you choose, a mini flow, warnings, then Open, Settings, Check for Updates and Quit.
- With a Smart CT, the sun tells you where the house's power comes from: **green with a leaf** when production covers the house (battery charging or surplus), **blue with a battery** when the house runs on the battery (more than 20 W of discharge), **orange with a bolt** when it draws from the grid (more than 50 W, the SolarFlow's own AC charging excluded). It turns **red with an exclamation mark** when the installation is offline or its data is stale. Without a Smart CT it stays neutral.

## Settings
- Six panes: General, Menu Bar, Connection, Installation, Notifications and Advanced. The pane you used last reopens.
- The Zendure account sign-in is in Advanced, next to the beta-updates switch.
- The Theme setting is gone: the app follows macOS light and dark mode.

## First run
- A short three-step welcome, every step skippable: find the SolarFlow (network search or Cloud Key), use this Mac's location for the Sun section and forecast, then the optional Smart CT and 24/7 collector. It only appears when no device is configured, and never comes back once closed.

## Widgets
- Redesigned for macOS 26. **Small**: battery ring and solar power. **Medium**: solar, battery and home in three columns. **Large**: today's curve from midnight to midnight (hourly averages, gaps left empty), the day's savings, and the 14-day bars.
- The same energy colours as the app, tinted and accented rendering, VoiceOver labels on every value.

## Shortcuts and Siri
- Two read-only actions: *Open a section* and *Solar status* (solar, battery, home and grid in one sentence). Battery control is never exposed to Shortcuts, Siri or widgets.

## New app icon
- A sun whose rays become the three energy bands of the Sankey (home, battery, grid), built as a layered icon: macOS applies Liquid Glass and the light, dark and tinted appearances.
