# TAPSO audit fixes · 2026-12-31

Goal: separate published times from confirmed service days and stop short of any unsupported ride or alert. No automatic matching, tracking changes, production releases, settings changes or external enquiries. Base 802a6b56. Use the audit handoff in docs/audits for exact acceptance checks.

Sequence and exit checks: 0 baseline and preserve evidence, 1 mixed and withheld tables, 2 destination reach and compatible payloads, 3 alarm lifecycle, 4 midnight and return, 5 search parity, 6 reviewed refresh, 7 undated advice and evidence, 8 local web home, accessibility, documentation and final AGENTS verification. Tests use KST 2027-01-01, 02 and 04 with fileStaticTransitData. Continue at first unrecorded stage. Keep a single draft for owner review.

## 0 · Baseline

Verified origin/main through the repository service. Original worktree and shared git metadata read-only, so used a separate clone with its own refs and copied dependencies. Web 272/272, build passed. Playwright 1.63.0 already present (offline reinstall missed registry cache). Local listener probe failed EPERM on 127.0.0.1, affecting API and browser tests. Simulator service refused connection. Swift and full suite results tracked below. Original audit counts are historical only.

## 1 · Separate official rows

Reproduced two failures in node --test apps/web/test/auditTimetable.test.ts, now both pass for mixed airport and holiday tables, 201 and partial conflicts. Swift NightGuardTests now explicitly require a no-time line for a conflict because the audit forbids hiding it. Claims of operation still yield no line. Reused existing translations.

## 2 · Destination coverage

Seven new API checks passed, including 360 at 21:47 to campus, 22:02 past City Hall, 320 at 20:23 / 20:15, 121 at 19:15 to airport and downstream starts. The first five and then the boarding check failed before implementation. Off-table replacements name 제주대병원 and 하귀하나로, beyond the last timed columns in the audit, never the original terminus. Match the complete stop key, ordered positions and catalog revision on server. Send no rider location. Older payloads decode, but without reach proof the home UI cannot enable an alert. Updated exact fixture expectations to include new optional fields. Regenerated 14 views using fileStaticTransitData. API targeted 88 passed plus the downstream test. Web build passed. Baseline API 1,037 passed / 64 failed locally (loopback EPERM and Node crash), browser listener EPERM. The first Swift build picked up the new failing night test during compilation, so it was not a clean baseline.

## 3 · Alarm lifecycle

Card compares the absolute departure reconstructed from the persisted fire time and lead. Clear elapsed records at launch, activation and while visible. Serialize cleanup, protect pending authorization with a generation and reset home countdown. Added scheduler tests before the fix for same/different homes, next day and suspended scheduling. Local iOS test launch blocked by SwiftPM diagnostics directory and CoreSimulator. Syntax parse passed. Core suite after stage 2 passed 442/442.

## 4 · Midnight and ride end

Reproduced the 00:30 vs 22:00 error. 443 Swift tests pass after ordering by service day. Use actual KST departure date for countdown and home clocks. Updated live layout assertions to require exactly one tonight section, no TAGO row and an independent timetable. Sample flow unchanged. Recovered the identical Git objects in temporary storage after iCloud evicted local metadata.

## 5 · Search and direction selection

Real catalog count: 52 destination numbers when the separately named entrance is included, 48 terminal drop-off numbers. Two more numbers (810-1, 820-2) start only. Excluded checkpoint and don't treat an origin as a destination. Added alternate official stops for the terminal, folk village and Cheonjiyeon only. Same-name poles for other guides already group together. Changed the single canonical guide test to require a verified guide for every additional pole. Swift 443 and web catalog 17 passed including shared cases after two initial search failures. Added cached number/import transport tests. Also fixed the offline generator type and nowrap overflow reported on first remote run.

## 6 · Refresh

Inspected fetcher and run 52183955100. TLS chain missing on all three attempts before Python started, network cause unproven. Run 52182490796 hit createPullRequest permission. Read-only comparison with snapshot 44e73af5 matched catalog 441fb981f1ebb4fc including 988 variants, 4,338 stops and 3 unavailable. Added bash scripts/refresh/jeju-local.sh. Initial missing command test now passes TLS and rate assertions. Attempted full import, sandbox DNS error on first GET after retries. --reparse passed parser tests, 42 API tests and enforced gates without updating the download date. No fresh source commit, settings or schedule. Next step is a networked rerun and review before February 19.

## 7 · 운행 요일이 적히지 않은 시간표

참고 시각을 표시하려면 최신 자료와 승하차 구간이 모두 필요하다. 요일 외의 보류 사유나 상충하는 표에는 시각을 주지 않는다. 추가 근거를 확인하지 못해 207개 번호를 목록으로 만들고 문의 초안만 작성했다. 먼저 121번 실패를 재현한 뒤 공통 시험 444개를 통과했다.

## 8 · 웹 집 등록과 화면 점검

5개 노선과 자정 사례를 먼저 추가해 웹 기능 누락을 확인했다. 웹 278개와 공통 444개가 통과했고 웹 빌드도 성공했다. 접힌 방향은 펼쳐서 365번 6개를 모두 세도록 화면 검사를 강화했다. 기존 지우기 수정은 읽기 전용으로 비교했다. 미사용 후보 24개 가운데 환승과 거리 15개 및 공유 화면 검사용 1개는 유지하고 나머지 8개만 정리했다. 181번 대조 결과와 웹 사용법은 점검 보고서에 연결했다. 큰 글씨와 알림은 기기 검증이 남았다.

## 최종 검토 · 운행 구간 경계

세 날짜와 253개 노선의 1,207개 방향을 재검토했다. 상충한 159건은 시각을 내지 않았고 39건은 종점까지 가는 마지막 편의 출발점이 표 중간이었다. 출발지를 함께 표시한다. 같은 마지막 칸이라도 별도 종착지가 다르면 다른 편으로 보존하고, 정류장 순서와 종착지가 모순되면 제외한다. 270번 애월은 그 다음 지점 애월하나로마트까지 운행한다. 고성·고산·남원 등의 명칭은 해당 노선의 환승정류장과 대조했다. 공항의 추가편은 한 번만 적는다. 구간이 있는 자료를 번호만으로 읽는 경우도 차단했다.

새로 실패를 재현한 3건을 고친 뒤 서버 구간 시험 9개, 공통 446개, 웹 278개, 웹 빌드, 4개 언어 673개 문구, 한글 검사와 시간표 재생성 대조가 통과했다. 앞서 전체 명령을 실행했을 때 기본 자료 시험 5개, 시간표 31개(1개 건너뜀), 문구·색상·브랜드·소스 목록·타입 검사가 통과했다. 이 맥에서는 127.0.0.1 연결 대기 제한으로 서버와 웹 화면을 끝까지 시험하지 못했고 아이폰 빌드는 SwiftPM 진단 파일 쓰기가 막혔다. 검토본 295에서 직전 묶음의 서버, 웹, Chromium과 WebKit 검사가 통과했다. 최종 결과는 검토본의 최신 실행에서 확인한다. 실제 아이폰에서 알림과 잠금 화면은 검증하지 못했다. 운영 적용과 설정 변경, 대외 문의 모두 보류했다.

## 화면 재검사 · 서비스 날짜 고정

마지막 5개 노선 화면 검사는 Chromium에서 30개가 통과했고 WebKit에서 제주대 21시 47분을 기다리다 시간 초과가 났다. 화면 이동 시각과 응답 시각을 모두 검사하도록 보완했다. 개별 요청 가로채기를 없애고 격리된 시험 서버의 날짜를 맞춰 실제 처리 코드를 통과하게 했다. 두 집의 시각과 표시 여부를 모두 검사하며 사진도 저장한다. 운영 코드는 변경하지 않았다. 436b8199에서 서버 1,114개가 통과했다.
