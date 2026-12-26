# Zendure Monitor 3.6.1

Requires **macOS 26** or later.

## Fixed
- **Projections** are more accurate at 24 h and 48 h. The solar forecast now uses the direct and diffuse sunlight announced by the weather service, instead of cloud cover alone.
- With **several batteries**, Projections uses their actual reserve and ceiling. It could assume 10% and 100%.
- Typical consumption leaves out the hours when the **Smart CT** gave no reading while the battery was at its reserve. They made the home look like it used less than it did.
- A **clear sky** simulation never predicts less sun than the forecast.
- **History**: battery charge and discharge are no longer swapped, and a day read before it ended is read again once it is over.

## Security
- **History**: the sign-in token of the Zendure account is masked in the journal, and the account credentials are only ever sent to zendure.tech.
