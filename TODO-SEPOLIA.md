# TODO — Deploy Positive Sum Pepes on Sepolia

End-to-end checklist for shipping a playtest round of PSP. Work top to
bottom; every box is a verifiable step.

**2026-12-17 RC1 (scoopy: the initial IBCO needs no whitelist).** Round 1 is
ONE open pool: 1000 mixETH cap, 7-day window (`PSP_GENESIS_OPEN_SEC`, runner
default 604800), cap or window whichever is first. The greenlist is only the
previous round's surviving pepes: after a 1-day cooldown (`PSP_COOLDOWN_SEC`)
their capital rolls into the successor's green tranche (the first buy) unless
they exit; the successor's open tranche keeps its 500 cap and 1-day window
(`PSP_OPEN_SEC`), its green window 1 day (`PSP_GREEN_SEC`). `PSP_GREEN_CSV`
and `PSP_PREDEPOSIT_SEC` and the five old `PSP_SINE_*` shape knobs are
retired (the deploy script reverts, the runner throws).

**2026-11-25 RC1 (rules v4: survivor greenlist + opt-out auto-roll).** Same
runner, new round shape: GREEN window -> OPEN window -> launch, then
detonation -> COOLDOWN -> `staker.freezeSurvivors()` -> `reserveSpawn` +
`birthStep` x3. Knobs: `PSP_GREEN_SEC` / `PSP_OPEN_SEC` / `PSP_COOLDOWN_SEC`
(runner defaults 86400 each) / `PSP_VEST_SEC` / `PSP_DET_SEC` /
`PSP_WALLET_CAP_MIX`; `PSP_PREDEPOSIT_SEC` and the five old `PSP_SINE_*` shape
knobs are retired (the deploy script reverts on them). Surviving positions
ride into the successor's green tranche by default; exiting before the launch
is the opt-out. `example.env` is the template; the release test
`test/integration/BaseSepoliaRelease.t.sol` runs on the deployed bytecode.

**2026-09-07 FRESH BASE SEPOLIA RELEASE PREPARATION.** Use
[BASE-SEPOLIA-DEPLOY.md](docs/audit/BASE-SEPOLIA-DEPLOY.md) and
`node scripts/deployment/base-sepolia.mjs --dry-run`. That runbook supersedes
the historical commands and defaults below. The current profile (rc1) is a
7-day round-1 IBCO, then 1d green + 1d open predeposit windows, 28d vest, 1d
cooldown, a 10 mixETH
open-phase wallet cap and a 1000 mixETH global cap (the initial IBCO's whole
pool; a rebirth's open tranche caps at 500 beside its survivor green tranche). Predeposits accept positive
dust; active buys/tickets use 0.005 mixETH and +4:20.

The runner isolates receipts, verifies current code and wiring, deploys the
reinvestor from confirmed state, and generates frontend settings. Real writes
require `--broadcast` with a keystore/sender. Names remain a separate rollout.

**2026-11-25 RC1 AUDIT FIXES (three focused reports).** A-F1 confirmed by PoC
(`test/HuskTransferAfterSweep.t.sol`): after the launch sweep a husk transfer
moved the seller's stake into the buyer's wallet-keyed `rolledClaimed` ledger,
so a seller who had claimed could sell the husk and the buyer claimed again.
Fix: `_stakedByOwner` is frozen once `rolledSwept` — a post-sweep husk carries
fees only, the rolled entitlement stays with the wallet that held the stake at
the sweep. Plus a `survivorsFrozen` guard on `sweepRolledMix` (defense in
depth; the factory already gates birth on it) and stale packing/NatSpec
comments corrected (legacy `PREDEPOSIT_CAP_PER_WALLET` slot, `setOpenWindow`).
Byte budget: the guard pushed `StakerDeployer` to 24,014 (pin < 24,000), paid
with real shrinks, not the pin: `setRollSuccessor` is factory-only (the
controller branch had no caller) and the three strict fee payouts share
`_sendFees`; `StakerDeployer` 23,603, `PSPStaker` 21,546.
Frontend: rules-v4 rounds now use the IBCO `predeposits` ABI, the 1-wei
predeposit minimum, and the phase-aware green/open limits on the play page's
predeposit widget.

**2026-09-03 BASE SEPOLIA DEPLOY-READY (sigma-testnet).** Everything below is
prepared; the only manual step is filling `example.env` (→ `.env`):
1. `example.env` rewritten Base-Sepolia-first: `BASE_SEPOLIA_RPC_URL`,
   `PSP_PM=0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408` (canonical 84532 PM),
   Coinbase/Alchemy native-ETH faucet links, and the full VITE_ half incl.
   `VITE_MIX` / `VITE_FAUCET` (faucet UI is env-gated) and `VITE_REINVESTOR`.
2. **RETIRED knobs deleted from the env template**: `PSP_VOTE_SEC` (carpet
   governance is gone — the detonation clock replaced it, CLOCK-REDESIGN §4)
   and `PSP_CURVE` (sine-only since 77a528d4). Live knobs (rules v4, see the
   12-17 entry at the top): `PSP_GENESIS_OPEN_SEC` / `PSP_GREEN_SEC` /
   `PSP_OPEN_SEC` / `PSP_COOLDOWN_SEC` / `PSP_VEST_SEC` / `PSP_DET_SEC` /
   `PSP_WALLET_CAP_MIX` + `PSP_SINE_PL`; `PSP_GREEN_CSV`, `PSP_PREDEPOSIT_SEC`
   and the five old `PSP_SINE_*` shape overrides are retired.
3. `foundry.toml`: `[profile.base_sepolia]` + `base_sepolia` etherscan entry
   (Etherscan V2 — the one key verifies on 84532/Basescan).
4. `frontend/.env.basesepolia.example` added (84532 wiring already in
   `src/lib/config.ts`: Coinbase faucet link, TESTNET_ETH_FAUCET).
5. Deploy flow = `DeployPSP --slow` THEN `DeployReinvestor` with
   `PSP_FACTORY` + `PSP_ZAPIN` from the console (staged addresses are
   entropy-salted; sim ≠ broadcast). The checklist below still says ETH
   Sepolia + governance-era knobs in places — the 2026-08-28 CHAIN DECISION
   block and this note supersede those lines. Fork dry-run status: see the
   2026-09-03 GATE-LOG entry.

**2026-08-29 PLAYTEST WAVE 2 (scoopy's demo feedback, sepolia-fixes branch):**
1. UI max-selectors everywhere (swap pay box, predeposit commit, stake) —
   filled with EXACT balance strings (wadToExact), not the rounded display
2. stake-max greying FIXED: root cause was `(Number(bal)/1e18).toString()` —
   float string could round UP past the balance; exact formatter replaces it
3. Flat mode = one-way exit: CurveHook reverts BuyingDisabled on buys
   (+ getBuyOutput mirrors), UI locks the buy tab while flat
4. unstaking PSP cannot vote — hard exclusion (per-pepe weight 0 while a
   withdraw request is armed); canceling restores full power instantly
5. quorum denominator is LIVE (staker.totalVotableWeight, maintained O(1)):
   new stakes join the denominator AND can vote; unstaking leaves both —
   G-1 propose-time snapshot retired (accepted trade, documented in-code)
6. rebirth already existed (finalizeCarpet → spawnNextRound); added the UI
   views: factory.currentRound() / pspRoundToken(n) / roundPool(n) /
   roundInfo(n) — round 2 deploys as "Positive Sum Pepes 2"/"PSP2" from ITS
   predeposit phase with the carry seeded (test_Rebirth proves it all)
7. per-wallet predeposit cap = 5th packed timing slot, WHOLE mixETH units,
   0 = uncapped (mainnet/legacy tests unchanged); testnet deploy packs 10
   (PSP_WALLET_CAP_MIX, default 10) — per-BENEFICIARY on the public path,
   carry exempt
   (superseded 2026-11-25: that slot is the legacy `PREDEPOSIT_CAP_PER_WALLET`
   getter only; rules v3/v4 enforce `OPEN_PER_WALLET`, 10 mixETH on every
   factory-born round, `PSP_WALLET_CAP_MIX` is no longer forwarded)
8. voting is per-NFT: voteCarpetBomb(uint256[] pepeIds, bool) with per-pepe
   dedup (lastVotedPepeOn); UI gets a pepe selector (weight, unstaking, and
   voted states shown; default = all votable pepes)
Also: BBase warps to a realistic epoch (foundry ts=1 → epoch 0 collides
with the staker's lastPointEpoch==0 "never anchored" sentinel — totalWeight
read 0 in pure-genesis scenarios; the old quorum-vs-0 passed vacuously).

Timings cheat-sheet (HISTORICAL, pre-clock-redesign; superseded by the rules-v4
windows above): 2h predeposit offer · 1h unstake vest (6 × 10m decay epochs) ·
30m bomb vote · 3d flat exit (constant). The tunables named below are retired:
PSP_PREDEPOSIT_SEC / PSP_VEST_SEC / PSP_VOTE_SEC.

---

while testing a deployment version of this, I encountered something I REALLY DO NOT LIKE AND MUST BE ADDRESSED. Using the infinifi system for stake weights, you made it so trading fee distribution is delayed. this seriously degrades UX and sucks.

> **RESOLVED 2026-08-28 (same day, post-deploy).** Fees are no longer
> epoch-based: a single live `creditPerWeight` accumulator is advanced the
> instant fees arrive, and claims/`pendingFeesOf` settle in O(1) at real time —
> no epoch walk, no boundary wait. Static positions keep exact bucket-math
> splits (weights are frozen within an epoch); decayers claiming epochs late
> under-credit only (accepted precision trade). Fresh stakes still earn from
> the next epoch — the anti-sandwich property is untouched. See
> `test/unit/FeeImmediacy.t.sol` and `docs/VESTING-DESIGN.md`. Requires a
> fresh deploy (round 2) — the live round-1 contracts keep the old engine.

**2026-08-30 (II) DEATH NO LONGER ENDOWS — redemption is indefinite, fee slides, sine-only (scoopy, @ 77a528d4).**
Three directives, landed:
1. **PSP → reserveBacking forever**: finalizeCarpet no longer drains; the
   dead hook custodies unredeemed backing indefinitely, payable via the
   fee-free `hook.redeemBacking` (floor pro-rata, R/S invariant — payout
   per PSP frozen at death). Carry = only mixETH actually on the factory
   (donations); each generation boots from its OWN raise. UI: graveyard
   panel detects redeemable PSP across all dead rounds + one-click redeem.
2. **Sine-only**: DeployPSP always arms the tilted sine (genesis + every
   rebirth); PSP_CURVE selector retired; zone curves stashed
   (src/curves/CURVES-STASH.md).
3. **Sliding fee** (sine rounds): 10% pre-wave (R ≤ boot) → linear decay
   → 2.5% at the wave top → 2.5% above. Zone rounds keep flat 5%.
BONUS FIX (real pre-existing bug, surfaced by the redemption tests):
epoch-0 anchor collision in PSPStaker — `lastPointEpoch == 0` doubled as
the "never anchored" sentinel, so a first write at ts < epochSize left it
armed and the NEXT write re-anchored at weight 0 (wiping all staked
weight, orphaning fees, panicking flat withdraws). Explicit `anchored`
flag now. Suite 362/362.

**2026-08-30 STAGED SPAWN LANDED (sepolia-fixes @ dcea9a09 + e2e 91e8a353).**
The one-tx spawn lottery is gone: finalizeCarpet RESERVES (permissionless,
bounded mine, cheap-fail, no deposits exist), anyone BIRTHS (all create2s
from committed salts — zero variance). deployRound/spawnNextRound remain
as composed one-tx shims; UI + scripts unbroken (RoundDeployed still
fires at birth; new SpawnReserved event for "round n+1 reserved").
Suite 353/353. Measured legs: reserve 1.29M (2-zone) / 1.45M (34-zone);
birth 11.08M (2-zone) / 16,573,924 EXACT on-chain (34-zone, two
independent anvil runs — byte-identical); genesis 34-zone composed
21.44M. **This kills the "over-cap curves can never be reborn" note
below** — the 34-zone ladder's birth (16.57M) fits Sepolia's network
2^24 cap (not alchemy's ~15M provider cap) and is trivially at home on
Base Sepolia. Full-lifecycle receipts: `bash scripts/anvil-e2e.sh`
(deploy → governance kill → reserve → birth → round-2 alive, every tx
status-checked). Deploy-script gotcha found + fixed: staged addresses
are entropy-salted, so a forge script's sim state ≠ its broadcast —
round-dependent ctor args (reinvestor) now come from a second pass
(script/DeployReinvestor.s.sol) that reads the real chain. Round-2
deploy checklist unchanged EXCEPT: run DeployReinvestor after DeployPSP
(988k gas), and expect DeployPSP's console to no longer print round
addresses (read them from the factory post-broadcast).

**2026-08-28 CURVE NOTE (scoopy: "ensure the curve is still the staircase").**
Round 1 on-chain is the PSP_CURVE=4 two-zone S-curve, NOT the anchor-ladder
staircase (chain-verified: controller 0x1666…0903, P0=1e-4, exp k=2e-6 over
[0, 3.5M PSP] + log tail). Why: ETH Sepolia enforces a 2^24 = 16.78M per-tx
gas cap; measured deployRound floors are ~12.6M fixed + ~600k/zone + on-chain
mining luck — the 34-zone ladder needs 27.5M and no ladder variant beyond
~2 legs can ever fit. **Rebirth is single-tx (spawnNextRound), so over-cap
curves can never be reborn either.** Options shipped: PSP_CURVE=5 lean
10-zone ladder (17.5M — fits OP-stack chains only) and the finding that
**Base Sepolia (block limit 1.2B, no per-tx cap) runs the full 34-zone
staircase with 44x headroom — fork dry-run verified.**

**2026-08-28 CHAIN DECISION: testnet moves to Base Sepolia (scoopy).** Round
2 = PSP_CURVE=0 full staircase, PM 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408.
Full code-verified v4 periphery table recorded in script/DeployPSP.s.sol
(ReservesLens is NOT deployed on 84532 — 0 bytes on three RPCs). Frontend
wired for 84532 (baseSepolia chain, Coinbase faucet link; testnet deployers:
PSP_PM=0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408 PSP_CURVE=0).

**2026-08-28 TESTNET GOES mixETH-ONLY + FREE FAUCET (scoopy).** The zap
in/out feature broke selling PSP on testnet: the old faucet sold unbacked
mixETH (0.0001 ETH -> 100) while PSPZapOut.zapOut still called
redeemETH on the mock — which holds no Base Sepolia ETH — so every
sell-for-ETH reverted. Fixes (testnet branch only; mainnet keeps the ETH
zap legs against the real vault):
- SepoliaMixETH.mint(to, amount) is now PUBLIC and free — mixETH is pure
  playtest scrip, unlimited supply.
- MixETHFaucet is a stateless pass-through: drip(amount) mints free, no
  ETH, no inventory, nothing to drain (deploy script no longer seeds it).
- UI is mixETH-only everywhere: SwapCard buys via buyWithMix, sells via
  sellToMix, predeposit via approve+predeposit. The ETH zap paths
  (zapInBuy/zapOut/zapInPredeposit) are gone from the testnet UI; the
  pool itself was always mixETH<->PSP (BadPool guard). The native-ETH
  faucet link stays (Base Sepolia ETH is still needed for GAS).
- Playtest timings compressed: predeposit 24h->2h, unstake vest 2d->1h
  (6x10m epochs), bomb vote 1d->30m — new defaults in DeployPSP.s.sol,
  countdowns read from chain so the UI self-reflects.
- Round 2 deploy note: the previous deploy had a checksum bug in
  PM_ARB_SEPOLIA (lowercase f) — fixed; it never blocked Base Sepolia.

**2026-08-28 MAINNET VERDICT: no such wall exists there.** Mainnet has no
per-tx cap (a tx may consume the whole block) and the block limit is 60M
(verified via two independent RPCs). The full 34-zone staircase deployRound
(~27.5-29.5M incl. mining luck) is ~46-49% of a block — routine. Rebirth
fits identically; worst-case mining is bounded by the 4-candidate squat cap
(~11M) → absolute worst ~35.5M < 60M. Mainnet-fork dry-run ran deployRound +
on-chain UI green; it stopped only at router wiring because the throwaway
fork key held no real mixETH (fund the broadcaster for a real run). Also
fixed: PM_BASE was stale (0x498581fF…, no code on mainnet) — now the
canonical v4 PoolManager 0x000000000004444c5dc75cB358380D2e3dE08A90.

## 0) Prereqs (local machine)

- [ ] Foundry installed and current (`foundryup`)
- [ ] Repo synced: `git pull` on `sepolia` branch
- [ ] `forge build` — zero errors
- [ ] `make test` — full suite green (595+ tests)
- [ ] A **throwaway** deployer wallet (new key, testnet-only, no funds
      beyond what this deploy needs — never a mainnet key)
- [ ] Sepolia ETH in it: ≥ 0.5 ETH. Faucets:
      https://sepoliafaucet.com · https://www.alchemy.com/faucets/ethereum-sepolia
- [ ] A Sepolia RPC endpoint (Alchemy free tier is fine; publicnode
      works but is rate-limited)
- [ ] Etherscan API key (free, https://etherscan.io/myapikey) for
      source verification

## 1) Env setup

- [ ] `cp example.env .env`
- [ ] Fill in `PRIVATE_KEY` (the throwaway), `SEPOLIA_RPC_URL`,
      `ETHERSCAN_API_KEY`
- [ ] Leave the deploy flags as shipped:
      `PSP_TESTNET=1`, `PSP_PM=0xE03A1074c86CFeDd5C142C4F04F1a1536e203543`
      (canonical Uniswap v4 PoolManager on Sepolia), `PSP_CURVE=1`
      (glide) — or 2/3 if you want a different flavor
- [ ] Confirm `PSP_FORK` is EMPTY (never set for a real deploy)
- [ ] `source .env`

## 2) Fork dry-run — free, catches everything except gas

- [ ] Run the fork dry-run command from `example.env` §deploy flags
      (PSP_FORK=1 + PSP_TESTNET=1 + PSP_PM=… + `--fork-url`)
      with any throwaway key — must complete with
      `ONCHAIN EXECUTION COMPLETE & SUCCESSFUL`
- [ ] Note the console addresses (factory / round 1 / hook / zapIn /
      zapOut / TESTNET mixETH / faucet) — these are fork addresses,
      only the SHAPE matters here

## 3) Real deploy

- [ ] Fund check: `cast balance $DEPLOYER --rpc-url $SEPOLIA_RPC_URL`
      ≥ 0.5 ETH
- [ ] Deploy with serialized txs (avoids the nonce-race failures we hit
      on anvil — hook mining sends many txs in one script):

      forge script script/DeployPSP.s.sol \
        --rpc-url $SEPOLIA_RPC_URL \
        --private-key $PRIVATE_KEY \
        --broadcast --slow

- [ ] Let it run to completion — do NOT kill mid-broadcast (a partial
      broadcast can leave the factory alive but round 1 never landing)
- [ ] From the console output, record:
      - `factory:` ______________
      - `round 1 id:` (should be 1) ______________
      - `hook:` ______________
      - `zapIn:` ______________
      - `zapOut:` ______________
      - `TESTNET mixETH (1:1, no yield):` ______________
      - `TESTNET faucet (0.0001 ETH -> 100 mix):` ______________

## 4) On-chain verification (trust the chain, not the console)

- [ ] Round 1 registered:

      cast call $FACTORY "currentRoundId()" --rpc-url $SEPOLIA_RPC_URL
      # → 0x...01

- [ ] Hook + zones exist (curve data the chart needs):

      cast call $FACTORY "roundHook(uint256)" 1 --rpc-url $SEPOLIA_RPC_URL

- [ ] UI published on-chain: fetch `factory.html()` from any RPC —
      should return the app HTML with the factory address substituted
- [ ] Etherscan source verification:

      forge script script/DeployPSP.s.sol \
        --rpc-url $SEPOLIA_RPC_URL \
        --private-key $PRIVATE_KEY --verify --resume

- [ ] Skim the factory + hook on sepolia.etherscan.io (readable? no
      unexpected constructor args?)

## 5) Frontend

- [ ] `cd frontend && cp ../example.env .env.local` (VITE_* half only)
- [ ] Fill in:
      - `VITE_CHAIN_ID=11155111`
      - `VITE_RPC_URL=` browser-reachable Sepolia RPC
      - `VITE_FACTORY=`, `VITE_ZAP_IN=`, `VITE_ZAP_OUT=` from step 3
      - `VITE_MIX=` and `VITE_FAUCET=` from step 3 — **required**: the
        faucet card is env-gated and stays hidden without BOTH
- [ ] (Optional) own WalletConnect project id — `VITE_WC_PROJECT_ID`
      from https://cloud.walletconnect.com (a dev placeholder ships by
      default)
- [ ] `npm run build` — green
- [ ] Local smoke test against the real deployment: `npm run dev`,
      connect wallet, check trade page shows the live curve, faucet
      card visible, and a test drip works (0.0001 ETH → 100 mixETH)

## 6) Ship the UI

- [ ] Publish `frontend/dist` (here.now, Vercel/Netlify, wherever) —
      SPA routing on if the host needs it (`/trade`, `/stake` must
      deep-link)
- [ ] Verify the deployed URL on a fresh browser: wallet connect,
      curve renders with real zones, stake page rolls pepes from the
      on-chain renderer

## 7) Playtest kickoff

- [ ] Share the URL + these instructions for testers:
      - get Sepolia ETH (faucets above)
      - drip mixETH from the in-app faucet (0.0001 ETH → 100)
      - predeposit inside the 24h window → launch → trade/stake
- [ ] Watch round 1 state through the first predeposit window
      (`roundInfo(1)`, hook events on Etherscan)
- [ ] Debrief + tune: curve params (`PSP_CURVE`), timings
      (`_testnetTimings()`), faucet drip size — then redeploy fresh
      for round 2 playtests

## Known gotchas (from prior deploys)

- **Nonce races**: always `--slow` on real broadcasts; the script sends
  many txs (hook mining) and parallel sends have failed before.
- **Partial deploys**: if a broadcast dies midway, do NOT assume the
  factory is fine because it exists — always check `currentRoundId()`.
  Redeploy from scratch on a clean nonce rather than resuming blind.
- **Faucet gating**: no `VITE_MIX` + `VITE_FAUCET` = faucet card
  silently hidden in the UI.
- **`PSP_FORK`**: fork-dry-run ONLY. Setting it on a real deploy deals
  the broadcaster free ETH via `vm.deal` — which does nothing real, but
  signals you're on the wrong path.
