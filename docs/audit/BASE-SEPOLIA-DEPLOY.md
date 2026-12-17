# Fresh Base Sepolia deployment

Run from the repository root with Node 22, Foundry (`forge`, `cast`, `anvil`),
Python 3.11+, and the installed root/frontend dependencies. Chain ID is **84532**.
The runner pins the canonical PoolManager to
`0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408`.

The September 7 live release completed from `c724d124`. See
[the current playtest](TESTNET-PLAYTEST.md) for its addresses and verification.
Use this procedure for future releases. Actual results belong in `GATE-LOG.md`
and the run's output files.

## Profile and rehearsal

[example.env](../../example.env) contains the deployment settings. Preserve an
existing `.env` and review its values before exporting them into your shell:

```sh
cp -n example.env .env
# Edit .env locally.
set -a
source .env
set +a
node scripts/deployment/base-sepolia.mjs --dry-run
```

| Setting | Default |
|---|---|
| Initial IBCO window (`PSP_GENESIS_OPEN_SEC`) | 604,800 seconds, 7 days — round 1 is one open pool, no whitelist, capped at 1,000 mixETH; cap or window, whichever is first |
| Green predeposit window (`PSP_GREEN_SEC`) | 86,400 seconds, 24 hours (rebirths only: the previous round's survivors) |
| Open predeposit window (`PSP_OPEN_SEC`) | 86,400 seconds, 24 hours (rebirths; their open tranche caps at 500 mixETH) |
| Withdrawal vest (`PSP_VEST_SEC`) | 2,419,200 seconds, 28 days |
| Post-detonation cooldown (`PSP_COOLDOWN_SEC`) | 86,400 seconds, 24 hours |
| Detonation window (`PSP_DET_SEC`) | 248,660 seconds |
| Open-phase per-wallet cap | 10 mixETH (controller default; `PSP_WALLET_CAP_MIX` is packed but not forwarded) |
| Green-phase per-wallet cap | 500 mixETH / survivor count |
| Global predeposit cap | 1,000 mixETH |
| Minimum public predeposit | One wei, within the caps |
| Minimum active gross buy / ladder ticket | 0.005 mixETH |
| Time per complete purchase unit | 69 seconds |

Sine parameters also come from `example.env` (`PSP_SINE_PL`, wei per PSP at
launch). Timing fields use seconds and the sine price/reserve inputs use wei/WAD.
Round 1 has no whitelist and no green phase. `PSP_GREEN_CSV` is retired: the
deploy script reverts and the runner throws when it is set. Every later
round's greenlist is the previous round's frozen survivor map, no operator
action; surviving capital that is not exited during the 1-day cooldown rolls
into that green tranche (the first buy) at the successor's launch.
`PSP_DEPLOYER_CUT_TO` optionally sets the immutable fee recipient. Its default
is the broadcaster.

The default command, including when `--dry-run` is omitted, creates a disposable
local Anvil fork of Base Sepolia. It runs the audit gate, deploys the factory and
staged genesis locally, deploys the reinvestor in a second pass, inspects the
result, and runs the release lifecycle tests. The local node stops when the
runner exits. Rehearsal addresses and its loopback frontend env are temporary.

## Live release

Review and commit the release inputs before broadcasting. The runner rejects
dirty source, while excluding historical `broadcast/` records. Preserve unrelated
work rather than adding it to a release commit to satisfy this check.

Import a dedicated testnet wallet into an encrypted Foundry keystore and fund
its address with Base Sepolia ETH for gas. Keep its key out of env files:

```sh
cast wallet import psp-testnet --interactive
# Set PSP_DEPLOYER in .env to that wallet's address, then export it.
node scripts/deployment/base-sepolia.mjs --broadcast \
  --account psp-testnet --sender "$PSP_DEPLOYER" --verify
```

`--broadcast` is the explicit live switch. The runner uses the named keystore,
`--slow`, confirmed receipts, and separate broadcast records. It creates fresh
mixETH/faucet, deployers, descriptor, factory, round contracts and routers.
`DeployReinvestor.s.sol` then reads the completed round from the actual chain.
Factory-derived addresses take precedence over simulation predictions.

`--verify` submits public source/build inputs to Sourcify and requires creation
and runtime matches. It uses no explorer API key. The factory's embedded HTML
is the read-only deployment record from `script/testnet-status.html`. The current
keeper remains disabled.

## Accepted design calls and open items (Plamen rc1 audit)

Recorded here because the deployment checklist must carry them. Rulings are
scoopy's (2026-11-27/28); the 2026-12-17 pass re-decided the skipped lows with
a bias for simplicity and security. Report and PoCs:
`audits/2026-11-27-rc1-plamen-scan/`.

Accepted as design, no code change:

- **M-02** mixETH is a plain ERC-20 for the curve (nominal amounts, no
  fee-on-transfer). The deploy scripts now refuse a quote token whose
  `decimals()` is not 18 (L-13/L-16, deploy-time probe in
  `DeploymentSupport._validateFactory`).
- **M-03** the 10 % IBCO levy applies to rolled capital too; the opt-out is
  an exit before the successor's launch.
- **M-04** the ladder pot is a documented last-mover prize (FINAL-SPEC).
- **L-12** a full pool launches at once: the initial IBCO is "cap or window,
  whichever happens first" by ruling (2026-12-17); a withdrawal after the cap
  was reached simply reopens deposits until launch.
- **L-07** the roll opt-out lasts from detonation to the successor's launch
  (cooldown, then the successor's green and open windows). Production runs a
  one-day cooldown (`PSP_COOLDOWN_SEC` = 86400); the knob exists for soaks.
- **L-05** mixETH donated to the factory becomes unowned carry that boots the
  next round; donations are gifts.
- **L-06** fees that arrive while no stake has weight go to the next staker.
- **L-02, L-03, L-10** the zap helpers take a caller-supplied pool and the
  hook's attribution is router-supplied; operators are full-power grants. The
  shipped UI is mixETH-only and builds every swap itself.
- **L-17 to L-21** referral, names, event and stray-asset edge cases: ledger-
  bounded, no fund impact. (L-23's dead `seatMix` code is already gone.)

Open before mainnet (not testnet blockers):

- **L-14 / L-15** the ETH zap legs call `depositETH` / `redeemETH` on the
  quote token and the zap-out ETH leg has no ETH-denominated slippage. A
  production mixETH that lacks those functions needs an adapter (or the UI
  stays mixETH-only).
- **L-22** parked-share and rolled-entitlement views recurse through every
  previous round; claims stop working after roughly 510 consecutive rolled
  rounds. Needs a flattened entitlement stored at sweep time.

## Round transition (predeposit rules v4)

Every step below is permissionless and verified by the release test on the
deployed bytecode; the UI drives the same calls.

1. Detonation (`controller.detonate()`, give it 1,000,000 gas) opens the exit
   cooldown. Finished exits pay out; nothing rolls yet.
2. After `controller.cooldownEnd()`, call `staker.freezeSurvivors()`. This
   freezes the survivor map (the wallets still staked) and sizes the next
   greenlist: `GREEN_PER_WALLET` = 500 mixETH / survivor count. Earlier calls
   revert `CooldownLive`; `reserveSpawn` reverts until the freeze.
3. `factory.reserveSpawn(1)`, then `factory.birthStep()` three times with at
   least 12,000,000 gas each. Round N+1 is born with a green window whose
   greenlist is the frozen survivor map.
4. Survivors deposit in the green window with `controller.predepositGreen(
   amount, new bytes32[](0))` (empty proof); everyone else waits for the open
   window and uses `controller.predeposit(amount)` (10 mixETH per wallet).
5. `controller.launchPooledBuy()` after both windows. It sweeps the previous
   round's locked PSP into the new green tranche (`rolledBootMix`); survivors
   claim their share through `claimPredepositPSP()` on the new controller, once
   per wallet.

Opting out means exiting before step 5: `requestWithdraw` + `withdraw` on a
live position, or `exitParkedShare` on the parked genesis share. After the
sweep those calls revert (`RolledAway`) and the NFT is a husk: its fees stay
claimable forever, and transferring it carries fees only, never the rolled
claim, which stays with the wallet that held the stake at the sweep.

## Outputs and switching the UI

Each run writes a new `out/releases/base-sepolia-<mode>-<timestamp>/` directory.
`--out DIRECTORY` can select another fresh directory outside the repository or
inside an ignored path. Existing output directories are preserved.

- `plan.json`: revision, profile, network snapshot and rehearsal status.
- `broadcast/`, `core-receipts.json`, `reinvestor-receipts.json`: execution records.
- `build-info/`: compiler inputs for source verification.
- `cache/`: isolated Foundry compilation and script recovery cache.
- `anvil-state.json`: saved local rehearsal state for diagnosing failures.
- `manifest.json`: pinned addresses, code hashes, artifact matches, wiring,
  feature versions, rules and the confirmed factory creation block.
- `frontend.env`: separate settings for review. Live exports use public Base
  Sepolia RPCs and derive history's start block from the factory CREATE receipt.
- `audit.log`, `manifest.log`, `release-tests.log`: checks and failure details.
- `verification.json` and `verification.log`: live `--verify` results.
- `result.json`: written when the complete run succeeds.

The runner leaves active frontend env files in place. When ready to switch the
built preview, back up the current frontend settings, review the generated live
export, and copy it into the production override:

```sh
# Set PSP_RELEASE_DIR to the successful live run's directory.
cp "$PSP_RELEASE_DIR/frontend.env" frontend/.env.production.local
npm --prefix frontend run build
```

`npm run build` and `npm run dev` produce the one shell (the alt UI; the
original shell and the `VITE_ALT_UI` / `build:alt` switch were retired on
2026-12-17). No shell env is needed.

Review shell `VITE_*` overrides as they take precedence over env files. For Vite
dev mode, apply the same reviewed settings to `.env.local`. Reload the browser
after rebuilding. Old contracts, balances and NFTs remain at their old addresses.

The export leaves `VITE_WC_PROJECT_ID` empty, which enables injected browser
wallets. Add a real WalletConnect project ID to the frontend override to enable
remote/mobile wallet connections. Deployment credentials belong outside the
frontend env and bundle.

Naming has a separate Ethereum release and custody step. This export leaves
`VITE_NAME_REGISTRAR` empty. The remote name gate binds its PSP factory immutably,
so a fresh game factory requires a matching fresh gate and verifier configuration
before registration is enabled. Follow [NAMES.md](NAMES.md) for the gate,
registrar, parent custody and public verifier setup.

## Recovering an interrupted live run

Keep the failed run's receipts and read the factory's current round and reservation
phase from chain state. Running the fresh-release command again creates another
factory. Use the completion scripts when retaining the partial deployment.
Genesis reservation has an explicit 15-million-gas call allowance because its
block-dependent hook mining can differ from simulation. An unlucky block can
still exhaust the bounded search. In that case, keep the factory and retry its
unfinished reservation/completion in a later block.

After the factory, descriptor and sine configuration have landed:

- `CompleteGenesis.s.sol` completes only the unfinished genesis steps. It keeps
  an existing reservation and uses the factory's deployed timing profile.
- `CompleteBaseDeploy.s.sol` also fills missing HTML and router deployment steps.
  Supply confirmed `PSP_ZAPIN` and `PSP_ZAPOUT` addresses to reuse existing routers.
  Omitted router addresses cause new instances to be deployed.

Export `PSP_FACTORY` from its successful CREATE receipt and preserve recovery
receipts in a separate directory. Use the same testnet profile and owner wallet:

```sh
export PSP_TESTNET=true PSP_ANVIL=false PSP_FORK=false
export FOUNDRY_BROADCAST="$PSP_RELEASE_DIR/recovery-broadcast"
export FOUNDRY_CACHE_PATH="$PSP_RELEASE_DIR/recovery-cache"
forge script script/CompleteGenesis.s.sol:CompleteGenesis \
  --rpc-url "$BASE_SEPOLIA_RPC_URL" --chain 84532 \
  --account psp-testnet --sender "$PSP_DEPLOYER" --broadcast --slow \
  --gas-estimate-multiplier 110
```

Use `CompleteBaseDeploy.s.sol:CompleteBaseDeploy` in that command when HTML or
routers also need completion. Read the successful router receipts, then run
`DeployReinvestor.s.sol:DeployReinvestor` separately with `PSP_FACTORY`,
`PSP_ZAPIN`, and `PSP_ROUND=1` set from the completed deployment.

Re-export the original run's window knobs (`PSP_GENESIS_OPEN_SEC`,
`PSP_GREEN_SEC`, `PSP_OPEN_SEC`, `PSP_COOLDOWN_SEC`, `PSP_VEST_SEC`,
`PSP_DET_SEC`) before every recovery command: the round validation compares
the deployed windows against them and reverts on a mismatch. If DeployPSP
died before its setter calls, set the windows on the factory first
(`setGenesisOpenWindow`, `setOpenWindow`, `setCooldownWindow`) — the resume
path re-reserves with whatever the factory holds.

Once all required receipts have succeeded, regenerate the read-only manifest
and frontend export at new output paths:

```sh
export PSP_RPC_URL="$BASE_SEPOLIA_RPC_URL"
# Export PSP_FACTORY_CREATION_TX, PSP_ZAPIN, PSP_ZAPOUT, PSP_FAUCET and
# PSP_REINVESTOR from the successful original/recovery receipts.
node --experimental-strip-types frontend/scripts/deployment-manifest.mjs \
  "$PSP_FACTORY" "$PSP_RELEASE_DIR/recovered-manifest.json" \
  "$PSP_RELEASE_DIR/recovered-frontend.env"
```

Complete deployed-code lifecycle testing and source verification against these
recovered addresses before switching the frontend:

```sh
PSP_RELEASE_TESTNET=true PSP_RELEASE_FRESH=true forge test \
  --match-contract BaseSepoliaReleaseTest --fork-url "$BASE_SEPOLIA_RPC_URL" -vv
node frontend/scripts/verify-sourcify.mjs \
  "$PSP_RELEASE_DIR/recovered-manifest.json" "$PSP_RELEASE_DIR/build-info" \
  "$PSP_RELEASE_DIR/recovered-verification.json"
```

The fresh-feature canary requires untouched round-one predeposits. Its state
changes happen in Forge's local fork. If factory setup failed before
the descriptor or sine configuration landed, inspect that earlier step first.
The completion scripts require that configuration and preserve reserved births.

## September 8 window correction

Fresh source starts the predeposit window in the final wiring transaction,
rather than controller creation. Inspect `predepositStartTime` against the
confirmed `RoundDeployed` block timestamp after deployment. See
[the regression note](2026-09-08-predeposit-window.md).
