# Zendure Monitor 3.2.0

Requires **macOS 26** or later.

## Sun: a day you can replay (⌘5)
- A **strip of ±48 hours** now drives the whole 3D scene. Before now, it replays **your own measurements**: sun, shadows, watts, battery level. After now, it plays the **projection**, always labelled *forecast*. Press play, drag, or press *Now* to return to live. Periods without data say so: nothing is made up.
- Click an hour in **Measurements** or **Projections** to open Sun at that moment, and go back the same way.
- The scene has been redrawn in the app's colors, in light and dark, with a closer view of the house. One label replaces five, and the inspector is shorter.

## Sun: neighborhood shade
- Choose **Place the panels…** in the inspector and click where they are installed. The app works out **when neighboring buildings shade them** and how much energy that costs, and takes it into account in every forecast.
- Building heights come from OpenStreetMap (6 m when missing). Trees and terrain are not included.

## Forecasts fitted to your panels
- The app compares your clear-sky production with its solar model and applies the difference to every forecast. Hours when the battery is full are ignored, because production is then limited.

## Smart CT through Home Assistant
- If Home Assistant already reads your Smart CT, the app can now read the value from Home Assistant instead of competing for the meter (*Settings → Connection*). The access token stays in your Keychain.

## Fixed
- **Projections counted grid power twice** in your typical consumption. The projected consumption was too high and the battery autonomy too pessimistic for homes that draw from the grid. Your recorded measurements were correct and are unchanged.
