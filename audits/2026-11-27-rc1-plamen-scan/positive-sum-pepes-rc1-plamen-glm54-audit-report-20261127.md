# Dispositions — addendum 2026-12-17 (the initial IBCO has no whitelist)

> Dated follow-up by the team, prepended above the 2026-11-27/28 note, which stays unchanged below it.
> scoopy's instruction for everything still open: "just fucking decide what you think is best, with a bias
> towards simplicity/security". Landed on `rc1` on 2026-12-17: `51c3cd06` (contracts + pins),
> `284d3f0e` (deploy path), `c75fa4e2` (frontend), `2b055ab9` (docs).

**Design change.** The initial IBCO has no whitelist: round 1 is ONE open pool capped at `PREDEPOSIT_CAP`
(1000 mixETH) for `genesisOpenWindowSec` (7 days) — cap or window, whichever happens first. The greenlist
exists for one thing, the previous round's frozen survivors, whose unexited capital rolls into the
successor's green tranche (the first buy). This supersedes the "csv genesis 500 / 500" wording in the H-01
row below: `OPEN_POOL_CAP` (500) now bounds only the open tranche of a round that has a greenlist. The
contract keeps its csv round-1 capability (dormant, test-only); `PSP_GREEN_CSV` is retired from the deploy
path. Pins: `test/OpenGenesisIbco.t.sol`.

| Finding | Re-decision (2026-12-17) | Landed |
|---|---|---|
| L-12 (cap-fill truncates the window) | CLOSED as design by the owner's ruling: "1k cap / 7 day window, whichever happens first" | `51c3cd06` |
| L-13, L-16 (no mixETH interface probe, 18-decimals assumption) | FIXED at deploy time: the round validation reverts unless `decimals() == 18` | `284d3f0e` |
| L-23 (dead `seatMix` ticket code) | ALREADY GONE: no `seatMix` remains under `frontend/src` | — |
| L-07 (opt-out window) | CLOSED as design: the opt-out lasts from detonation to the successor's launch; production runs a one-day cooldown (the knob exists for soaks) | docs |
| L-05 (factory carry unowned) | CLOSED as design: mixETH donated to the factory is a gift that boots the next round | docs |
| L-06 (fees at zero weight) | CLOSED as design: the next staker takes them | docs |
| L-02, L-03, L-10 (unbound zap helpers, router-supplied attribution, operator power) | CLOSED as design: the shipped UI is mixETH-only and builds every swap itself | docs |
| L-17 to L-21 (referral, names, event, stray-asset edges) | CLOSED as design: ledger-bounded, no fund impact | docs |
| L-14, L-15 (ETH zap legs vs the production mixETH; zap-out ETH slippage) | OPEN BEFORE MAINNET: needs an adapter or a mixETH-only UI; not a testnet blocker | docs |
| L-22 (entitlement recursion, about 510 rolled rounds) | OPEN, far: needs a flattened entitlement stored at sweep time | docs |

Recorded in the deployment checklist: `docs/audit/BASE-SEPOLIA-DEPLOY.md`, "Accepted design calls and open
items".

---

# Dispositions — Positive Sum Pepes rc1, Plamen audit (ruled 2026-11-27/28)

> Dated follow-up note prepended by the team after the audit (review-record convention). The report below is unchanged and describes `rc1@d2064869`. Everything in this note refers to later commits on the same branch (`rc1`, pushed to `origin` on 2026-11-28).

| Finding | Ruling (scoopy) | Disposition | Landed |
|---|---|---|---|
| H-01 | "green is however big it needs to be and is first. only the genesis round needs the 500/500 split. open round always has a 500 cap but green can be smaller or bigger after round one" | FIXED: green takes the cheapest prefix of the round's own wave; open takes the segment above it and is capped at 500 mixETH in every round | `1f320fa3` + tests `15d3b47b` + frontend `18bfdfd9` + docs `59668602` + re-pins `dd46d408` |
| M-01 | "all surviving funds not exited before the next curve is launched should be auto rolled into the next rounds ibco green tranche" | FIXED: a csv genesis is refused while a round lives or once anyone is frozen to roll | `b25b1390` |
| M-02 | mixETH is a plain ERC-20 for the curve | CLOSED as design, no change | — |
| M-03 | the 10 % IBCO levy stays; opt-out = exit before the successor's launch sweep | CLOSED as design, no change | — |
| M-04 | "accept as documented prize. if someone swoops in with 10 ticket seat buys, it extends the clock over 11 minutes, giving others opportunities to buy tickets and win the pot seats" | ACCEPTED as a documented prize, no code change; the proportional-to-pay-in recommendation is not applied; FINAL-SPEC's ladder section now states the accepted design | `0c4c35ce` |
| L-01, L-04, L-08, L-09, L-11 | "if the fixes don't add a lot of complexity then fix them" | FIXED | `b25b1390` + `fa101f2c` + `e417ca7e` |
| L-02, L-03, L-05, L-06, L-07, L-10, L-12 to L-23 | same | SKIPPED (complexity or design) | — |

M-04 was checked against the code before it was closed: `GameRules.SECONDS_PER_UNIT = 69`; a buy adds `tickets × 69 s` capped by the 69:04:20 clock ceiling, so ten tickets move detonation by 690 s (11 min 30 s); seats are the last ten tickets (`tickets[ticketCount % 10]`), so ten later tickets take every seat. A one-ticket buy leaves 69 s.

Tests for the fixes: `test/PlamenRc1Fixes.t.sol` (11 pins) and `test/GreenBuysFirst.t.sol`. Gate after the fixes: forge 852/852 (108 suites), size gate 52 artifacts, ABI 214, frontend node 283 + names 11 (`GATE-LOG.md`, 2026-11-28 02:25 +08). The M-04 docs commit moved no gate.

---

# Security Audit Report — Positive Sum Pepes (PSP) rc1 @ d2064869

**Date**: 2026-11-27
**Auditor**: Automated Security Analysis (Plamen pipeline, Thorough mode)
**Scope**: Frozen tip `rc1@d2064869` — Positive Sum Pepes: a multi-round bonding-curve game on Uniswap v4 (hook-based sine pricing, quote currency mixETH, detonation clock, last-ten-buyers "ladder" pot, survivor auto-roll into the next round; rules v4). 68 in-scope files, 12,426 lines (62 contracts/libraries/interfaces + 10 deploy scripts), per the operator's scope file. No governance by design (grep-confirmed).
**Language/Version**: Solidity 0.8.26, `evm_version = cancun`, `via_ir = true`, optimizer 200 (Foundry 1.5.1; Uniswap v4 core, solady, OpenZeppelin 5.x)
**Build Status**: Compiled successfully (`forge build` exit 0; deploy scripts compile only when built explicitly). Baseline forge suite 838/838 PASS (GATE-LOG rehearsal #3); the 3 failures in the recon test run are environmental (fork RPC env vars, art-dump dir).
**Static Analysis Status**: Available — Slither 0.11.6 (129 contracts; 9 promoted leads, all resolved below)
**Dynamic Evidence**: (1) Foundry invariant campaign — 40 invariants, 256 runs × 25 calls, 3 harness artifacts triaged; (2) Medusa stateful campaign — 323,512 calls, 50/50 properties hold, **sine-active configuration only**, `src/` line coverage 71.2 %; (3) executed proof-of-concept and differential tests — 61 tests in five new files under `test/plamen-poc/` (`InvariantFuzz*.t.sol`, `PocFlatVsMarginal.t.sol`, `CurveMathDifferential.t.sol`, `PocEconomic.t.sol`, `PocStakerTokenOwner.t.sol`), plus fuzz variants (257 + 65 + 65 runs) and deterministic sweeps. Production/network verification and fork testing were skipped by operator directive (pre-launch, unpublished commit).

---

## Executive Summary

PSP is a multi-round game in which a fresh contract set is deployed per round and a game token (PSP) is minted and burned along a deterministic "tilted sine" curve inside a Uniswap v4 hook, quoted in mixETH (an ETH-denominated ERC-20 vault share). Each launch is seeded by two predeposit tranches — "green" (the previous round's survivors, plus **all** capital that was rolled over by default) and "open" (the public) — and a clock extended by every buy ends in a detonation that freezes trading, opens flat exits, and rolls staked capital into the next round unless a staker opts out.

The audit finds **no Critical issue and one High issue**. The High issue is an economic mispricing at launch: the green tranche is priced as if it were a round of its own — a smaller, and therefore on this curve more expensive, genesis buy — while the open tranche receives everything the green tranche did not get. The specification says the opposite (rolled capital "buys in the first (cheapest) curve segment"). Executed tests with production constants show green deposits receiving about 40 % fewer PSP per mixETH than open deposits at a default-size launch, green getting back roughly a sixth less than it deposited for reasons attributable to this bug (on top of the documented 10 % launch levy), and an open depositor cashing out 12–25 % over deposit at the green tranche's expense. Every default-rolled survivor is exposed because rolled capital cannot choose the open tranche. The finding was independently re-verified; its invariant (pro-rata shares within a tranche) holds — the defect is that the two tranches are priced on two different curves.

Four Medium findings follow from the same lifecycle. A single factory-owner key with no timelock or multisig can displace a live round's rebirth, cancel survivor-staged rebirth reservations, install an owner-chosen greenlist and serve arbitrary front-end code. A quote token that delivers less than the nominal amount on transfer (fee-on-transfer, hook-capable or asynchronous) would leave the hook and referral registries short of their own ledgers, reverting fee claims, attributed trades, parked exits and the next round's launch — the intended production mixETH is reported to be a plain ERC-20, so this is conditional. The default auto-roll charges non-acting survivors the successor's 10 % genesis levy and books the remainder at the green tranche's rate. The ladder pot — funded by that levy and by 35 % of every trade fee — is claimable almost in full by a last-second buyer spending about 0.1 % of it; the rule is documented, the magnitude is worth a conscious decision.

The 23 Low and 33 Informational findings cover permissionless dust-stake and zero-address "ghost" survivor dilution of the next greenlist, zap helpers that do not bind to the round's contracts, an ETH zap path that targets an interface the intended production mixETH does not implement, event and documentation drift, the four consciously accepted rc1 design calls, and the limits of the dynamic evidence (no coverage of the zap contracts or the dormant zone-curve path). Forty-two leads were refuted and are listed in the appendix.

## Summary

| Severity | Count |
|----------|-------|
| Critical | 0 |
| High | 1 |
| Medium | 4 |
| Low | 23 |
| Informational | 33 |

### Components Audited

| Component | Path | Description |
|----------|------|-------------|
| PSPFactory | `src/PSPFactory.sol` | Round reservation, staged CREATE2 birth, carry seeding, owner setters, served HTML |
| RoundController | `src/RoundController.sol` | Predeposit tranches, launch, genesis levy, claims, detonate, parked-share exit |
| CurveHook | `src/CurveHook.sol` | v4 hook: buy/sell, fee split, ladder pot, flat mode, backing redemption |
| PSPStaker | `src/PSPStaker.sol` | Position NFT, staking, vesting epochs, survivor snapshot, roll sweep |
| PSPReferralRegistry | `src/PSPReferralRegistry.sol` | Attribution, referrer qualification, payout |
| Sine pricing | `src/libraries/SineV3*.sol`, `src/SineV3*.sol` | Table-driven sine curve and Bernstein helpers |
| Zone pricing (dormant) | `src/libraries/CurveMath.sol` | Legacy zone-curve branch; unreachable in the supported deployment |
| Periphery | `src/PSPZapIn.sol`, `src/PSPZapOut.sol`, `src/PSPGraveZap.sol`, `src/PSPReinvestor.sol` | Stateless routers and compounding helper |
| Names | `src/names/*`, `src/PSPStakeNameGate.sol`, `src/PSPRemoteNameGate.sol` | `*.wei` name registration and gates |
| Deployers / scripts | `src/*Deployer.sol`, `src/*InitCode.sol`, `script/*.s.sol` | CREATE2 deployers and deployment scripts |

---

## Critical Findings
None.

## High Findings

### [H-01] Green tranche (survivors' deposits and all rolled capital) is priced as its own smaller round, so it buys in the dearest curve segment and the open tranche is over-credited — the opposite of the specification [VERIFIED]

**Severity**: High
**Location**: `src/RoundController.sol:679-716` (tranche split and both genesis-supply calls), `:826-849` (`_unclaimedSharesOf`, pro-rata claim); `src/CurveHook.sol:988-992` (`sineGenesisPSP`); `src/SineV3Math.sol:32-35` (`lamAt(boot)` re-derived per call); `docs/FINAL-SPEC.md:236-239` (stated behaviour)
**Confidence**: HIGH (three independent analyses agree on mechanism and direction; dual-confirmed — an independent adversarial re-verification agreed with the verdict and severity; Static Analysis: N/A for this logic, confirmed by code read and numerical replay against the repository fixture; PoC: PASS — 7 tests, a 257-run fuzz variant and a deterministic sweep over boot 20..1000 × green share 1..99 %, plus a re-run of the curve-lane ladder tests)

**Description**:
At launch the genesis mint is described as one curve buy split into two consecutive segments: green first, open second. The code does not do that. It evaluates the genesis supply function twice, each time with a different boot, and the curve's stretch parameter is re-derived from whatever boot it is given:

```solidity
// RoundController.sol:679-716
// ... the PSP split is the exact curve-integral segmentation
// F(greenBoot) then F(totalBoot) − F(greenBoot).
uint256 greenBootRaw = totalGreenMixETH + _greenCarry() + rolledBootMix;
uint256 greenCurveBoot =
    greenBootRaw - Math.mulDiv(greenBootRaw, GENESIS_POT_FEE_BPS, 10000);
uint256 potFee = Math.mulDiv(totalBoot, GENESIS_POT_FEE_BPS, 10000);
uint256 curveBoot = totalBoot - potFee;
...
uint256 initialPSP = hook.sineConfigured()
    ? hook.sineGenesisPSP(curveBoot)
    : CurveMath.computeBuyOutput(curveBoot, 0, curveConfig);
...
greenPSPSnapshot = greenCurveBoot == 0
    ? 0
    : (hook.sineConfigured()
        ? hook.sineGenesisPSP(greenCurveBoot)
        : CurveMath.computeBuyOutput(greenCurveBoot, 0, curveConfig));
openPSPSnapshot = initialPSP - greenPSPSnapshot;

// CurveHook.sol:988-992
function sineGenesisPSP(uint256 bootActual) external view returns (uint256) {
    ISineV3Math table = ISineV3Math(sineV3Table);
    uint256 lam = table.lamAt(bootActual);          // lam depends on the boot
    return table.supplyWad(bootActual, bootActual, lam, sinePL);
}
```

`sineGenesisPSP(greenCurveBoot)` prices the green tranche as a standalone genesis buy of that size — a separate, smaller round with its own curve — not as the prefix of the round's curve. On this curve the average genesis price falls as the boot grows, so the smaller boot is the dearer one whenever both tranches are non-empty. The whole difference is then credited to the open tranche as "the remainder".

Measured with production sine constants (PSP received per 1 mixETH deposited, `test_H02_greenVsOpen_*`):

| Green / open split (mixETH) | Green (incl. rolled) | Open | Green vs open |
|---|---|---|---|
| 500 / 500 | 15,422.96 | 25,634.80 | **−39.8 %** |
| 100 / 900 | 12,334.35 | 21,439.39 | **−42.5 %** |
| 250 / 0 (control, green-only) | 13,273.36 | – | 0 % |

What that means at the flat payout of the same round (value returned per 1 mixETH deposited at a 500/500 split):

| Case | Green | Open |
|---|---|---|
| Quiet round (no trade; pot folds into reserve) | 0.751 (**−24.9 % vs deposit**) | 1.249 (**+24.87 %**) |
| With one 5 mixETH trade (pot goes to the ladder) | 0.678 (**−32.2 % vs deposit**) | 1.127 (**+12.65 %**) |

The split of the green loss matters. About **10 points** of the −24.9 % is the documented 10 % launch levy plus the curve shape that every depositor bears (a green-only round returns 0.90 at flat). The remaining **≈ 16 points** (0.751 against the 0.90 green-only baseline) is the transfer caused by this bug, and it is equal to the open tranche's gain. The quantity `green · v_green + open · v_open = 0.9 · boot` is conserved, so nothing is destroyed: the value is moved from the green tranche to the open tranche of the same launch.

Size and shape of the effect (deterministic sweep, ~800 points, none skipped, none with green ≥ open): the rate gap is 0.25–0.37 % at a 20 mixETH boot, 19.9–22.2 % at 450, 39.8–42.5 % at 1000 (maximum 42.5 % at a 13 % green share). It is below 5 % for boots under roughly 145 mixETH, vanishes when either tranche is empty, and is **not monotone in the green share** (a hump: at boot 1000, 41.7 % at 1 % green, peak at 13 %, 39.8 % at 50 %).

The specification says the opposite of what the code does: "Rolled boot pays the same genesis pot fee as every other deposit and buys in the first (cheapest) curve segment" (`docs/FINAL-SPEC.md:236-239`), and the code comment above calls the split "the exact curve-integral segmentation". An implementation bug against stated intent, not a design choice.

Within each tranche the pro-rata claim is correct (asserted: two members per tranche receive identical rates and shares never exceed the snapshot). The defect is that the pro-rata formula is fed a distorted numerator.

**Impact**:
- **Transfer, permissionless:** at a cap-size launch, every green-tranche depositor receives 39.8–42.5 % fewer PSP per mixETH than an open depositor in the same launch; in value terms ≈ 16 points of the green tranche's backing move to the open tranche at a 500/500 split (24.9 % below the deposit in total in a quiet round, 32.2 % with a trade).
- **Who gains:** anyone who deposits in the open window. It is public, capped at 10 mixETH per wallet with no Sybil resistance, and an open depositor who does nothing else receives +24.87 % over the deposit in a quiet round or +12.65 % if anyone trades. No attacker, role or special state is needed; the loss for the green side occurs at every launch with both tranches non-empty.
- **Who loses:** fresh greenlisted depositors (who chose the green tranche) and, from round two on, **all rolled capital**, because rolled mixETH is force-booked into the green tranche. In the executed default raise (250 green / 100 open) a round-1 green depositor's share is worth 85.1 % of the deposit at flat while an open depositor's is worth 102.9 %. Rolled wallets cannot choose the open tranche; the only way out is the exit to mixETH (which is fee-free but still pays the green price — the pricing, not the roll, is the problem — and also pays out the share's accrued genesis fees on top of flat backing).
- **Not a loss versus buying later:** the green rate is still cheaper than the launch spot price (15,423 vs 12,000 PSP per mixETH at 500/500). The harm is relative to the documented pro-rata allocation and to the deposit itself at flat.
- **Likelihood:** the green rate gap needs no precondition beyond a non-empty open tranche; converting it into a loss versus the deposit needs an open tranche of roughly ≥ 10 % of a boot ≥ ~145 mixETH. That is "specific conditions", hence High rather than Critical.
- **Amplification:** the green shortfall can be widened without profit to the amplifier. Sybil dust stakes or an ownerless "ghost" survivor raise the survivor count, which shrinks the per-wallet green allowance and lets one wallet take a larger share of a smaller green tranche (see L-01 (1-wei positions and `stakeFor(address(0), …)` ghost survivors: survivor dilution of the next greenlist)). This path does not depend on any other condition.
- **Relationship to the auto-roll finding:** the green-rate term of the default roll is this same root cause and is already counted here; the two findings must not be added together (see M-03 (Default auto-roll: a wallet that never chose the successor pays a 10 % levy into its ladder pot and has the rest booked at the green tranche's rate)).

**PoC Result**:
All in `test/plamen-poc/PocEconomic.t.sol` with production timings and sine constants (P_L 75e12), compiled and executed (PASS):
- `test_H02_greenVsOpen_500_500` — green 15,422.96 vs open 25,634.80 PSP per mixETH (−39.83 %); snapshots `greenPSPSnapshot = 7,711,482`, `openPSPSnapshot = 12,817,402 PSP`.
- `test_H02_greenVsOpen_100_900` — −42.46 %.
- `test_H02_control_greenOnly_NoPenalty` — 250/0: identical uniform rate, 0 % (the bug needs two tranches).
- `test_H02_openFlatRealisation_500_500` — green 37.564 back per 50 in (−24.87 %), open 12.487 back per 10 in (+24.87 %).
- `test_H02_openFlatRealisation_500_500_withTrade` — green 33.889 per 50, open 11.265 per 10 (+12.65 %).
- `test_H02_table_monotone`, `test_H02_table_bootSweep_low/_high` — penalty shape and the 145 mixETH threshold; the "monotone in green share" side-claim failed its assertion and is reported as an observation, not a claim.
- Fuzz variant: `testFuzz_H02_*` PASS, 257 runs (bounded, strictly positive).
- Rolled path: `test_H03_defaultRoll_levyAndGreenRate` asserts rolled capital is booked at exactly the fresh-green rate (13,534.93 PSP per mixETH) and below the open rate (30,647.42).
- Side claim `[POC-FAIL]`: "penalty is monotone in the green share" — it is not.

**Recommendation**:
Price both tranches on one curve.

```diff
--- a/src/RoundController.sol
+++ b/src/RoundController.sol
@@ launchPooledBuy()
-        greenPSPSnapshot = greenCurveBoot == 0
-            ? 0
-            : (hook.sineConfigured()
-                ? hook.sineGenesisPSP(greenCurveBoot)
-                : CurveMath.computeBuyOutput(greenCurveBoot, 0, curveConfig));
+        // ONE genesis mint, split pro-rata by curve boot: both tranches get
+        // the same PSP-per-mixETH (the documented IBCO allocation).
+        greenPSPSnapshot = curveBoot == 0 ? 0 : Math.mulDiv(initialPSP, greenCurveBoot, curveBoot);
         openPSPSnapshot = initialPSP - greenPSPSnapshot;
```
**Fix scope**: removes the second curve; green and open then share one price, the green penalty and the open over-credit both go to zero, and the green-only control case is unchanged. `_validateBootstrap` and the UI read the same split and keep working because `initialPSP` is unchanged.
**Verified**: NO — fix not re-run (source read-only in this round).
Alternative if a tranche preference is intended: credit green with the true on-curve prefix (`supplyWad` at R = `greenCurveBoot` with the round's `lam`) — a different, much larger number that needs a product decision. Add a test asserting the intended price ordering at a 500/500 split, and correct the code comment if the pro-rata split is adopted.

---

## Medium Findings

### [M-01] A single factory-owner EOA (no multisig, no timelock) can displace a live round's rebirth and serve arbitrary front-end code [VERIFIED]

**Severity**: Medium
**Location**: `src/PSPFactory.sol:85` (`setDescriptor`), `:110` (`configureSineV3`), `:194-197` (`setHtml` / `HtmlUpdated`), `:347-350` (`reserveGenesis`), `:398-401` (`setNextGreenlist`), `:424-427` (`voidReservation`), `:642-644` (roll-successor wiring), `:446-447` (`_reserve` reads the Merkle greenlist when `fromRoundId == 0`); `src/RoundController.sol:265-275` (green sizing from the previous staker's survivor count); `script/DeployPSP.s.sol:56-62, :105-121, :168-187`
**Confidence**: HIGH (two independent analyses plus verification agree; Static Analysis: N/A (access-control table built by code read); PoC: PASS — 4/4 tests)

**Description**:
The deploy script leaves the factory owner as the broadcasting externally owned account. There is no multisig, no timelock and no handoff step. Nine owner setters take effect immediately, and three of them act on state that users depend on between rounds:

```solidity
// PSPFactory.sol
function reserveGenesis(RoundParams calldata params) external onlyOwner {   // :347
    gameCurve = params.curveConfig;
    _reserve(0, params.name, params.symbol);          // fromRoundId = 0 → no roll successor
}
function setHtml(string calldata h) external onlyOwner {                     // :194
    _html = h;
    emit HtmlUpdated();                               // no payload
}
function voidReservation() external onlyOwner {                              // :424
    if (!reservation.active) revert NoReservation();
    reservation.active = false;
}
```

- **(a) Displacing a rebirth mid-game.** Unlike the permissionless `reserveSpawn`, `reserveGenesis` checks only that no reservation is active. It does not require the latest round to be destroyed. Called while round N is still active it creates round N+1 with `fromRoundId = 0`, so no roll-successor link is set. Once the owner completes the birth steps, every attempt to spawn the real successor from round N reverts `NotLatestRound`, permanently.
- **(b) Cancelling a survivor-staged rebirth.** `voidReservation` is documented as an escape hatch for the owner's own stale reservation, but it cancels any active reservation, including a legitimate `reserveSpawn` staged by survivors. The owner can then run `reserveGenesis` with an owner-chosen Merkle greenlist: `_reserve` reads `nextGreenRoot` whenever `fromRoundId == 0`, so the frozen survivor map is replaced by the owner's list and count.
- **(c) Serving arbitrary front-end code.** `setHtml` replaces the HTML the factory serves. The `HtmlUpdated` event carries no content hash, so nothing on-chain binds the served page to a known digest. The served page is the only committed address source for the periphery (see I-05 (Periphery addresses are never committed on-chain)).
- **Owner-set greenlist count.** `setNextGreenlist` stores an expected count that is not checked against the committed list root. A wrong count makes the green phase unenterable or mis-sizes the per-wallet allowance.
- **Owner liveness.** Only the owner can void a reservation or run the genesis steps. If the key is lost, the owner renounces or a round is mis-reserved, no new round can start; there is no permissionless recovery path.

**Why no trusted-actor downgrade is applied**: the severity matrix lowers severity only when the actor is a governance multisig, DAO or timelock. Here the actor is one externally owned key, which can leak or be phished without anyone's decision to misbehave, so the finding stays at matrix severity.

**Impact**:
- (a) Executed: `reserveGenesis` succeeds while round 1 is Active (`mode = 1`); after the owner's birth steps `reserveSpawn` / `spawnNextRound` revert `NotLatestRound` forever. Four survivors are orphaned and **319.5 mixETH of locked capital never rolls**. The protocol is left with two live rounds, and `currentRoundId` no longer describes the round users are in.
- (b) Executed: a survivor-staged rebirth is voided; survivors' `predepositGreen` reverts `NotGreenlisted` while the owner's decoy address deposits. Survivor `parkedShareOf` is 0, the successor has no previous staker or registry (no roll, no survivor greenlist, no referral carry), and the dead round's roll window stays open forever. For one survivor with 42.55 mixETH of capital: honest rebirth books 1,358,249 PSP worth **78.30 mixETH** at the successor's flat backing; displaced: 0 — **35.75 mixETH of successor value not received**, times four survivors.
- (c) Executed: the owner stores `javascript:alert(document.domain)//<script>drain()</script>` and `html()` returns it; `HtmlUpdated` has one topic and zero data bytes. This is a phishing delivery layer for custodied funds outside the protocol; it needs no contract exploit. It compounds L-02 (Zap and grave-zap helpers do not bind pool, hook and staker to the round), because the zaps take their target addresses from the caller rather than from the committed round.
- No path to custodied funds was found: stakers keep withdrawals, flat sells, backing redemption and pot claims. A claimed survivor withdraws and redeems the full 42.551 mixETH; an unclaimed depositor exits its parked share for 10.33 mixETH.
- A reverting descriptor set by the owner would break token metadata for every NFT of later rounds (no code check in `setDescriptor`).

**PoC Result**:
`test/plamen-poc/PocStakerTokenOwner.t.sol`, contract `PocOwner` (real factory, controller, hook, staker and registry; ownership held by a bare EOA with `code.length == 0`), PASS 4/4:
- `test_H06_a_reserveGenesisMidGame_blocksRebirth` — `NotLatestRound` after the owner's genesis; `survivorCount = 4`, `rollSuccessor = 0`, `PREV_STAKER = 0`, 319.5 mixETH never rolls.
- `test_H06_b_postFreeze_voidThenGenesis_displacesSurvivors` — survivor `NotGreenlisted`, decoy deposits 50 mixETH, 35.75 mixETH of successor value lost per survivor.
- `test_H06_b_control_honestRebirth` — control: the honest rebirth books the rolled capital.
- `test_H06_c_setHtml_servesArbitraryContent_noHash` — payload served; event without data.
- Fuzz variant: not applicable (single fixed actor, no numeric parameter).

**Recommendation**:
```diff
     function reserveGenesis(RoundParams calldata params) external onlyOwner {
+        // a genesis successor may only be reserved when no live round exists
+        Round storage latest = rounds[currentRoundId];
+        if (address(latest.token) != address(0) && !latest.destroyed) revert RoundNotDestroyed();
+        if (latest.destroyed && address(latest.controller.stakerAddress()) != address(0)
+            && !PSPStaker(latest.controller.stakerAddress()).survivorsFrozen()) revert SurvivorsNotFrozen();
         gameCurve = params.curveConfig;
         _reserve(0, params.name, params.symbol);
     }
```
```diff
-    event HtmlUpdated();
+    event HtmlUpdated(bytes32 indexed contentHash);
 ...
     function setHtml(string calldata h) external onlyOwner {
         _html = h;
-        emit HtmlUpdated();
+        emit HtmlUpdated(keccak256(bytes(h)));
     }
```
**Fix scope**: genesis only when the latest round is destroyed and its survivors are frozen (a rebirth can then no longer be displaced); content-hash the served HTML.
**Verified**: NO — fix not re-run.
Additionally: put the owner functions behind a timelock with a multisig, at least `reserveGenesis`, `voidReservation`, `setDescriptor`, `configureSineV3`, `setNextGreenlist` and `setHtml`; hand ownership to that multisig in the deploy script; derive the greenlist count from the root; add a permissionless void after a timeout; and serve the front end from content-addressed storage instead of owner-replaceable state.

---

### [M-02] Ledgers record nominal mixETH amounts: a quote token that delivers less than nominal leaves the hook and referral registry short, halting fee claims and the next round's launch [VERIFIED]

**Severity**: Medium — **conditional**: this holds only if the production mixETH is not a plain ERC-20 (fee-on-transfer, hook-capable or async). With a plain ERC-20 the ledgers always match the balance and there is no exposure; in that case the finding is a contested deployment assumption rather than a live defect.
**Location**: `src/CurveHook.sol:736-740` (`sendFees`), `:476-477` (`_payReferrals`), `:583-584` and `:947, :963` (`initializeCurve` booking); `src/PSPReferralRegistry.sol:170-186` (`creditReferralRewards`); `src/PSPStaker.sol:623-646` (`_settleAndPay`), `:751` (`exitParkedPSP`), `:792` (`sweepRolledMix`); `src/RoundController.sol:672-674` (unconditional sweep in the successor's launch), `:697` (boot transfer)
**Confidence**: HIGH on every code path (three analyses converged; Static Analysis: N/A; PoC: PASS — harm test, plain-token control, 65-run fuzz and a 15-point fee/volume grid). LOW on the premise: the intended production quote token is reported to be a plain ERC-20, which would make this unreachable.

**Description**:
Every mixETH ledger entry is written with the amount the protocol asked to transfer, never the amount received:

```solidity
// CurveHook.sol:736-740
uint256 balance = IERC20(mixETHAddr).balanceOf(address(this));
// Solidity 0.8 reverts on underflow if escrows exceed the balance
uint256 available = balance - reserveMixETH - (potBalance - potPaid)
                   - (deployerCredit - deployerCreditPaid);   // underflow → Panic(0x11)
if (mixETHAmount > available) revert InsufficientFees();

// PSPReferralRegistry.sol:183-185
totalReferralOutstanding += total;
if (IERC20(Currency.unwrap(ctl.getMixETH())).balanceOf(address(this)) < totalReferralOutstanding) {
    revert UnbackedRewards();
}
```

With a plain token the hook's balance always covers the sum of its ledgers. If the token takes a fee on transfer, or otherwise delivers less than nominal, the balance falls below the ledgers. Each leg widens the gap; the payable fee pool is `0.6 × fee_nominal − f × (boot + volume)`, so **any** fee above zero creates a deficit, and volume does not heal it in practice (covering 0.1 % of a 350 mixETH boot needs about 6 mixETH of trade volume; 1 % needs about 65; 5 % would need more than the whole 1,000 mixETH predeposit cap).

The threshold is sharp. The hook does not need to be underwater for fee claims to fail: `sendFees` also reverts once the nominal staker ledger exceeds the payable slack. **A 10 bps fee blocks fee claims after a single 5 mixETH trade.** At low fee rates the short pool is allocated first-come-first-served: small positions are paid while the largest share (the genesis pool, i.e. all unclaimed predepositors) is left with a reverting claim.

The predeposit itself measures balance deltas and is not affected. The deployment guard checks only that the quote token has code; it does not test that transfers deliver their nominal amount (see I-32 (Reentrancy through a hook-capable quote token: no double-spend path (negative result)) for the related negative result: a hook-capable token gives no reentrancy double-spend path; the exposure is this accounting issue).

**Impact**:
Once short, by consumer:
- **Fee claims** (`claimFees`, `claimAllTo`) revert with `Panic 0x11`; accrued fees become inaccessible.
- **Attributed trades** (buy and sell through the hook, the zaps or the registry) revert `UnbackedRewards` inside the swap, freezing every attributed trader out of selling.
- **Parked-share exits** (`exitParkedShare`) revert for every wallet.
- **Successor launch** reverts in the unconditional predecessor sweep: **no further round can launch** (the roll chain halts). Because the sweep reverts, the dead round is never marked swept and its exit window stays open (see L-07 (Roll opt-out window: pending exit requests are force-rolled at sweep, the window has no announced close and collapses when the cooldown is zero)).
- Not affected: principal. Flat sells and backing redemption pay out, net only of the token's own fee (`redeemBacking` nominal 40.567, received 38.539 mixETH under a 5 % token). `withdraw` / `withdrawFor` pay principal and silently defer fees.
- No attacker action is required; a token property alone triggers it. A token blacklist of the hook, pool manager or staker would similarly freeze principal, since the backing redemption needs a transfer.

**PoC Result**:
`test/plamen-poc/PocStakerTokenOwner.t.sol`, contracts `PocTokenFot` / `PocTokenPlain`, PASS:
- `test_H05_fot_harm` (5 % fee-on-transfer): after the first trade hook balance 320.625 vs 337.2 mixETH encumbered — **shortfall 16.575 mixETH**, fee-paying slack 0. `claimFees` → `Panic 0x11`; attributed trade → `UnbackedRewards (0xdb5db2d1)`; `exitParkedShare` → `Panic 0x11`; successor `sweepRolledMix` inside `launchPooledBuy` → `Panic 0x11`, `rolledSwept = 0`; `redeemBacking` succeeds (38.539 received).
- `test_H05_control_plain_allPathsWork` (plain ERC-20): shortfall 0; claims pay 0.0404 mixETH, attributed trade credits the referrer, parked exit pays 10.33 mixETH, successor launches (`rolledSwept = 1`).
- `testFuzz_H05_feeBps_volume(uint16 bps 0..1000, uint8 trades 1..12)` — PASS, 65 runs: a claim succeeds iff the position's nominal share fits the payable slack; a successful claim never pays out of an escrow.
- `test_H05_sweep_trades1 / trades5 / trades20` — 15-point grid (0, 1, 10, 100, 1000 bps × 1, 5, 20 trades of 5 mixETH): 0 and 1 bps always OK; 10 bps blocks the claim after one trade; 100 bps blocks up to 5 trades; 1000 bps blocks at every volume. A deficit exists in all 12 fee-on-transfer points.
- Evidence tag: `[POC-PASS]`, conditional on the production quote token not being a plain ERC-20.

**Recommendation**:
Book what was received at every inbound leg instead of the requested amount, and stop letting one leg block the others.
```diff
     // RoundController.launchPooledBuy — boot measured on the hook
-        mixETH.safeTransfer(address(hook), totalBoot);
+        uint256 hookBefore = mixETH.balanceOf(address(hook));
+        mixETH.safeTransfer(address(hook), totalBoot);
+        uint256 bootReceived = mixETH.balanceOf(address(hook)) - hookBefore;
+        uint256 potFee = Math.mulDiv(bootReceived, GENESIS_POT_FEE_BPS, 10000);
+        uint256 curveBoot = bootReceived - potFee;   // snapshots below use bootReceived / curveBoot
```
```diff
     // CurveHook._payReferrals — credit only what the registry received
-            IERC20(Currency.unwrap(mixETH)).safeTransfer(address(reg), paid);
-            reg.creditReferralRewards(who, amounts);
+            uint256 regBefore = IERC20(Currency.unwrap(mixETH)).balanceOf(address(reg));
+            IERC20(Currency.unwrap(mixETH)).safeTransfer(address(reg), paid);
+            uint256 received = IERC20(Currency.unwrap(mixETH)).balanceOf(address(reg)) - regBefore;
+            if (received != 0) reg.creditReferralRewardsProRata(who, amounts, received);
```
```diff
     // CurveHook._handleBuy / _handleSell — staker leg measured, not nominal
-        poolManager.take(mixETH, address(this), mixETHInput);
+        uint256 balBefore = IERC20(Currency.unwrap(mixETH)).balanceOf(address(this));
+        poolManager.take(mixETH, address(this), mixETHInput);
+        uint256 mixETHReceived = IERC20(Currency.unwrap(mixETH)).balanceOf(address(this)) - balBefore;
```
(and scale `feeMixETH` / `reserveMixETH` by `mixETHReceived / mixETHInput`; alternatively probe the token at factory construction and refuse non-standard transfer behaviour; and tolerate a reverting predecessor sweep in `launchPooledBuy`, which is L-07.)
**Fix scope**: measure balance deltas at the four booking sites, or reject fee-on-transfer quote tokens at deploy.
**Verified**: NO — fix not re-run.

---

### [M-03] Default auto-roll: a wallet that never chose the successor pays a 10 % levy into its ladder pot and has the rest booked at the green tranche's rate [VERIFIED]

**Severity**: Medium
**Location**: `src/RoundController.sol:672-694` (`rolledBootMix` into the boot and the levy base), `:703-716` (green-rate booking), `:719` and `src/CurveHook.sol:946` (`potBalance += _genesisPotFee`), `:826-885` (pot claims), `:865-878` (`exitParkedShare`); `src/PSPStaker.sol:761-806` (`sweepRolledMix`, `rolledEntitlement`), `:720-751` (`exitParkedPSP`)
**Confidence**: HIGH on mechanism (two independent code traces and an executed test agree; Static Analysis: N/A; PoC: PASS). Severity is contested: one reviewer puts the part above 10 % at Low as a double count of H-01. The ruling kept Medium because the only executed evidence for the harm is the passing test and no measurement contradicts it; the attribution correction is applied below.

**Description**:
When a round detonates, staked and parked positions are not returned by default. At the successor's launch the previous staker redeems all locked PSP on the flat curve and sends the mixETH to the new controller, where it becomes `rolledBootMix`:

```solidity
// RoundController.sol:672-694
if (address(PREV_STAKER) != address(0)) {
    rolledBootMix = PREV_STAKER.sweepRolledMix();
}
uint256 totalBoot = totalPredepositMixETH + carryBonusMixETH + rolledBootMix;
uint256 greenBootRaw = totalGreenMixETH + _greenCarry() + rolledBootMix;
...
uint256 potFee = Math.mulDiv(totalBoot, GENESIS_POT_FEE_BPS, 10000);   // 10 % of boot, rolled included
uint256 curveBoot = totalBoot - potFee;
```

Two things happen to a wallet that does nothing:

1. **Levy (documented).** 10 % of the rolled amount is added to the successor's ladder pot. The pot's only exit is the last-ten-buyers ladder (see M-04 (The ladder pot, funded by launch levies and fees, is claimable almost in full by a single minimum-size last-second buyer)), so this is a transfer to other players, not a fee to the protocol. The specification states that rolled boot pays the same genesis pot fee as every other deposit.
2. **Green-rate booking (undocumented).** The remaining 90 % is credited in the green tranche, so it receives the green tranche's PSP-per-mixETH, which is below the open tranche's. This is the root cause reported in H-01 (Green tranche priced as its own smaller round, so it buys in the dearest curve segment and the open tranche is over-credited); the rolled wallet cannot choose the tranche.

The wallet avoids both only by exiting to mixETH before the successor's launch sweep: `exitParkedShare` for unclaimed shares, `withdraw` plus flat sale for staked PSP. Both are fee-free on principal and pay accrued genesis fees on top. The window runs from detonation to the sweep; it has no announced on-chain schedule, but in the default timing profile it is at least about 3 days (1 day cooldown, then the successor's 1-day green and 1-day open windows), and it cannot practically be shortened by an untrusted party (see L-07 (Roll opt-out window: pending exit requests are force-rolled at sweep, the window has no announced close and collapses when the cooldown is zero)).

**Impact**:
- **The fixed part: the 10 % levy.** Executed: the successor's pot receives exactly 10 % of the rolled boot (23.454 of a 38.454 mixETH pot; rolled capital is 61 % of the pot's seed). A wallet that ignores several consecutive dead rounds is levied once per round, compounding to 0.9^k of its original backing.
- **The conditional part: the green rate.** Measured in a green-heavy successor (fresh green 50 / fresh open 100 mixETH, 74 % green): rolled capital is booked at exactly the fresh-green rate (13,534.93 PSP per mixETH; open rate 30,647.42). For one non-acting survivor holding 42.55 mixETH of flat backing, the opt-out twin keeps 42.55 mixETH (100 %); the idle wallet's successor share is worth **36.09 mixETH (−15.2 %)**, or 40.10 (−5.8 %) in the best case where the pot folds back into the reserve. **Attribution: 10.0 points are the documented levy, ≈ 5.8 points are H-01's root cause — the two findings are not additive.** At a 500/500-style successor the second term would be larger.
- **Sign of the pricing term is not fixed.** In a successor where rolled capital dominates the green tranche (measured control: 100 green / 100 open with 319.5 mixETH rolled) the roll is a gain — the rolled share books at 1.84× its flat value (78.30 vs 42.55 mixETH). The non-acting wallet cannot know in advance which case it gets; the levy applies in both.
- Nothing becomes unclaimable, and the exit remains available until the sweep. Terminal consequence in plain words: a survivor who goes silent for one round comes back with up to 15 % less backing than if they had pressed exit, re-locked into a round they never chose.
- **If H-01 is fixed**, this finding reduces to the documented 10 % levy and should be rated Low.

**Dissent recorded**: one reviewer argued that the > 10 % component double-counts H-01 and that the levy alone is a documented design cost, so the finding should be Low. The presiding review kept Medium on the evidence rule (the −15.2 % / −5.8 % figures are measured, not traced) and required the attribution split stated above so that no figure is counted twice.

**PoC Result**:
`test/plamen-poc/PocEconomic.t.sol`, `test_H03_defaultRoll_levyAndGreenRate` — PASS (production timings and sine constants; default raise 250 green / 100 open; round 2: fresh green 50, fresh open 10 × 10). Key lines:
- `potBalance at launch 38.4536` = 10 % of `totalBoot 384.536`; 10 % of `rolledBootMix 234.536` = `23.4536` (asserted within 2 wei).
- `rolled rate 13,534.93 ; fresh-green rate 13,534.93 (equal) ; fresh-OPEN rate 30,647.42` (equality and `< open` asserted).
- `G0 rolled share value @ flat 36.087` vs `G1 opt-out twin 42.551` → `0.848 (−15.19 %)`; pot-fold best case `40.097` → `0.942 (−5.76 %)`; harm asserted: idle share < 90 % of the twin's proceeds, and < 99 % even in the fold case.
- Opt-out twins (claimed and unclaimed paths) keep ≥ 85.1 bps-of-deposit × flat share plus fees (42.59 mixETH).
- Control with the roll as a gain: `test_H06_b_control_honestRebirth` in `PocStakerTokenOwner.t.sol` (78.30 vs 42.55 mixETH).
- Fuzz variant: SKIPPED (not requested); the H-01 sweep covers the green-rate term's range.

**Recommendation**:
```diff
--- a/src/RoundController.sol
+++ b/src/RoundController.sol
@@ launchPooledBuy()
-        uint256 greenCurveBoot =
-            greenBootRaw - Math.mulDiv(greenBootRaw, GENESIS_POT_FEE_BPS, 10000);
-        uint256 potFee = Math.mulDiv(totalBoot, GENESIS_POT_FEE_BPS, 10000);
+        // Levy FRESH capital only; rolled capital enters the green tranche whole.
+        uint256 freshBoot = totalPredepositMixETH + carryBonusMixETH;
+        uint256 potFee = Math.mulDiv(freshBoot, GENESIS_POT_FEE_BPS, 10000);
+        uint256 greenCurveBoot = greenBootRaw - Math.mulDiv(totalGreenMixETH + _greenCarry(), GENESIS_POT_FEE_BPS, 10000);
         uint256 curveBoot = totalBoot - potFee;
```
and apply the H-01 fix so rolled capital is not force-priced at the green rate (or let `rolledEntitlement` choose a tranche).
**Fix scope**: the 10 % levy no longer touches rolled capital, and rolled PSP is priced like every other mixETH in the launch. The genesis `_validateBootstrap` call at `:537` must use the same `potFee` base (it recomputes `netBoot` from `totalBoot` today).
**Verified**: NO — fix not re-run.
If the levy on rolled capital is intended, fix the H-01 pricing and document the 0.90-per-idle-round factor prominently, with a public on-chain opt-out deadline.

---

### [M-04] The ladder pot, funded by launch levies and fees, is claimable almost in full by a single minimum-size last-second buyer [VERIFIED]

**Severity**: Medium
**Location**: `src/RoundController.sol:693-694, :719` (pot seed); `src/CurveHook.sol:222-235` (`ticketPrice`), `:248-259` (`_ladderBps`), `:555-578` (seating), `:826-885` (claims), `:946`; `src/PSPStaker.sol:761-790`
**Confidence**: HIGH on mechanism (confirmed by code trace, a seat-cost invariant and executed harm tests; Static Analysis: N/A; PoC: PASS). One reviewer graded Low on the ground that the ladder is a documented prize; the presiding review kept Medium on the executed evidence.

**Description**:
At every launch 10 % of the whole boot is added to the ladder pot, and during the round 35 % of each trading fee's pot leg joins it. Each buy adds time to the clock and takes ladder seats; a seat costs one ticket, priced at one ten-thousandth of the pot:

```solidity
// CurveHook.sol:228-235
uint256 q = potBalance / 10_000;
if (potBalance % 10_000 != 0) ++q;
return q == 0 ? 1 : q;

// CurveHook.sol:568-578 — seats are written with pay-in and age ...
uint128 seatMix = uint128(mixETHInput / units);
...
tickets[ticketCount % 10] = Ticket(buyer, ts, seatPsp, seatMix);
```

Seats pay by position only: 25 / 18 / 14 / 10 / 8 / 7 / 6 / 5 / 4 / 3 % from newest to oldest, renormalised when fewer than ten seats exist. The per-seat pay-in (`seatMix`) and timestamp are stored but never read in the payout, on-chain or in the front end (`Ticket.ts`). So a minimum-size buy in the last seconds is indistinguishable from a full-size late buy.

The impact premise is **last-mover capture of a prize funded by levies and fees**: payout is independent of what a seat paid and of how long it was held, so the pot resolves to whoever controls final-block ordering. The involuntary nature of the levy on rolled capital is reported once, in M-03 (Default auto-roll: a wallet that never chose the successor pays a 10 % levy into its ladder pot and has the rest booked at the green tranche's rate), and is not charged here.

Because each ticket extends the clock by 69 seconds, the last mover can always out-wait an earlier one. The terminal state is a last-mover auction that a block builder or searcher will win essentially always; an honest late buyer cannot hold a seat.

**Flat price above marginal price — design only, no arbitrage.** The stateful fuzz campaign's counter for "flat payout exceeds the marginal price paid just before detonation" fired, and the matter was closed as design behaviour. A pure buy-at-marginal then exit-at-flat is a loss at every point a wallet can reach: −23.1 % on the 350 mixETH raise (`test_VC_midRoundBuy_NoLateBuy`, −1.153 mixETH) and −0.0561 mixETH on the 0.05 mixETH raise (`test_VG_fuzzerSnipeSize_smallBoot`); a sub-ticket buy cannot exist because the minimum buy equals one ticket (`test_VB_subTicketLateBuy_NoSeatNoPot`). The counter fired for two benign reasons: a late buyer's loss lifts backing per PSP above the last marginal price, and a round ending with no tickets folds the pot into the reserve (+11.11 %, `test_VD_potFoldback_NoTickets`). Every positive path runs through the ladder pot, i.e. this finding.

The pot's accounting holds: the reserve, the pot and the fees partition exactly, `potPaid ≤ potBalance`, the pot is frozen at detonation and `ticketPrice × 10⁴ ≥ pot`. Nothing is lost; this is an economic-design consequence.

**Impact**:
- Executed on the default 350 mixETH raise: a wallet spends **0.0352 mixETH** (10 × `ceil(pot/1e4)`, ≈ 0.1 % of the pot) one second before detonation and claims **35.20 mixETH** — 35.0 of genesis levy plus 0.195 of fee leg; net +35.19, about 999× the spend. Alone on the board the cost is one ticket (0.0035 mixETH → +34.999).
- What the earlier buyer loses is the **prize, not principal**: an honest buyer who spent 5 mixETH an hour after launch would have had +34.04; with the sniper, his claimable pot is 0 and he nets −1.15. That −1.15 is the 10 % swap fee plus the average/marginal curve spread and is identical with no sniper present.
- Every launch, 10 % of what depositors put in and 35 % of every trading fee leaves them and goes to whichever single wallet buys 0.1 % of the pot's worth in the last block; a regular buyer who buys hours earlier has zero chance of getting any of it.
- Worst state on default parameters: a full 1,000 mixETH boot seeds a pot of at least 100 mixETH at launch, growing with volume.
- Competition among snipers raises the price; the bound is economic, not enforced by the contract. The same 35 mixETH leaves the depositors whether one sniper or ten late buyers claim it; the concentration is a redistribution among late buyers.
- The round can also be kept alive for one minimum buy every 69 seconds (accepted, ≤ 0.013 % of boot per day).

**PoC Result**:
PASS.
- `test/plamen-poc/PocEconomic.t.sol` `test_H01_honestBuyerVsSniper`: sniper spent 0.035195 mixETH, pot 35.196, **net +35.188**; honest buyer spent 5, flat 3.847, pot 0, **net −1.153** (would have had 35.195). Asserted: sniper net > 0, honest net < 0, `potPaid == potBalance` (100 % to one wallet), honest claimable == 0.
- `test/plamen-poc/PocFlatVsMarginal.t.sol`: `test_VA_lateBuyTenSeats_ClaimsWholePot` (+34.993 for 0.035; +0.0049997 on the small raise), `test_HARM_VA2_lastSecondWalletTakesPotFromEarlyBuyer` (S +35.188, M −1.153), `test_VB_subTicketLateBuy_NoSeatNoPot`, `test_VC_midRoundBuy_NoLateBuy`, `test_VD_potFoldback_NoTickets`, `test_VG_fuzzerSnipeSize_smallBoot`, `test_VE_redeemBacking_equalsFlatSell`.
- Fuzz variant: SKIPPED as a separate test; the pricing tests vary ticket count 1 → 10 and raise 350 → 0.05 mixETH.
- Invariants that hold and are not the finding: total spent on seats ≤ pot/100 plus dust; `potPaid + claimable == potBalance`.

**Recommendation**:
```diff
--- a/src/CurveHook.sol
+++ b/src/CurveHook.sol
@@ claimablePot() / _claimPotTo()
-                amount += FPML.fullMulDiv(potBalance, _ladderBps(i), denom);
+                // Weight each seat by what it paid: a 0.1 %-of-pot buy no
+                // longer takes the same share as a full-size late buyer.
+                amount += FPML.fullMulDiv(potBalance, _ladderBps(i) * tickets[seat % 10].seatMix, denom * seatMixTotal);
```
(plus a `seatMixTotal` accumulator written in `_handleBuy` and the same expression in both claim paths). Alternative: pay `min(25 %, seatMix / potBalance)` per seat, or close the board one tick (69 s) before detonation.
**Fix scope**: makes the payout proportional to pay-in so a last-second minimum buy can claim only what it put in.
**Verified**: NO — fix not re-run.
**Caveat**: pay-in or age weighting redistributes among late buyers; it does **not** return the levy to depositors, and the stored `seatMix` is what makes it possible (use it or remove it, on-chain and in `Ticket.ts`). Excluding rolled capital from the pot seed is M-03's fix. At minimum, document in the player-facing rules that a last-second buyer can take the whole pot.

---

## Low Findings

Final report (commit d2064869). Tags mean: **[VERIFIED]** an executed test proves the behaviour; **[CONTESTED]** the mechanism is traced but its impact depends on an external fact that could not be established from the repository; **[UNVERIFIED]** established by a code trace against the cited lines, with no executed test.

### [L-01] 1-wei positions and `stakeFor(address(0), …)` ghost survivors dilute every survivor's next greenlist allowance [VERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPStaker.sol` | `_stake` | 850-882 (flag set at 877-879) | `survivor[user] = true` for any stake > 0 |
| `src/PSPStaker.sol` | `stakeFor` | 835-840 | permissionless; passes for `user == address(0)` and any id that was never minted |
| `src/PSPStaker.sol` | `freezeSurvivors` / `_setSurvivor` | 666-681 | counts every flagged wallet |
| `src/PSPStaker.sol` | `_settleAndPay` / `_sendFees` | 623-646 | settles fees to the position's "owner", here the zero address |
| `src/CurveHook.sol` | `sendFees` | 730-745 | pays the accrued fee leg to that address |
| `src/RoundController.sol` | constructor / `phase()` / `predepositGreen` | 269-275, 594-598, 452-456 | `GREEN_PER_WALLET = 500e18 / N`; `N` sizes the green phase |

**Confidence**: HIGH (several analysis passes agree; executed PoC: PASS for the ghost-survivor branch and the 1-wei dilution mechanism, 6/6 + 1/1 tests and a 65-run fuzz; the fee-burn sub-branch is [POC-FAIL] under the OpenZeppelin ERC-20 token)

**Description**:
"Survivor" is defined purely as `staked > 0` at freeze time. The number of survivors `N` is then read once to size the next round's green-tranche allowance per wallet and to decide whether the successor has a green phase at all:

```solidity
// RoundController.sol:275
greenPerWallet = N == 0 ? 0 : GREEN_POOL_MIX / N;
```

There are three ways to add one to `N` without owning a meaningful position:

1. **1-wei stake.** `_stake` sets the survivor flag for any `amount > 0`.
2. **`stakeFor` on a third-party wallet.** `stakeFor` is permissionless and flags any wallet that holds an unstaked position NFT.
3. **Ghost survivor.** `stakeFor` checks ownership by comparing the stored owner with the `user` argument. Every id that was never minted (and the virtual genesis position, id 0) has `_ownerOf == address(0)`, so the zero address passes:

```solidity
// PSPStaker.sol:835-840
function stakeFor(address user, uint256 pepeId, uint256 amount) external nonReentrant {
    _requireAlive();
    if (amount == 0) revert ZeroAmount();
    if (_ownerOf[pepeId] != user) revert NotNftOwner();
    _stake(user, pepeId, amount);
}
```

`stakeFor(address(0), <never-minted id>, 1)` therefore creates a position with no owner and sets `survivor[address(0)] = true`, permanently for that staker.

**Impact**:
- **Every survivor's green allowance shrinks.** Each added survivor moves the allowance from `500/N` to `500/(N+1)` mixETH. In the executed case the count went from 4 to 5 and the per-wallet allowance from 125 to 100 mixETH (−20 %); a deposit of 125 mixETH then reverts `GreenCapExceeded`. The ghost is capped at +1 because the flag flips once; 1-wei wallets are not capped.
- **Zero-survivor edge.** With `N = 0` the successor has no green phase and its window is open to everyone from the start. One 1-wei survivor (ghost or dust) switches the successor to a green-only first phase of one day in which that one wallet has an exclusive 500 mixETH allowance and every other depositor reverts (`WrongPhase` on the open route, `NotGreenlisted` on the green route). The next raise is delayed by a day for everyone, for 1 wei of PSP.
- **Amplification of the tranche mis-pricing.** Inflating the survivor count also lets each remaining wallet take a larger share of the green tranche, which amplifies the transfer described in H-01 (green tranche priced as its own smaller round). The attacker gains nothing from this: green is the worse-priced tranche, so a larger green allowance is not a monetary gain.
- **Unclaimable fees.** The ghost position carries weight that earns fees nobody can claim. At 1 wei this is negligible; with a large stake it locks the corresponding fee share in the hook, but the attacker's own PSP becomes unrecoverable, so it is self-costly.
- **Conditional: fee burn.** If the ghost is created on the genesis position (id 0) while predepositors' fees are accrued and unclaimed, staking first settles those fees to the zero address. This only moves funds with a quote token that credits the zero address (86.6 % of the fee stream in one call under a permissive test token). Under the OpenZeppelin ERC-20 used by the vendored libraries the transfer reverts `ERC20InvalidReceiver(address(0))` and nothing moves; the executed test fails on this branch.
- No Sybil resistance is a consciously accepted design choice; reported for the record.

**PoC Result**:
`[POC-PASS]` — Foundry, real factory / controller / hook / staker with a bare-EOA owner. Ghost branch: `survivor(address(0)) = 1`, `survivorCount 4 -> 5`, successor `GREEN_PER_WALLET` 125 -> 100 mixETH; `predepositGreen(125e18)` reverts `GreenCapExceeded`, `predepositGreen(100e18)` succeeds. Zero-survivor corner: control `survivorCount 0 / GREEN_PER_WALLET 0 / open immediately`; with ghost `survivorCount 1 / GREEN_PER_WALLET 500 / green phase`, `predeposit` reverts `WrongPhase` and `predepositGreen` reverts `NotGreenlisted` for every real wallet. Fuzz variant: PASS, 65 runs (random never-minted id and amount), ghost created and cap reduced in every run. Separately, the invariant property "no survivor under 1 PSP staked" fails in the fuzz campaign (`survivor with < 1 PSP staked: 1146666 < 1e18`).
`[POC-FAIL]` — fee-burn sub-branch under the OpenZeppelin ERC-20: `stakeFor(0, genesis)` reverts `ERC20InvalidReceiver(address)` and `survivorCount` stays 0; a relaxed variant (dilute the genesis position before any fee exists) also reverts.

**Recommendation**:
`stakeFor` must revert on a zero-address or unowned id, and a minimum stake should be required for the survivor flag (for example one ladder ticket's worth of PSP); requiring the position to have existed for a full epoch before the freeze would also remove the dust variant.

```diff
     function stakeFor(address user, uint256 pepeId, uint256 amount) external nonReentrant {
         _requireAlive();
         if (amount == 0) revert ZeroAmount();
-        if (_ownerOf[pepeId] != user) revert NotNftOwner();
+        if (user == address(0)) revert ZeroAddress();
+        if (pepeId == 0 || _ownerOf[pepeId] == address(0) || _ownerOf[pepeId] != user) revert NotNftOwner();
         _stake(user, pepeId, amount);
     }
```
**Fix scope**: `stakeFor` must target an existing NFT owned by a non-zero `user`; genesis position 0 (no NFT) and never-minted ids are rejected. Defensively also reject a zero recipient inside `CurveHook.sendFees`.
**Verified**: NO — fix not applied and not mechanically verified.

---

### [L-02] Zap and grave-zap helpers do not bind the pool, hook and staker addresses to the round [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPZapIn.sol` | `zapIn` / `zapInPredeposit` | 56-73, 146-149, 166-168, 191-222 | caller-supplied PoolKey and controller |
| `src/PSPZapOut.sol` | `zapOut` | 62-65, 122-160 | caller-supplied PoolKey; decoy pool makes `minMixOut` the only bound |
| `src/PSPGraveZap.sol` | `exit` | 61-108 | caller-supplied `hookAddr` / `staker`, not checked against the factory |

**Confidence**: MEDIUM (several passes agree on the mechanism; impact bounded by what the victim signs)

**Description**:
The zap helpers are stateless routers that take the Uniswap v4 `PoolKey`, hook address and staker address as calldata. They never check that these belong to the round created by the factory. The reinvestor and the names registry, by contrast, bind to the round's contracts.

**Impact**:
A user who is talked into calling a zap with a decoy pool (phishing link, malicious frontend) swaps against a pool the attacker controls; for `zapOut` the whole PSP position becomes the slippage bound unless `minMixOut` is set. No third party can consume an approval that the victim did not sign, and no fund loss arises without a victim-signed transaction. Conscious design choice (helpers are meant to be generic); reported for the record.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Derive the hook/staker from `PSPFactory` for the given round id, or at minimum require `key.hooks == controller.hookAddress()`. Emit a clear revert for a mismatch.

---

### [L-03] `hookData` lets any swapper attribute tickets, clock events and referral payouts to an arbitrary address [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function / site | Line | Issue |
|----------|----------|------|-------|
| `src/CurveHook.sol` | `_handleBuy` / `_handleSell` | 425-437, 529, 537, 556-581 | `buyer` taken from hookData; seats, `TimeAdded` and the referral split follow it |
| `src/PSPZapIn.sol` | `zapIn` | 124-150 | forwards a caller-chosen `trader` |

**Confidence**: MEDIUM

**Description**:
The hook reads the "trader" for ladder seating, clock events and the referral leg from unauthenticated `hookData`. Whoever builds the swap picks the beneficiary. On a direct pool swap the pool itself binds the sender, so the field is only honoured when the swap is built by a router; attribution itself cannot be invented (the registry alone creates it), so the worst case is a router gifting seats, or paying another trader's recorded referrer, with its own spend.

**Impact**:
A third-party router can seat the ladder with someone else's address and route referral rewards to an arbitrary wallet; a buyer can also self-refer through a Sybil referrer (1,000 PSP staked) and recover 5% of their own fee. No one loses funds they did not spend; the self-rebate reduces protocol fee income. Buy events index the supplied trader while sell events index the router, so indexers must normalise (see L-20, event coverage). Consciously accepted by the designers.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Document that attribution is intentionally caller-controlled; if not intended, only credit referrals when the trader equals `msg.sender`, and charge the 5% referral leg to the referrer's own stake. Emit both the router and the attributed trader in every event.

---

### [L-04] `openWindowSec` is committed to the controller but left out of the reservation hash [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPFactory.sol` | `reserveGenesis` / predict | 408-411, 459 | live read of `openWindowSec` |
| `src/PSPFactory.sol` | `contextHash` | 484-486 vs 553-573 | `cooldownWindowSec` hashed, `openWindowSec` not |
| `src/PSPFactory.sol` | `deployControllerAt` | 562, 572 | reverts `PredictMismatch` |

**Confidence**: HIGH on the mechanism; owner-only trigger

**Description**:
The open-window length is a controller constructor argument and is read live at both address prediction and deployment, yet it is not part of the `contextHash` that is supposed to detect a stale reservation. The cooldown window is hashed; the open window is not.

**Impact**:
If the factory owner changes `openWindowSec` between a reservation and phase-1 deployment, the CREATE2 address shifts and the birth reverts with `PredictMismatch` rather than the documented `ReservationStale`: the contracts are deployed before the hash is re-checked, so the address shift aborts the birth first and the documented stale-reservation error is never reached. Liveness only, owner-triggered, fully recoverable (restore the value or void the reservation). No user funds. The omission of `openWindowSec` is consciously accepted by the designers; reported because the failure mode differs from the documented one.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Include `openWindowSec` in `contextHash`, or snapshot it into the reservation record so prediction and deployment use the same value.

---

### [L-05] Factory carry is booked as the factory's own predeposit and has no owner [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPFactory.sol` | roll wiring (`seedCarry` call) | 649-661 | `carry = mixETH.balanceOf(address(this))` |
| `src/RoundController.sol` | `seedCarry` / `_recordPredeposit` (factory as depositor) | 681-689, 836-841 | booked to `address(factory)`; skips the public predeposit gates |
| `src/RoundController.sol` | `_capReached` | 586-588, 660-663 | counts toward `PREDEPOSIT_CAP` |
| `src/RoundController.sol` | `claimPredepositPSP` | 826-849 | no claim path for the factory |

**Confidence**: MEDIUM

**Description**:
At rebirth, the successor controller records the factory's entire mixETH balance as a predeposit made by the factory. That deposit counts toward the 1,000 mixETH cap and receives genesis PSP, but the factory has no function to claim it; the value only moves again through the next round's roll. `seedCarry` bypasses every check that `_predepositFor` applies to public deposits, and its documentation ("does not shorten the public window") is false: the carry counts toward the cap test.

**Impact**:
Any mixETH donated to the factory (by mistake or to grief) permanently inflates the carry, consumes public cap headroom, can flip `_capReached` on its own (which makes the round launchable early), and dilutes the claimable shares of real depositors. The value is not lost to an attacker; it rolls forward indefinitely as unowned boot. From a donation of 1,000 mixETH or more the round is launchable by anyone in its birth block, which also triggers the previous round's roll sweep at once; the donor's cost is the full amount, permanently given away.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Seed carry from an explicit amount passed by the launcher rather than `balanceOf(factory)`, exclude it from the cap, and give it a defined owner (e.g. the green pool).

---

### [L-06] Fees that accrue while no stake has weight are captured by whoever stakes first [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPStaker.sol` | `addFees` / `_distribute` | 1136-1164 | credit stored when total weight is zero |
| `src/PSPStaker.sol` | `_stake` | 867-879 | first new stake absorbs the parked credit |
| `src/PSPStaker.sol` | epochs | 484-492 | — |

**Confidence**: MEDIUM

**Description**:
When fees arrive and the staker's total weight is zero, the credit is parked in `pendingFeesMixETH` instead of being distributed. The next `_stake` folds the parked amount into the new position.

**Impact**:
If all positions have exited (or none exist yet), the first wallet to stake afterwards receives the whole parked fee stream for that interval. Documented by the design (gate log of 2026-11-25); an attacker cannot force the zero-weight state cheaply. Reported for the record.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Route fees that arrive at zero weight to the ladder pot or burn them rather than handing them to the next staker.

---

### [L-07] Roll opt-out window: pending exit requests are force-rolled at sweep, the window has no announced close and collapses when the cooldown is zero [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPStaker.sol` | `requestWithdraw` / `withdraw` / `withdrawFor` | 931-935, 970-973 | pending request state; `RolledAway` once swept |
| `src/PSPStaker.sol` | `sweepRolledMix` / `freezeSurvivors` | 664-666, 761-789 | redeems all `totalLocked` PSP, closes `withdraw`; freeze needs `flat + cooldown` |
| `src/PSPStaker.sol` | `rolledEntitlement` | 798-805 | swept capital becomes a successor entitlement |
| `src/RoundController.sol` | `launchPooledBuy` | 660-680 | triggers the sweep; launch gate |
| `src/PSPFactory.sol` | `setCooldownWindow` | 416-419 | owner may set the cooldown to zero |

**Confidence**: MEDIUM (code trace verified; no executed test)

**Description**:
The sweep redeems the dead round's whole locked principal to fund the successor's green tranche and sets `rolledSwept`, after which `withdraw` and `withdrawFor` revert `RolledAway`. A wallet that had requested a full exit but had not completed it by then is treated as rolled. A survivor can therefore opt out of the roll only until the successor's launch sweep.

That deadline has no on-chain schedule: nothing announces in advance when the sweep will happen. Its only lower bound is the cooldown window plus the green and open windows, so the window lasts at least about three days under the default timing profile. The cooldown is owner-settable and may be set to zero, and once the successor's predeposit cap is filled it is launchable at once (see L-12, permissionless cap-fill truncates the predeposit window). The window does not close silently: the default profile leaves about three days or more, and a collapse to roughly zero needs an owner-set cooldown of zero and/or a cap fill of at least 1,000 mixETH of real mixETH.

**Impact**:
The user's capital becomes a green-tranche share in the next round instead of mixETH. They can still exit via `exitParkedShare` in the successor, so the outcome is the documented default roll (see M-03, default auto-roll): the 10 % levy plus one more round of lock. No path lets an untrusted party force the sweep early on its own. Depends on roll timing the user does not control.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Honour pending exit requests at sweep (pay them out before the roll) or keep a claim window open for them; fix a public, on-chain opt-out deadline and do not allow the cooldown to be reduced below the opt-out period.

---

### [L-08] Lifecycle timing setters and predeposit withdrawal are silent, and some counters are never decremented [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPFactory.sol` | `setOpenWindow` / `setCooldownWindow` | 408-419, 424-427 | no event |
| `src/PSPFactory.sol` | reserveGenesisPepe / predepositPepe, `setNextGreenlist` | 347-350, 446-447, 589 | no event |
| `src/RoundController.sol` | `setHook` | 315-319 | re-callable, no event |
| `src/RoundController.sol` | `withdrawPredeposit` | 572-583, 550-553, 563 | no event; wallet counters not decremented |
| `src/PSPStaker.sol` | `reserveGenesisPepe` | 307-309, 331-338 | reservation never released |

**Confidence**: MEDIUM

**Description**:
Several owner setters change round timing or reservations without emitting an event, and a full predeposit withdrawal does not emit one either. Per-wallet deposit counters are not decremented on withdrawal.

**Impact**:
Indexers and frontends cannot rebuild round timing, reservations or deposit state from logs; a wallet that withdraws and re-deposits can hit its cap earlier than expected. Owner actions are instant and silent (the owner is a single EOA, see M-01 (a single factory-owner EOA can displace a live round's rebirth and serve arbitrary front-end code)). Residual is monitoring and user friction only.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Emit events on every setter and on `withdrawPredeposit` (with tranche and amount); decrement counters on withdrawal.

---

### [L-09] Survivor-related counters and flags diverge from the capital they are meant to represent [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/RoundController.sol` | green deposit / `bumpSurvived` | 449-453, 572-583 | `survivedRounds` survives a full withdrawal |
| `src/PSPStaker.sol` | `_transfer` / `_setSurvivor` | 445-454, 676-681 | self-transfer clears the flag while the stake remains |
| `src/PSPStaker.sol` | `_stake` | 850-882 | incoming positions never re-flag the wallet |
| `src/PSPStaker.sol` | `freezeSurvivors` | 661-671 | parked-only wallets are not greenlisted; post-freeze transfers move capital without green rights |
| `src/PSPStaker.sol` | `withdrawFor` | 970-1001 | operator can force an exit pre-freeze and clear survivor status |

**Confidence**: MEDIUM

**Description**:
Several small inconsistencies: `survivedRounds` is incremented at deposit time and not reversed when the deposit is withdrawn before launch; transferring a wallet's only staked NFT to itself clears `survivor` although the stake is unchanged and it is never set again by later positions; wallets that only hold parked shares are not in the frozen set; a collection operator can call `withdrawFor` and strip survivor status from the owner.

**Impact**:
History and standing shown to users (and the names gate) can be wrong; a wallet can unintentionally lose its green priority for the next round. No direct fund loss.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Compute survivor standing from live position state at freeze instead of maintaining a flag, and reverse `survivedRounds` on withdrawal.

---

### [L-10] Operator approvals allow forced exits and operator-controlled reinvest slippage [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPStaker.sol` | `withdrawFor` | 970-1001, 1029-1048 | operator can exit an open lock for the owner |
| `src/PSPStaker.sol` | `claimFeesTo` / `claimAllTo` | 1166-1178 | payout redirected to any address; `_tokenApproval` stale after use |
| `src/PSPReinvestor.sol` | `reinvest` / `reinvestAll` | 61-77, 154-157 | operator chooses slippage and timing |

**Confidence**: MEDIUM

**Description**:
ERC-721 per-token and collection operators can, on the owner's behalf, request and complete a principal exit once the lock is open, redirect fee payouts, and run reinvest with operator-chosen minimums.

**Impact**:
A careless or compromised operator approval leads to loss of survivor status and roll entitlement or to a worse reinvest price. Bounded by the approvals the owner granted; documented and accepted by the designers.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Require the owner (not an operator) for `withdrawFor`, or emit an event and add a delay; document that operator approval is a full-power grant.

---

### [L-11] Live position NFTs can be transferred into contracts that cannot act on them [UNVERIFIED]

**Severity**: Low
**Location**: `src/PSPStaker.sol:431-468`, `:798-803`; `src/RoundController.sol:767-819`

**Confidence**: MEDIUM

**Description**:
The position NFT is freely transferable while staked. Sending it to a contract with no exit logic (or to the controller/hook) leaves the principal claimable only by that contract.

**Impact**:
Self-inflicted: the principal and fee stream become effectively stranded. Post-sweep husks remain transferable with stale principal state.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Document; optionally block transfers to the protocol's own contracts.

---

### [L-12] Permissionless cap-fill truncates the predeposit window; the launch is instant and can be undone by a withdrawal [UNVERIFIED]

**Severity**: Low
**Location**: `src/RoundController.sol:413-415`, `:439-484`, `:463-471`, `:572-588`, `:660-674`

**Confidence**: MEDIUM (code trace verified; no executed test)

**Description**:
Reaching `PREDEPOSIT_CAP` (1,000 mixETH) makes the round immediately launchable by anyone. `predepositFor` consumes the recipient's wallet cap. The factory's carried balance is booked as a predeposit and counts toward the cap as well (see L-05, factory carry booked as the factory's own predeposit); rolled boot from the previous round does not count.

The launch is permissionless, and so is `withdrawPredeposit`. If someone withdraws after the cap condition is met but before the launch is mined, the controller reverts to the deposit phase until the window expires.

**Impact**:
A wealthy account, or a donor to the factory, can close the window early, denying other users the chance to deposit and cutting short the roll opt-out window (see L-07, roll opt-out window). No flash profit is available because the capital must be real mixETH and stays committed for the round. Griefing only; accepted by the designers. The withdrawal path can extend the deposit phase, not shorten it further.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Keep a minimum open duration regardless of cap fill, or launch automatically on cap fill so the timing is not a race; document that anyone may call the launch in the cap-reached block and optionally latch the condition once met.

---

### [L-13] Deployment scripts validate immutable wiring by code length only [CONTESTED]

**Severity**: Low
**Location**:

| File | Line | Issue |
|------|------|------|
| `script/DeployPSP.s.sol` | 56-62, 95-129 | timings = 0 ignore `PSP_OPEN_SEC` / `PSP_GREEN_SEC`; no post-birth assertion |
| `script/DeploymentSupport.sol` | 32-38, 104-110, 107 | `require(code.length > 0)` for mixETH and periphery |
| `script/CompleteGenesis.s.sol` | 12-19 | resume path skips `_validateCurrentRound` |

**Confidence**: MEDIUM on the mechanism (code trace verified; no executed test); the impact depends on the deployed mixETH address, which is an external fact

**Description**:
The deploy scripts check only that an address has code before wiring it immutably. They do not verify the mixETH ABI: the production quote token is wired from a bare environment address with no probe of its interface. The non-testnet path leaves round timings at zero if the env variables are unset. The front end exercises only the mixETH legs, so the ETH zap routes are never run end to end against anything but mocks (see L-14, ETH zap routers call an interface the production mixETH does not implement).

**Impact**:
A wrong or partially correct mixETH address, or zero timings, becomes permanent for the round. Operator mistake only; whether the deployed address is correct cannot be established from the repository.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
After deployment, call a probe on mixETH (e.g. `decimals()` and a static call of the functions the zaps use) and assert non-zero timings before birth.

---

### [L-14] ETH zap routers call an interface the production mixETH does not implement [CONTESTED]

**Severity**: Low
**Location**: `src/interfaces/IMixETH.sol:8-9`; `src/PSPZapIn.sol:63`, `:93`, `:185`; `src/PSPZapOut.sol:81`; `script/DeployPSP.s.sol:97-99`

**Confidence**: LOW (external, unverified)

**Description**:
The ETH entry/exit paths call `depositETH()` and `redeemETH(uint256)` on the quote token. The intended production mixETH (an Alchemix-type vault share) exposes neither; it is wrapped and unwrapped only through the Alchemix router. The test doubles implement both, so the tests pass. Inside the repository the only implementers are the test mock and the testnet token; there is no wrapper under `src/`. The front end states that the ETH legs are unused and calls only the mixETH buy and sell routes, so the ETH zap routes have never been run end to end against anything but mocks. The token is wired from a bare environment address with no interface probe (see L-13, deployment scripts validate immutable wiring by code length only).

**Impact**:
If the zap routers are pointed at the vault share directly, every "pay with ETH" operation reverts for 100% of users at launch; the alternative is an adapter contract that is not in the audited scope. No funds are at risk because both routers are stateless between transactions and every revert unwinds `msg.value`.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Route the ETH leg through the Alchemix router in the zaps, or wrap mixETH in a PSP-owned adapter that implements `depositETH` / `redeemETH`; add a deploy-time ABI probe.

---

### [L-15] The zap-out ETH leg has no ETH-denominated slippage and ignores mixETH return values [CONTESTED]

**Severity**: Low (Medium only if a fee-charging or asynchronous wrapper is shipped)
**Location**: `src/PSPZapOut.sol:76-84`, `:165`; `src/PSPZapIn.sol:63-67`, `:93`, `:180-185`

**Confidence**: MEDIUM for the slippage gap; LOW for the return-value leg

**Description**:
`zapOut` checks `minMixOut` on the mixETH amount but measures the ETH leg only as a balance delta; a fee or asynchronous redeem on the wrapper is not bounded. Return values of mixETH calls are not checked. For a plain ERC-20 mixETH no loss was found.

**Impact**:
With the current plain token: none beyond L-14 (ETH zap routers call an interface the production mixETH does not implement). If a fee-on-transfer or asynchronous wrapper is ever used, users receive less ETH than the slippage bound implies.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Add `minEthOut` and check it on the ETH leg; require the mixETH call return values.

---

### [L-16] mixETH decimal assumption is hard-coded to 18 [CONTESTED]

**Severity**: Low
**Location**: all mixETH constants (`500e18`, `1000e18`, `10e18`); display helper `_getTotalAssets`

**Confidence**: LOW (depends on the production token)

**Description**:
Every mixETH-denominated constant assumes 18 decimals; the share token's `decimals()` is never read. The display helper falls back to a share balance when `totalAssets()` is missing, mixing units in the shown ratio.

**Impact**:
If the production mixETH has 18 decimals (as expected for an Alchemix share): no impact. If it does not, every cap and price is off by the decimal offset.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Assert `decimals() == 18` at deployment and in the hook constructor.

---

### [L-17] Referral registry edge cases: 64-lock bound lapses carried referrals, and payout has no re-validation [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Function | Line | Issue |
|----------|----------|------|-------|
| `src/PSPStaker.sol` | `livePrimaryOf` | 687-699 | scans only the referrer's first 64 NFTs |
| `src/PSPStaker.sol` | `lockWithPepe` | 826-831 | `lock(0)` mints unstaked ids, which pushes ids past the bound |
| `src/PSPReferralRegistry.sol` | `_record` / `creditReferralRewards` | 151-162, 286-316 | qualification checked only when the referral is recorded |
| `src/PSPReferralRegistry.sol` | `payoutFor` | 333-360 | no re-validation at payout |

**Confidence**: MEDIUM

**Description**:
The live primary position lookup is bounded at 64 locks, so a third party can push a carried referral edge past the bound by padding the husk with `lock(0)` calls. Referrer qualification is checked only at attribution time, and `payoutFor` does not re-validate, allowing a self-rebate or credits to a referrer who no longer qualifies.

**Impact**:
A referrer can lose carried rewards to griefing; a small self-rebate of the 5% leg is possible. A referrer who later unstakes still receives payouts on existing attributions. A lapsed cross-round referral pays the deployer 1 %, not "the pot" as the documentation says. All effects are minor redirects inside the referral budget; no principal at risk.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Use a mapping instead of a bounded scan; re-validate qualification at payout, and align the documentation with the lapsed-referral behaviour.

---

### [L-18] Names subsystem: free registrations, stale primary name, unchecked parent expiry [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Line | Issue |
|----------|------|------|
| `src/PSPStakeNameGate.sol` | 44-46 | no minimum stake, unlimited free registrations |
| `src/names/PSPNameRegistrar.sol` | 26, 96-106, 107, 114-123 | `primaryName` stale after transfer/expiry; WNS preconditions |
| `src/names/PSPNameCustody.sol` | 31-112 | parent `expiresAt` never checked |

**Confidence**: MEDIUM

**Description**:
Any wallet with a 1-wei principal can register names for free; the primary name is not cleared when the NFT is transferred or the name expires; the parent domain's expiry is not checked when registering a subdomain.

**Impact**:
Name spam, a stale or misleading `*.wei` identity shown for a wallet, and subdomains under an expired parent.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Charge a small fee or require a minimum stake; clear `primaryName` on transfer and expiry; check the parent's expiry.

---

### [L-19] Art version probe fails open [UNVERIFIED]

**Severity**: Low
**Location**: `src/PSPStaker.sol:263-268`; `PepeDescriptor8Bit` / `VectorPepeDescriptor`

**Confidence**: MEDIUM

**Description**:
If the descriptor does not answer the art-version probe, the code falls back to v1 instead of reverting.

**Impact**:
With an incompatible descriptor, two token ids can render the same art or `tokenURI` reverts. Owner-set descriptor only.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Fail closed on an unknown art version.

---

### [L-20] Event coverage: mis-indexed seller, missing tranche and recipient fields [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Event / site | Line | Issue |
|----------|--------------|------|-------|
| `src/CurveHook.sol` | `Sell.seller` | 612-673 | indexed as the router, not the trader |
| `src/RoundController.sol` | predeposit events | 545-564, 572-583 | omit tranche and launch snapshots |
| `src/PSPStaker.sol` | `FeesClaimed` | 1147-1164, 1166-1178 | omits the payout recipient; `claimAllTo` emits one aggregate row |
| `src/RoundController.sol` | `Detonated` | 77, 932-943 | `potDistributed` misleading; `nextRound` always zero |

**Confidence**: MEDIUM

**Description**:
Several events omit or mis-index fields needed to rebuild state off-chain. `Buy.buyer` carries the trader but `Sell.seller` carries the router.

**Impact**:
Indexers and the frontend misattribute sells, cannot rebuild depositor entitlements, and show a wrong pot distribution after detonation. No on-chain effect.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Index the trader in `Sell`, add tranche and snapshot fields to predeposit events, add `recipient` to `FeesClaimed`, and fix the `Detonated` payload.

---

### [L-21] Stray assets: only the controller has a rescue path [UNVERIFIED]

**Severity**: Low
**Location**:

| Contract | Site | Line | Issue |
|----------|------|------|-------|
| `src/RoundController.sol` | `sweep` | 951-966 | the only rescue path in the protocol (PSP and pre-launch mixETH protected) |
| `src/CurveHook.sol` | fee escrow | 730-745 | mixETH donated to the hook is stranded; fee claims are bounded by the ledger, so it is never paid out |
| `src/PSPStaker.sol` | stake / claim paths | 858, 958, 998 | no `balanceOf` read; donated PSP is stranded |
| `src/PSPReferralRegistry.sol` | backing check | 170-198 | rewards are ledger-bounded; stray tokens stay |
| `src/PSPZapOut.sol` | `zapOut` | 80-83, 164-165 | only the redemption delta is forwarded; ETH donated to the zap is stranded |

**Confidence**: MEDIUM

**Description**:
The controller can sweep stray tokens, but the hook, staker, referral registry and zaps cannot. mixETH donated to the hook is not counted as fees and is simply stuck; donated PSP in the staker is stuck.

**Impact**:
Mistaken transfers are unrecoverable and donations are gifts that nobody can claim. They do not inflate any credit in these contracts, so there is no accounting impact (a donation to the factory is the exception and is covered by L-05, factory carry booked as the factory's own predeposit). The dead wallet-cap slot left by donations is consciously accepted by the designers.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Add a rescue path that excludes the accounted assets (reserve, pot, deployer credit, fee bucket) in each contract.

---

### [L-22] Roll-entitlement recursion costs O(rounds) and hard-reverts after about 510 rolled rounds [UNVERIFIED]

**Severity**: Low
**Location**: `src/RoundController.sol:801-805`, `:843-847`; `src/PSPStaker.sol:767-788`

**Confidence**: MEDIUM

**Description**:
Parked-share and rolled-entitlement views recurse through every previous round.

**Impact**:
Gas grows linearly with the number of rolled rounds and every wallet's claim reverts once the call-depth limit is reached. Far from current operation.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Store a flattened entitlement per round at sweep time.

---

### [L-23] Dead frontend ticket code (non-ladder residue) [UNVERIFIED]

**Severity**: Low
**Location**: `frontend` `Ticket.ts` (`seatMix`); `src/CurveHook.sol:570-578` (the stored fields the frontend reads)

**Confidence**: MEDIUM (code trace verified; no executed test)

**Description**:
The hook stores a timestamp and a pay-in amount for every ladder seat but the payout reads only the seat's buyer, so those fields carry no weight. The exploitable consequence (the pot resolving to the last final-block buyers) is reported at M-04 (the ladder pot is claimable almost in full by a single minimum-size last-second buyer). What remains here is the non-ladder residue: the front end still carries ticket code for `seatMix` that is unused and not rendered, which suggests a seat-weighting protection that does not exist on either side.

**Impact**:
No runtime effect and no fund impact. The dead code misleads readers of the frontend and the specification about how seats pay out.

**PoC Result**:
Code trace verified against the cited lines; no executed test.

**Recommendation**:
Remove the unused frontend ticket code, or use the stored seat fields for weighting together with the fix recommended in M-04, and update the specification.

---

## Informational Findings

> **Status of this section (final).** These entries are code observations, accepted design limits, documentation drift, evidence limits and negative results. None describes a path by which an untrusted party takes user funds. Items marked `[CONTESTED]` depend on an external fact or a measurement that could not be fully established; items marked `[UNVERIFIED]` are negative results resting on a code trace with no executed test; everything else is a code fact confirmed by trace. "PSP" is the game token, "mixETH" the quote currency, "pot" the mixETH raised by a round, "ladder" the last-block ticket board that wins the pot at detonation, "boot" the mixETH a round launches with.

### [I-01] Dynamic-evidence coverage limits [CONTESTED]

**Severity**: Informational
**Location**: test harnesses (forge invariant campaign, stateful fuzz campaign); `src/libraries/CurveMath.sol`, `src/PSPZapIn.sol`

**Description**:
The audit ran a forge invariant campaign (40 invariants, 3 triaged artifacts) and a 15-minute stateful fuzz campaign (323,512 calls, 5,458 property evaluations, 50/50 properties holding, no counterexample). Both ran against the **sine-active** configuration only: the hook prices every trade through Sine V3 and the zone-curve code in `CurveMath.sol` is never executed. That path has zero dynamic evidence, and it is dormant in the supported deployment (the official deploy script requires a sine-enabled factory, and the sine flag is set once and never cleared). No zone-mode campaign was run.

| Area | Dynamic evidence |
|---|---|
| Sine pricing (`SineV3Price` / `SineV3Primitive` / `SineV3Math`) | 84–99 % line coverage; invariants hold |
| Hook swap, settlement, ledger accounting (`CurveHook`, `RoundController`, `PSPStaker`) | 72–81 %; invariants hold |
| `PSPZapIn` (ETH and mixETH on-ramp) | 2 of 51 lines (4 %) — no handler drives the zap |
| `PSPZapOut`, `PSPReinvestor`, name and referral registries | little or none; reviewed by line-level reading only |
| Zone-curve pricing (`CurveMath.computeBuyOutput`, `computeSellOutput`, `curveIntegral`, `marginalPrice`) | 0 lines |

**Impact**: "50/50 properties hold" must be read as "hold in the sine-active configuration". It says nothing about the zap contracts or the legacy pricing path, and the uncovered remainder is a coverage statement, not assurance. Three harness-oracle defects were found and fixed before the final run (the virtual genesis position 0 must be included in any ledger reconciliation).

The executed proof-of-concept tests are separate from these campaigns and cover the specific findings they accompany: 11 of 11 economic tests, 7 staker-ledger tests and 4 owner-surface tests passed, and the pricing checks ran 10 tests with about 1,300 fuzz runs against the production 30-zone configuration. One table sweep had to be split into two legs to stay under the forge per-test gas cap (about 1.07 billion), because a pure-view sweep costs about 1.2 million gas per curve point. None of this changes the scope statement above: the campaigns themselves ran sine-only.

**Recommendation**: State the sine-only scope wherever the fuzz result is quoted. If the zap contracts or the zone path will ever be used in production, add handlers and re-run before launch.

### [I-02] Accepted design judgement calls (rc1)

**Severity**: Informational
**Location**: `src/CurveHook.sol:158-167` and packed timings slot [3] (wallet cap), `src/PSPStaker.sol` `_transfer` (husk roll)

**Description**: Three behaviours are consciously accepted by the designers for rc1. None has an exploitable path at this commit (the omitted `openWindowSec` commitment is reported at Low, see L-04 (`openWindowSec` is committed to the controller but left out of the reservation hash)); each is listed with what would turn it into a finding.

| Call | What is accepted | What it accepts | Turns into a finding if |
|---|---|---|---|
| 2. Wallet-cap slot is dead | The packed timings slot [3] and the `PSP_WALLET_CAP_MIX` knob are decoded but never enforced; the enforced per-wallet cap is a different variable. | A configuration knob that silently does nothing. | A deployment relies on the knob expecting a cap. |
| 3. Husk roll semantics | A post-sweep NFT with zero principal ("husk") can be transferred but moves no roll entitlement; a carried referral edge follows the current holder of the previous-round NFT. | Transfers of husks change who holds the name/art, not who is paid. | A path is found where a husk transfer redirects a non-zero payout. |
| 3. Freeze snapshot taken by NFT transfer | Survivor standing is read from the staked set at freeze time; NFTs can be moved between wallets before the freeze. | The survivor count can be spread across wallets (see L-01 (1-wei positions and ghost survivors) and L-09 (survivor-related counters and flags)). | Covered by the two Low findings named in the previous column |

**Impact**: No user loss. Items 2 and 3 are documentation and operational surprises; item 3 is the root of the separately reported dilution issue.

**Recommendation**: Record items 1–2 in the deployment checklist; delete or enforce the dead cap slot.

### [I-03] Reinvestor: donated PSP cannot brick compounding; guard is dead

**Severity**: Informational
**Location**

| Contract | Function | Line | Issue |
|---|---|---|---|
| `src/PSPReinvestor.sol` | `reinvest` | :76-86 | `left == pspBefore` post-condition with a `> 1e3` tolerance literal that can never be reached |
| `src/PSPReinvestor.sol` | `reinvestAll` | :126-142 | exact post-condition, no tolerance (the two functions disagree on the same invariant) |
| `src/PSPStaker.sol` | `stakeFor` | :858 | pulls the nominal `bought` amount, not the contract balance |
| `test/ReinvestAllocation.t.sol` | — | :155-206 | donation regression test calls only `reinvestAll` |

**Description**: The lead "a 1-wei PSP donation permanently bricks compounding" is refuted. Both functions sample `psp.balanceOf(address(this))` inside the call, compute `bought` as the delta, and stake exactly `bought`, so a pre-existing donation sits in the baseline and the post-condition holds. The `> 1e3` tolerance in the single-pepe `reinvest` is dead logic, and no test donates before calling `reinvest`. `reinvestAll` also stops at the first failed claim although a comment suggests otherwise.

**Impact**: None today. The residual is an unsweepable donated PSP balance with no victim. The safety depends on one line (`stakeFor(owner, pepeId, bought)`); a later "cleanup" that stakes the whole balance would reintroduce the brick with no test to catch it.

**Recommendation**: Add a donation test for the single `reinvest`, remove the dead tolerance or make both post-conditions identical, and fix the `reinvestAll` comment.

### [I-04] Balance-delta crediting: no callback window with a plain token; one residual at the ETH wrap [CONTESTED]

**Severity**: Informational
**Location**: `src/PSPZapIn.sol:184-186` (`_wrap`); eleven further balance-delta sites across `PSPZapIn`, `PSPZapOut`, `CurveHook`, `PSPReferralRegistry`, `PSPStaker`

**Description**: Twelve sites credit a balance delta measured around an external call. Each was enumerated for attacker-controlled code running between the transfer-in and the balance read. With a plain ERC-20 mixETH no such window exists, so the lead is refuted. The one exception is the mixETH `depositETH` call inside `PSPZapIn._wrap`: a wrapper that called back into the zap could move tokens in during the measured window. The real mixETH implementation examined does not do this.

**Impact**: No path with the mixETH implementation reviewed. The residual depends on an external contract whose final shipping form is not yet fixed.

**Recommendation**: Re-check this site when the mixETH wrapper that implements `depositETH` is final; forbid callbacks or use the return value there.

### [I-05] Periphery addresses are never committed on-chain

**Severity**: Informational
**Location**

| File | Line | Issue |
|---|---|---|
| `script/DeployPSP.s.sol` | :194-195 | zap addresses recorded in the script only |
| `script/DeployReinvestor.s.sol` | :43 | reinvestor address recorded in the script only |
| `script/DeployGraveZap.sol` | :34 | grave-zap address recorded in the script only |

**Description**: The staged round birth commits five core contracts by hash. The periphery contracts that users actually sign transactions to (zap-in, zap-out, reinvestor, grave zap) are deployed by scripts and no core contract references them. Their addresses reach users only through the frontend, whose HTML the factory owner can replace. Compounding (claim, buy, stake) is likewise not part of any round contract.

**Impact**: No exploit on its own. It raises the consequence of a compromised UI or owner key, because there is no on-chain source of truth to verify a zap address against. This is the address half of the single-owner exposure reported at Medium (see M-01 (a single factory-owner EOA can displace a live round's rebirth and serve arbitrary front-end code)).

**Recommendation**: Record periphery addresses in the factory (event and getter) so that wallets and the UI can verify them.

### [I-06] Slippage and deadline protection is opt-in on several routes

**Severity**: Informational
**Location**: `src/CurveHook.sol:427-431, 527-529`; `src/PSPZapIn.sol:56-68, 79-141, 221`; `src/PSPZapOut.sol:55-120`

**Description**: The hook's guarded route bounds the number of ladder tickets but not the output amount; the unguarded routes have no `maxTicketPrice`, and a `deadline` of zero disables the deadline. `zapInPredeposit` has no deadline and does not serve the green-list path, and it approves an allowance to a controller address the caller does not check. These are the defaults a frontend must override.

**Impact**: A caller who omits the limits is protected only by the next transaction reverting. No protocol-level loss.

**Recommendation**: Make the limits mandatory (revert on zero) or have the zaps fill in safe defaults from a quote.

### [I-07] Ladder economics residue: minimum ticket ≈ 0.1 % of the pot; share table sums to 100 %; 69 s keep-alive / clock-extension limit

**Severity**: Informational
**Location**: `src/CurveHook.sol:222-259, 525-579, 826-885`; `src/PSPReinvestor.sol:74, 110`; `src/RoundController.sol:925-931`

**Description**: Seats are `min(units, 10)`, the share table sums to 100 %, and a seat is not revoked when the tickets are resold. A buy of ten tickets therefore takes the entire pot at detonation, and the ticket price is `pot / 1e4`, so the cost of entry rises with the pot. That a minimum-size last-block buy (10 × ceil(pot/1e4), ≈ 0.1 % of the pot) takes the whole pot is the exploitable side and is reported at Medium (see M-04 (the ladder pot, funded by launch levies and fees, is claimable almost in full by a single minimum-size last-second buyer)).

What remains here are the non-exploitable properties of the ladder:

- **No arbitrage between marginal and flat.** A monotone price curve means the flat payout per PSP never exceeds the spot price; an executed buy-then-flat-exit round trip loses 23.1 % before the pot is considered. There is no "buy at marginal, exit flat" arbitrage. The real asymmetry is between wallets that sell before the clock reaches zero and those that are locked in.
- **Clock extension has a cost floor.** Each ticket bought adds 69 seconds to the detonation clock, capped at the detonation window. Because the sine ticket price is `pot / 1e4` with no absolute floor, the price of keeping a round alive indefinitely is proportional to the pot, not to the reserve: at most 0.125 of the pot per day gross (≤ 1.25 % of the boot per day at the default 10 % levy). Only the trading fee is a real cost, because each ticket buy still delivers PSP: about 0.03–0.125 % of the pot per day, i.e. at most about 0.013 % of the boot per day. A wallet willing to pay that can postpone detonation, the flat exit, pot claims and the rebirth for as long as it keeps buying, and there is no admin route to end the round. Users keep the vesting exit (28-day `requestWithdraw` then `withdraw`) and can sell on the curve for a fee. This limit is accepted by the team.

**Impact**: Design limits, accepted by the team. No user funds are lost; a round's end can be delayed by anyone paying the keep-alive cost. Worth disclosing to players.

**Recommendation**: Document both in the player-facing rules. For the clock, consider an absolute floor on the ticket price or a hard maximum round age after which the clock stops extending.

### [I-08] A round with zero boot can never launch or detonate

**Severity**: Informational
**Location**: `src/RoundController.sol:660-745`; `src/libraries/SineV3Math.sol:124-130`

**Description**: The launch snapshot calls the sine supply function with the boot parameter; at zero boot it reverts. A round born with no predeposits has no path to launch or to detonate.

**Impact**: A dead round, no loss (there are no deposits in it). Operational inconvenience only.

**Recommendation**: Allow the owner to void such a round, or treat zero boot as an immediate restart.

### [I-09] Vesting clock is quantised to epochs

**Severity**: Informational
**Location**: `src/PSPStaker.sol:484-492, 895-901, 939`

**Description**: Vesting weight is computed per epoch rather than continuously; a stake made just after an epoch boundary earns as if made at the boundary of the next step.

**Impact**: Small rounding in the staker's favour or against, bounded by one epoch.

**Recommendation**: Document the quantisation; no code change required.

### [I-10] Position-NFT handling notes

**Severity**: Informational
**Location**

| Contract | Function | Line | Issue |
|---|---|---|---|
| `src/PSPStaker.sol` | ERC-721 implementation | :276-278, :387-468, :1170-1178 | minor conformance gaps (`transferFrom` skips the receiver callback, documented) |
| `src/PSPStaker.sol` | `claimFees` | public wrapper | runs without `nonReentrant` (internal path is safe; the `withdrawFor` variant is guarded) |
| `src/PSPStaker.sol`, protocol contracts | — | — | NFTs can be parked in protocol contracts that can neither operate nor return them |

**Description**: The hand-rolled ERC-721 is conformant on the important points (approval cleared on transfer, operator transfers use the same body). The public `claimFees` entry point lacks the reentrancy guard its sibling has; the state is written before any transfer, so no double-spend path was found.

**Impact**: None. Parking an NFT in a protocol contract strands it (self-inflicted or via an operator).

**Recommendation**: Apply `nonReentrant` to the public wrapper for uniformity.

### [I-11] Buy-side 1 bp haircut and `phaseAt` truncation (≤ 1 wei, anti-conservative at `x = WAD−1`)

**Severity**: Informational
**Location**: `src/libraries/SineV3Math.sol:82-85` vs `:100-108`; `src/CurveHook.sol:542-550`; `src/SineV3Price.sol:33-43` (`phaseAt`); `src/CurveHook.sol:222-235, 555` (ticket units)

**Description**: Buy output is haircut by about 1 basis point relative to sell output. As a result `totalSupplyPSP` sits marginally below the curve quantity at the current reserve. The direction is conservative (over-backed, never under-backed), and there is no round-trip arbitrage. Where the curve is steep the haircut is worth up to about 0.15 % of the input in mixETH terms (1 bp of PSP valued at the marginal rather than the average price); the reserve keeps the slice.

A second, similar observation concerns the sine phase interpolation (`phaseAt`), which divides before it multiplies. It was checked numerically against a full-precision reference over 257 fuzz runs and 24 boundary points: the integer division is exact (`CONTROL_SCALE / WAD = 1e9`), with 0 phase wei difference. Against exact-rational vectors the largest error is 1 phase wei (1e-27 waves), at exactly one point, `x = WAD − 1`, where reflection of a floored value rounds the phase up. That single wei is anti-conservative in direction. It is irrelevant in size: the phase feeds only the price view and the sell envelope, never the supply integration, and the error is 16 orders of magnitude below the envelope. Order preservation and odd symmetry hold over 256 fuzz runs each.

A third site floors the buy amount to whole tickets (`units = mixETHInput / tp`); the remainder stays with the buyer as PSP output and buys no seat, which makes sniping marginally more expensive, never cheaper.

**Impact**: Negligible surplus backing of about 1 bp of gross minting. No value leak from any of the three sites.

**Recommendation**: None.

### [I-12] Fuzz-harness false positives to be aware of when reading test output [CONTESTED]

**Severity**: Informational
**Location**: `src/PSPStaker.sol:1055-1070, 1109`; `InvariantFuzz.t.sol:650-659`

**Description**: Two invariant checks in the project's fuzz harness report violations that are not real: position ids derived from wallet addresses fall outside the `id < nextTokenId` enumeration, and the ownerless virtual genesis position is not included in the per-wallet sum. The audit harness hit the same two and corrected its oracle.

**Impact**: Test-evidence gap, not a protocol issue.

**Recommendation**: Fix the harness oracle so that real regressions are not lost in known noise.

### [I-13] Legacy zone-curve pricing is still in bytecode but dormant

**Severity**: Informational
**Location**: `src/PSPFactory.sol:101-114, 612`; `src/CurveHook.sol:158-167, 954-982`; `src/libraries/CurveMath.sol:118-266, 467-520`

**Description**: The hook keeps a zone-curve branch, selected when the factory is created without a sine table. The supported deployment forbids that, and the sine flag cannot be cleared once set. The legacy validator places no bound on the summed zone widths or the initial price, and Newton monotonicity across two boot values was not shown. The stateful fuzz campaigns have no dynamic evidence for this path (see I-01 (dynamic-evidence coverage limits)); targeted tests were written for it instead.

Targeted tests on the production 30-zone configuration (10 tests, about 1,300 fuzz runs) found no vulnerability in the zone path: price is continuous at every one of the 29 zone edges (0 wei step), monotone in the input at or above the 0.005 mixETH minimum buy, bounded by the integral, lossy on a round trip, and free of overflow at maximum supply. Two observations remain: (a) below the minimum buy the solver is non-monotone (an input 0.11 % larger returned 24.7 % less PSP, in the 1e-12 mixETH range) — unreachable through the hook, which rejects such inputs, and in the under-mint direction; (b) the 1 bp haircut is in PSP units, so its mixETH value reaches about 0.15 % of the input where the curve is steep (see I-11 (buy-side 1 bp haircut)).

**Impact**: None in the supported deployment; the path is reachable only through a non-default (`useSine == false`) factory and the observations there are conservative for the protocol.

**Recommendation**: Remove the zone path, or add bounds to its validator, before any deployment that might use it.

### [I-14] Sine settlement costs at least 1.2M gas per swap [CONTESTED]

**Severity**: Informational
**Location**: `src/libraries/SineV3Math.sol:58-109`

**Description**: The sine pricing evaluation is table-driven and costs at least 1.2 million gas per swap.

**Impact**: Higher transaction cost for every trade; relevant to the keep-alive cost of a round.

**Recommendation**: None required; disclose.

### [I-15] NFT operators can direct fee payouts to any address

**Severity**: Informational
**Location**: `src/PSPStaker.sol:970-1001, 1029-1048, 1166-1178`

**Description**: An approved operator may call the `For` variants with an arbitrary recipient. This is within the stated trust model (an operator is someone the holder approved) and is documented.

**Impact**: A holder who approves an operator gives it control of fee payouts.

**Recommendation**: Show the operator list in the UI.

### [I-16] Names: admin can recover the parent domain; no reserved-label policy

**Severity**: Informational
**Location**: `src/names/PSPNameCustody.sol:65-101`; `src/names/PSPNameRegistrar.sol:127-142`

**Description**: The names admin can recover the WNS parent and rewrite records; this power is disclosed. Any label, including one that imitates the project, can be registered.

**Impact**: Trust in the names admin is required for name integrity; impersonation by label is possible.

**Recommendation**: Add a small reserved-label list and disclose the admin power in the UI.

### [I-17] Remote name permits: bare-key signer, 180-second window, dead version constant [CONTESTED]

**Severity**: Informational
**Location**: `src/names/PSPRemoteNameGate.sol:23-93`; `src/names/PSPNameRegistrar.sol:79-110`

**Description**: The remote permit accepts only an ECDSA signature (no ERC-1271), so key rotation is the only incident control. The permit window is 180 seconds and rejects a signer clock ahead of chain time (the user pays for the revert). The gate's `GATE_VERSION` constant is dead: the signed version is compared to the registrar's counter. Some signed permit fields are not verified; this only widens fee waivers, which are already the signer's choice. Replay, relayer substitution and front-run leads were refuted.

**Impact**: No security impact; operational limits.

**Recommendation**: Document the 180-second window; remove or use `GATE_VERSION`.

### [I-18] Names registry: two deploy-time preconditions on the external WNS contract [CONTESTED]

**Severity**: Informational
**Location**: `src/names/PSPNameRegistrar.sol:85-112`; `src/names/PSPNameCustody.sol:31-112`

**Description**: Funds fail closed: if the WNS call reverts the whole transaction reverts. Two preconditions could not be verified: (a) if WNS calls the receiver hook before updating ownership, the parent can never enter custody and registration stays closed; (b) if the parent expires, registration closes and existing child names become third-party controllable.

**Impact**: Registration permanently unavailable, or name loss only. No user funds.

**Recommendation**: Run the registration flow once against the production WNS address before enabling it.

### [I-19] Repository and script hygiene

**Severity**: Informational
**Location**

| File | Issue |
|---|---|
| `.env-live-deploy-staged`, `frontend/.env.production`, `.gitignore:2` | environment files with a live RPC endpoint tracked in git |
| `src/testnet/*`, `script/DeployRemoteNames.s.sol:25` | testnet helpers carry no guards; a cosmetic signer differs from the admin |
| `script/DriveAnvil.s.sol:26-99` | no chain-id guard, `minOut = 0`, maximum approvals |

**Description**: Operational files that would be dangerous if run against mainnet by mistake.

**Impact**: No protocol impact.

**Recommendation**: Untrack the env files; add a chain-id guard to the drive script.

### [I-20] Permissionless deployers permit look-alike rounds

**Severity**: Informational
**Location**: `src/ControllerDeployer.sol:51-150`; `src/HookDeployer.sol:128-144`; `src/CurveHook.sol:974-982`

**Description**: Anyone can deploy a controller and hook that are byte-identical to a genuine round but carry an arbitrary pricing table. Nothing on the fake contract marks it as unofficial.

**Impact**: Phishing risk only: a user must be induced to deposit into the look-alike.

**Recommendation**: Have the UI and docs point only to the factory's round list (see also I-05).

### [I-21] Stake-ledger and survivor changes are not evented explicitly

**Severity**: Informational
**Location**: `src/PSPStaker.sol:431-468, :720, :1147-1164`; `src/RoundController.sol:77, 920-943`

| Site | Gap |
|---|---|
| `_transfer` | principal moved and survivor flag flipped ride on the bare ERC-721 `Transfer` event |
| `exitParkedPSP` | principal and fees are summed in one field |
| `_distribute` | `FeesCredited` is skipped when credit or weight is zero |
| `Detonated` | `potDistributed` is misleading; `nextRound` is always zero |

**Impact**: Indexers and the frontend must reconstruct stake and survivor state; event-derived totals can be wrong.

**Recommendation**: Emit dedicated `Staked` / `SurvivorChanged` events and fix the two event fields.

### [I-22] Round-birth events carry no economic parameters

**Severity**: Informational
**Location**: `src/PSPFactory.sol:110, :347` (`configureSineV3`, `reserveGenesis`); `src/CurveHook.sol:954-982`

**Description**: The events emitted when a round's curve is configured or reserved omit the curve and sine configuration, tranche boot values and other economic parameters. The data exist only in contract state.

**Impact**: Off-chain systems must read state at the birth block to learn a round's terms.

**Recommendation**: Include the parameters in the birth events.

### [I-23] Views that disagree with their documentation [CONTESTED]

**Severity**: Informational
**Location**: `src/RoundController.sol` (`rollWindowOpen()`); `src/CurveHook.sol` ladder views

**Description**: `rollWindowOpen()` defines the exit window one phase later than its natspec, the gates and the frontend imply. The ladder views return per-ticket amounts while their documentation says per whole PSP.

**Impact**: A consumer that trusts the documentation misreads the exit window or the ladder payout by a factor of the ticket size. View-only.

**Recommendation**: Fix the natspec or the views.

### [I-24] Comment and specification drift

**Severity**: Informational
**Location**: `src/CurveHook.sol:908-925` and `_greenCarry()`; `FINAL-SPEC.md`; `REFERRALS.md`; in-code natspec on `_requireAuthorized`, `seedCarry` and dead role-gated functions

**Description**: Executable constants are consistent, but comments and the specification state different values in six places. `Mode.Destroyed` is unreachable and the husk comment is false. `_greenCarry()` is a dead branch whose natspec claims carry rides buy #1; seeded carry is in fact recorded as an open predeposit. Dead role-gated functions keep documentation naming callers that do not exist. `REFERRALS.md` contradicts the rules-v4 cross-round attribution, and several behaviours present in code are absent from the final spec. Three further instances were confirmed by trace: the natspec of `_requireAuthorized` says principal withdrawal is owner-only, while `withdrawFor` lets an approved operator withdraw to the owner; the natspec of `seedCarry` says it "does not shorten the public window", which is false — the carry is recorded as a predeposit and counts toward the launch cap (see L-05 (factory carry is booked as the factory's own predeposit and has no owner)); and `potDeposit` is dead, with documentation that describes a live function.

**Impact**: Misleads reviewers and integrators; no runtime effect.

**Recommendation**: Sweep comments and the two documents against the code before the next release.

### [I-25] Round timing profile is immutable while sibling windows are owner-settable

**Severity**: Informational
**Location**: `src/PSPFactory.sol:145, :189`; packed timings packer and consumer

**Description**: The green window, vest duration, detonation window and legacy wallet cap are fixed at factory creation with no setter, whereas the open and cooldown windows are owner-settable. The timings packer and the consumer encode different vest invariants and one slot is unbounded at the consumer. One constructor parameter is dead.

**Impact**: No adaptation of the timing profile short of deploying a new game.

**Recommendation**: Decide which profile is intended and align packer, consumer and docs.

### [I-26] Genesis id reservations are never released

**Severity**: Informational
**Location**: `src/PSPStaker.sol:307-338`; `src/PSPFactory.sol` reservation path

**Description**: A predepositor reserves a Pepe id; if the predeposit is withdrawn the id stays reserved and its art can never be minted. Anyone can reserve an unminted id for 1 wei, blocking other depositors from choosing it, and `lockWithPepe(0, …)` can squat another wallet's default genesis id.

**Impact**: Art scarcity and a minor griefing vector. No funds.

**Recommendation**: Release the reservation on withdrawal.

### [I-27] `survivedRounds` ledger has no consumer and is never decremented

**Severity**: Informational
**Location**: `src/PSPFactory.sol:135-142`; `src/PSPStaker.sol:451-453, 572-583, 651-657, 676-681`

**Description**: `survivedRounds` is written on every green deposit and roll claim and read nowhere. It is incremented on a 1-wei green deposit and never reversed, including after a full exit. The survivor flag also survives a full exit, and the staker counts as alive between clock zero and the `detonate()` call.

**Impact**: Dead storage; semantics differ from what the name suggests.

**Recommendation**: Remove or define the counter.

### [I-28] Rounding dust from a roll is unclaimable

**Severity**: Informational
**Location**: `src/RoundController.sol:801-805, 843-847, 872`

**Description**: Rolled entitlements are floored per share; a share that rounds to zero cannot be claimed.

**Impact**: Dust amounts are lost to their holders.

**Recommendation**: Sweep the dust to the pot or round up.

### [I-29] Predeposit accounting edge cases

**Severity**: Informational
**Location**

| Site | Issue |
|---|---|
| `src/RoundController.sol:464-470` | `predepositFor` consumes the beneficiary's wallet cap (griefing by a third party) |
| `src/RoundController.sol:488-500` | `seedCarry` lacks a `predepositClosed` guard (latent; no current caller can hit it) |
| `src/RoundController.sol:535-543` | bootstrap validation is total-only; the green tranche snapshot is unvalidated for a non-default price floor |
| `src/RoundController.sol:504-520` | `potDeposit` has no launch guard: called after launch it would raise `carryBonusMixETH` (accounting) while the tokens stay in the controller, where the post-launch sweep can remove them. Factory-only and dead; no live caller |
| `src/RoundController.sol:843-847`; `src/PSPStaker.sol:799` | `parkedShareOf` / rolled entitlement recursion costs gas proportional to the number of rounds |

**Impact**: Minor griefing and latent validation gaps; no path to funds.

**Recommendation**: Add the guard and validate the tranche snapshot at launch.

### [I-30] Deploy and operator tooling notes [CONTESTED]

**Severity**: Informational
**Location**: `src/ControllerDeployer.sol:73-81`; `src/HookDeployer.sol:139-142`; `src/PSPGraveZap.sol:88-95`

**Description**: The controller deployer carries a `memory-safe` annotation that is violated. `deployHookAt` discards the revert reason of a failed deploy. The grave zap leaves a standing operator approval and reverts all-or-nothing.

**Impact**: Operational only.

**Recommendation**: Fix the annotation; bubble up the revert data.

---

### [I-31] Staker epoch loop is capped at `VEST_EPOCHS + 1`; batch loops touch only the caller's ids (negative result) [UNVERIFIED]

**Severity**: Informational
**Location**: `src/PSPStaker.sol:514-527` (`_advance`), `:688-692` (`livePrimaryOf`), `:1038-1044` (`claimAllTo`); `src/PSPGraveZap.sol:72-94`; `src/PSPFactory.sol:388-391` (`birthRound`)
**Description**:
A static analyser flagged calls inside loops. The promoted concern was that the staker's lazy epoch advancement could make the first caller after a long idle period iterate once per elapsed epoch and run out of gas, blocking fee and weight settlement. The loop is capped:

```solidity
// PSPStaker.sol:514-527
function _advance(GlobalPoint memory p, uint256 to) private view returns (GlobalPoint memory p_) {
    uint256 end = to < p.epoch + VEST_EPOCHS + 1 ? to : p.epoch + VEST_EPOCHS + 1;   // VEST_EPOCHS = 6
    for (uint256 e = p.epoch; e < end; ++e) {
        ...
        if (stored.epoch != 0) p = stored; // authoritative
    }
    p.epoch = to;
    return p;
}
```

At most seven iterations are executed regardless of how much time has passed, after which the epoch is set directly to the target. A long idle gap does not lengthen the loop.

The other flagged loops iterate caller-supplied id arrays: `claimAllTo` requires authorisation for every id (`_requireAuthorized`), the grave zap's three loops check ownership of every id before any leg runs, and `livePrimaryOf` is capped at 64. Gas is therefore paid only by the caller for their own positions. No out-of-gas brick of settlement was found and this item is closed as a negative result. `birthRound` loops over birth steps, of which there are three.

**Re-assessment**: the static lead was graded Medium before any analysis of the loop bound. Reading the bound shows the concern does not hold. The only residual is that a deliberately huge `pepeIds` array makes a caller's own transaction consume the full block gas limit (self-inflicted only). This item is recorded as a negative result: no impact is claimed.

**Impact**:
None found for other users. No out-of-gas brick of settlement, and no collection that an attacker can grow at another user's expense.

**PoC Result**:
Code trace; no executed test for this item. Indirect dynamic evidence only: the Medusa campaign (staker file at 81 % line coverage) recorded no out-of-gas or stuck-settlement violation.

**Recommendation**:
No change required. Optionally document the seven-iteration bound at the loop, and cap `pepeIds.length` in `claimAllTo` and the grave zap as the reinvestor already does (64).

---

### [I-32] Reentrancy through a hook-capable quote token: no double-spend path (negative result) [CONTESTED]

**Severity**: Informational (negative result: no reentrancy impact is claimed). The analysis assumes a token property the production token is reported not to have. A static lead had labelled this "High if hooks exist"; that label is not supported by the analysis.
**Location**: `src/CurveHook.sol:742` (`sendFees`), `:780-784` (`redeemBacking`), `:476-477`; `src/PSPStaker.sol:629-646`; `src/PSPReferralRegistry.sol:190-198, :273`; `src/PSPZapOut.sol:83`
**Confidence**: MEDIUM that no reentrancy double-spend exists (a dedicated callback analysis traced every outbound value transfer); LOW confidence in the token premise, which is unverified.

**Description**:
The hook and the two zaps have no reentrancy guard, and several state changes are followed by a mixETH transfer to the caller or to a third party. If mixETH could execute code on transfer, that code would run while the transaction is in progress. Each such point was traced for two hazards:

- **State visible before the callback, then revert and retry to obtain a different outcome.** No path: outcomes are deterministic and identical on retry.
- **Re-entry to spend value twice.** No path:
  - Swaps run under the pool manager's lock; a nested `unlock` reverts.
  - Pot claims set the per-seat claimed flag and `potPaid` before transferring; a nested claim finds nothing to claim.
  - Backing redemption decrements reserve and supply before the transfer; each nested call pays `floor(pspIn · R / S)` and leaves the ratio unchanged, so no excess is extracted.
  - Buy-side ledgers are fully written before settlement; staker and registry paths hold their own guards.

What a hook-capable token *can* do is the balance-versus-ledger divergence reported at Medium (see M-02 (ledgers record nominal mixETH amounts)). That is an accounting issue, not reentrancy.

**Impact**:
No reentrancy impact identified even under the assumption. A receiver that reverts only rolls back its own transaction; pot claims are pull-based with a permissionless helper, so no third party can be bricked.

**PoC Result**:
Code trace; no executed test. No dynamic evidence with a hook-capable token; both fuzz campaigns used a token without hooks.

**Recommendation**:
No change required for reentrancy. The actionable item is the recommendation of the Medium finding on nominal ledgers (M-02) to validate the quote token at deployment.

---

### [I-33] Hook-mining scan budget is an absolute index bound: worst case one reverted, deposit-free transaction [UNVERIFIED]

**Severity**: Informational
**Location**: `src/HookDeployer.sol:107-121`; `src/utils/HookMiner.sol:184-190`, `:258`

**Confidence**: MEDIUM (code trace; no harm was demonstrated)

**Description**:
The hook address miner is passed a "number of candidates to try" but uses it as an absolute upper index. If a first candidate already sits past half the range, the second pass scans an empty interval. A related lap bound underflows for caps below 7.

**Impact**:
A reverted, deposit-free reserve transaction in the worst case. Reaching the empty interval needs the first candidate address to be already occupied; the mining entropy is block-keyed, so that requires a same-block squatter. The miner function is `view`, no external caller can pass a starting index, and the only on-chain caller is the reserve step, where the revert simply fails the transaction and the next block re-rolls the entropy. No caller can delay a round birth at will and no funds are at risk.

**PoC Result**:
Code trace; no harm test was executed. An executed test shows the mechanism only (the empty second-pass range, `k1 = 66,475 > CAP/2 = 65,536`), not the impact.

**Recommendation**:
Pass a count and compute `end = start + count`; guard the lap bound against underflow.

---

---

## Appendix: Refuted leads (not reported as findings)

Internal identifiers appear in this appendix only.

| Internal ID | Lead | Why refuted |
|---|---|---|
| TF-10, DX-1, DEPTH-EC-6 | 1-wei PSP donation bricks reinvestor compounding | `bought` is a balance delta and exactly `bought` is staked; post-condition holds (residual in I-03) |
| TF-11 | mixETH donation to the referral registry lowers backing | one-sided check; registry credits the hook-supplied amount |
| SR-3 | `biasAdd` dead storage | identically zero, never written |
| SR-7 | fee checkpoints lost across transfer/cancel/withdraw | exact interval integration with a `max(start, checkpoint)` guard |
| SR-9 | unsolicited donations to the staker stranded | no `balanceOf` reads in the staker |
| TE-9 | clock monotonicity / phase boundary / stale sqrtPrice | cap taken from current timestamp; `>=` on both sides |
| TE-10 | round-trip, fee split, rake | round trip is negative at every reserve; legs sum to the fee |
| TE-12 | temporal / cached-parameter residuals | owner-only residuals (accepted in I-02) |
| SA-8 | donation inflates `creditPerWeight` | advances only through `addFees` |
| SA-9 | five leads: fee split, referral backing, green division, double roll, reinvest rounding | each traced to conservation |
| FL-2 (atomic) | flash stake, self-trade, claim in one transaction | net negative; withdrawal needs six epochs (multi-block leg accepted) |
| FL-4 | v4 in-unlock flash / under-settlement | unlock enforces zero deltas; settlement exact |
| FL-5 | `hookDelta` sign / over-credit | hook receives and owes exactly its deltas |
| FL-6 | dust round trip through the minimum-input exemption | error far below the fee at all scales |
| FL-7 | donation compounds across hook, controller, zap-out | donations are gifts or stranded |
| FL-8 | reentrancy without `ReentrancyGuard` | no attacker callback point with a plain mixETH |
| FL-11, OL-12, OL-13, DEPTH-EX-1 | MEV on detonate / freeze / sweep / launch | flat payout is order-independent and never above spot; trading is halted between the detonation time and `detonate()` |
| DP-9 | raw-calldata append bypasses controller constructor validation | constructor re-decodes and validates |
| DP-10 | mis-mined hook silently changes v4 callbacks | flags, address and init oracle match |
| DP-11 | low-level `factory.call(markDestroyed)` | selector verified, result checked |
| DP-12, SIG-5 | PSP `ERC20Permit` / Permit2 replay | permit unused by the protocol; domain bound |
| DX-5, DEPTH-EC-INJ-2, CBS-2 | nested swap inside another user's unlock; PoolManager sync/settle hijack; reentrancy double-spend | no attacker code executes inside the window; sync, transfer, settle sequence fails closed |
| DX-8 | zap-out donated ETH causes loss | only the redemption delta is forwarded (residual in L-21) |
| DX-9 | `settle()` return unused / `donate` not intercepted | fail-closed via `CurrencyNotSettled` |
| DX-10 | BaseHook vs v4-core coherence | single v4 core; one canonical pool per hook |
| DX-11 | `_distribute` overflow halts trading | needs more than 1e17 fee feeds; fail-closed |
| SIG-4 | replay / relayer substitution / front-run of the remote name permit | nonce, deadline and signer binding hold |
| DA-3 | `phaseAt` truncation feeding the price exponent | truncation is bounded and consistent |
| DEPTH-EC-3 | supply ledger vs curve allows arbitrage | conservative by about 1 bp (see I-11) |
| DEPTH-EC-INJ-5 | permissionless time-gated triggers yield caller profit | no profit for the caller |
| DEPTH-EX-INJ-1 | CREATE2 "code exists = canonical" takeover by salt squatting | squatter lands at a different address |
| OL-14 | freeze snapshot via NFT transfer | by design; residual reported at Low |
| DEPTH-EC-IT2-1 (edge-case lane) | sine fixture rows for the 100k boot sit "20x above the integral bound" | FALSE_POSITIVE by an executed forge run: fixture and on-chain helper agree to 1.3e-14 on price and supply; the prior "bound" assumed a constant price over [0, boot], where the bottom-of-range price is 283x lower |
| PL-1, CURVE-IT3-1 | buy at the marginal price just before detonation, exit at the flat price for a profit (stateful-fuzz FLAT_GT_MARGINAL counter) | REFUTED as an arbitrage by executed tests: -23.1 % on a pure buy-to-flat round trip (V-C -1.153, V-G -0.0561); the counter fired because of the design pot fold-back when no tickets are held (residual stated in I-07); the only profitable variant is the ladder-pot capture reported at Medium (M-04) |
| SLITHER-5, CURVE-IT3-4 | `phaseAt` divides before it multiplies | exact division, at most 1 phase wei; folded into I-11 |

---

## Priority Remediation Order

1. **H-01**: Price the green and open tranches on one curve (single pro-rata genesis mint, or true on-curve prefix for green) — survivors and all rolled capital currently buy in the dearest segment — Immediate, before launch
2. **M-03**: Decide whether default-rolled capital should pay the successor's 10 % genesis levy; exempt it or document the per-round cost (becomes Low once H-01 is fixed) — Before launch
3. **M-04**: Confirm the last-mover ladder is intended as implemented; weight payouts by the stored pay-in/age or exclude rolled capital from the pot seed — Before launch
4. **M-01**: Put the factory-owner functions behind a timelock + multisig; guard `reserveGenesis` (latest round destroyed), bind `voidReservation` to the owner's own reservation, bind greenlist count to its root, stop serving owner-replaceable HTML — Before launch
5. **M-02**: Measure received mixETH (balance deltas) at every inbound leg; probe the quote token at deployment; make the predecessor sweep in `launchPooledBuy` tolerant of a revert — Before launch if the production mixETH is not a plain ERC-20
6. **L-01**: Revert on `stakeFor` for the zero address / unowned ids; add a minimum stake for survivor status — Before launch (one-line fix)
7. **L-02, L-03, L-13, L-14, L-15**: Bind the zap helpers to the round's contracts; deploy-time ABI probe for mixETH; ETH-denominated slippage on the zap-out ETH leg — Before launch where cheap
8. **L-04, L-05, L-07, L-12**: Commit `openWindowSec` to the reservation hash; give factory carry an owner and keep it out of the cap; announce the roll opt-out deadline on-chain; keep a minimum open duration — Before launch where cheap
9. Remaining Low / Informational items — per section; the four accepted rc1 design calls should be recorded in the deployment checklist.

---

## Appendix A: Internal Audit Traceability

> For the audit team's internal reference. Maps report IDs to the pipeline's internal finding IDs. Not required for the client.

## Master Finding Index

### High

| Final ID | Title | Severity | Verification | Source provisional IDs | Internal refs (hypothesis) | Action for writer |
|---|---|---|---|---|---|---|
| H-01 | Green tranche (survivors' deposits and all rolled capital) is priced as its own smaller round, so it buys in the dearest curve segment and the open tranche is over-credited — the opposite of the specification | High | VERIFIED [POC-PASS] | M-01, L-13 (pricing half) | H-02; CH-1 (folded); SA-1, DEPTH-EC-1, DST-1, OL-1, DEPTH-EC-4, PC7-1 | REPLACE provisional M-01 text (was Medium UNVERIFIED) with the verified delta; absorb L-13 |

### Medium

| Final ID | Title | Severity | Verification | Source provisional IDs | Internal refs (hypothesis) | Action for writer |
|---|---|---|---|---|---|---|
| M-01 | A single factory-owner EOA (no multisig, no timelock) can displace a live round's rebirth and serve arbitrary front-end code | Medium | VERIFIED [POC-PASS] | M-05, L-28, L-16, I-23 | H-06; CH-4 (folded); AC-1, AC-3, AC-8, OL-11, DP-1, RS2-1, BLIND-C1, RS5-3, PC4-2 | MERGE: base text from provisional M-05; add sub-impacts (a)–(c), L-28, L-16 owner-liveness leg, I-23 |
| M-02 | Ledgers record nominal mixETH amounts: a quote token that delivers less than nominal leaves the hook and referral registry short, halting fee claims and the next round's launch | Medium | VERIFIED [POC-PASS] (conditional on the production quote token not being a plain ERC-20) | M-06 | H-05; CH-5 (non-chain); TF-6, DX-4, CBS-1, PC3-4 | REPLACE verdict/tag; add threshold and sub-impacts; one-sentence pointer to I-32 (hook-capable token) |
| M-03 | Default auto-roll: a wallet that never chose the successor pays a 10 % levy into its ladder pot and has the rest booked at the green tranche's rate | Medium | VERIFIED [POC-PASS] | M-03, L-13 (levy half) | H-03; CH-2 enabler; DEPTH-EC-INJ-4, OL-1, DEPTH-EC-4 | REPLACE text: conditional wording, attribution split, L-13 absorbed |
| M-04 | The ladder pot, funded by launch levies and fees, is claimable almost in full by a single minimum-size last-second buyer | Medium | VERIFIED [POC-PASS] | M-04, L-12, I-08 (exploitable half), L-30 (dead seat data) | H-01; CH-2; DEPTH-EC-IT2-1, FL-1, TE-3, TE-4, DEPTH-EC-2, DST-3, PC1-1 (payout) | MERGE: base provisional M-04; absorb L-12 and the seat part of L-30; PL-1 folded as the "why the fuzzer's counter fired" paragraph |

### Low

| Final ID | Title (short) | Severity | Verification | Source provisional IDs | Internal refs | Action |
|---|---|---|---|---|---|---|
| L-01 | 1-wei positions and `stakeFor(address(0), …)` ghost survivors: survivor dilution of the next greenlist | Low | VERIFIED [POC-PASS] ghost branch / [POC-FAIL] fee-burn under the OZ token; dilution mechanism [POC-PASS] | L-01, M-02 | H-04 + L-01 group; AC-5, TF-2, SR-1, SR-2, SA-3, TE-2, OL-3, DEPTH-ST-2, DEPTH-TF-1, DEPTH-TF-IT2-1, DEPTH-TF-4, DEPTH-EC-5, DEPTH-EC-INJ-6, VS-2, MSS-2, PC3-3 (survivor), DEPTH-ST-1 | MERGE: provisional L-01 text + ghost-survivor branch from M-02; apply the `N == 0` text fix and add VER-NEW-1 |
| L-02 | Zap and grave-zap helpers do not bind pool, hook and staker to the round | Low | UNVERIFIED [CODE-TRACE] | L-02 | AC-6, DP-6, DX-2, DX-3, FL-10, DEPTH-EC-INJ-1, DEPTH-EX-2, PC5-2 | KEEP text |
| L-03 | `hookData` lets any swapper attribute tickets, clock events and referral payouts to an arbitrary address | Low | UNVERIFIED [CODE-TRACE] | L-03, I-16 | FL-9, OL-4, DX-7, PC1-1 (hookData), FL-12 | MERGE: keep L-03, fold I-16 context |
| L-04 | `openWindowSec` is committed to the controller but left out of the reservation hash | Low | UNVERIFIED [CODE-TRACE] | L-04 (+ I-02 row 1 deleted) | AC-2, DP-2, OL-6 (hash), DEPTH-EX-INJ-2, DEPTH-ST-IT2-1 | KEEP text (PredictMismatch-before-ReservationStale wording) |
| L-05 | Factory carry is booked as the factory's own predeposit and has no owner | Low | UNVERIFIED [CODE-TRACE] | L-05 | OL-7, SA-5, TF-4, MSS-1, SGI-2 | KEEP text; add VER-NEW-2 |
| L-06 | Fees that accrue while no stake has weight are captured by whoever stakes first | Low | UNVERIFIED [CODE-TRACE] | L-06 | TF-7, SA-4 | KEEP text |
| L-07 | Roll opt-out window: pending exit requests are force-rolled at sweep, the window has no announced close and collapses when the cooldown is zero | Low | UNVERIFIED [CODE-TRACE] | L-07, L-14 | SR-5, OL-2, TE-5 | MERGE L-07 + L-14; wording fix ("no on-chain schedule, ≥ ~3 days in the default profile") |
| L-08 | Lifecycle timing setters and predeposit withdrawal are silent; some counters are never decremented | Low | UNVERIFIED [CODE-TRACE] | L-08 | OL-5, OL-6 (event), EVT-1, RS4-2, RS2-1 (strand), PC3-2, SPEC-2 | KEEP text |
| L-09 | Survivor-related counters and flags diverge from the capital they represent | Low | UNVERIFIED [CODE-TRACE] | L-09 | TF-1, DEPTH-TF-INJ-2, RS4-3, PC2-2, PC4-3, SGI-3, SPEC-1, RS5-1, RS5-2, VS-3, RS2-2 | KEEP text |
| L-10 | Operator approvals allow forced exits and operator-controlled reinvest slippage | Low | UNVERIFIED [CODE-TRACE] | L-10 | DEPTH-TF-INJ-1, RS3-3, PC3-1, PC3-4 (access) | KEEP text |
| L-11 | Live position NFTs can be transferred into contracts that cannot act on them | Low | UNVERIFIED [CODE-TRACE] | L-11 | TF-8, RS5-1 (transfer) | KEEP text |
| L-12 | Permissionless cap-fill truncates the predeposit window | Low | UNVERIFIED [CODE-TRACE] | L-15 (+ I-07) | FL-3, RS2-3, SA-6 | KEEP text; renumber; fold I-07 (same mechanism) |
| L-13 | Deployment scripts validate immutable wiring by code length only | Low | CONTESTED | L-18 | DP-4, PC4-1, PC6-2, SC-4 | KEEP text; add VER-NEW-4 |
| L-14 | ETH zap routers call an interface the production mixETH does not implement | Low | CONTESTED | L-19 | DEPTH-EX-IT2-1 | KEEP text; add VER-NEW-4 |
| L-15 | Zap-out ETH leg has no ETH-denominated slippage and ignores mixETH return values | Low | CONTESTED | L-20 | DP-3, TF-5 | KEEP text |
| L-16 | mixETH decimal assumption is hard-coded to 18 | Low | CONTESTED | L-21 | DA-1, DA-4-G | KEEP text |
| L-17 | Referral registry edge cases: 64-lock bound lapses carried referrals; payout has no re-validation | Low | UNVERIFIED [CODE-TRACE] | L-22, I-24 (+ I-02 row touching RS2-5 stays in I-02) | RS4-1, PC3-3 (64-bound), PC5-1, FL-12 (self-rebate), SA-7, RS2-5, SPEC-3, SPEC-4 | MERGE L-22 + I-24 |
| L-18 | Names subsystem: free registrations, stale primary name, unchecked parent expiry | Low | UNVERIFIED [CODE-TRACE] | L-23 | RS3-2, PC8-1, RS3-4, DP-8 | KEEP text |
| L-19 | Art version probe fails open | Low | UNVERIFIED [CODE-TRACE] | L-24 | RS3-1 | KEEP text |
| L-20 | Event coverage: mis-indexed seller, missing tranche and recipient fields | Low | UNVERIFIED [CODE-TRACE] | L-25 | EVT-2, EVT-3, EVT-4, OL-9 | KEEP text |
| L-21 | Stray assets: only the round controller has a rescue path | Low | UNVERIFIED [CODE-TRACE] | L-26, I-25 | AC-4, TF-3, TF-9, SR-9, DX-8 | MERGE L-26 + I-25 |
| L-22 | Roll-entitlement recursion costs O(rounds) and hard-reverts after about 510 rolled rounds | Low | UNVERIFIED [CODE-TRACE] | L-27 | DST-2, PC2-1 | KEEP text |
| L-23 | Dead seat data and dead frontend ticket code (non-ladder residue) | Low | UNVERIFIED [CODE-TRACE] | L-30 (remainder after the seat leg moved to M-04) | DEPTH-EC-IT2-2 | KEEP only what is not about `seatMix` |

### Informational

| Final ID | Title (short) | Verification | Source provisional IDs | Action |
|---|---|---|---|---|
| I-01 | Dynamic-evidence coverage limits | CONTESTED (pipeline fact) | I-01 | KEEP text; add econ VER-NEW-5 (gas-cap split) and the PoC runs |
| I-02 | Accepted design judgement calls (rc1) — three rows | CONFIRMED | I-02 (row 1 deleted) | KEEP rows 2–3; row 4 already points to L-01/L-09 |
| I-03 | Reinvestor: donated PSP cannot brick compounding; guard is dead | CONFIRMED | I-03 | KEEP |
| I-04 | Balance-delta crediting: no callback window with a plain token | CONTESTED | I-04 | KEEP |
| I-05 | Periphery addresses are never committed on-chain | CONFIRMED | I-05 | KEEP; cross-ref M-01 |
| I-06 | Slippage and deadline protection is opt-in on several routes | CONFIRMED | I-06 | KEEP |
| I-07 | Ladder economics residue: minimum ticket ≈ 0.1 % of the pot; share table sums to 100 %; 69 s keep-alive / clock-extension limit | CONFIRMED | I-08 (+ DST-4) | REPLACE exploitable half with a pointer to M-04; wording fix per row 3; keep the "no buy-at-marginal / exit-flat arbitrage" sentence |
| I-08 | A round with zero boot can never launch or detonate | CONFIRMED | I-09 | KEEP |
| I-09 | Vesting clock is quantised to epochs | CONFIRMED | I-10 | KEEP |
| I-10 | Position-NFT handling notes | CONFIRMED | I-11 | KEEP |
| I-11 | Buy-side 1 bp haircut and `phaseAt` truncation (≤ 1 wei, anti-conservative at `x = WAD−1`) | CONFIRMED | I-12, M-08 | MERGE: fold M-08 into I-12 |
| I-12 | Fuzz-harness false positives to be aware of when reading test output | CONTESTED | I-13 | KEEP |
| I-13 | Legacy zone-curve pricing is still in bytecode but dormant | CONFIRMED | I-14 | KEEP |
| I-14 | Sine settlement costs at least 1.2M gas per swap | CONTESTED | I-15 | KEEP |
| I-15 | NFT operators can direct fee payouts to any address | CONFIRMED | I-17 | KEEP |
| I-16 | Names: admin can recover the parent domain; no reserved-label policy | CONFIRMED | I-18 | KEEP |
| I-17 | Remote name permits: bare-key signer, 180-second window, dead version constant | CONTESTED | I-19 | KEEP |
| I-18 | Names registry: two deploy-time preconditions on the external WNS contract | CONTESTED | I-20 | KEEP |
| I-19 | Repository and script hygiene | CONFIRMED | I-21 | KEEP |
| I-20 | Permissionless deployers permit look-alike rounds | CONFIRMED | I-22 | KEEP |
| I-21 | Stake-ledger and survivor changes are not evented explicitly | CONFIRMED | I-26 | KEEP |
| I-22 | Round-birth events carry no economic parameters | CONFIRMED | I-27 | KEEP |
| I-23 | Views that disagree with their documentation | CONTESTED | I-28 | KEEP |
| I-24 | Comment and specification drift | CONFIRMED | I-29 (+ VER-NEW-3) | KEEP; add `_requireAuthorized` natspec drift and the `seedCarry` natspec |
| I-25 | Round timing profile is immutable while sibling windows are owner-settable | CONFIRMED | I-30 | KEEP |
| I-26 | Genesis id reservations are never released | CONFIRMED | I-31 | KEEP |
| I-27 | `survivedRounds` ledger has no consumer and is never decremented | CONFIRMED | I-32 | KEEP |
| I-28 | Rounding dust from a roll is unclaimable | CONFIRMED | I-33 | KEEP |
| I-29 | Predeposit accounting edge cases | CONFIRMED | I-34 (+ VER-NEW-5 `potDeposit` no launch guard) | KEEP; add VER-NEW-5 |
| I-30 | Deploy and operator tooling notes | CONTESTED | I-35 | KEEP |
| I-31 | Staker epoch loop is capped at `VEST_EPOCHS + 1`; batch loops touch only the caller's ids (negative result) | UNVERIFIED [CODE-TRACE] | M-07 | REPLACE: provisional M-07 text, retitled as Informational negative result; no impact claimed |
| I-32 | Reentrancy through a hook-capable quote token: no double-spend path (negative result) | CONTESTED [CODE-TRACE] | M-09 | REPLACE: provisional M-09 as an Informational negative result; pointer to M-02 |
| I-33 | Hook-mining scan budget is an absolute index bound: worst case one reverted, deposit-free transaction | UNVERIFIED [CODE-TRACE] | L-17 | REPLACE: provisional L-17, retitled; drop the [POC-PASS] tag |

## Consolidation map

| Final ID | Absorbed provisional IDs | Reason |
|---|---|---|
| H-01 | M-01, L-13 (pricing) | Same root cause: green boot priced as a standalone round (same fix: price tranches on one curve) |
| M-01 | M-05, L-28, L-16 (owner leg), I-23 | Same actor and fix class: single-EOA owner powers without binding/handoff; rebirth displacement and UI delivery |
| M-02 | M-06 | (pointer to I-32) same ledger-shortfall root cause |
| M-03 | M-03, L-13 (levy) | Same root cause: default roll charges the levy and books at green rate |
| M-04 | M-04, L-12, I-08 (exploitable half), L-30 (seat leg) | Same root cause: pot resolves to last final-block buyers with no pay-in/age weighting |
| L-01 | L-01, M-02 | Same mechanism: survivor count inflated by dust / ghost survivors |
| L-03 | L-03, I-16 | Same internal ID (DX-7) |
| L-07 | L-07, L-14 | Same root cause: opt-out window |
| L-12 | L-15, I-07 | Same mechanism: cap-fill |
| L-17 | L-22, I-24 | Referral registry |
| L-21 | L-26, I-25 | Stray assets |
| I-02 | I-02 row 1 deleted → L-04 | Duplicate of L-04 |
| I-07 | I-08 | Exploitable half → M-04 |
| I-11 | I-12, M-08 | `phaseAt` |

## Excluded findings

| Provisional ID | Internal ref | Reason |
|---|---|---|
| L-29 | DEPTH-EC-IT2-1 (edge-case lane) | FALSE_POSITIVE — fixture rows agree with the on-chain helper (iteration-3 forge run, CURVE-IT3-5) |
| PL-1 | FLAT_GT_MARGINAL | REFUTED as arbitrage — design-only (buy→flat −23.1 %); kept as explanatory paragraph in M-04 |
| — | DEPTH-EC-IT2-1B | REFUTED (forge) |
| — | Refuted-leads appendix (33 rows, 39 IDs: DEPTH-EC-INJ-5, DEPTH-EX-INJ-6, SR-4, …) | Keep the appendix from `report_info_provisional.md` as is |

