# How often a tracked bus is missing from the feed (measured 2026-12-02)

Label: `OBSERVED` on retained passive windows. Counts only; no vehicle identity appears here.
Nothing below is a ride, and nothing was collected for this: it re-reads the raw streams already
kept in the private vault release `passive-evidence-vault`.

## Inputs

- All 65 archives in the vault, each verified against its `.sha256` (0 mismatches). 50 windows hold
  streams; 209 streams with at least three snapshots, 47 route IDs, 880 vehicle tracks
  (a track is one vehicle in one stream).
- Two collection paths, recorded per stream (`providerPath`): `tago-direct` (44 streams, 5–6 s
  between snapshots) and `tapso-public-api` (165 streams, 10 s between snapshots, behind the 20 s
  snapshot cache).
- A scratch script, not committed (about 60 lines of Python). Definitions are below so the counts
  can be reproduced.

## Definitions

- A **slot** is one snapshot between a vehicle's first and last sighting in a stream. The vehicle
  is *absent* from a slot when the snapshot does not list it (or lists it with no stop sequence).
- An **absence run** is one or more consecutive absent slots between two sightings.
- An **approach entry** within *k* stops of a stop *S*: two consecutive sightings of a vehicle, the
  earlier more than *k* stops before *S* and the later within *k* stops before *S* (advances of
  more than 12 stops are treated as a new trip and left out). It is *after an absence* when at
  least one slot between the two sightings was absent.

## Results

| | `tago-direct` | `tapso-public-api` |
|---|---:|---:|
| Vehicle tracks | 158 | 722 |
| Slots | 34 793 | 51 806 |
| Absent slots | 513 (**1.5 %**) | 1 501 (**2.9 %**) |
| Absence runs | 501 | 1 262 |
| … of exactly one snapshot | 489 (97.6 %) | 1 161 (92.0 %) |
| … of two snapshots | 12 | 91 |
| … of three or more | 0 | 10 |
| … lasting 60 s or more (sighting to sighting) | 0 | 138 |
| … lasting 120 s or more | 0 | 4 |
| Median run, sighting to sighting | 23.5 s | 47.5 s |
| Runs during which the bus advanced at least one stop | 122 | 580 |
| Approach entries within 1 stop, after an absence | 122 of 2 093 (5.8 %) | 578 of 16 587 (3.5 %) |
| … within 2 stops | 125 of 2 103 (5.9 %) | 640 of 17 274 (3.7 %) |
| … within 3 stops | 125 of 2 103 (5.9 %) | 643 of 17 292 (3.7 %) |
| Tracks first listed after the window began, past the route's third stop | 0 | 13 |

## What this says

1. **A bus drops out of single snapshots routinely.** On the direct path a tracked bus is missing
   from about one snapshot in 68, and almost always from exactly one. A journey session reads TAGO
   directly, so a confirmed ride of twenty minutes at a 15 s cadence (80 reads) should expect about
   one read without its bus. Until 2026-12-02 the server answered each of those `degraded`, which
   the app draws as "위치가 늦어요".
2. **Long absences were not observed on the direct path.** No direct absence lasted 60 s. The four
   absences of 120 s or more are all on the cached public path, whose 10 s snapshots repeat a
   20 s cache.
3. **The hidden-leader hazard of issue #74 is real in kind and far milder in degree.** The
   counterfactual family `late_appearance_s_minus_k` hides the first-arriving bus for its whole
   approach (194 to 415 s in the 23 recorded failures). In these windows a bus did enter a stop's
   approach after an absence in 3.5 to 5.9 % of entries, but the absence was one snapshot, not the
   approach. The family stays in the gate unchanged: a rate observed in 50 windows bounds nothing
   about the worst case.

## Limits

- A snapshot that lists a bus twice is read once; a row with no stop sequence counts as absent.
- "Absent" is what TAPSO received, not what TAGO held: on the cached path a missing row can be the
  cache's, and the two cannot be told apart from these streams.
- Windows are 30 minutes on three routes at a time, mostly in the day. Night services, terminals
  and the first minutes of a trip are under-sampled.
- The 5.8 % figure is of approach entries, not of boardings: most entries have no rider waiting.
