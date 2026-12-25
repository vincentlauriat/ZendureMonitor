# Zendure Monitor 3.6.0

Requires **macOS 26** or later.

## New
- **Measurements** now shows which values are incomplete. A day or month measured less than 90% of the time has a **faded bar**, and VoiceOver says so.
- In **Day** view, a line under the date of an incomplete day gives the time actually measured, for example when the Mac was asleep and no collector was running.
- For grid power and self-sufficiency, what counts is how long the **Smart CT** gave reliable readings.

## Fixed
- **Clock-change days**: the day charts and the Sun scene follow the real 23 or 25 hours of the day. After the change, curves were shifted by one hour.
- With a 24/7 collector, a day loaded before it ended is now loaded again once it is over. After a night asleep, the Mac could keep showing yesterday as incomplete.
