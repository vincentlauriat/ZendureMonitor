# Zendure Monitor 3.5.1

Requires **macOS 26** or later.

## Fixed
- **Measurements → Month**: each day number now sits under its own bar. They were shifted by about two days to the right.

## 24/7 collector
- The collector can read the **Smart CT through Home Assistant**, as the Mac app already does. The meter answers one reader at a time: when Home Assistant and the collector both polled it, grid measurements could be missing for hours.
- This needs an updated collector and a Home Assistant token on the machine that runs it: see the [remote access guide](https://github.com/vincentlauriat/ZendureMonitor/blob/main/docs/guide/en/remote-access.md#the-optional-247-collector). Without a token, nothing changes.
