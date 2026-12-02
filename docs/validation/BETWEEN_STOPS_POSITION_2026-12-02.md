# Where a bus's GPS point sits relative to its reported stop (2026-12-02)

Question: TAGO `getRouteAcctoBusLcList` gives each bus a stop order (`nodeord`) and a GPS
point (`gpslati`, `gpslong`). Is the point behind that stop, at it, or ahead of it? Only if
it is reliably ahead can the share of the way to the next stop be shown as an observation.

## Method

- One read of production `GET /v1/vehicles?cityCode=39&routeId=…` per route variant, for the
  variants of 22 route numbers (101, 111, 121, 131, 181, 182, 201, 202, 281, 282, 311, 312,
  315, 325, 331, 332, 355, 360, 365, 431, 432, 455), up to 90 variants, on 2026-12-02 from
  about 15:15 KST. Every bus the reads returned was used: 93 buses.
- Stop coordinates from the committed catalog (`services/api/data/jeju-transit-catalog.json`,
  version `c9eacac26d848f6a`), stop at position `nodeord - 1` of the variant's list.
- For each bus, its GPS point was projected on the straight line from the reported stop to the
  next stop, and on the line from the previous stop to the reported stop. "On a line" means a
  share between 0 and 1 along it and at most 150 m to its side.
- Nothing was stored: no vehicle numbers, no coordinates. Only the counts below were kept.

## Result (`OBSERVED`, one afternoon, one read per variant)

| | buses |
|---|---|
| read | 93 |
| reported stop ID equals the catalog stop at `nodeord - 1` | 93 |
| on the line reported stop → next stop | 85 |
| on the line previous stop → reported stop | 34 |
| on both (the point is at the reported stop) | 32 |
| on neither | 6 |
| within 60 m of the reported stop | 40 |
| behind the reported stop on the forward line (share < 0) | 2 |

Median share toward the next stop among the 85: 0.21.

## Reading

- `nodeord` is the stop the bus last reached, and the GPS point is at that stop or ahead of
  it. The 34 on the backward line are almost all the 32 standing at the stop itself.
- Many points are exactly at the stop (distance 0 m): the feed appears to report the stop's
  own coordinate on arrival and a moving point after it. `ASSUMED`: TAGO does not document
  this.
- 8 of 93 are not on the forward line. For those the server says nothing.

## What it does not show

- **Not how old the point is.** TAGO gives no observation time (`NO_SOURCE_TIMESTAMP`). The
  share is where the bus was when TAPSO's server received the reading.
- **Not the road.** The line between two stops is straight; a road that bends leaves the point
  off the line (more than 150 m) or at a share that is not the road share.
- **Not a time.** Nothing here estimates when the bus reaches the next stop.
- One afternoon and 93 buses: enough to decide which side of the stop the point is on, not a
  rate to quote.

## Decision

`progress.towardNextStop` (`services/api/src/segmentPosition.ts`): tenths, rounded down, at
most 0.9, only from the provider's own stop order on a confirmed ride, and absent whenever the
point is not on the forward line. The app uses it only to place the marker between two counts
(`RideBetweenStops`); the count, the moment and every alert stay with `nodeord`.
