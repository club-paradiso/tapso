# TAPSO audit fixes · 2026-12-31

Goal: separate published times from confirmed service days and stop short of any unsupported ride or alert. No automatic matching, tracking changes, production releases, settings changes or external enquiries. Base 802a6b56. Use the audit handoff in docs/audits for exact acceptance checks.

Sequence and exit checks: 0 baseline and preserve evidence, 1 mixed and withheld tables, 2 destination reach and compatible payloads, 3 alarm lifecycle, 4 midnight and return, 5 search parity, 6 reviewed refresh, 7 undated advice and evidence, 8 local web home, accessibility, documentation and final AGENTS verification. Tests use KST 2027-01-01, 02 and 04 with fileStaticTransitData. Continue at first unrecorded stage. Keep a single draft for owner review.

## 0 · Baseline

Verified origin/main through the repository service. Original worktree and shared git metadata read-only, so used a separate clone with its own refs and copied dependencies. Web 272/272, build passed. Playwright 1.63.0 already present (offline reinstall missed registry cache). Local listener probe failed EPERM on 127.0.0.1, affecting API and browser tests. Simulator service refused connection. Swift and full suite results tracked below. Original audit counts are historical only.

## 1 · Separate official rows

Reproduced two failures in node --test apps/web/test/auditTimetable.test.ts, now both pass for mixed airport and holiday tables, 201 and partial conflicts. Swift NightGuardTests now explicitly require a no-time line for a conflict because the audit forbids hiding it. Claims of operation still yield no line. Reused existing translations.
