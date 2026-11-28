# Operator verification: Plamen v1.1.8 thorough audit, PSP rc1 @ d2064869

Run home: `~/clawd/audit-runs/20261126-111500-psp-rc1-plamen-glm54`
Audit: Plamen `thorough` on glm-5.4 (all tiers) through the z.ai throttle proxy. 68 in-scope files (src/ + deploy scripts), spec `docs/FINAL-SPEC.md`. Report-only: no src/ or test/ edits.
Final pass (attempt 3): 2026-11-26 23:04:52 to 2026-11-27 01:41:00 SGT. Proxy: 443 requests served, upstream 429 = 0, 5xx = 0, retries = 0, cap holds = 0, max in flight 3.
Final report: `scratchpad/AUDIT_REPORT.md` (1747 lines). Counts: 0 Critical / 1 High / 4 Medium / 23 Low / 33 Informational / 39 leads refuted.
The 23:24:56 provisional checkpoint is kept as `scratchpad/AUDIT_REPORT.provisional.md`.

## Re-executed by the operator after the run exited

Worktree `/tmp/psp-plamen-audit` at d2064869 (tracked tree clean, only `test/plamen-poc/` untracked). "No files changed, compilation skipped": artifacts match the sources.

| Check | Command | Result |
|---|---|---|
| PoC suites | `forge test --match-path 'test/plamen-poc/*.t.sol'` | 61 passed / 0 failed in the ten non-invariant suites |
| Invariant campaign A | `FOUNDRY_INVARIANT_RUNS=256 FOUNDRY_INVARIANT_DEPTH=25 FOUNDRY_INVARIANT_FAIL_ON_REVERT=false forge test --match-contract InvariantFuzz -vv` | 30 passed / 4 failed: `F_SR2` (real: dust stake is a survivor, = L-01), `I3`, `I9`, `I9b` (harness artifacts, triage T2/T3 in `invariant_fuzz_results.md`). Same set as the audit's run |
| Invariant campaign B | same env, `--match-contract InvariantFuzzFindings -vv` | 37 passed / 3 failed: `F_SR2`, `I9`, `I9b`. The audit's own B run was 38/2 because its seeds did not reach the dust case; seeds are not pinned |
| Baseline (gate forge leg) | `forge test --no-match-path 'test/{integration,plamen-poc}/*'` | 106 suites, 838 passed / 0 failed / 0 skipped, exit 0 (`verify-baseline.log`) |
| Baseline selection | `forge test --list` with the same filter | 98 files / 106 suites / 838 tests, identical to GATE-LOG rehearsal #3 (`verify-baseline-list.txt`) |
| Cheatcode mocks in PoC dir | search `mockCall`, `vm.store`, `etch(` | 0 matches |

Figures re-measured in the operator's run (`verify-h01-vv.log`, `verify-economic-vv.log`):
- H-01, 500 green / 500 open: green 15,422.96 vs open 25,634.80 PSP per mixETH (3983 bps). 100 / 900: 12,334.35 vs 21,439.39 (4246 bps). Quiet-round flat payout: green 37.564 back per 50 in, open 12.487 per 10 in. With one trade: green 33.889, open 11.265.
- M-03: rolled rate == fresh green rate 13,534.93; open 30,647.42; rolled share worth 84.81% of the opt-out twin's proceeds (94.23% if the pot folds).
- M-04: sniper +35.188 mixETH on 0.035195 spent; honest buyer -1.153 on 5 spent.

## Warning for anyone re-running the invariant files

With the repo default `fail_on_revert = true` all 40 invariants fail on one discarded handler call. Cause: `PlamenHandler.fullLifecycle` computes `_actor(actorSeed + 1)` (`test/plamen-poc/InvariantFuzz.t.sol:611`) and the fuzzer passes `type(uint256).max`, so the harness itself panics 0x11 before any protocol write. Harness bug, left as is to keep the audit's files unmodified. Always set `FOUNDRY_INVARIANT_FAIL_ON_REVERT=false`.

## Not re-executed

- Non-forge gate legs (formal model runner, art check, node tests, tsc), slither.
- Medusa campaign (operator-run earlier in the session; sine-active configuration only).
- No fix applied or verified: every finding in the report says `Verified: NO`.
- M-02 depends on whether the production mixETH token delivers less than nominal: not checked on chain.

## Report notes for the reader

- The executive summary says "four consciously accepted rc1 design calls"; I-02 lists three rows (the `openWindowSec` commitment is reported separately as L-04).
- M-03 recommends exempting rolled capital from the 10% genesis levy. That contradicts the designer's standing decision that fee-on-roll stays. The rate half of M-03 is H-01's root cause and the report says the two must not be added.

## Operator judgement calls

1. Medusa campaign scoped to sine-active only; zone pricing graded Low at most (dormant in the supported deployment).
2. Provisional checkpoint report published at 23:24:56 while the run continued; replaced by the final at 01:41:00.
3. Nothing committed: PoCs are untracked in the worktree and copied to `poc/` here.
4. PoC and baseline re-runs done by the operator after exit; non-forge gate legs not repeated.
5. The harness overflow above was documented, not fixed.
