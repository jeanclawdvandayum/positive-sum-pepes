# Final spec — sine rules v3, predeposit rules v4 (rc1, 2026-12-17)

These rules apply to fresh deployments. Existing contracts retain their deployed rules.

**Status 2026-11-25 (rc1).** The September 15 review's eight findings are all
resolved (GATE-LOG 2026-09-15 "REVIEW FIXES + MONOTONE NUMERICAL CORE"; fresh-eyes
reviews 09-16 and 09-18; live Base Sepolia deployments followed on 09-23 and
09-25). Predeposit rules v4 adds the green and open windows, the survivor
greenlist and the opt-out auto-roll; the rc1 audit fixed A-F1 (post-sweep husk
transfers carry fees only, see TODO-SEPOLIA), and the Plamen rc1 audit's
dispositions landed (green buys first, the csv genesis cannot displace the
roll). **2026-12-17 (scoopy): the initial IBCO has no whitelist** — one open
pool, 1000 mixETH cap, seven-day window, cap or window whichever is first.
The greenlist exists for one thing: the previous round's surviving pepes,
whose capital rolls into the next round's green tranche (the first buy) unless
they exit during the one-day cooldown. This document describes intended
rules; the test suite and GATE-LOG are the evidence, not this text.

## Timing and deposits

| Setting | Default |
| --- | --- |
| Green window | 1 day (only the previous round's frozen survivors; no greenlist = no green phase) |
| Open window | Initial IBCO: 7 days (`genesisOpenWindowSec`). Every rebirth: 1 day (`openWindowSec`). Launch is permissionless at the window's end or the cap, whichever is first |
| Green tranche | Rebirths only. Buys FIRST: the cheapest segment of the round's own curve, up to the supply the full boot's wave has minted at the green reserve. The roll (uncapped) plus `500 / survivorCount` per survivor — however big the roll + greenlist make it |
| Open tranche | Initial IBCO: the whole pool, 1000 mixETH, no whitelist and no green phase. Rebirths: 500 mixETH total (`OPEN_POOL_CAP`), whatever the green tranche's size; it takes the curve segment above the green prefix. A full open tranche after the green window makes the launch permissionless, like the total cap |
| IBCO total cap | 1000 mixETH (`PREDEPOSIT_CAP` constant; the factory's rolled-boot carry is exempt from the check but counts toward the total) |
| Open-phase wallet cap | 10 mixETH per wallet (controller default; the factory passes 0 = default for every round, so the packed wallet-cap slot is unused) |
| Cooldown after detonation | 1 day (`PSP_COOLDOWN_SEC`; 0 = none); exits stay open, then `freezeSurvivors()` |
| Maximum active clock | 69:04:20, or 248,660 seconds |
| Time per whole ladder ticket | 69 seconds |
| Withdrawal horizon | 28 days across six epoch boundaries |

The controller reports predeposit rules version 4 (version 3 added the green window and the csv greenlist; version 4 makes the greenlist the previous round's frozen survivors and adds the roll). The UI treats a zero total cap as unlimited only for version 2 rounds. Older rounds keep their cap checks and their single predeposit window.

Public launch becomes available after the window expires, or once nothing more can enter — the 1000 cap, or a rebirth's open tranche full after its green window closed — whichever happens first. Anyone may launch; a cap that fills in one block simply ends the window early. Existing deposit behavior remains: deposits can continue until launch closes the pool.

The default protocol has public deposits and no wallet whitelist. Every wallet can deposit up to the open-phase wallet cap; the green phase only accepts the previous round's frozen survivors. (The contracts still accept a csv Merkle root for a round-1 greenlist; no deploy script sets one — `PSP_GREEN_CSV` is retired.) Only a controller built outside the factory can choose a different open-phase cap.

Constructor timing overrides remain available. The fields are green duration, withdrawal duration, maximum active clock and optional wallet cap (the factory does not forward the wallet cap to controllers; see the table). The open window always follows the factory's two knobs, on every profile. Successor rounds inherit the profile. Their predeposit window starts at final wiring, even after a delayed respawn.

The withdrawal engine keeps its six steps. Each default epoch lasts 4 days and 16 hours. The actual wait is about 23 days and 8 hours to 28 days, depending on the request time. Detonation still opens every lock.

## Curve — one continuous tilted sine (version 3)

One price formula governs the entire reserve domain — the pooled raise and the active market are the same curve. There is no separate IBCO ramp and no phase change at launch or at the target.

Let `b` be the actual net launch backing: gross launch funds minus the genesis pot fee. Define

`lambda = 955 * sqrt(b / 450)` and `R_target = b + 10 * lambda`.

At the reference raise — 500 mixETH gross, 450 mixETH net — the wavelength is exactly 955 mixETH and the target is exactly 10,000 mixETH of reserve. The square root scales the ADDITIONAL backing to the target, never the whole target; larger raises widen each wave instead of pushing the target below the launch reserve.

With progress `x = (R − b) / lambda` (negative before launch) and tilted progress `s(x) = x − sin(2·pi·x) / (2·pi)`, the price is

`P(R) = P_L * exp( K * H(s(x)) )`, where `H(z) = sign(z) * (cbrt(1 + |z|) − 1)` and `K = ln(1000) / (cbrt(11) − 1) ≈ 5.6436827136371972`.

The launch spot price `P_L` defaults to 0.000075 mixETH per PSP. The full-amplitude sine makes the price slope zero at each wave boundary; prices never decrease as backing grows. The signed, softened cube root in the exponent makes the tenth wave land at exactly 1,000 times the launch price — 0.075 mixETH per PSP at the reference calibration. Wave ten is a calibration point, not a phase: the curve continues past it within its supported arithmetic span.

| Wave n | Reference reserve / mixETH | Price / launch price |
| ---: | ---: | ---: |
| 0 | 450 | 1 |
| 1 | 1,405 | 4.336 |
| 2 | 2,360 | 12.13 |
| 3 | 3,315 | 27.53 |
| 4 | 4,270 | 54.98 |
| 5 | 5,225 | 100.6 |
| 6 | 6,180 | 172.8 |
| 7 | 7,135 | 282.5 |
| 8 | 8,090 | 443.9 |
| 9 | 9,045 | 675.4 |
| 10 | 10,000 | 1,000 |

The price at zero reserve is derived, not pinned: about 0.000036 mixETH per PSP at the reference calibration. The prelaunch span uses the same signed formula — there is no exponential IBCO leg.

Genesis supply comes from the same curve's cumulative integral. Initial PSP equals `Q(b)`, the integral of `1/P` from reserve zero to launch. Buys use differences between cumulative values. Sells invert that function. The implementation must bound numerical error and preserve backing.

Ideal interval differences telescope. Actual receipts also reflect fees, integer rounding, and per-buy output reductions. Passing a telescoping identity alone does not prove safe settlement.

The wavelength formula supports a one-wei net launch backing. Admission checks require a positive opening price, a representable genesis mint, and at least one PSP wei per unit of pooled contribution. That allocation check keeps every accepted positive contribution claimable, including after later deposits or carry. Some tiny aggregates at the highest custom launch price fail this precision check; the default one-wei deposit remains supported.

The helper covers every launch whose opening price is at least one price wei, over the allowed custom launch prices. The old sixteen-wave launch limit is removed. Trading continues through wave 4,096: beyond that point, the entire remaining analytical integral is less than 0.005 PSP wei for every admitted launch. The one-wei output reduction makes that tail unmintable. Buys that cross this capacity fail before state changes. Sells and death redemption remain available from accepted states. See the [capacity derivation](audit/2026-09-15-single-sine-domain.md).

Settlement uses a monotone price approximation and a cumulative primitive with ordered Bernstein controls. Four immutable data contracts hold canonical endpoints at 36 decimal places; the helper checks each complete code hash at construction. Exact reserve fractions retain 54 decimal places before interpolation. The inverse searches the canonical endpoints, caches one cell, and verifies its final adjacent-reserve bracket. The specified error tolerances remain 1e-11 relative plus one price unit, and 1e-9 relative plus one PSP wei for supply.

The trade fee remains 10% at or below the launch reserve. It decreases linearly to 2.5% at the tenth-wave target. Fee splits and referral rules remain in place. Pot-based ticket pricing is defined below. Split trades sample a fee rate at each new reserve state. Their full receipts include rounding and output reductions, so the difference from one large trade is not fixed.

## Ladder tickets — pot pricing (version 3)

Each ladder spot is priced from the entire current accounted pot, sampled before the purchase contributes its own fees:

`ticketPrice = ceil(potBalance / 10,000)`, floored at one wei.

The active gross-buy minimum equals exactly one current ticket. A purchase below that price reverts; every successful active buy therefore earns at least one ticket, and `MIN_BUY_INPUT()` returns the live `ticketPrice()` for new rounds. Whole tickets only: `units = floor(gross / ticketPrice)`, so a purchase of `2·price − 1 wei` earns one ticket. The fee split, ladder weights (25/18/14/10/8/7/6/5/4/3, newest to oldest), absolute ticket numbering, ten-seat bounded writes, and 69-second cap-aware time per ticket are unchanged. Buy and sell fees both grow the pot, repricing later tickets only. Selling never removes seats.

The purchase routes the interfaces use carry an optional ticket-intent guard: a quoted `maxTicketPrice` bound reverts the trade (`TicketPriceMoved`) if the pot repriced tickets beyond the quote before execution — PSP-output slippage alone cannot protect a ticket count.

The ideal 2,500x comparison is the full-board first prize divided by one ticket's gross qualifying amount at the same pot. Integer ceiling and payout rounding make the actual same-pot ratio no greater than 2,500. Dust amounts can differ substantially. Later pot growth changes that comparison again. It is not a probability or a guaranteed return.

The pot is a last-mover prize. That is the accepted design (2026-11-28). Seats pay by position only: what a seat paid in and how long it was held never enter the payout, so a wallet that takes the whole board late with ten tickets, each one ten-thousandth of the pot, claims the entire pot. The counter-window is the clock. A ticket moves detonation 69 seconds later, within the maximum active clock, so a ten-ticket sweep leaves 11 minutes 30 seconds for later buyers to take every seat back with ten tickets of their own, and a single ticket leaves 69 seconds. The same rule lets anyone hold a round open with one minimum buy every 69 seconds. Earlier ticket holders lose the prize, not principal: their PSP sells on the curve before detonation and redeems at the flat price after it.

## lePSP

lePSP means locked earning PSP. It names the PSP principal held in a Pepe NFT position. This is a display name for the existing position, not a new ERC-20 token. Deposit inputs, withdrawals and unlocked balances still use PSP. NFT transfer and fee rights stay unchanged.

## Scope

The frontend, rolling paper, and deployment settings use this spec. The frontend is the single (alt) shell since 2026-12-17; the original shell is retired. It reads transaction rules from the selected deployment. The explanatory figures use example inputs and do not supply trade quotes.

Sine rules versions 1 and 2 describe older rounds and keep their original formulas for reading; the version is read before selecting any interpretation. No public deployment forms part of this change. Test results belong in the corresponding GATE-LOG entry.

## Referral reward claims

Each round's referral registry holds the mixETH allocated to eligible referrers. The hook credits each recipient at trade time using the existing five tiers. Recipients call `claimReferralRewards()` to collect their full balance.

Earned rewards belong to the wallet that owned the referral NFT at accrual. An NFT transfer changes the recipient of future rewards. Existing credits stay with their original recipient, even after all of that recipient's NFTs move. Claims remain open after detonation and after successor rounds launch.

The 60% staker share, 35% base pot share, 5% referral allocation, and 1% unattributed deployer credit retain their current rules. Missing tiers and rounding retain their existing treatment. Referral credits stay separate from lePSP trading fees, pot claims, and deployer credit. Existing deployments continue direct referral payouts until replaced with a fresh deployment.

## Survivor greenlist — round cooldown and rebirth (version 4, October 2026)

These rules apply to fresh deployments after the rules-v4 change. Rounds deployed
before it keep their deployed rules (csv ∪ prev-round holder greenlists, in-tx
rebirth) for reading.

### The cooldown

Detonation no longer births the successor. At zero, `detonate()` halts trading,
flattens the curve, opens every lock and marks the round destroyed — then the
round enters its **exit cooldown** of `COOLDOWN_DURATION` (a deployment knob on
the factory, `cooldownWindowSec`, default 1 day; 0 is legal and means no
cooldown). During the cooldown, positions exit exactly as before: fee claims,
flat-curve withdrawal and fee-free redemption stay open. Once a successor
launches, whatever is still staked rides into it instead (see *Auto-roll
into the next IBCO* below).

At `flatTime + COOLDOWN_DURATION` anyone may call `freezeSurvivors()` on the
round's staker. That permissionless, idempotent call snapshots the **survivor
map**: every wallet holding staked principal at that moment. The snapshot is
final — later withdrawals do not remove membership.

### Survivors are the greenlist

The greenlist is for all surviving pepes and nothing else:

- **Round 1 (the initial IBCO):** no greenlist. One open pool capped at
  `PREDEPOSIT_CAP` (1000 mixETH), open for `genesisOpenWindowSec` (7 days) —
  cap or window, whichever is first (scoopy, 2026-12-17). No deploy path sets a
  whitelist.
- **Every later round:** exactly the previous round's frozen survivor map. No
  csv, no proofs — green deposits pass an empty proof array. A csv set for a
  rebirth is ignored.

`GREEN_PER_WALLET` is `500 mixETH / N`, with N = the frozen survivor count.
Zero survivors mean no green phase — the successor is one open pool of 1000
again, on the rebirth window (`openWindowSec`).

Membership tracks **live positions**, not token balances: a claimed-and-parked
genesis share counts (it is a staked position); loose PSP never staked does
not; a wallet that withdrew everything before the freeze does not. Selling a
live position NFT during the cooldown transfers its survivor status to the
buyer. Staking is dead after detonation, so survivor status cannot be farmed
with post-flat OTC tokens; the one exception is `claimGenesisShare` — an
unclaimed IBCO share is prepaid and capped, so claiming it during the cooldown
still earns survivor status.

### Rebirth after the freeze

The successor round's birth is gated on the freeze: `reserveSpawn` and
`spawnNextRound` revert `SurvivorsNotFrozen` until the dying round's map is
snapshotted. The rebirth chain is permissionless — whoever wants round N+1 to
exist pays `freezeSurvivors` → `reserveSpawn` → `birthStep` ×3 (or the composed
`spawnNextRound` on uncapped chains). Nothing is time-locked beyond the
cooldown itself: if nobody acts, the graveyard simply persists with redemption
open.

### Rounds survived

The factory keeps a per-wallet ledger: `survivedRounds` counts each round the
wallet came back to via a green deposit or a rolled-in share (once per round,
on the first such claim). It is the clout counter — surviving-and-returning
streaks grow it; exiting the graveyard or entering through the open phase
does not.

### Referral carry

Wallet-level direct referral edges survive round boundaries. A trader with no
recorded entry this round defaults to their previous round's referrer,
resolved to that wallet's first live position this round (tier 1 only; deeper
tiers ride this round's own recorded edges). The carried referrer must hold at
least the minimum referrer stake this round, or the carry lapses and the
unattributed share flows to the pot. A fresh recorded link always overrides
the carry.

### Auto-roll into the next IBCO (opt-out, November 2026)

Survival is not merely eligibility. When a successor launches, the dying
round's **idle capital rides into its IBCO by default**: every position still
staked and every unclaimed IBCO share is redeemed and rolled into the
successor's green tranche. Nobody sends a roll transaction — the rebirth
chain's existing driver does the work inside the `launchPooledBuy` it already
sends. Walking away is the explicit act.

**What rides.** The staked principal of every position (the locked PSP,
including the fee-bearing genesis position) and every unclaimed IBCO share
of the virtual genesis lock, from **both** tranches: green deposits and open
deposits alike. The destination is one: the successor's greenlist tranche,
whatever tranche the capital came from (ruled 2026-11-25: all surviving
positions auto-route to the next round's greenlist tranche for its IBCO).
Capital that left the round before the sweep does not: a position withdrawn
is PSP in its owner's wallet, a parked share exited is mixETH in its owner's
wallet.

**The exit window — detonation to the successor's launch.**

- `staker.withdraw(pepeId)` (and the grave-zap's `withdrawFor`): exactly as in
  any dead round — the principal PSP comes out instantly and sells fee-free
  on the flat curve. Survivor status is untouched: the greenlist froze at the
  freeze, and withdrawing afterwards never removes a wallet from it.
- `controller.exitParkedShare()` — the owner's unclaimed IBCO share,
  including capital that rolled into this round from the one before and was
  never claimed, redeems fee-free against the flat curve and pays out in
  mixETH with its accrued fees. Owner-only; no permissionless path can force
  an exit.
- `claimPredepositPSP` on the dying round is closed once its survivors froze
  (`RolledByDefault`): no NFT is minted into a greenlist that already froze.
  A share rides or exits, nothing else.

**The sweep.** At the successor's birth the factory designates it the dying
round's sole sweeper. Its `launchPooledBuy` calls `sweepRolledMix()`: the
whole locked PSP (`totalLocked`) is redeemed against the frozen curve
(`redeemBacking` — the flat payout per PSP never changes after death, so when
the sweep lands is value-neutral), together with the genesis position's
accrued fees, and lands in the successor as `rolledBootMix`. Two totals
freeze as the entitlement denominator: `rollPSP` (what was redeemed) and
`rollMix` (what it fetched). From then on `withdraw` reverts `RolledAway` on
that round — the principal now lives in the successor — while position-level
fee claims stay open as always.

**What each wallet owns.** `rolledEntitlement(wallet)` is
`(staked PSP + unclaimed parked share) × rollMix / rollPSP` — before the
sweep, the same share of the live projection `projectedRoll()`; after it, the
exact frozen amounts. Staked PSP moves with its NFT, so a sold position's
entitlement follows the buyer. On the successor, rolled capital is a
green-tranche deposit like any other: the share is
`greenPSPSnapshot × entitlement / (fresh green + rolled boot)`, claimed
lazily through the ordinary `claimPredepositPSP` exactly once, which counts
the `survivedRounds` ledger. The whole green tranche — rolled boot
and fresh green alike — pays the same genesis pot fee as every other
deposit and buys first, in the cheapest curve segment: the supply the full
boot's wave has minted at the green reserve (`sineGenesisPrefixPSP`); the
open tranche takes the segment above it. Rolled boot is uncapped (a
conversion, not a raise) and never counts toward `PREDEPOSIT_CAP` — the
cap and the launch trigger key off fresh deposits only. Rolled wallets
get capital, not membership: the greenlist is still exactly the frozen
survivor map.

**Roll-through.** Capital that rode into round N and was never claimed there
does not strand when round N dies: it is part of the wallet's parked share in
round N and rides the N→N+1 sweep the same way, or leaves through round N's
`exitParkedShare`. Doing nothing consumes no flag; the first claim consumes
the entitlement exactly once.

**What the interfaces show.** `projectedBoot()` is the displayed IBCO total —
fresh predeposit + carry bonus + the previous round's projection (equal to
`rolledBootMix` once swept); `greenPoolProjected()` is the green-tranche pool
likewise. A wallet sees its own `rolledEntitlement` as what will land in its
green share at launch, and the dying round's graveyard shows both exit doors
until the sweep, then where the capital went.

**Why opt-out.** Under opt-in, a position whose owner never sent the roll
command stayed in a dead round whose curve could no longer be bought from —
its capital sat in a graveyard nobody could put back to work. With opt-out
the default is the one that keeps capital working; the exit window is the
safety valve, and leaving costs exactly one transaction by whoever wants out.

### The change-of-mind window

Until the exact launch transaction, **every fresh IBCO participant can walk
away**: `controller.withdrawPredeposit(amount)` — any depositor, greenlisted
or not — takes deposits back in full (pre-launch there is no curve, so there
is nothing to pro-rate). Withdrawals burn the green leg first; all caps key
off current balances, so withdraw-and-redeposit cycles can never exceed what
a straight deposit could. The per-pepe art reservation stays. Rolled-in
capital walks away through the dying round's doors above, which close at the
same launch transaction. Nobody is trapped in the next round: rollover is
simply the default, and walking away is one transaction until the curve
launches.
