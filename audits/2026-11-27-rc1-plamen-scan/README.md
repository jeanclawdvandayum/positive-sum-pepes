# Plamen thorough audit of `rc1` (2026-11-27): report, operator verification, PoCs

Published 2026-11-28 on scoopy's word. The auditor's files are verbatim. The team's two notes (the dispositions
note at the top of the report, and the operator verification) carry two small corrections made at publish time:
the branch is pushed, and the non-invariant suites number ten, not nine.

- `positive-sum-pepes-rc1-plamen-glm54-audit-report-20261127.md`: the report against `rc1@d2064869`
  (0 Critical / 1 High / 4 Medium / 23 Low / 33 Informational, 39 leads refuted). The dispositions note at the
  top is the team's dated follow-up; the report under it is the auditor's, unchanged.
- `positive-sum-pepes-rc1-plamen-glm54-operator-verification-20261127.md`: what the operator re-ran after the
  audit, the figures it re-measured, and its judgement calls.
- `poc/`: the auditor's files exactly as they ran from `test/plamen-poc/` of a worktree at `d2064869`
  (seven Foundry files, plus the Medusa harness in `poc/medusa/`). No `mockCall`, `vm.store` or `etch`.

## Recorded at `d2064869`

- Ten non-invariant PoC suites: 61 passed, 0 failed.
- Invariant campaign A, `InvariantFuzz` (256 runs x 25 calls, `FOUNDRY_INVARIANT_FAIL_ON_REVERT=false`):
  30 passed, 4 failed. `F_SR2` was real (L-01). `I3`, `I9` and `I9b` are harness artifacts.
- Invariant campaign B, `InvariantFuzzFindings` (same settings): 37 passed, 3 failed (`F_SR2`, `I9`, `I9b`).
- With the repo default `fail_on_revert = true` every invariant in both campaigns fails on one discarded
  handler call: `PlamenHandler.fullLifecycle` computes `_actor(actorSeed + 1)` and overflows on
  `type(uint256).max` (`poc/InvariantFuzz.t.sol:611`). Left as written, to keep the auditor's files unmodified.
  Always set `FOUNDRY_INVARIANT_FAIL_ON_REVERT=false`.

## What changed since (see the dispositions note)

H-01, M-01 and L-01, L-04, L-08, L-09, L-11 are fixed on `rc1`; the PoCs for them show the behavior before the
fix. The fixed behavior is pinned by `test/PlamenRc1Fixes.t.sol` and `test/GreenBuysFirst.t.sol`. M-02 and M-03
are closed as design, M-04 is accepted as a documented prize, and L-02, L-03, L-05, L-06, L-07, L-10, L-12 to
L-23 are skipped.

## Re-run on `rc1` after the fixes (2026-11-28, tip `725b5902`)

The ten non-invariant suites, unmodified, on the current branch: 46 passed, 15 failed. Every failure is a PoC of
a finding that has since been fixed, or the PoC's own arithmetic that assumed the old ordering:

- H-01 (green priced as its own round), 6: `testFuzz_H02_greenPenalty` (green is no longer dearer than open:
  100/900 gives green 14,626 vs open 12,650 PSP per mixETH); `test_H02_greenVsOpen_500_500` and
  `test_H02_openFlatRealisation_500_500` (the PoC's `(oRate - gRate)` underflows now that green is cheaper);
  `test_H02_greenVsOpen_100_900` (`CapExceeded`: the open tranche is capped at 500);
  `test_H03_defaultRoll_levyAndGreenRate` (the PoC's `(g1RedeemOut - valG0)` underflows: rolled capital, priced
  at the green rate, is no longer the disadvantaged side); and `test_H05_control_plain_allPathsWork`, whose five
  paths all still work but whose closing check (the open depositor ends above 90 mixETH) no longer holds: a 10
  mixETH open deposit returns 7.758 at flat in a 250/100 round, because the open tranche now buys the dearer
  segment.
- M-01 (owner vector), 3: `RoundNotDestroyed`, `SurvivorsMustRoll`, and `HtmlUpdated` now carries a content hash.
- L-01 (ghost survivors), 6: every H04 PoC now reverts `NotNftOwner()` (`0x4b64ae47`), two of them where the PoC
  expected `ERC20InvalidReceiver(address)` further along the same call.

The 46 that pass include the M-04 ladder-pot PoCs (`PocFlatVsMarginal`), the curve-math differentials and the
sine phase fixtures.

## Not in the gate

`audits/` is outside forge's compile set (`src/`, `test/`, `script/`), so nothing here is compiled or counted
(`forge build` with these files staged: "No files changed, compilation skipped"). The gate of record is the
latest `GATE-LOG.md` entry.

## Re-running the PoCs at the audited commit

In a worktree at `d2064869`, copy `poc/*.t.sol` into `test/plamen-poc/`, then run:

    forge test --match-path 'test/plamen-poc/*.t.sol' --no-match-contract 'InvariantFuzz|InvariantFuzzFindings'

That is the ten non-invariant suites. For an invariant campaign use the env line above with
`--match-contract InvariantFuzz -vv` (or `InvariantFuzzFindings`).
