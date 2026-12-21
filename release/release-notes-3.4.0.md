# Zendure Monitor 3.4.0

Requires **macOS 26** or later.

## Preparing the iPhone app
- The Mac now shares your installation with the **24/7 collector** — location rounded to about 1 km, panel arrays (without their names or exact placement) and the learnt solar correction, building shade included — so the upcoming iPhone app can compute the **same projections** as the Mac.
- It is sent while the app runs, only when something changed (the learnt correction alone at most every 15 min). Nothing is shared without a collector.

## Projections without a weather forecast
- When the forecast is loading or unavailable, **Projections** now simulates a **clear sky** and says so, instead of showing nothing. The Sun timeline keeps showing only the real forecast.

## 24/7 collector
- **Collector token**: *Settings → Connection → Advanced options* takes the token set as `COLLECTOR_TOKEN` on the collector. It is kept in the Keychain and sent as a Bearer header over your local network (plain HTTP: use your LAN or a VPN), never after a redirect. **Devices** shows « token refused » when the collector rejects it.
- The collector no longer counts power exported to the grid as home consumption (days already recorded are unchanged).

## If you use the 24/7 collector
- Update it with `Scripts/collector/deploy-raspberry.sh` to share the installation with the iPhone and to get the export fix. An older collector keeps working; the Mac simply retries the sharing later. The deploy script now installs `/etc/zendure-collector.env` readable by root only, since it can hold the token.
