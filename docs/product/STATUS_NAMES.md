# Status names

One name per state, on every surface: the app, the Lock Screen, the Dynamic Island, notifications and VoiceOver (`TAPSO_V6_CLARITY.md`, L6). Before V6 one state had up to three names ("버스 찾는 중", "버스 다시 확인 중", "버스 위치 확인 중…").

| State | Short name (island, chips) | Sentence | Keys |
|---|---|---|---|
| TAPSO is looking for the bus: before it is confirmed, or a confirmed bus missing from the feed | 버스 찾는 중 | 버스가 잠시 안 보여요 | `ride.vehicleLost.*`, `trust.vehicle.lost`, `trust.vehicle.rechecking` |
| The position is being read again, or two signals disagree | 위치 확인 중 | 버스 위치를 다시 확인하고 있어요 | `ride.checking.*`, `check.position.unknown`, `ride.refreshing`, `boardFirst.arrival.loading` |
| Positions arrive late; the last one is shown | 위치 늦음 | 버스 위치가 늦게 들어와요 | `ride.delayed.*`, `trust.data.delayed` |
| No internet | 연결 끊김 | 인터넷 연결이 끊겼어요 | `ride.offline.*`, `trust.data.offline`, `live.error.offline.*` |
| A request is on its way (not a bus state) | 불러오는 중 | — | `live.loading` |

Rules: a short name is at most six Korean syllables; a sentence says what happened, and the line under it says what the rider can do. `trust.data.checking` ("연결 확인 중") stays: it names the data channel, and the website quotes it.
