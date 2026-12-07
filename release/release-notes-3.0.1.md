# Zendure Monitor 3.0.1

A fix release for 3.0. Requires **macOS 26** or later.

## Home consumption while exporting
- When the house sends surplus to the grid, **Home** no longer counts the exported power as consumed. Example: the SolarFlow outputs 580 W and 352 W go to the grid, so Home now reads **228 W** (it read 580 W).
- The flow diagrams show the export: the Sankey and the node view get a **Public grid · Export** flow, and the menu-bar flow line only shows what the house actually uses.
- The same value is used everywhere: Now tiles, menu-bar panel, Sun view, Shortcuts, VoiceOver and the day curve.
- Days recorded before this version keep their previous (overstated) home consumption.

## Fixes
- Battery pack pills under the Sankey no longer break across two lines ("100 / %"). They wrap onto more rows when the window is narrow.
- **Adjust Limits**: with several devices and none chosen yet, the sheet now shows the first device's real settings instead of defaults (it showed "Feed-in forbidden" while the batteries were exporting). The controls stay disabled until you choose a device.
