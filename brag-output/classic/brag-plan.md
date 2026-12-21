# Brag plan — Zendure Monitor

**What:** a tiny native macOS menu bar app showing the live solar production of a Zendure SolarFlow battery.
**For:** SolarFlow owners on a Mac who want to see their roof working without opening a phone app.
**Apart:** local-first — it reads the battery straight off the LAN (`GET /properties/report`), no cloud account, no credentials; then goes far beyond a number (Sankey flows, a 3D SunRoad of your street under the real sun).
**Most impressive claim:** your street in real 3D, OSM buildings, the sun as a light casting real shadows.
**Visual hook:** the macOS menu bar item `☀️ 612 W` counting up, blown up to fill the screen.
**Real UI:** panel-dark.png (menu bar panel), now.png (3.0 Now window: Sankey + Smart CT-measured home tile), sunroad.png, app icon.
**Tone:** default → clean, punchy, dark with the app's sun-yellow accent (#facc15 on #0b0d14, SF Pro).
**Share caption:** your SolarFlow, live in the macOS menu bar — local-first, free.

## Storyboard (landscape 1920×1080, 30 fps, 21 s)

| # | Time | Scene | On-screen text |
|---|---|---|---|
| 1 Hook | 0.0–3.0 | Giant menu-bar capsule `☀️ 0 W` counts to 612 W, a 5 s "poll" pulse. | "Your roof, live." |
| 2 Reveal | 3.0–7.0 | Camera pulls back to a real menu bar; cursor clicks the item; the real panel drops down and scrolls. | "Zendure Monitor" / "Your SolarFlow battery, in the macOS menu bar." |
| 3 Local | 7.0–10.5 | A request line types, JSON answers with real field names; values light up. | "No cloud. No account. Just your LAN." / "From the battery. And your Smart CT, even via Home Assistant." (second request: `GET <ha>/api/states/sensor.smart_ct`) |
| 4 Smart CT | 10.5–14.0 | The real *Now* window; the Home tile measured by the Smart CT rings yellow. | "See where every watt goes." / "Home use, measured by your Smart CT." |
| 5 SunRoad | 14.0–17.5 | The real SunRoad scene, slow push-in on the sun arc. | "Your street in 3D, under the real sun." |
| 6 Outro | 17.5–21.0 | App icon, name, menu bar capsule returns. | "Zendure Monitor" / "Free · open source · macOS 26+" / github.com/vincentlauriat/ZendureMonitor |

Transitions: dip through background between scenes (no muddy crossfades).
Sound: warm synth bed in A major ~110 BPM, soft pluck arpeggio, light kick from scene 2, tuned click on the cursor click, soft rising swells into each cut; effects in key, mixed under the music.


## Update 2026-12-16 (app 3.1)

Re-rendered with the 3.0 captures (menu bar panel, Sun window, Now window), the layered 3.0 icon and the right requirement (macOS 26+, was 14+). Same timings and score.


## Update 2026-12-19 (app 3.2)

Re-rendered with 3.2 captures in English (current compact panel, Now window) and demonstration data: 1.24 kW solar, 200 W home, 32 % battery. The Sun scene is no longer a still: it plays 161 frames rendered by the app itself, sunrise to sunset, with the app's own day strip (`../assets/day/`). Fictional neighborhood. Same timings and score. Poster: frame 477, baked as frame 0.
