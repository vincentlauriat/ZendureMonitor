## Clearer battery and forecast charts, and a round of fixes

### Charts
- **Battery**: charging is now drawn **above** zero and discharging **below**, in the day curve and in the Week / Month / Year bars — the same direction as the battery level going up and down.
- **Solar forecast**: the dotted forecast now also covers the **past 12 hours**, with the measured production drawn on top of it, so you can see at a glance how the day compared with what was expected. The total still shows what is expected over the next 24 hours.

### Fixes
- The dashboard's **Connection** row said "local network" even in Zendure Cloud mode; it now shows the actual source.
- "Notifications are off" is now shown whenever **any** alert is enabled, not only the low-battery one.
- **VoiceOver** reads the menu bar item as one sentence: solar, battery, home and whether the house is drawing from the grid.
- The History window no longer re-reads its stored data every 5 seconds while it is open.
- **English**: 121 labels that were still in French are now translated.
- The forecast card now points to **Settings → Sun** for the location and panel arrays.
