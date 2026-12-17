# positive sum pepes 🐸

a memecoin with a mechanical soul. **PSP** mints and burns along a deterministic bonding curve inside a [uniswap v4](https://v4.uniswap.org) hook — no standard LP positions; round settlement follows the detonation clock. the entire reserve sits in mixETH (an ETH yield token), so the pot earns from *outside* the game: your backing compounds whether the chart is green or not. the intended external yield source is production mixETH; the public-mint testnet token does not demonstrate that yield.

- **bonding curve market** — every buy climbs a preset price curve; every sell walks it back down. sells pay a toll that flows to stakers.
- **initial ibco, no whitelist** — round 1 opens one pool for everyone: 1,000 mixETH cap or a 7-day window, whichever comes first. every later round opens with a green tranche for the previous round's survivors, then a 500 mixETH open tranche.
- **stake & earn** — lock PSP and every curve fee flows to you pro-rata, in mixETH. unstaking vests in six steps over about 28 days; detonation opens every lock instantly, and a cooldown window follows for exits.
- **detonation clock** — a countdown capped at 69:04:20 arms at launch, and buys add 69 seconds per whole ticket unit at the current ticket price. at zero anyone can settle the round: the fee pot pays a last-ten-buyers ladder, the curve flattens, locks open. once the cooldown ends the survivor set is frozen and the next round is born.
- **survivors ride by default** — staked positions that stay through the cooldown roll into the next round's green tranche when it launches: their backing redeems on the flat curve and the mixETH re-enters as the survivor's share of the green tranche (the next round's first and cheapest buy). the pepe NFT stays with you as a husk that keeps its fee claims. exiting before the launch is the opt-out.
- **your pepe** — every stake hatches a fully on-chain generated pepe NFT: 8-axis DNA (expression / eyes / hat / eyewear / item / skin / iris / background), 100,000,000 combinations, rendered to SVG at view time from RLE stamps inside the contract. no IPFS, no servers.

## quickstart

```bash
forge build
bash scripts/check-audit.sh  # deterministic contract + frontend audit gates
```

## deploy to base sepolia

the release runner does everything in order: the audit gate, the factory +
round 1 deploy, the reinvestor pass, a wiring/bytecode/rules manifest with a
frontend env, and the release tests against the deployed bytecode on a local
fork. default is an isolated local rehearsal (no keys, no live writes):

```bash
cp example.env .env          # BASE_SEPOLIA_RPC_URL, timings, optional PSP_DEPLOY_ACCOUNT keystore
set -a; source .env; set +a
node scripts/deployment/base-sepolia.mjs --out out/releases/rehearsal
```

the live release needs the reviewed source committed and a named Foundry
keystore (`cast wallet import psp-testnet --interactive`):

```bash
node scripts/deployment/base-sepolia.mjs --broadcast --verify \
  --account psp-testnet --sender 0x… --out out/releases/live
```

results land in the run directory: `manifest.json`, `frontend.env`, receipts,
`build-info` and the sourcify verification. the plain `forge script` two-pass
flow (`script/DeployPSP.s.sol`, then `script/DeployReinvestor.s.sol` with the
real `PSP_FACTORY` / `PSP_ZAPIN`) still works for hand-driven runs, provided
the second pass gets the SAME `PSP_*` window knobs as the first; see the
script headers.

uses the canonical uniswap v4 PoolManager on base sepolia, a 1:1 testnet
mixETH with a free faucet, and env-tunable fast playtest timings. mainnet
Base, ETH sepolia and anvil modes are in the script header. full checklist +
gotchas: TODO-SEPOLIA.md.

## repo map

- `src/` — everything on-chain: `PSPFactory` (round lifecycle), `CurveHook` (the v4 hook) + `SineMath` (the tilted-sine curve), `RoundController` (deposits → launch → detonation), `PSPStaker` (locks, fees, pepe NFTs), `PSPReferralRegistry` (referral escrow), `PSPGraveZap` (one-tx post-detonation exit), `PepeDescriptor` + `PepeArtData` (on-chain art), `PSPZapIn`/`PSPZapOut` (single-tx ETH routers)
- `script/` — `DeployPSP.s.sol` (one-shot deploy), `DriveAnvil.s.sol` (local e2e driver), `gen_pepe_art.py` (trait files → contract art), `app.html` (the walk-away UI published on-chain via `factory.setHtml`)
- `studio/` — the browser trait studio where the pepe art was authored + compiled (byte-identical to the repo pipeline); try it: `python3 -m http.server` in `studio/dist`
- `test/` — unit / integration / invariant / adversarial suites, incl. curve round-trip fuzzing and multi-system attack tests
- `frontend/` — the dapp (react + viem + rainbowkit), renders art via on-chain `renderSVG` eth_calls

## license

MIT

Current approved rules and audit preparation: [audit readiness](docs/audit/READINESS.md).

## Current testnet release

Use the [playtest guide](docs/audit/TESTNET-PLAYTEST.md),
[current readiness packet](docs/audit/READINESS.md) and latest GATE-LOG entry.
The fee engine preserves accrued fees through vesting. The legacy yield keeper
is disabled; compounding uses the owner/operator-authorized staking UI. The
embedded testnet HTML is a read-only deployment record; wallet flows use the
React app. Frontend dependencies are installed from `frontend/package-lock.json`
with npm.
