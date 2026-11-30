## Week, Month and Year totals — and a calendar to jump to any day

The History window's first tab is now called **Measurements** (it was *Day*), with a **Day | Week | Month | Year** picker.

### Day: pick a date

Click the date (calendar icon) to jump straight to any day, instead of stepping back one day at a time. ‹ › now move to the previous or next *measured* day, even from a date that has no data. With a 24/7 collector, up to 400 days are available.

### New: Week, Month and Year

One bar per day (per month over a year), with the period's total on top:

- **Battery** — discharged above zero, charged below;
- **Consumption** — the home's total;
- **Grid** — what the house drew from the grid (Smart CT), the SolarFlow's own AC charging deducted;
- **Solar production**.

The totals say what they are worth: a line such as *"12 days measured out of 14 · 2 partial"* tells you how many days were actually measured, and which ones only partly (less than 90 % of the day — Mac asleep, collector stopped). A day without measurements has **no bar** — never a misleading zero — and days without a reachable Smart CT have no grid bar. Weeks run Monday to Sunday.

Totals combine the app's own recordings and those of the 24/7 collector.

### Collector

The collector (`Scripts/collector/`) gains `GET /totals?from=&to=`, which returns each day's energies with their coverage. Update it with `deploy-raspberry.sh <pi>` to get the Week / Month / Year views over its full history; an older collector keeps working, the app then uses its own data only.
