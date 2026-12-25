# Parameters

One source of truth for the simulator. Every value carries a `source` tag, most trusted first:

| Tag | Meaning |
|---|---|
| `official` | Royal Enfield spec sheet or manual |
| `catalogue` | Part name or standard size in the parts catalogue extract |
| `press` | Magazine or dyno test |
| `retailer` | Aftermarket or dealer listing |
| `video` | Seen in a third-party video |
| `photo` | Measured from a photo, about +/- 5-8 percent |
| `handbook` | Typical engineering material value |
| `derived` | Calculated from the above |
| `estimated` | Engineering guess, low confidence |
| `calibrated` | Tuned until the simulation matches a measurement |
