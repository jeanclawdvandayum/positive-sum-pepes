2026-08-26 00:05 +08 — forge test (Aug-24 state, pre-69px work): 611/611 PASS, 0 failed (69 suites). Clears 4-night gate-unknown. Aug-24 cached fuzz failure not reproducible.
2026-08-26 12:2x +08 — forge test (v5: 69px art, 24-slot palette, byte-pair RLE, migrated pins + new slot-width test): 612/612 PASS, 0 failed (69 suites). Descriptor 19/19 incl. re-pinned pixels + palette width + reachability.
2026-08-26 ~15:10 +08 — head editing shipped: head.txt (source of truth, byte-stable), compiler/referee/make_defaults carry it (ALL CHECKS PASSED, golden sha UNCHANGED 2f41f45a…9229 — no contract change, forge 612/612 carries over). Studio HEAD tab browser-verified: paint→preview→undo→compile-identical, zero JS errors. Live: fancy-comet-qdpg.here.now.
2026-08-27 ~00:40 +08 — scoopy studio pass v3 integrated (two zips, v2==v3 duplicate): 6 trait files + palettes + compiled .sol. Axes 8/9/8/8/8/7 -> 10 across the board (41->47 stamps + skins 8->10, irises 7->10). Repo regen BYTE-IDENTICAL to his compile after pinning 7 hand-set slot-19 mid-shadows in palettes.py (_extend now setdefault — hand-set wins). Golden sha 2f41f45a…9229 -> 73fff0a5…d364; referee ALL CHECKS PASSED (sha re-pinned in test_compiler + app-core badge + make_defaults). DESCRIPTOR CODEC v2: all axes 4 bits (old 3-bit expr/skin/iris would alias ids 8/9 -> wrong traits); COMBOS 25,804,800 -> 100,000,000; name tables rewritten (CRINGE/MEH/CROSSEYED/3D/Cyber/Cool shades/CIGAR/BONG/LOLLIPOP/JARHEAD/TOAD/SICK/Magenta/NeonGreen/Grey; HOMER->HOODIE; TATTOO/MUSTACHE/MAGNIFYING dropped — item/wear ids shifted, pre-launch so DNA impact moot). Item file order: JARHEAD=8, LOLLIPOP=9. Tests re-pinned from measured compose (23 edits): no-teeth invariant now exempts CRINGE id 8 (deliberate gritted teeth, human-approved); brows skin-deep #1A2E1E; bridge row 29 glint #D3EDCD; smirk band LIPSDARK; cigarette filter 44-47/ember 60-62; bong water #0055FF. Descriptor suite 19/19. ArtDump v5: 80 axis SVGs + 16 highlights + 16 randoms from real renderer. Contact sheet shipped to scoopy for eyeball verdict. Studio republished: fancy-comet-qdpg.here.now (verified serving new build). Frontend needs no change (fully on-chain driven; new bytecode picked up on next deploy).
2026-08-27 ~01:0x +08 — FULL SUITE after pass-v3 integration: 612/612 PASS, 0 failed (69 suites, incl. descriptor 19/19 re-pinned + ArtDump v5). Gate closed; commit follows.
2026-08-27 ~02:5x +08 [timestamp as-written last session; machine date was 2026-08-26] — SEPOLIA-READY: (1) PepeDescriptor was 24638B — 62 over EIP-170 after v3 art (forge test CANNOT see deploy size; only forge script's broadcast check catches it). Fixed: 80 trait names NUL-packed into bytes constant + BE-u16 offset table + slice getter (ABI wrappers kept, metadata byte-identical, descriptor 19/19 + ArtDump green). (2) PSP_FORK=1 vm.deal dry-run hook + [profile.sepolia] + etherscan wiring in foundry.toml. (3) example.env rewritten Sepolia-first (PK/RPC/Etherscan/PSP_TESTNET/PSP_PM/PSP_CURVE + VITE half + fork section). (4) FORK DRY-RUN VIA publicnode: full testnet path against canonical Sepolia v4 PM 0xE03A…3543 — SIMULATION COMPLETE, all addrs logged, 64M gas (~0.12 ETH). (5) Repo PUBLIC: github.com/jeanclawdvandayum/positive-sum-pepes = orphan public-main branch (228 files, real submodules, README); local full history on main + local-history. EXCLUDED from public: audits/, PoisonedAttribution PoC (A-1 OPEN HIGH — referral attribution poisoning via forged hookData, unfixed), HANDOFF/GATE-LOG, broadcast receipts, .herenow, node_modules, dist. Push flow: work on main → replay onto public-main for future pushes.
2026-08-26 21:3x +08 — A-1 FIXED (HIGH, audit 2026-08-23: referral attribution poisoning via forged hookData): attribution now binds ONLY via user-signed registry.record() (msg.sender). CurveHook hookData slims to 32-byte (trader) payout hint — lazy recordFor path deleted, forged 64-byte payloads are length-mismatched → ignored. Registry fully permissionless (recordFor/setRecorder/authorizedRecorders/owner/NotAuthorized/NotOwner/RecorderAuthorized/dead StakerUpdated deleted; ctor (staker,minStake); runtime 2,431B). Zaps drop referrerNftId param (zapInBuy/buyWithMix/zapOut/sellToMix — frontend never referenced it; 2026-08-19 always-carry-trader fix preserved). Factory setRecorder wiring deleted; HookDeployer.deployRegistry(staker,minStake). UX: binding order-insensitive (record any time; trades before record pay stakers — nothing consumed). GATES: forge 612/612 PASS (69 suites) incl. flipped PoC test_PoC_ForgedHookDataCannotStealAttribution (byte-identical attack replay: binds nothing, attacker earns 0, victim binds intended referrer post-attack) + Referral R1/R2/R6 rewritten to explicit record(); slither delta vs reverted baseline: 0 NEW detectors, −2 gone (reentrancy-events _payReferrals, immutable-states); EIP-170 all deployables legal (registry 2431B, HookDeployer 18715B, descriptor 22685B); Sepolia fork dry-run PSP_FORK=1 via cross-network Alchemy key: FULL PATH SIMULATION COMPLETE, 66.58M gas, exit 0 (changed registry ctor deploys clean). 62 zap callsites swept (paren-balanced codemod) + DriveAnvil.s.sol. A-1 regression UN-excluded from public repo (attack is dead; PoC file is now a hijack-blocked death proof). Replay → public-main follows this commit.
2026-08-26 22:0x +08 — BRANCH sepolia (Friday playtest kit, off main @45e6f63a; NOT on main): (1) src/testnet/SepoliaMixETH.sol — dumb 1:1 wrapper (hardcoded rate, no yield/no owner/no free faucet; ctor mints 10M to deployer; replaces MockMixETH in the PSP_TESTNET deploy path — the old mock had a FREE-UNLIMITED faucet() + yield knobs, wrong for a group playtest). (2) src/testnet/MixETHFaucet.sol — drip: 0.0001 ETH → 100 mixETH (multiples ok, sub-unit dust kept, TooLittle/FaucetEmpty reverts, no owner). (3) DeployPSP PSP_TESTNET path deploys both + seeds faucet with full 10M supply; timings lock 3d → 2d: packTimings(1d predeposit, 2d lock, +1d extend, 1d relock window, 1d vote). (4) test/testnet/SepoliaTestnet.t.sol 8/8: 1:1 wrap/unwrap, rate-never-moves (30d skip), exact drip rate, multiples+dust, TooLittle, FaucetEmpty w/ ETH refund, playtest-timing readback through a REAL factory round (1d/2d/+1d/1d/1d all five immutables). GATES: SepoliaTestnetTest 8/8; fork dry-run PSP_FORK=1 SIMULATION COMPLETE 66.16M gas (~0.143 ETH) with mix+faucet in the broadcast (EIP-170 CREATE check included); full suite pending → see next entry. Deploy for Friday FROM THIS BRANCH.
2026-08-29 53ce383b forge test 33/33 suites ok (Vesting 13/13 exact); sizes staker 10609/ctl 13576/reinv 4060/reg 2429B — EIP-170 legal; vite green
2026-08-27 17:31 +08 — SEPOLIA TIMINGS 2d VEST (scoopy): _testnetTimings 6h → 2d unstake vest (172800 % 6 = 0 → passes VestNotEpochal; decay = 6 × 8h epochs; predeposit 1d / vote 1d / flat exit 3d unchanged). Faucet verified spec-exact: MixETHFaucet DRIP_PRICE 1e14 / DRIP_AMOUNT 100e18 = 0.0001 ETH → 100 mixETH, deploy path seeds full 10M supply (SepoliaMixETH ctor → faucet). Docs synced: TODO-SEPOLIA cheat-sheet (retired lock/extend/relock → vest), VESTING-DESIGN epochs (testnet 2d → 8h; lazy genesis anchor wording), DeployPSP header. Frontend zero-change (epoch = vest/6n read on-chain, auto-adapts). GATES: forge build green; fork dry-run via publicnode PSP_FORK=1 full testnet path SIMULATION COMPLETE, 65.76M gas (~0.137 ETH), mix+faucet+factory+round1+hook+zaps+reinvestor all CREATE'd legal (ve-decay staker included). Pushed origin/sepolia (53ce383b + this).
2026-08-27 10:32 +08 [machine clock skew vs entry above; work order is append order] — SEPOLIA ONBOARDING (scoopy): (1) /predeposit page — countdown (startTime+PREDEPOSIT_DURATION), fill bar vs 500-mix cap, depositors + own-deposit tiles, mix (approve→predeposit) AND ETH (zapInPredeposit one-tx) paths, launchPooledBuy + claimPredepositPSP cards; Topbar nav link gated on open window, page reachable by URL post-launch for claims. (2) Faucets: FaucetButton full variant on-page (0.0001 ETH → 100 mix) + external sepolia-ETH PoW faucet link (sepolia-faucet.pk910.de) on chain 11155111. (3) Referrals: ReferralCard (staked-pepe picker → #/predeposit?ref=<id> copy-link, canReferNft ineligibility warning) + RefBanner visitor flow (?ref= capture → localStorage → URL strip; bind via registry.record(ref) when connected+unattributed+eligible; bound/quiet/dismiss states) on Predeposit + Trade; registry discovered on-chain via factory.referralRegistryOf(roundId). (4) Timing knobs env-driven IN SECONDS: PSP_PREDEPOSIT_SEC / PSP_VEST_SEC / PSP_VOTE_SEC (defaults 86400/172800/86400; vest % 6 == 0 documented) through _testnetTimings + example.env. Landing lifecycle copy de-hardcoded ("7d window" was wrong on testnet). GATES: forge build green; vite green 12.3s; knob-override fork dry-run (600/3600/120s) SIMULATION COMPLETE — env plumbing proven, not just defaults. Built by flash subagent (timed out at final wiring) — orchestrator finished App/Trade/Landing wiring + audited every seam (DepositInfo {uint256,bool} tuple match, fmtCountdown/parseAmountToWad existence, stakerAbi ERC721 entries, FaucetButton export).
2026-08-27 11:0x +08 — CARPET-VOTE FIXES (scoopy Sepolia findings): (1) QUORUM = STAKED PSP — _quorumDenominator()'s NK24 supply floor (max(stakedWeight, totalSupplyPSP)) retired; lockedAtPropose now snapshots staker.totalWeight() alone. The floor made quorum unreachable whenever staked was a minority of supply — frozen carpet governance on testnet. Thin-lock counter-forces (documented in-code): execution only after the FULL vote window (honest stakers counter-vote) + the bomber's own locked value is damaged proportionally by the flatten. (2) VOTES EVALUATED LIVE — voteCarpetBomb reads voteWeight(msg.sender, block.timestamp) instead of proposeTime (finding-29/M-1 sit-out rule superseded): stakes made after a proposal count; new lockers can defend/oppose an active bomb. Quorum stays anchored to the propose-time snapshot (G-1), so late locks widen participation without diluting it. (3) PSPStaker.voteWeight rewritten as a governance-only view: full power from the CREATION epoch (fee engine still epoch-gates for exact splits), decay mirrors the engine step-for-step (5/6→0), actionTime guard is existence-only (actionTime > at). CarpetBombCard copy synced ("quorum measured against total staked PSP at proposal time"; stale 3-day-window text dropped). GATES: new B8_CarpetVote 4/4 (quorum-vs-staked with supply>staked precondition + denominator equality pin; post-propose SAME-EPOCH stake votes at exact full power; fresh-stake same-epoch propose; decay 5/6→3/6→0 exact) — first run caught my own `actionTime >= at` guard eating same-block stakes (flipped to >), second "failure" was the via-ir CSE warp bug AGAIN, now on repeated SUBEXPRESSIONS (ts/E shared between two warp expressions — second warp one epoch short); t0-anchored absolute warps fixed it, LESSONS + evm-cortex finding 58 broadened. Full forge 34/34 suites 277/277 PASS; vite green 8.4s; sizes ctl 13442 (−134) / staker 10717 (+108) EIP-170 legal. NOTE: an earlier jq size read printed 29.5KB — deployedBytecode in artifacts is an OBJECT (.object holds the hex); measure with .deployedBytecode.object.
2026-08-29 ~02:0x +08 — PLAYTEST WAVE 2 (sepolia-fixes branch, on top of scoopy's 8038c017): (1) flat buys DEAD — CurveHook._handleBuy reverts BuyingDisabled in Flat (view mirrors; _handleFlatBuy deleted). (2) per-NFT voting: voteCarpetBomb(uint256[] pepeIds, bool), per-pepe dedup lastVotedPepeOn, ownerOf-checked; unstaking pepes hard-excluded (pepeVoteWeight=0 while requestEpoch≠0), cancel restores instantly. (3) LIVE quorum: staker.totalVotable (incremental Σ of request-free principals, genesis included) replaces the G-1 lockedAtPropose snapshot at execute AND at the failed-proposal replace check — mid-vote stakes widen the denominator AND can vote (trade accepted in-code). (4) per-wallet predeposit cap = 5th packed timing slot, whole-mix units, 0=uncapped (mainnet + all legacy tests unchanged); testnet packs 10 (PSP_WALLET_CAP_MIX). (5) factory UI views: currentRound/pspRoundToken/roundPool/roundInfo; rebirth loop already existed (test_Rebirth proves round 2 = "PSP2" from ITS predeposit with carry). (6) Frontend: exact max-fill (wadToExact — the stake-max grey-out was Number(bal)/1e18 float rounding UP), max chips on swap/predeposit/stake, buy tab locked in flat, CarpetBombCard rewritten (pepe selector + live denominator + per-pepe voted/unstaking states), per-wallet cap display. GATES: forge 306/306 (38 suites) — B8 rewritten to new semantics 8/8, PlaytestFixes2 6/6 (cap + views + rebirth), Vesting 13/13 (VoteWeightSnapshot re-pinned to hard-exclusion + cancel-restore), B1e re-pinned to pre-fee integral via CurveMath (getSellOutput went post-fee in 8038c017 — test had drifted). EIP-170: factory 15134 / ctl 14093 / staker 10017 / hook 12153. vite+tsc green. NOTE: BBase now warps to epoch 1000 (foundry ts=1 = epoch 0 collides with lastPointEpoch==0 sentinel → totalWeight()=0 in pure-genesis rounds; the OLD quorum-vs-0 passed vacuously — surfaced by totalVotableWeight asserts, not a new bug).

2026-09-03 — BASE SEPOLIA DEPLOY-READY (sigma-testnet, prep for scoopy deploy): example.env rewritten 84532-first — BASE_SEPOLIA_RPC_URL (alchemy/publicnode/sepolia.base.org), PSP_PM=0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408 (canonical Base Sepolia v4 PM), Coinbase+Alchemy native-ETH faucet links, PSP_DEPLOYER_CUT_TO doc line, full VITE_ half incl. VITE_MIX/VITE_FAUCET (env-gated faucet UI) + VITE_REINVESTOR; RETIRED knobs deleted from the template: PSP_VOTE_SEC (governance dead — detonation clock replaced it) and PSP_CURVE (sine-only since 77a528d4; live knobs PSP_PREDEPOSIT_SEC/PSP_VEST_SEC/PSP_WALLET_CAP_MIX, fast-playtest defaults 2h/1h/10). foundry.toml: +[profile.base_sepolia], +base_sepolia etherscan entry (Etherscan V2 one-key, chain=84532), dropped unknown verify=false profile keys; FIXED pre-existing phantom-profile bug: [profile.invariant] was a NEW profile, not [profile.default.invariant] — the documented 64×32 + fail_on_revert=true silently never applied (foundry warned "unknown config for profile invariant" on every invocation); now correctly nested and LIVE. Makefile: test-v4/test-destroy targets removed (their suites no longer exist). frontend/.env.basesepolia.example added (84532; Coinbase faucet link already in config.ts). README quickstart → Base Sepolia + required DeployReinvestor second pass. GATES: forge config parses warning-free; no-governance grep gate CLEAN; FORK DRY-RUN via https://sepolia.base.org, chain 84532, PSP_FORK=1 PSP_TESTNET=1 PSP_PM=0x05E73354…: FULL TESTNET PATH SIMULATION COMPLETE — 73,089,541 gas, ~0.000804 ETH @ 0.011 gwei (factory 0xc5ddf67e… simulated; sim addresses are entropy-salted fiction, chain receipts only after broadcast); invariants 5/5 under the NOW-APPLIED fail_on_revert=true; full suite 362/362 PASS (46 suites). Remaining manual step: fill example.env (PRIVATE_KEY, BASE_SEPOLIA_RPC_URL, ETHERSCAN_API_KEY).

2026-09-03 — BASE SEPOLIA DEPLOY BLOCKED AT GENESIS (sigma-testnet): DeployPSP broadcast landed 9/13 legs (mix 0x1FBe93FE…, faucet 0xF3ceB0FD…, factory 0xb46130fc…, descriptor+sine wired; zapIn/zapOut from console are SIM FICTION — never broadcast). Genesis deployRound CANNOT FIT: fork-sim consumes 21.04M gas (trace-verified success), real txs revert at ~16.35-16.49M — the hook salt-mine bound (131,072 iters × ~33 gas + ~12M constant) — and Base Sepolia enforces a ~16.78M (2^24) per-tx cap at the OPERATOR level (probe: 16M ACCEPTED, 20M rejected on both alchemy and sepolia.base.org; 15M rejected transiently). Even the luckiest mine draw cannot fit. TODO-SEPOLIA's "16.57M fits" measurement (dcea9a09 era) PRE-DATES the clock redesign (2985a957/10020d75, 2026-09-01) which grew CurveHook creation code ~23.3KB — post-redesign genesis is a regression past the cap. 5 attempts total (3 mined-reverts ~0.00018 ETH each, 2 send-rejections); state rolled back clean each time; currentRoundId still 0. Completion tooling shipped for when this unblocks: script/CompleteBaseDeploy.s.sol (idempotent: skips round if live, publishes UI, deploys zaps), script/PrintBirthCalldata.s.sol (raw calldata for explicit-gas cast send). UNBLOCK OPTIONS: (a) split genesis reserve/birth in PSPFactory (staged spawn for round 0 — reserve is cheap, birth must still fit 16.78M — needs measuring, may also be over), (b) slim CurveHook creation code back under the pre-redesign envelope, (c) deploy to Base MAINNET (no per-tx cap) — not a testnet action. NOT FIXED BY: RPC choice, --slow, gas-limit tuning, retries (entropy re-roll) — 3 independent real blocks all exhausted the mine bound.

2026-09-03 — GAS-CAP FIX SHIPPED + BASE SEPOLIA DEPLOYED (sigma-testnet): PSPFactory genesis split into multi-tx staged flow — reserveGenesis(RoundParams) owner-only commits gameCurve + entropy-salted addresses ( SpawnReservation now carries name/symbol/phase; getter helpers reservationActive()/reservationPhase()); birthStep() permissionless executes the NEXT unfinished phase: 1 CONTRACTS (token + controller + staker-in-ctor ≈7.96M) · 2 PERIPHERY (registry + hook ≈7.97M) · 3 WIRE (contextHash re-check fail-closed + wiring + sine arm + pool init ≈0.53M). Composed paths preserved: deployRound/spawnNextRound unchanged semantics for uncapped chains; birthRound() = composed loop over birthStep. RoundController.detonate() now TOLERATES a failed spawn leg (FactorySpawnFailed error retired — C3_Lifecycle updated to the new semantics): on capped chains detonate still flattens/freezes/opens locks/marks destroyed and emits Detonated(nextRound=0); anyone finishes via reserveSpawn + 3× birthStep. DeployPSP switched to staged genesis (reserveGenesis + 3 birthStep broadcast segments); CompleteBaseDeploy updated likewise; PrintBirthCalldata.s.sol deleted (obsolete). GATES: forge 369/369 PASS (47 suites, incl. 7 new test/unit/StagedGenesis.t.sol: full flow, permissionless legs, gas bounds, guards, stale-context fail-closed ×2, split rebirth w/ carry, composed compat); no-governance gate clean; FORK DRY-RUN on real Base Sepolia state: reserveGenesis 4.52M · birthStep 7.96M/7.97M/0.53M · setHtml 10.37M — ALL under the ≈16.78M operator cap with ≥8.8M headroom. REAL DEPLOY LANDED (Base Sepolia 84532, ONCHAIN EXECUTION COMPLETE & SUCCESSFUL): factory 0x8CD05a831fA7505C24eeb8eDC410283d9042aaF5 · mixETH 0x9FA57CCF074dA42B9FC8dd3c44bB44ec018d1aBa (free public mint) · faucet 0xF9eD09f7117098759bbC9d78296E7b08a4B4C532 · zapIn 0x8A2d2dAbC8c506c1447c7145a22fF45481b02002 · zapOut 0x00f5EF7045bFbE0A1BEFf326a7Ef3B0699D8Ed9E · reinvestor 0x5D82381aEA8431e0B8c6fa0bAE0F2F42cA6Be6D2 (second pass) · round 1 LIVE: token 0xc0E2efA7062FA68D4F35c0C14aB84Fd978f3bae2 · controller 0xa1b5345BEdA4A1484aD25cc90831c9AE854391d3 · hook 0x18e5dc1A9E225810C08e04cE9F94731E052ceA88 · staker 0x8B3aD041bE10141099FD07dEE4546dF30D184377 · registry 0xf01182D5B5Ec194fb59605fe4800145F265BDEf1 · timings 2h predeposit / 1h vest / 10-mix wallet cap · on-chain UI 15,766 bytes via factory.html(). Frontend built from the artifact addresses (frontend/.env.local) and serving locally at http://127.0.0.1:4173 (vite preview). NOTE: sources NOT verified on Basescan (deployer opted out). Chain-level note for future rounds: on Base Sepolia, detonate()'s composed spawn leg may exceed the cap — it now degrades gracefully (nextRound=0; finish with reserveSpawn + 3× birthStep).

2026-09-03 (II) — PLAYTEST FIX ROUND + REDEPLOY III (Base Sepolia, uncapped, 2h clock): three playtest reports triaged. (1) "genesis pepe nothing staked / no flows" = UI ABI BUG: lib/abi.ts declared a phantom 6th `actionTime` output on positions() (the field died with governance in the clock redesign) — decode failed, the stake page dropped every position. On-chain was healthy (deployer pepe held the full stake + 28.98 mix pending at inspection). ABI fixed to the real 5 outputs; rebuilt. (2) "only one ladder slot per multi-PSP buy" = SEMANTIC CHANGE (scoopy): ladder seats are now per WHOLE PSP bought (min(wholePSP, 10) — board is 10 wide, overflow evicts it anyway; fractional remainders earn nothing; per-seat amounts = buy/wholePSP). (3) "timer over 72h" = fixed 72h DET_WINDOW + a curve minting millions of whole PSP per buy re-capped the clock to its ceiling on EVERY trade — the countdown never moved. DET_WINDOW is now TUNABLE: timing pack is 4x64-bit ([0] predeposit, [1] vest, [2] det window seconds, [3] wallet cap; cap slot moved 170→192) — hook decodes slot [2] at construction, 0 = 72h default; PSP_DET_SEC env knob (testnet default 2h). PLUS: genesis pooled buy now routes a 10% pre-wave fee INTO THE LADDER POT (GENESIS_POT_FEE_BPS; hook.creditGenesisPot folded into initializeCurve's 3rd arg for EIP-170 bytes; boot 90% seeds the curve; initialPSP computed post-fee). CHART FIX: useRound's live price fell back to the LEGACY ZONE getMarginalPrice on any sine-load hiccup — on sine rounds that number is ~11,000x the wave price and dragged the you-are-here marker off-scale; the zone view is REMOVED from the hook, live price now reads sinePriceAt(reserve) directly. UI: clock panel shows the REAL pot (potBalance) with a separate curve-reserves line; you-are-here marker rides sinePriceAt. GATES: forge 374/375 — the 1 failure is test_B4a_buyBoundedByIntegral_fuzz, a PRE-EXISTING latent CurveMath shave-loop edge (verified failing on the untouched pre-change tree via git stash; persisted counterexample: P0=1.745e14, in=2.593e12, supply=3.92e14 → +1.14% over the +20bps bound) — NOT from this round's changes; flagged for a numerics pass. EIP-170: HookInitCode back under the 500B margin after the additions. no-governance gate clean. REDEPLOY III LANDED (Base Sepolia, ONCHAIN EXECUTION COMPLETE & SUCCESSFUL): factory 0x01B4A9de95f1D83d8059161BC2b67FD45De1EEa9 · mixETH 0xE863fBB04AB1cBc4eC1095153AbB7F6C51bbc5b0 · faucet 0xa503D1fCa6c607c1C10ab995D4ff7508Ce207448 · zapIn 0x40851c37A32dA513f06ebee63e62c7FdF7867ce7 · zapOut 0x10CefA92a691B6587539bDF7F54614FC4EaEFAAd · reinvestor 0x6cBE065C48d94eF9da440ae5FA7915535D84149b · round 1: PREDEPOSIT mode, detWindow=7200s (2h) VERIFIED on-chain, PREDEPOSIT_CAP_PER_WALLET=0 (uncapped) VERIFIED. UI rebuilt from the artifact addresses, serving http://127.0.0.1:4173 (hard-refresh — bundle hash changed).

2026-09-03 (IV) — UI PLAYTEST-FIX ROUND (frontend only, no contract changes): (1) CHART FIXED — lib/sine.ts rewritten for the indefinite sine: the old sampler read the retired 12-field sineCurve getter + getSineCheckpoints (both gone) → loadSineCurve always failed → sine: null → the chart fell back to the STASHED ZONE curve shape ("looks like the old curves") and the you-are-here marker never drew ("no trades yet" after trades). New sampler: reads the 11-field getter, samples sinePriceAt over ~110 points across [0, target + one wavelength], landmarks at boot + every wave seam + the target tread; supply via trapezoid ∫dR/P anchored q0 at boot. abi.ts sineCurve getter updated to the 11-field shape, getSineCheckpoints dropped. (2) "NO TRADES YET" GATE FIXED — hasTrades was tape.count > 0 and the getLogs lane was returning zero rows on the public RPC; now ALSO true when ticketCount > 0 (useLadderBoard reads hook.ticketCount per poll — buys and the chart can never disagree again). (3) LADDER SEAT LABELS — per-whole-PSP seats put ~10 near-identical rows per buy and the old React key (addr-pspWad-ts) COLLIDED across seats minted in the same tx+second (duplicate keys → React rendered repeated/garbled rows, the "1,2,3,…,7,8,9,7,8,9…" sequence). Keys now unique per seat index; each row labels its ABSOLUTE ticket number (ticketCount − depth) instead of a repeating #rank, so multi-seat buys read as the distinct tickets they are. (4) FEES "EARNED THIS ROUND" MADE HONEST — FeeAccumulator's extrapolated drip (windowed rate × capped elapsed) ticked ABOVE the chain's real pending, so a claim paid less than the number on screen; the counter now shows the LAST REAL pendingFeesOf reading and moves only when the chain moves (claims reset it; no invented liveness). The multiclaim button and the counter now read the same Σ pendingFeesOf source. (5) "AVERAGE FEE" ADDED — the trade page shows the sliding sine fee at the live reserve (trade fee: X.XX% — 10% pre-wave → 2.5% past the target), read from swapFeeBps in the 4s lane; split breakdown in the tooltip. ALSO: useRound dropped the dead getMarginalPrice read (zone view removed from the hook); example.env documents PSP_DET_SEC. GATES: pnpm build green (tsc + vite); bundle verified: deploy-IV factory address present, sinePriceAt + swapFeeBps present, getSineCheckpoints/actionTime absent; preview serving http://127.0.0.1:4173. Forge suite state carried from (II): 374/375 (B4a pre-existing documented).

2026-09-03 (V) — DETONATE-BUTTON MISWIRING FIXED + REDEPLOY TRIGGERED: the play page's DetonateButton called detonate() on the HOOK (0xb03f…aa88) — the function lives on the CONTROLLER (0x69cab9…AEa19); the hook has no such function → the tx burned 22,531 gas reverting at entry (tx 0x368fee…e6ac). Root cause: hookAbi carried a stale detonate() entry and DetonateButton wired round.hook. FIXES: DetonateButton → round.controller + controllerAbi; controllerAbi rebuilt (detonate + Detonated event added; the retired governance surface — proposeCarpetBomb/voteCarpetBomb/carpetBomb/finalizeCarpet/getCarpetBombState/currentProposal/lastVotedPepeOn/VOTE_DURATION/FLAT_EXIT_WINDOW/QUORUM_BIPS/MAJORITY_BIPS + the three governance events — dropped from the ABI; CarpetBombCard.tsx deleted, no consumers); hookAbi detonate entry removed. ALSO in this round: lib/sine.ts rewritten for the indefinite sine (the old sampler read the retired getter + checkpoints → sine: null → the chart fell back to the stashed zone curve and "no trades yet" persisted after trades); hasTrades now ALSO rides hook.ticketCount (the getLogs tape was returning zero rows on public RPC); ladder seat keys made unique per seat index and rows label their ABSOLUTE ticket number (ticketCount − depth) — per-whole-PSP seats had collided the old addr-amount-ts React keys into duplicates; FeeAccumulator made HONEST (the extrapolated drip ticked above real pending — a claim paid less than on screen; now shows the last real pendingFeesOf reading, moves only when the chain moves); "trade fee: X.XX%" line added under the chart (sliding sine fee, live from swapFeeBps). GATES: pnpm build green; bundle verified (deploy-IV factory ✓ sinePriceAt ✓ swapFeeBps ✓ getSineCheckpoints gone ✓ actionTime gone ✓ hook-detonate gone ✓); live replay CONFIRMS detonate() SUCCEEDS on the controller (clock past zero, mode Active). CONTROLLER DETONATION PENDING — awaiting scoopy's re-click on the refreshed UI.

2026-09-03 (VI) — LADDER BOARD STABILITY + UI POLISH: useLadderBoard rewritten with stale-while-revalidate (a failed seat read now keeps the previous data instead of flashing empty; the board never goes blank between polls). useSeatPepes rewritten with a module-level address-keyed DNA cache — pepe avatars are keyed by buyer ADDRESS (stable across board shifts), not seat index (which shifted and put the wrong pepe on the wrong row). PotBoard seat keys now include the seat index to guarantee uniqueness. ALSO: DetonateButton gas hardcoded at 14M (Base Sepolia's operator cap is ≈16.78M and the wallet's default estimate exceeded it — the user had to manually lower gas to get the detonate through). SpawnRoundPanel mounted on the play page (post-detonation): fires reserveSpawn + birthRound as two under-cap txs for the permissionless rebirth. PostRound moved off the play page to the Graveyard route (#/graveyard) with a nav link — the play page now redirects there post-detonation. GATES: forge 367/367 (50 suites); pnpm build green; preview serving.

2026-09-03 (VII) — INDEFINITE SINE LAUNCHED ON BASE SEPOLIA (deploy V): the most critical fix was the lnArg cap — MAX_EXP_ARG (1.353e38 = 135.3 real) was mistakenly applied to ln(pTarget/B) = ln(600) = 6.4 (a LOG RATIO, not an EXP argument), which rejected the entire 600× design trend. The cap was removed (lnWad handles any positive input). Deploy V: factory 0x190B91d6… · round 1 Predeposit · detWindow 7200 (2h) · wallet cap 0 (uncapped) · genesis birthSteps completed via CompleteGenesis.s.sol after the deploy script's broadcast stopped at 9/16 (the reserveGenesis struct call was too complex for the cast encoder — completed manually via a dedicated script). All UI reads verified: p(10k) = 0.06 ✓ detWindow = 7200 ✓ walletCap = 0 ✓. Deployed addresses: mixETH 0x3D550C46… · faucet 0xb691f2A1… · zapIn 0xb96B52A8… · zapOut 0xfca5Ca43… · reinvestor not yet deployed for this factory. UI serving at 4173 with deploy-V addresses.


## 2026-09-05 — mixETH ladder units and audit hardening (testnet scope)

User-approved rules: minimum gross buy/public predeposit 0.005 mixETH; one
ladder ticket and 260 seconds (4m20s) per whole purchase unit, with the existing
clock cap. Only the last ten units remain seated. No deployment or broadcast
was performed by this work; pre-existing dirty work and deployment artifacts
were preserved. Existing contracts require a fresh deployment to receive fixes.

Final verified gates on the working tree:

- `forge test --no-match-path 'test/integration/*'`: **384 passed, 0 failed,
  0 skipped, 53 suites**. solc 0.8.26 / Cancun / via-IR / optimizer 200;
  Foundry 1.5.1. Stateful real-V4 handler: **64 runs / 2,048 calls / 0 reverts**.
- Added independent Decimal/Simpson vectors and curve inverse / roundtrip /
  wave and cell boundary properties, real V4 two-round settlement/rebirth,
  donation/empty-ladder cases, reinvest authorization/batches, exact initcode
  shard identity, fee-dust conservation and unauthorized top-up theft/forfeit pins.
- `python3 scripts/sine_oracle.py --check`: independent 90-vector artifact matches.
- Governance grep: pass. Frontend ABI gate: **102 functions/events**, including
  decoded event field names and exact PoolKey encoding. Frontend: **9 tests pass**;
  `tsc -b` and Vite production build pass (existing large-chunk/dependency warnings).
- Runtime/initcode sizes: CurveHook **22,961 / 24,547** bytes; PSPFactory
  **20,324 / 27,266**; HookDeployer **2,183 / 28,174**; HookInitCode **876 / 25,864**.
  All **32 production artifacts** pass the size gate. Experimental
  VectorPepeDescriptor remains excluded and nondeployable at 181,095 runtime bytes.
  Constructor arguments still require deployment-level size checks.
- Fresh production-only Slither snapshot: **233 findings** (9 High / 48 Medium /
  65 Low / 109 Informational / 2 Optimization), inventoried and triaged in
  `docs/audit/STATIC-ANALYSIS.md`; this is not a clean static-analysis certification.
- `git diff --check`: pass. Authenticated mainnet fork check previously returned
  HTTP 401 and is deferred per the user's instruction to stay on testnet.

Audit packet: `docs/audit/READINESS.md`. Notable source fixes include conservative
sine inversion and continuous wave endpoints, bounded legacy over-mint fallback,
ceil-budgeted staker fee credits (AUD-12), paying NFT owners rather than donors
on permissionless top-ups and protecting against forced forfeiture (AUD-13),
reinvestor authorization/reentrancy, capped-gas detonation, immutable initcode
shards, confirmed transaction handling, old-round enumeration/claims, and deployed
rule compatibility checks. Human review and a fresh verified testnet deployment
remain required before treating the updated application as a released build.

## 2026-09-05 — approved testnet readiness follow-up

- Earned staking fees now survive vesting and failed payouts; genesis claims
  preserve remaining owners' credit. Sparse fee-epoch index, fractional carry,
  explicit epoch-zero withdrawal flag, shared reentrancy guard, bounded global
  catch-up, mature cancellation and early-flat schedule cleanup have regressions.
- Supported custom sine inputs are bounded; zero derived slope/growth/supply is
  rejected. Existing defaults and the 90-vector independent oracle are unchanged.
- Old-round UI exits validate their own registry entry and targets. Unclaimed
  genesis positions and fee-bearing withdrawn husks remain accessible.
- Deterministic gate: **397 Solidity tests / 55 suites**, 0 failed, 0 skipped;
  **12 frontend tests**, ABI **102** declarations, oracle/governance/TypeScript/Vite
  pass. Both real-V4 handlers passed 64 runs × 32 calls, zero reverts.
- Extended MultiOwnerStateful campaign: **256 runs × 128 = 32,768 calls**, zero
  reverts, with all positions withdrawn and all supply redeemed after each run.
  Guarded no-ops are included; the deterministic action sequence separately
  requires each action counter to be nonzero.
- Sizes: CurveHook runtime/init **23,117 / 24,703**; PSPFactory **20,442 / 27,384**;
  HookDeployer **2,183 / 28,330**; HookInitCode **876 / 26,020**. All **32** production
  artifacts pass; the existing experimental VectorPepeDescriptor remains excluded.
- Fresh isolated Slither compilation: **234 classifications** (9 High, 53 Medium,
  60 Low, 110 Informational, 2 Optimization), manually triaged in STATIC-ANALYSIS.md.
  Contract-source SHA256: `044015bd5b1cf380460b62472c6460a954e1098e8337d8ff33b6900eacbaeffd`.
- Base Sepolia fork deployment dry-run passed against the canonical real V4 PM,
  staged birth, current descriptor and read-only on-chain testnet record. Estimated
  total gas 67,509,357 across transactions; estimated cost 0.000742602927 test ETH.
- Economic scenarios record reward recapture and profitable unchallenged pot
  takeover; see TESTNET-PLAYTEST.md. No economic/MEV immunity is claimed.
- Legacy keeper commands now fail closed. Mainnet fork remains deferred by user
  direction. Live deployment/source verification evidence is recorded separately.

Release packaging follow-up: fresh npm lockfile/install, ABI 102 / frontend 12 /
TypeScript / Vite rechecked. Patched axios/ws/uuid dependencies; npm advisory
scan has zero high/critical findings and 16 moderate propagated entries from one
remaining decoder advisory (DEPENDENCIES.md). Reinvestor controls check the
wrapper's staker against the current round before approval or compounding. No
Solidity source changed after the contract-source hash above.

## 2026-09-05 — Fresh Base Sepolia release and browser handoff

- Final `bash scripts/check-audit.sh`: **397 Solidity tests / 55 suites**,
  zero failed/skipped; **17 frontend tests**, zero failed/cancelled; **103 ABI
  declarations**, **32** production size checks, **90** independent oracle
  vectors, no-governance, TypeScript and Vite all pass.
- Deployed factory **0xc79b74dacf99a82f1b1e847948338f9263913a59** on chain
  **84532**. Deployment **16/16** receipts succeeded; second-pass reinvestor
  **1/1** succeeded. Largest deployment receipt: **8,500,463 gas**. Public receipt
  records, pinned manifest and source-verification responses are under
  `docs/audit/deployments/base-sepolia-2026-09-05*`.
- Source verification: **17/17** creation/runtime matches through Sourcify v2.
  The build uses `bytecodeHash=none`; these are `match`, not metadata-backed
  `exact_match`. Manifest construction verifies the immutable hook data shards
  concatenate to the local CurveHook creation artifact byte-for-byte.
- `BaseSepoliaReleaseTest` passes at pinned block **46412314**, using the actual
  deployed contracts and real canonical V4 PoolManager. Two-wallet predeposit,
  launch, partial genesis claims, buy/sell, retained vesting fees, actual deployed
  reinvestor, capped detonation, three-step successor birth, minimum-size round-2
  launch, and old-round withdrawals/redemptions/pot claims all pass. **1 test**,
  zero failures/skips; aggregate test gas **26,183,543** (many transactions, not
  a single transaction's required gas). Execution is local fork only.
- Complete exit leaves **one wei of unallocated genesis PSP** in the two-wallet
  case. User-owned positions all exit; this bounded pro-rata rounding residue
  and its tiny fee/backing share are documented in FEE-ACCOUNTING.md.
- Browser checks: correct fresh factory/round, two-hour pre-launch clock,
  predeposit/faucet onboarding, browser-wallet selector, staking and empty
  graveyard. Fixed getter tuple decoding, inactive sine cache, stale ladder/
  referral/vesting copy, prelaunch legacy chart fallback, and account-change
  read clearing. No wallet connection, signature or live user play transaction
  was performed. Browser account/chain switches and transaction rejection remain
  explicitly assigned to the user playtest.
- Publicnode throttling was observed during concurrent fork/browser checks.
  The frontend now uses Base's public Sepolia endpoint with batched/deduplicated
  reads, capped batch size and request timeouts. Reversed-response, per-item
  revert and stalled-request regressions pass; public endpoint availability is
  still an external dependency.
- Protocol source hash remains
  `044015bd5b1cf380460b62472c6460a954e1098e8337d8ff33b6900eacbaeffd`.
  The manifest pins `a35228a3`; later changes affect frontend, tests and release
  records only. Historical broadcast files remain preserved outside the source
  commit. Testnet only; mainnet fork/deployment remains deferred by user direction.

## 2026-09-05 — Live playtest RPC overload and chart recovery

- Reproduced the user's post-launch failure: public Base Sepolia RPC responses
  reported `over rate limit`. Direct reads confirmed minimum **0.005 mixETH**,
  time unit **260 seconds**, Active mode and valid materialized sine geometry.
  The approval simulation succeeded when the node responded.
- Removed the chart's 100+ per-point RPC calls and repeated failed scans. Display
  geometry now uses locally sampled on-chain coefficients; corrected the old
  post-boot supply WAD/unit error. Quotes and minOut still use contract views.
- Cached immutable registry/constructor data per round, retrying failed reads.
  RPC failures no longer turn into cached game-rule mismatches. Real mismatches
  still reject; fresh pinned-block validation and simulation remain before writes.
- View reads aggregate through Multicall3. JSON-RPC batching, bounded timeouts,
  concurrent deduplication and a second public provider support reads and
  simulations. Activity logs start at factory creation, advance in <=1000-block
  pages, retain a 12-block reorg overlap, and avoid overlapping full-history polls.
- Browser: active curve renders, no rules-error banner, and a **0.005 mixETH**
  input quotes **56.646 PSP**, one seat and **4m20s**. Read-only live verification
  at block **46415448** passed the pinned preflight and approval simulation. Four
  concurrent live view reads used **one HTTP/RPC call**. No transaction was sent.
- `bash scripts/check-audit.sh`: **397 Solidity tests / 55 suites**, **26 frontend
  tests**, **103 ABI declarations**, **32** production size checks, oracle and
  no-governance gates, TypeScript and Vite all pass. New regressions cover metadata
  recovery/caching, real mismatches, error classification, chart supply/price,
  bounded/reorg-safe log reads, Multicall3 response mapping and provider fallback.
- Deployed contracts and addresses are unchanged. Refresh previously open wallet
  browser tabs to load the new build. Public RPC availability remains external;
  wallet-signed buying is left to the user's playtest.

## 2026-09-05 — Add PSP to an existing NFT position

- Each current-round pepe card now has an expandable **+ add PSP** form with
  wallet balance, exact-decimal Max and amount validation. Uses the deployed
  `stakeFor(owner, pepeId, amount)` path, retaining the NFT and its existing stake.
  Zero-stake owned pepes can also be funded; no purchase minimum applies to PSP
  staking. Deployed contracts and addresses are unchanged.
- Fresh ownership, balance, allowance, withdrawal and round-state checks run
  before approval and again after its successful receipt. Approval is limited
  to the entered PSP amount and the round's staker. Wallet/network changes or
  an unmounted position stop the second step. Shared simulation, deployment-rule
  verification and confirmed-receipt handling apply to both writes.
- Position reads use the explicit `isWithdrawing` getter, including epoch-zero
  requests. Withdrawal must be cancelled before a top-up; dead rounds reject it.
  Confirmed actions refresh wallet/position reads immediately without clearing
  the cards during that refresh. Duplicate top-up clicks are guarded.
- `bash scripts/check-audit.sh`: **397 Solidity tests / 55 suites**, **34 frontend
  tests**, **104 ABI declarations**, **32** production size checks, independent
  oracle and no-governance gates, TypeScript and Vite all pass. Eight new frontend
  tests cover exact amounts, approval sequencing, stale state/session changes,
  failure propagation and rejected inputs. Existing Solidity top-up fee-entitlement,
  donor fee-theft protection and withdrawal-request regressions remain green.
- Browser: the actual form component was exercised in an isolated local fixture
  at a 300px card width. Exact Max fill/submission, over-balance and negative-input
  rejection, and a disabled withdrawing position behaved correctly. The rebuilt
  real staking page loads. No wallet signature or on-chain top-up was performed;
  that remains in the user's testnet playtest sequence.

## 2026-09-05 — Curve guide cleanup and trade fee estimates

- Removed wave-marker vertical dashes/labels and the hover crosshair. The live
  reserve marker is the only dotted vertical guide; hover points/tooltips, axis
  grids and the user's horizontal entry-price marker remain.
- Buy/sell cards show an estimated trade fee in mixETH and percent, with explicit
  after-fee receive amounts and separate network-gas copy. Quote, fee rate and
  mode read through one Multicall3 snapshot. Input/direction changes invalidate
  the previous display; polling cannot overlap itself and backs off on failures.
- Buy fees use exact integer gross-input math. Sell estimates reconstruct fees
  from the net contract quote, with an upper rounding error of one wei across
  250–1000 bps; no second fee is deducted from output or minOut. Flat sells read
  the contract's pro-rata quote and show zero trade fees.
- Browser checks caught the previously missing `swapFeeBps()` frontend ABI
  declaration, which also hid the rate footer. Added it and normalized the uint24
  result. Snapshot tests now use the production ABI. The footer appears only in
  Active mode and accounts for unattributed referral/deployer routing.
- Live read-only browser checks: **0.005 mixETH buy → 13.7014 PSP**, estimated
  **0.000428 mixETH** fee at **8.56%**; **100 PSP sell → 0.0305 mixETH** after fees,
  estimated **0.00285601 mixETH** fee. Inspected the cleaned chart and fee panel;
  no browser warnings/errors. Quotes are examples at the checked live state,
  not fixed prices. No wallet write was submitted.
- `bash scripts/check-audit.sh`: **397 Solidity tests / 55 suites**, **40 frontend
  tests**, **105 ABI declarations**, **32** production size checks, independent
  oracle and no-governance gates, TypeScript and Vite pass. Six new regressions
  cover buy/sell fee math, flat/inactive states and complete quote snapshots.
  Final footer copy also passes TypeScript/Vite. No contracts were changed.

## 2026-09-05 — AUD-14 reinvestment buyer attribution, source validation

- Confirmed live at Base Sepolia block **46416798**: all ten ladder seats named
  the old reinvestor `0x7328d580df5d234f5d904f1b0fb1d631f26213f6`. Restaking itself
  credited the correct NFT, but `buyWithMix` forwarded its contract caller into
  hookData. This also misattributed Buy/TimeAdded and skipped the NFT owner's
  recorded referral chain. Pot claims on those seats belong to the immutable old
  wrapper, which has no forwarding claim method. Existing seats cannot be edited.
- Added `PSPZapIn.buyWithMixFor`: the caller pays and receives PSP, while an
  explicit beneficiary receives seats/events and recorded referral payouts.
  Reinvestor passes the NFT owner on single and aggregate buys, including operator
  calls; batch restaking also remains bound to that original owner. No tx.origin
  dependency, new referral binding, victim allowance use, or administrative powers.
- Frontend checks `ATTRIBUTION_VERSION == 1` and current-round staker wiring before
  enabling or approving/calling a reinvestor. Old wrappers fail closed. Rebuilt
  the local UI with this guard during the repair.
- `bash scripts/check-audit.sh`: **404 Solidity tests / 56 suites**, **41 frontend
  tests**, **106 ABI declarations**, **32** production size checks, oracle,
  no-governance, TypeScript and Vite pass. Seven new real-V4 tests cover single/batch
  owner/operator attribution, referral payment, all owned seat payouts, exact caller
  funding, zero beneficiary and preserved slippage/deadline checks. An older
  reinvestment regression now also asserts the seat owner.
- `ReinvestRepairTest` passes on a local fork of block **46416798**, attaching
  the live factory, hook, tokens, staker and canonical V4 PoolManager. Fresh local
  replacement routers support operator single/batch reinvestment and the NFT
  owner's post-detonation pot claim. No transaction is broadcast by this test.
- Fresh production Slither run: **234 findings / 156 contracts / 102 detectors**,
  unchanged detector/severity/confidence counts. Manual delta review and new CSV
  are in STATIC-ANALYSIS.md. Runtime: ZapIn **4032 bytes**, Reinvestor **4687 bytes**.
- Testnet replacement script `RepairReinvestor.s.sol` simulates successfully and
  deploys only those two wrappers. It verifies chain 84532 and the expected current
  round; existing round state and assets stay in their existing contracts. Actual
  replacement addresses and broadcast verification are recorded separately below.

## 2026-09-05 — AUD-14 replacement deployed on Base Sepolia

- Reviewed source revision **796222cd**. Two `--slow` deployment receipts
  succeeded: new ZapIn **0xfbaedab9e2e3ad26827c3cec712520cd56e5d842** at block
  **46416990** (**925,504 gas**); new Reinvestor
  **0x7e5a814b4c7c7d788b20eb90fd7340fa4929f9ae** at block **46416991**
  (**1,151,879 gas**). Factory and round 1 remain unchanged.
- Current manifest at block **46417019** is
  `docs/audit/deployments/base-sepolia-2026-09-05-reinvest-repair.json`. Only those
  two addresses changed; all retained contract code hashes match the original
  manifest. Immutable wiring and stored hook creation code were checked again.
  Companion files record the incident, successful creations and verification.
- Sourcify reports **17/17** creation/runtime matches across the current release,
  including both replacement contracts; `bytecodeHash=none` still means `match`
  rather than metadata-backed `exact_match`.
- The post-deploy **ReinvestRepairTest** passes on the actual deployed code at
  block **46416991**: operator single and batch compounding, NFT-owner ladder
  attribution, unchanged NFT ownership, and owner pot claims after detonation.
  **1 test passed**, zero failures/skips, local fork only. No user's NFT approval,
  reinvestment, buy, or pot claim was broadcast during repair.
- Updated the ignored local frontend configuration to the verified replacement
  addresses and rebuilt successfully. Fresh approvals are required; old tabs must
  refresh. Existing wrong seats and historical events are unchanged. Later buys
  can evict them, but no retrospective claim/seat reassignment exists in old code.
- Read-only frontend preflight at block **46417135** accepts the new wrapper's
  staker/version and rejects the old wrapper. Reloaded the rebuilt staking page;
  live round 1 data loads with no browser warning/error logs. Wallet-signed
  approval/reinvestment remains the user's playtest.

## 2026-09-05 — Stake layout, referral landing and graveyard history

- Moved Hall of Detonations from Stake to Graveyard. It shares the existing
  dead-round enumeration and reads each hook's frozen `potBalance`; it no longer
  treats initial round-id loading as a detonation or displays reserve backing as
  the pot. Old browser-local records remain untouched and are no longer displayed.
  Archive amount failures show unavailable without blocking existing exit reads.
- Referral links now open the explainer. The explainer captures the referral
  hint before navigation; the existing entry-page banner still requires an
  explicit user-signed registry bind. No contract writes were added.
- The six Pepe candidates form two rows of three at all widths. Selection has
  accessible labels/pressed state; refreshing clears selection and rolls six new
  candidates. Sleeping-Pepe styles moved with the archive to the graveyard.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **41 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing large-chunk
  build warnings remain. No contracts or deployment configuration changed.
- Browser checks confirm the grid, selection, refresh, absence of history on
  Stake, and the correct empty archive on Graveyard for live round 1. An isolated
  preview origin verifies explainer referral capture and the same referral hint
  on Play and Predeposit after navigation; no browser warning/error logs there.
  Populated dead-round history and wallet-signed actions were not browser-tested.

## 2026-09-05 — Animated curve explainer and settlement alignment

- Added an explanatory card after the five beats. Its two repeating S-shaped
  stretches use the normalized default-amplitude tilted-sine formula from
  SineMath, with explicitly labeled illustrative/log-price axes. Green flatter
  zones and amber steeper zones explain percentage-price sensitivity to equal
  mixETH reserve changes. The copy distinguishes relative stability from a fixed
  price and explains that the pattern repeats.
- CSS animation moves a marker through equal reserve increments in equal time,
  then reverses for sells. Pause/play works; reduced-motion CSS leaves a useful
  static frame. No new rAF loop, RPC polling or transaction path was introduced.
- Left-aligned the settlement label, heading and copy. Corrected the buy diagram
  to `0.005 mixETH = 1 ticket` and allowed beat copy to shrink within narrow rows.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **41 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle-size
  warnings remain; no contract or deployment changes.
- Browser inspection at 1280px and the user's 678px viewport confirms the new
  card, pause/play and left-aligned settlement; every main section fits its
  container at 678px. No browser warning/error logs. Temporary viewport reset.
  Separate pre-existing issue observed: the header's clock/faucet/theme/connect
  group extends beyond the 678px viewport; this change does not alter the header.

## 2026-09-05 — Matching swap/ladder heights and purchase shortcuts

- Removed the swap column's self-start override so SwapCard and PotBoard stretch
  to the same grid-row height when side by side. The submit action remains at
  the bottom; stacked layouts keep their natural content heights.
- The arrow is now a keyboard-accessible buy/sell button. Both tabs and the
  arrow share direction-change behavior that clears the prior token amount,
  quote and error. Pending transactions lock direction, amount and balance-fill
  controls; predeposit, flat and halted mode restrictions also apply to the arrow.
- Added `buy 1 ladder spot`, visible during an active round. It selects Buy and
  fills `wadToExact(MIN_BUY_INPUT)` (0.005 mixETH); it never submits a transaction.
  Existing quotes, fee estimates, slippage, allowance and confirmed-write flows
  remain in use. The one-ticket caption now correctly reads `1 seat`.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **41 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle and no-governance. TypeScript/Vite pass again after the final
  singular/plural copy adjustment. Existing bundle-size warnings remain.
- At the user's 1266px viewport, both populated panels measured **699.328125px**
  tall with identical top/bottom bounds after the one-seat quote loaded. Browser
  checks cover the exact 0.005 input, 1 seat/+4:20, fee/minimum-output estimates,
  mouse and Enter direction switches, and switching a filled Sell form to the
  one-seat Buy preset. No browser warning/error logs; viewport restored. No
  wallet-signed transactions or contract/deployment changes in this update.

## 2026-09-05 — Compact staking page composition

- Grouped the identity/fee overview and referrals/.wei on the left, with the
  six-Pepe picker and staking form together on the right. CSS grid lets the
  creation flow span both overview/support rows; it no longer leaves most of
  the right column empty. Existing owned positions span the page below both
  columns, retaining all top-up, claim, reinvest and withdrawal controls.
- Mobile retains source order: overview, picker/form, referrals, then owned
  positions. Added min-width constraints for the columns and amount input.
  No staking, approval, ownership, read or transaction logic changed.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **41 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle-size
  warnings remain.
- Browser checked the compact two-column composition at **1266px** and the
  single-column order at **678px**. Pepe selection remains connected to the
  staking form across responsive changes; no browser warning/error logs.
  Viewport restored. Connected-wallet position actions were not browser-tested
  for this layout-only change; no contract or deployment update was needed.

## 2026-09-05 — Wallet Pepe identity and avatar containment

- Connected wallet buttons now resolve the current-round primary NFT, verify
  ownership, and display its on-chain artwork. Wallets without a position use
  the same deterministic address-to-DNA mapping as the ladder; casing, reloads
  and rounds do not change fallback DNA. Account/round keys and effect cleanup
  prevent a previous identity from appearing after the wallet changes.
- Recheck ownership every six seconds, with bounded backoff on RPC failures.
  Cache only renderer/DNA artwork; newly minted/transferred positions are picked
  up by subsequent reads. Renderer failures retain the owned DNA and retry.
- Set the account button to 36px high with a centered, clipped 24px avatar.
  The existing wallet account-modal callback remains in use.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **47 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle and no-governance. All 47 frontend tests and TypeScript/Vite
  pass again after the final presentation cleanup. Existing bundle-size warnings
  remain. Six new tests cover deterministic identity, NFT precedence, transfers,
  cache separation and RPC retries. No contracts or deployments changed.
- Read-only Base Sepolia validation resolves wallet `0x1d52…d88A` to its owned
  NFT #1 and renderer SVG. Browser inspection of the actual button component,
  rendered in a temporary fixture with that artwork and two address fallbacks,
  confirms each 24×24 SVG stays inside its 36px button. Fixture removed afterward;
  connected-wallet modal interaction was not exercised in this check.

## 2026-09-05 — Swap spacing, aligned token marks and expanding curve range

- Token badges use flex alignment so mixETH and PSP icons share the text's
  vertical center in both swap directions. Enlarged pay/receive panels and
  amount typography; the panels absorb spare card height while the action and
  fee/slippage details follow directly below. Swap/ladder still match heights.
- Cache the immutable sine coefficients, extending local samples when reserves
  approach the existing endpoint. Keep at least one wavelength, 1,000 mixETH or
  10% of reserve ahead, rounded to a whole wave. Sampling is bounded to 8,192
  post-boot steps; extension requires no new RPC calls. The chart's existing
  linear/log and price/supply scales consume the expanded geometry.
- Log ticks stay bounded and retain the highest tick; scientific notation
  keeps large price labels inside the chart. The live marker remains the only
  dotted vertical guide. No quote, transaction, contract or deployment changes.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle and no-governance. All 50 frontend tests and TypeScript/Vite
  pass again after final tick/label adjustments. Existing bundle warnings remain.
  New regressions cover range growth at 10,001/20,000/50,000/100,000 mixETH,
  preservation of earlier geometry/supply, and bounded ordered axis ticks.
- Browser checks at 1266px: token/text center offsets are exactly zero in Buy
  and Sell; unfilled Swap and Ladder both measure 687.109375px high, with pay
  and receive panels measuring 192px and 189.609375px. The 0.005 one-seat shortcut,
  fee/minimum-output quote and stacked 678px layout remain usable.
- A temporary interactive fixture of the actual chart component checked 20,000
  and 100,000 mixETH ranges, including log/linear and supply views. Paths remain
  finite and live marker centers stay inside the plot. Fixture/server removed;
  viewport restored. These were simulated chart reserves, not testnet purchases.

## 2026-09-05 — Pepe identity in the wallet account modal

- Registered `WalletPepeAvatar` through RainbowKitProvider's supported `avatar`
  prop. The modal shares the header's `useWalletPepe` NFT/owner lookup and stable
  address fallback; it replaces RainbowKit's default emoji avatar. Existing
  clipping styles respect the size supplied by RainbowKit.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle-size
  warnings remain; no contract or deployment changes.
- Browser verification used the actual RainbowKit account modal in a temporary
  fixture with a mock connection and live read-only NFT lookup for `0x1d52…d88A`.
  The header and modal contain identical NFT SVG artwork, sized 24px and 74px
  respectively, with matching SVG bounds and circular clipping. Close works;
  balance, copy-address and disconnect controls remain present. No wallet was
  signed or connected on the user's behalf. Fixture and server removed.

## 2026-09-05 — Fee counter right padding

- FeeAccumulator sizes its number against the actual column width and formatted
  character count, capped at 36px. It retains all displayed digits and reserves
  8px right padding; the loading skeleton is also constrained to the column.
  Fee values, formatting precision and claim/reinvest behavior are unchanged.
- Browser checked the actual counter component at 186px, 300px and 560px content
  widths with `0.00076112`, `123.456789` and `1,234,567.123456`. Every number fits;
  the screenshot's value leaves 16.640625px after its last digit at 186px, inside
  the card's existing padding. Temporary preview files/server removed.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle-size
  warnings remain. No contract or deployment changes.

## 2026-09-05 — External mixETH yield explainer beat

- Added `01 · backed by mixETH` ahead of launch and renumbered the narrative to
  `one round, six beats`. The copy explains Alchemix's ETH ERC-4626 vault token
  and how external strategy yield can increase ETH backing per mixETH share;
  PSP accounting remains in mixETH. The testnet row explicitly identifies mock
  mixETH as having no real yield, with a link to Alchemix's documentation.
- Added a matching CSS diagram using the existing mixETH token mark, yield
  particle and rising ETH-per-share backing indicator. Reduced-motion users
  receive a static frame; no new JavaScript animation loop or chain reads.
- Source checks: Alchemix's [documentation](https://docs.alchemix.fi/?fallback=true)
  describes yield accruing in MYT redemption value; its
  [v3 introduction](https://alchemixfi.medium.com/introducing-alchemix-v3-d55f86d35b49)
  identifies the Morpho V2 / ERC-4626 implementation. Testnet behavior follows
  `src/testnet/SepoliaMixETH.sol` and the readiness packet.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle-size
  warnings remain. Browser inspection confirms the six rows, diagram, copy,
  source link and testnet note at 1266px and 678px; viewport restored.
  No contract or deployment changes.


## 2026-09-05 — Current testnet frontend hosted on here.now

- Installed the official `heredotnow/skill` here-now skill globally for Codex.
  Local npm/npx failed before installation; the skill-installer git method
  succeeded. Reviewed the current here.now docs and bundled publishing script.
- Published frontend revision `f208da28` to
  <https://devoted-truffle-ydjx.here.now/> with SPA routing: 208 static assets,
  6,180,068 bytes. The finalize response identifies anonymous hosting, initially
  expiring 2026-09-06 at 12:08:17 UTC; claiming the site can make it permanent.
  Claim credentials remain in ignored local state and the publishing conversation.
- The bundle retains Base Sepolia 84532, the existing factory, the AUD-14 repaired
  ZapIn/Reinvestor, and both public RPC endpoints. Only `frontend/dist` was
  uploaded; no environment files, private keys, broadcast files or source maps.
  See `docs/audit/deployments/herenow-2026-09-05.json` for source/version/hash data.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle warnings
  remain. Hosted entry JavaScript and CSS match local SHA-256 hashes; here.now
  adds only social preview metadata to the HTML.
- Browser verified live round 1, ladder, curve and reserves; the 0.005 mixETH
  preset produces a one-seat / +4:20 quote with fee and minimum-output estimates.
  Wallet connection modal, staking artwork and the six-beat explainer render.
  This was a disconnected-browser check; no wallet signing or chain writes.


## 2026-09-05 — Plain-language explainer copy

- Rewrote the hero, six explanatory rows, curve description, fee/payout table,
  slider labels and redemption section in direct everyday language. The page
  leads with the last ten tickets sharing the pot, and uses concrete 0.005 / 0.05
  mixETH examples for seats and capped clock additions.
- Preserved the fee split, smaller-ladder weighting, mixETH accounting, external
  yield explanation, 0% yield practice-token note and redemption-value caveat.
  Copy replaces negation, rhetorical questions and contract/API jargon with
  affirmative descriptions. Animation, pricing and transaction logic are unchanged.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle warnings
  remain. Browser reviewed the rendered copy at 1280px and 678px; a scoped text
  check finds none of the removed negation/jargon phrases. Viewport restored.
- Rebuild is available locally. The update to existing here.now site
  `devoted-truffle-ydjx` was rejected before upload with `Unauthorized. Use
  Authorization: Bearer <apiKey>`. The user chose to keep this as a temporary local
  UI update. The hosting manifest describes the earlier published revision.


## 2026-09-05 — Memetic explainer headline

- Replaced the explainer headline with “get in, loser. we’re taking the pot.”
  The supporting game explanation and redemption-value disclosure remain intact.
  The rebuilt local preview displays the headline correctly at desktop width.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle warnings
  remain. This is a local UI update per the current publishing preference.


## 2026-09-05 — Site-wide copy with a little edge

- Extended the explainer's voice through play, staking, referrals, predeposit,
  graveyard and footer copy. Examples include “choose your accomplice”, “the tape
  keeps receipts” and “the graveyard is waiting for its first customer”. Financial
  amounts, fee estimates, action eligibility and transaction behavior are unchanged.
- Corrected stale descriptions of testnet reserve yield, empty-ladder pot routing,
  remaining-reserve redemption, genesis staking and carried-forward staking fees.
  The rewards counter now says “unclaimed trading fees”, matching its actual chain
  reading and claim resets. An already-recorded referral no longer displays an
  incoming link's pepe ID as if it were the wallet's existing referrer.
- `bash scripts/check-audit.sh` passes: **404 Solidity tests / 56 suites**,
  **50 frontend tests**, **106 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Final wording and picker
  wrapping refinements also pass TypeScript/Vite and `git diff --check`.
  Existing bundle warnings remain.
- Browser reviewed the local explainer, loaded play ladder, staking, predeposit
  and empty graveyard; staking copy also checked at 678px. Conditional claim,
  withdrawal and post-round text was checked against source. Viewport restored;
  no wallet transactions. The rebuilt preview is local only; the existing here.now
  publication and contracts remain unchanged.


## 2026-09-06 — Atomic purchase referrals and immutable round attribution (AUD-15)

- Added per-round registry `buyWithMix(key, mixIn, minPspOut, deadline, referrerNftId)`.
  The caller's signed purchase records an eligible incoming referral before fee
  routing, pays it on that first purchase and credits the buyer with output/seats.
  The callback transfers input straight to V4 and output straight to the buyer;
  a context hash, PoolManager check and reentrancy guard protect standing allowances.
  Failed buys roll back attribution. Invalid/self/cyclic links emit ReferralSkipped
  and keep the slot open while the purchase proceeds. No delegated recorder was added.
- Fixed payout entry resolution: a wallet's recorded referral wins over acquired or
  changed primary NFTs. Receiving a referred NFT cannot silently attribute a wallet;
  a new owner cannot rewrite an existing NFT ancestry edge. Referring-NFT transfers
  still carry income to the new owner. Direct V4 beneficiary hints remain untrusted,
  cannot bind victims, and are not a claim of identity enforcement across all routers.
- Frontend captures scoped links at the router root, persists by chain/registry,
  passes the referral in the purchase, checks compatibility before approvals/writes,
  and removes the separate confirm-referral transaction. A fresh allowance read
  targets the actual purchase spender. Legacy, stale-round and unreadable referral
  targets fail closed; ordinary legacy zap buys remain available without a pending
  referral. Link sharing is disabled for legacy registries. See
  docs/audit/REFERRALS.md for UX and deployment details.
- `bash scripts/check-audit.sh` passes: **426 Solidity tests / 57 suites**,
  **60 frontend tests**, **110 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Added **22 real-V4 referral
  tests**, including a 256-run immutability fuzz, and **10 frontend referral tests**.
  Registry runtime: **5,990 bytes**; ControllerDeployer: **22,622 bytes**.
  Existing bundle warnings remain. Final source-only comment clarifications and
  audit documentation do not change the tested executable logic. Final frontend
  compatibility and request-state refinements also pass all 60 frontend tests and
  TypeScript/Vite.
- The first full gate exposed an obsolete combined-birth gas assumption in the
  34-zone canary: composed rebirth now costs **17,499,292 gas**. The release has
  required three birthStep transactions since AUD-3. The canary retains the composed
  measurement, restores the same reservation and proves each split call under a
  stricter **12M gas** cap: **8,454,668 / 8,829,672 / 212,591 gas**. The test does not
  increase the old per-transaction limit; it verifies the actual release path.
- Browser checked explainer-to-play capture and reload persistence on the isolated
  localhost preview origin; the legacy deployment notice appears and there is no
  referral confirmation button. No wallet transactions or live deployments were
  performed. Existing Base Sepolia contracts are immutable, including the registry
  creation code used by that factory's future rounds. This feature needs a fresh
  factory/round deployment; current balances, NFTs and recorded referrals are intact.


## 2026-09-06 — Graveyard winners accordion

- Each round in the hall of detonations now expands into its final winners list.
  Rows group a wallet's winning seats and show its Pepe, seat ranks, share and
  total mixETH prize. Each avatar reads that round's staker and current primary
  NFT; wallets without one use the existing deterministic address Pepe. The UI
  labels this as current artwork, rather than a snapshot of NFT ownership at death.
- Read the settled hook's frozen pot and occupied final board on expansion.
  Amounts include prizes already claimed and sum individually floored seat payouts,
  matching claimPot. Failed or partial reads offer retry and cannot become a false
  empty/renormalized winners list. Existing exit controls remain independently usable.
- Added eight frontend regressions covering canonical shares, repeated wallets,
  per-seat rounding, short/empty ladders, bounded final-ten reads, failed reads,
  active-round rejection and separation between round hooks.
- `bash scripts/check-audit.sh` passes: **426 Solidity tests / 57 suites**,
  **68 frontend tests**, **111 ABI declarations**, **32** production size checks,
  independent oracle, no-governance, TypeScript and Vite. Existing bundle warnings
  remain. `git diff --check` passes.
- Browser checked the real Base Sepolia round-1 winner with on-chain Pepe artwork,
  accordion open/close, and 320px, 390px, 678px and desktop layouts. Its ten-seat
  prize of 126.526653601617144074 mixETH matches claimablePot at the read snapshot.
  Viewport restored. Local preview rebuilt; no wallet transactions or contract
  deployments are required for this UI change.

## 2026-09-06 — Skill-guided security hardening (AUD-16 through AUD-21)

- Baseline `926e4b46`. Used the installed Pashov/Simao accounting and contract
  review references with Trail of Bits differential, variant, token integration
  and property-testing methods. Review scope, incomplete delegated passes and
  human-audit limits are explicit in `docs/audit/2026-09-06-hardening/REVIEW.md`.
- Reproduced and fixed sparse referral payout truncation, early canonical
  staker CREATE2 interference, premature canonical pool initialization,
  unbounded fresh-ID scans, epoch-zero withdrawal view inconsistency, and
  owner-wide referral qualification scans vulnerable to unsolicited empty NFTs.
- Added eleven tests: real-V4 birth/payout regressions, randomized five-tier
  ownership, independent occupied-ID modeling, bounded gas, uint256 edge IDs,
  epoch-zero exits and partial genesis/top-up/transfer/withdrawal accounting.
  Extended the existing multi-owner invariant with independent owner-principal sums.
- Final `bash scripts/check-audit.sh`: **437 Solidity tests / 60 suites**,
  **68 frontend tests**, **111 ABI declarations**, **32 production size checks**,
  independent oracle, no-governance, TypeScript and Vite; all pass. Existing
  bundle warnings remain. `git diff --check` passes for reviewed changes.
- Extended three-wallet campaign: **256 runs / 32,768 handler calls / zero
  reverts**, with complete exits and the updated accounting invariant. Calls
  include permitted no-ops; the deterministic companion exercises every action.
- Fresh isolated production build and Slither 0.11.6: 158 contracts / 102
  detectors / 242 flags (10 High, 52 Medium, 63 Low, 115 Informational,
  2 Optimization). Flags are triaged rather than claimed as vulnerabilities.
  Source SHA-256: `7279ecbaa4cbf13648cc68faa3a1561fab50a4ef69cd54d9836a103224f75a4d`.
  ERC method/event checks also confirm incomplete position-NFT standard support.
- Game rules, economics and current frontend flow remain unchanged. Full ERC-721
  safe-transfer and individual-approval support is a separate proposal awaiting
  the user's decision. No contracts were deployed and no wallet transactions
  were sent. Existing deployments require fresh contracts to receive these fixes;
  their balances, NFTs, history and creation code remain unchanged.

## 2026-09-06 — Approved NFT safe transfers and individual approvals

- Implements the user's explicit approval of NFT-INTERFACE-PROPOSAL: both safe
  transfer overloads, approve/getApproved/Approval, metadata interface, zero-owner
  balance rejection and per-token approval clearing on all transfers. Position
  principal, accrued fees and withdrawal state follow the owner. OpenZeppelin
  receiver checks execute after state changes under the shared financial guard.
- Individual approvals also authorize fee claims and scoped reinvestor calls.
  Every batched NFT requires the same owner and caller authorization. Withdrawal
  management stays owner-only; approval-for-all remains available; no NFT burn or
  safe-mint change. Unknown IDs revert; descriptor-free NFTs return an empty URI.
- UI single/batch reinvestment uses individual permissions on upgraded stakers,
  verifies each receipt and rechecks wallet/ownership/approvals between prompts.
  Position controls offer safe transfer with recipient review and individual or
  reinvestor collection revocation. Capability failures stay disabled; legacy
  rounds retain their explicitly labeled approval-for-all flow. NFT management
  binds to a registered round independently of current trade rules.
- `bash scripts/check-audit.sh`: **450/450 Solidity tests, 61 suites**;
  **77/77 frontend tests**, **119 ABI declarations**, **32 production size checks**;
  oracle, governance, TypeScript/Vite all pass. New 256-case transfer fuzz executes
  32 transfers/approvals per case with independent ownership and principal totals.
  Existing real-V4 stateful campaigns pass with 64 runs / 2,048 calls and zero reverts.
- Initial gate failures resolved: a new test had sampled fees before the automatic
  payout in requestWithdraw; reordered the actual actions to generate fees during
  withdrawal and prove they follow transfer. Historical composed-birth gas canary
  now records 12,623,711 / 12,616,411 gas and validates the supported split path
  under the unchanged stricter 12M per-call cap: 6,155,471 / 6,276,997 / 189,213 gas.
  Variance/reservation checks remain. No production gas cap was raised.
- Production-only static build: Slither 0.11.6, 160 contracts, 102 detectors;
  **243 flags** (10 High / 52 Medium / 64 Low / 115 Info / 2 Opt). The sole added
  low flag is the <=64-item reinvestment permission read loop; manually reviewed.
  ERC-721 checker passes every required function and event/index check. Staker
  runtime **13,133**, StakerDeployer **14,352**, Reinvestor **4,786** bytes; other
  production budgets remain green. See docs/audit/2026-09-06-nft-interface/REVIEW.md.
- Browser checked new transfer review and revocation controls with a local mock
  wallet fixture, plus the legacy notice; rebuilt local stake page remains usable.
  Temporary fixture removed and TypeScript/Vite rebuilt. No live signatures,
  transactions or deployment occurred. Requires new factory/deployers and a
  second-pass reinvestor; the existing testnet NFTs remain unchanged.
- Source SHA-256 (sorted src/**/*.sol path + NUL + contents):
  `8f27c8742190b1a86456e62fd1f5a373dd2b7ef26c2d71214530056e4b5d44a9`.

## 2026-09-06 — WNS naming source and local-fork rehearsal

- Baseline `8523fb44`. Added `PSPNameRegistrar`, parent custody/recovery/record
  management, and a same-chain factory/NFT/principal eligibility gate. Free
  registration for positive-principal NFT owners; otherwise exactly 0.0005 native
  ETH. Names persist across rounds and are user-owned WNS NFTs. Additional
  one-name/one-free-NFT-claim restrictions remain a pending user policy choice.
- Commit/reveal hides labels for at least 60 seconds; commitments bind wallet,
  destination, parent, label and secret, and expire after 24 hours. Availability
  checks prevent public use of WNS's parent overwrite power. Gate/parent changes,
  callback reentry, receiver forwarding and exact fees have regression coverage.
- UI persists commitment secrets before submission, finds funded NFTs across all
  rounds, validates deployment/fee/custody at one block, checks receipts, and
  requires fee review if qualification changes. Header, tape and ladder use
  forward-verified owned WNS names, bounded typography and address fallbacks.
- Final `bash scripts/check-audit.sh`: **472 Solidity tests / 64 suites**,
  **94 frontend tests**, **144 ABI declarations**, **34 production size checks**;
  independent oracle, governance, TypeScript and Vite pass. The full via-IR rebuild
  took 792.45 seconds. Existing dependency-annotation and bundle-size warnings
  remain. An initial property test exceeded Foundry's uint64 chain-ID cheatcode
  domain; its generator was corrected to uint64 and the complete property passes.
- Four canonical WNS fork tests pass at Ethereum block **25,915,356**, runtime hash
  `0x5b791c832d4373a8d4f977c37d6973a5dbe0924c6d287a2effaa549be31c0221`.
  They cover approval-only rejection, actual free/paid name registration, automatic
  app mapping, resolution, renewal and recovery through parent expiry. Publicnode
  denied a later archive read; the full pinned run passed through eth.drpc.org.
  Real WNS parent custody remains with the user; no mainnet transaction was sent.
- Slither 0.11.6: 104 contracts / 102 detectors / **252 flags** (10 High, 58 Medium,
  66 Low, 116 Informational, 2 Optimization). The nine new entries are triaged in
  docs/audit/2026-09-06-names/REVIEW.md. Runtime/initcode bytes:
  **PSPNameRegistrar 8,499 / 9,438**; **PSPStakeNameGate 1,200 / 1,354**.
- Browser checked the rebuilt stake card and a transaction-disabled long-name
  fixture on desktop and 390px mobile. Header/feed/ladder names remain contained;
  mobile content width is 390px, account button 174px. Temporary fixture/server
  removed and viewport restored. No injected-wallet name transaction was tested.
- Real hybrid registration remains disabled. WNS is on Ethereum while current PSP
  is on Base Sepolia; an owner-run permit verifier requires the user's trust-model
  decision and further implementation/review. The deployed game is unchanged.
  DeployNames is explicitly a 31337 fork-rehearsal script and leaves custody with
  the admin until a separate transfer. See docs/audit/NAMES.md for admin calls,
  source/API observations, the two parent manifests and remaining release work.
- Source SHA-256 (sorted src/**/*.sol path + NUL + contents):
  `82ec707f2f2a86a1ba5700b40d9272a549ace78e71138a35cee3d98744af8340`.

## 2026-09-06 — Approved remote WNS eligibility verifier

- Baseline `35c53afd`. User approved the owner-run verifier; retain the original
  funded-NFT rule without adding per-wallet/per-NFT free-name caps. Added
  PSPRemoteNameGate, EIP-712 permits, dedicated signer/rotation, registrar version
  2 with monotonic commit nonce, bounded Node HTTP service, source/destination UI
  separation, deployment script and local two-fork end-to-end rehearsal.
- Permits bind source chain/factory, destination chain/gate/registrar, wallet,
  name commitment/nonce, parent/gate/signer epochs, round/NFT and finalized source
  block/hash. Maximum 180 seconds. Finalized and latest NFT ownership/principal
  must agree; stale/reorganized blocks fail issuance. Invalid proof reverts rather
  than changing a free transaction into a paid one. Requests require no additional
  user wallet signature beyond the existing on-chain commitment.
- Final `bash scripts/check-audit.sh`: **482 Solidity tests / 65 suites**,
  **98 frontend tests**, **11 verifier tests**, **151 ABI declarations**,
  **35 production size checks**; independent oracle, governance, TypeScript/Vite
  pass. Verifier tests are now included in the deterministic gate.
- Four canonical WNS fork tests pass. Full HTTP/two-fork rehearsal uses actual PSP
  factory/staker storage at Base Sepolia **46,417,019** and canonical Ethereum WNS
  at **25,915,356**; local mining supplies simulated fresh/finalized blocks.
  Free and exact 0.0005-ETH mints, verified display, consumed-permit rejection and
  parent recovery pass. Gas: free **258,923**, paid **247,073**. An initial live
  read correctly quoted paid because the test wallet's positions currently hold
  no principal; the free rehearsal uses the older funded snapshot, not altered
  eligibility or live balances.
- Focused Slither naming closure: **28 contracts / 102 detectors / 13 flags**
  (8 Medium, 4 Low, 1 Informational). Four added flags are deliberate timestamp
  expiry, zero-signer revocation and ignored diagnostics/commit-age projection;
  triaged in docs/audit/2026-09-06-remote-names/REVIEW.md. Missing build-info blocked
  an initial cached run; an isolated naming-only build succeeded without cleaning
  shared artifacts. This is not a new whole-game static campaign.
- Runtime/initcode bytes: registrar **8,588 / 9,527**; remote gate **3,977 / 4,789**.
  Full source SHA-256 (sorted path + NUL + contents):
  `77848d96cb74f958c49d803e00a1852557c7b804a28d5d9aeaff4ffc0afe9e42`.
- A dedicated, unfunded permit signer was generated outside the repo; only its
  public address appears in preparation records. Ethereum deployment simulation
  passed: **3,922,741** estimated gas at the sampled price (about **0.000658 ETH**,
  excluding parent transfer/activation). No live transaction was broadcast, and
  neither real domain moved. Mainnet deployment/custody activation and service
  startup remain required before enabling the name UI. Current PSP contracts,
  balances and unrelated broadcast files are preserved.

## 2026-09-06 — Exact predeposit amounts and removal of its minimum

- Baseline `ae9bc79e`. User explicitly removed the individual predeposit minimum.
  Public direct/on-behalf deposits now accept any positive amount within the
  existing global and beneficiary wallet caps; active curve buys still require
  0.005 mixETH. Cap overshoots revert without partial acceptance. New controller
  capability version 1 lets the frontend retain the actual floor on old rounds.
- Both predeposit forms display exact totals and remaining headroom. MAX respects
  balance and both caps with bigint arithmetic. Expiry permits further top-ups
  until launch, matching existing contract behavior. Read-only simulation of the
  current deployed controller confirmed its 100,000,000-wei remainder is rejected
  with `PurchaseTooSmall()`. Fresh factory/controllers are required for the fix.
- `bash scripts/check-audit.sh`: **491 Solidity tests / 66 suites**, **104 frontend
  tests**, **11 verifier tests**, **152 ABI declarations**, **35 production size
  checks**. Independent oracle, governance and TypeScript/Vite pass. Stateful
  invariants retain 64 runs / 2,048 calls with zero reverts. Existing compiler,
  dependency-annotation and bundle-size warnings remain.
- Nine added Solidity tests cover positive sub-minimum amounts, zero rejection,
  global/wallet dust completion, on-behalf/ETH-zap deposits and pooled claims with
  real V4 and production sine parameters. Six frontend tests cover exact decimal
  round-tripping, both caps/balance, legacy capability and 512 small boundaries.
  A whole one-wei pool is numerically unrepresentable: launch reverts atomically,
  stays open, and a post-window top-up permits launch. Existing math guards stay.
- Browser checked the rebuilt predeposit and play routes against the actual near-
  full round: `499.9999999999 / 500`, `0.0000000001 mixETH remaining`. Exact labels
  fit a 390px viewport; existing navigation overflow remains outside this patch.
  No wallet-signed transaction or live deployment was performed. See
  `docs/audit/2026-09-06-predeposit.md` for root cause, variants and release boundary.
- Source SHA-256 (sorted src/**/*.sol path + NUL + contents):
  `c1d8fe5ab84e7ba670b31b4dc964324a8cbdbd2dd6e9437769e9dab99b581b20`.

## 2026-09-06 — Wallet-derived genesis art and per-round DNA uniqueness

- Baseline `8808f3fb`. User requested wallet-matched predeposit NFTs and explicitly
  required unique DNA within each round. Genesis claims now prefer the padded
  wallet-address hash used by the wallet avatar. Every mint reserves the canonical
  eight-trait v2 combination, including high-bit/modulo aliases. Chosen duplicates
  revert; automatic/genesis collisions receive the first free combination through
  a bounded occupied-run allocator. Art and its reservation survive transfers,
  top-ups, reinvestment and withdrawal. Exhaustion of all 100M combinations reverts.
- `bash scripts/check-audit.sh`: **502 Solidity tests / 67 suites**, **107 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**. Independent oracle, governance, TypeScript and Vite pass. Existing
  compiler, dependency-annotation and bundle-size warnings remain. Final log:
  `/tmp/psp-wallet-dna-audit-gate-final.log` (exit 0).
- Eleven added Solidity tests cover matching frontend hash vectors, claim order
  across rounds, real collision IDs 4046/5249, preferred-ID squatting, zero DNA,
  transfer/withdrawal retention, bounded collision lookup, automatic fallback,
  independent production-decoder agreement, mixed-mint uniqueness and an
  independent occupied-set model. Existing accounting tests now resolve actual
  genesis NFT IDs instead of assuming sequential IDs. Three added frontend tests
  pin the hashes, collision-preview/owned-DNA transition and compact ID labels.
- The initial complete gate passed 500 tests and failed the stale composed-birth
  14M gas canary (minimum sample 14,570,501). The release script already uses three
  birth transactions. The revised canary checks those calls under explicit
  10M / 10M / 2M gas budgets and retains 30M composed containment. Production gas
  limits are unchanged. NFT-ID/art-run claim tests now allow 450K instead of 300K
  for added art-reservation writes. Runtime/initcode bytes: PSPStaker
  **14,243 / 14,609**, StakerDeployer **15,467 / 15,493**.
- Picker availability checks reject occupied art before approval; minted position
  cards read assigned DNA. Wallet, feed and ladder art share queries scoped by
  chain/staker/wallet and poll ownership. Long NFT IDs use compact labels while
  transaction/referral values retain full precision. Browser smoke-checked the
  rebuilt disconnected stake picker and play route against the existing testnet;
  this does not exercise fresh-contract claims or a wallet-signed transaction.
- Fresh factory/staker deployment is required, including for future rounds:
  existing factories embed the old creation code. Current testnet balances, NFTs,
  contracts and unrelated broadcast files are unchanged. No live transaction or
  domain operation was performed. Scope, codec limits and collision behavior:
  `docs/audit/2026-09-06-wallet-dna.md`.
- Source SHA-256 (sorted src/**/*.sol path + NUL + contents):
  `0175b88cf9ad42c52c6ccc6e08b52b28ac78bb2568f33d8393c9c6aa3f762021`.

## 2026-09-06 — Prominent predeposit countdown

- Replaced the small header chip with a full-width countdown panel using the
  existing seven-segment font, up to 104px digits. Separate time-unit labels,
  optional days and an elapsed-window label retain the actual predeposit timing
  and shared PhaseEngine heartbeat. Contract and transaction logic are unchanged.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **107 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Final responsive font adjustment
  also passes TypeScript/Vite. No new tests were added for this presentation change.
- Browser checked desktop and 390px/320px widths against the current elapsed
  predeposit window. Final 320px timer width/scrollWidth both measure 220px;
  digits fit their 68px columns. Viewport override restored. Existing mobile
  navigation overflow remains outside this change. No wallet transaction occurred.

## 2026-09-06 — Spawn visibility and current-round play state

- Baseline `2605bffa`. The play page treated any historical dead round as current
  settlement. It kept offering to spawn round 2 after round 2 existed and selected
  round 1's ladder beside round 2's clock. Current-round ID/hook now determine
  settlement, spawn eligibility, the board and claim data. A completed local spawn
  hides immediately; stale round-read errors suppress the action until recovery.
- The local detonation receipt is scoped by round ID. Detonate, spawn and claim
  controls reset with their contract/round targets. Board stale-data merging is
  restricted to the same hook. The existing pre-write factory check remains;
  checking disables repeat clicks and a backwards round mismatch stops the flow.
  Partial births retain the existing reservation/three-step resume behavior.
- `bash scripts/check-audit.sh`: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite pass. Five new frontend tests
  cover successor predeposit/active, subsequent detonation, delayed readers,
  matching claim targets, unknown state and RPC recovery. Existing warnings remain.
- Browser verified the rebuilt localhost play page on the actual active round 2:
  no spawn panel or stale round-1 banner, current live ladder/payouts match the
  55.25-mixETH pot. No wallet transaction or contract deployment occurred. This
  frontend fix works with the current testnet. Review and bounded variant search:
  `docs/audit/2026-09-06-round-ui-state.md`.

## 2026-09-06 — Landing manifesto and matching illustrations

- Rebuilt the explainer around the user's approved anti-meme copy: public pooled
  entry, the sine curve, staking fees, clock/ladder competition, NFT positions,
  external mixETH yield, settlement and permissionless respawn. Removed the
  rejected loss-value sentence. Kept the explicit practice-mixETH / 0% testnet
  yield note, exact ticket/time/fee rules, payout slider and rounding description.
- Eight CSS/SVG illustrations follow those sections in a responsive two-column
  layout. The detailed curve opens below the rules and reuses the same normalized
  sine geometry as the story thumbnail. A shared pause control and reduced-motion
  static frames cover all illustrations. The real clock still uses PhaseEngine.
- `bash scripts/check-audit.sh` passes: **502 Solidity tests / 67 suites**, **112
  frontend tests**, **11 verifier tests**, **155 ABI declarations**, **36 production
  size checks**, oracle/governance and TypeScript/Vite. A final copy/accessibility
  cleanup also passes TypeScript/Vite. Existing bundle-size warnings remain.
- Browser checked eight story sections at 1266px, 390px and 320px, with no story
  or landing-content horizontal overflow. Verified animation pause and the
  expandable curve. At 320px the landing client/scroll widths both equal 288px.
  Restored the viewport override. No new tests for this presentation-only change.
- Updated the local preview build only. Game contracts, transaction behavior,
  deployment configuration, hosted here.now sites and broadcast files are untouched.

## 2026-09-06 — Pepe resurrection and landing copy refinements

- Applied the requested "anti memecoin, memecoin" headline and exact new intro,
  including italic emphasis on "new". Added continued public settlement/respawn
  copy scoped to immutable deployed round code, with existing factory controls
  for future curves/art, stored UI and pending reservations stated in the rules.
- Replaced the respawn chart with a CSS sequence using the existing rendered pepe:
  fall/grayscale, rising ghost, RIP grave, then revival. The shared pause control
  covers it. Reduced motion shows the grave and living pepe together with an arrow.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Final wording adjustment also
  passes TypeScript/Vite. Existing bundle-size warnings remain.
- Browser inspected grave/ghost and revival frames and the longer headline at
  826px and 320px. Narrow landing and headline client/scroll widths both equal
  288px. Viewport override restored and the local preview rebuilt. No new tests
  for this presentation change. No contract, transaction or hosted-site changes.

## 2026-09-06 — Mobile header and navigation

- Replaced the crowded header below 1280px with a burger disclosure. Wallet access
  stays visible; navigation, the round clock, theme choices and testnet faucet
  move into a height-bounded scrollable menu. Expanded state/controls, Escape
  focus restoration, outside-pointer/focus dismissal, route closing and desktop
  resize closing are implemented. Hidden navigation is removed from keyboard flow.
- Mobile controls have 44px touch targets. Connected wallet names are bounded and
  truncated within the pepe button. The desktop header has enough room for its
  controls, and the predeposit link now preserves the graveyard link as well.
- Browser found an additional 8px play-page overflow in the slippage presets and
  custom input. That group now wraps; quote, slippage and transaction logic are
  unchanged. No page-wide overflow clipping was added.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. The final one-line swap layout
  adjustment also passes TypeScript/Vite. Existing bundle warnings remain.
- Browser checked the five routes at 320px with document width equal to viewport
  width, plus menu open/closed, navigation dismissal, outside dismissal, wallet
  chooser access and resize to the desktop header. Landing/play headers and
  documents measure 1280px at the desktop breakpoint. Viewport override restored.
  Connected-account and wrong-network states were reviewed in code, not exercised
  with a signed-in wallet. No wallet transaction, deployment or hosted-site update.

## 2026-09-06 — Random respawn pepes and PSP gravestone

- Replaced the grave's cross with PSP beneath RIP. Respawn starts with independent
  random artwork and rerolls between the ghost fading and the next pepe rising.
  The NFT illustration also gets its own random pepe instead of sharing the hero.
- Rerolls follow the existing CSS animation cycle, including its pause and reduced
  motion rules. No extra timer or animation-frame loop was introduced.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Existing bundle warnings remain.
- Browser verified RIP / PSP, changing respawn artwork across cycles, and stable
  artwork while paused. Local preview rebuilt. No new tests for this presentation
  change, contract changes or hosted-site update.

## 2026-09-06 — Remove illustration playback toggle

- Removed the landing page pause/play button, its React state and unused pause
  styles. Illustrations play automatically; system reduced-motion support remains.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Existing bundle warnings remain.
- Rebuilt and refreshed the local preview. Browser confirms the toggle is absent
  and the respawn animation is running. No new tests for this presentation change.

## 2026-09-06 — Carpet-bomb countdown title

- Added a pixel-font heading above the play clock. Active rounds identify the
  latest buyer from the existing ladder's first seat, using the shared verified
  subdomain lookup with an "anon pepe" fallback. "carpet bombing" is emphasized.
  The identity uses the clock's green, yellow or red phase with a subtle glow.
- Predeposit and settled states say "awaiting arming of carpet bomb". Long names
  can wrap, and no extra game polling or animation loop was introduced.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Existing bundle warnings remain.
- Browser checked the current settled round at regular and 320px widths. The
  heading uses Geist Pixel, and page width equals viewport width on mobile.
  Active identity and phase branches were reviewed in source; no live round was
  spawned for this UI check. Local preview rebuilt and viewport restored.

## 2026-09-06 — Combined ladder prize in the countdown headline

- The active headline now reads "[name] is carpet bombing for [amount] mixETH in:"
  with a larger gold-glowing prize. It sums the top buyer's holdings across every
  occupied ladder spot using the existing tested groupRoundWinners calculation:
  case-insensitive ownership, partial-ladder normalization and floor per seat.
  Incomplete occupied-seat data leaves the estimate pending.
- The amount beneath the clock is now labeled "total pot:". It shares the ladder
  pot snapshot with the headline once available. Existing between-round copy stays.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Existing bundle warnings remain.
- Browser checked the settled-round pot label at regular and 320px widths, with
  document width equal to viewport width on mobile. Active rendering was reviewed
  in source; payout aggregation is covered by the existing round-winners tests.
  Local preview rebuilt and viewport restored. No contract or hosted-site changes.

## 2026-09-06 — Remove active timer phase words

- Removed calm/heating/critical labels from the shared Clock component, covering
  full and compact timers. Phase colors still follow the existing PhaseEngine.
  Disarmed clock labels (at launch, settled and loading) remain contextual.
- Deterministic gate passes: **502 Solidity tests / 67 suites**, **112 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, oracle/governance and TypeScript/Vite. Existing bundle warnings remain.
- Browser verified the active full play clock and compact landing clock have no
  phase label and retain the yellow clock color. Local preview rebuilt and left
  on play. No new tests for this presentation change or contract changes.

## 2026-09-06 — Reliable trade feed and round totals

- Reproduced the delay: the current round was over 52,000 blocks after the
  configured factory deployment. Each mount scanned only 4,000 blocks per 12s
  poll and displayed partial/failed history as zero volume, zero fees and an
  empty tape. Both configured RPCs returned the recent round's logs successfully.
- The history reader now locates the current controller's inclusive construction
  block using its existing predepositState timestamp. Recent trades load first;
  bounded history pages catch up promptly, retain successful progress on retry,
  and coalesce concurrent polls. Four per-client/round sessions survive route
  changes. Round switches start with their own history.
- Totals remain pending until the round scan is complete. Failed refreshes retain
  known data, show reconnecting states and back off. Overlapping/reorganized logs
  replace earlier copies, and batch buys consume their individual TimeAdded events.
  Volume retains the existing buy-input plus sell-proceeds accounting; staker fees
  come from controller FeesAdded events. Removed the chart's "you are here" label.
- Added nine frontend regression tests for inclusive start lookup, late rounds,
  backfill, failed pages/refreshes, concurrency/round isolation, event aggregation,
  batch clock additions and short reorgs. Deterministic gate passes: **502 Solidity
  tests / 67 suites**, **121 frontend tests**, **11 verifier tests**, **155 ABI
  declarations**, **36 production size checks**, oracle/governance and TypeScript/
  Vite. Existing bundle warnings remain.
- A live round-3 reader completed in 5.5s from block 46464196, yielding two buys,
  420.69 mixETH volume and 25.2414 mixETH staker fees. Browser fresh-load checks
  showed loading placeholders followed by those trades and rounded totals; actual
  Stake → Play navigation retained populated data immediately. The graph label is
  absent. Local preview rebuilt. No contract, wallet or hosted-site changes.

## 2026-09-06 — Block-hash pseudorandom predeposit art

- Genesis art now uses a seed frozen from the previous block hash, chain and
  staker address at construction, then mixed with the wallet. Available previews
  remain stable across claim delays; different rounds have separate seeds. The
  preferred NFT ID remains the address, and stored DNA stays immutable.
- Canonical v2 trait reservations and bounded collision fallback still apply to
  all mint paths. The seed affects cosmetic art only. Chosen-art staking and the
  existing share/fee/accounting paths retain their behavior.
- Updated genesis properties, collision fixtures and real-V4 tiny-deposit claims.
  Replaying deployment at the same address with a different block hash changes
  DNA; reversed claims after 900 blocks preserve available previews. Same-block
  round separation and block-zero construction also pass. The frontend regression
  confirms each round's contract preview is used for the same unminted wallet.
- `bash scripts/check-audit.sh` passes: **505 Solidity tests / 67 suites**, **122
  frontend tests**, **11 verifier tests**, **155 ABI declarations**, **36 production
  size checks**, independent oracle/governance and TypeScript/Vite. The focused
  genesis suite passes all 14 tests, including fuzz and bounded-gas cases. Existing
  compiler and frontend bundle warnings remain. Local preview rebuilt.
- Fresh factory/staker deployment is required. Existing deployed NFTs and old
  factory successors keep their code. No deployment or wallet transaction was
  performed. See `docs/audit/2026-09-06-blockhash-pepes.md` for entropy assumptions,
  collision behavior and compatibility details.


## 2026-09-07 — The Rolling Paper

- Added `frontend/public/whitepaper.html`, a self-contained mainnet-design paper
  with embedded PSP art and fonts, a chapter rail, responsive mathematical
  figures, and print styling. Uses the site’s Geist Pixel accent. Includes the
  requested continued-mixETH-yield assumption and subtle rolling-paper humor.
- The six interactive figures cover the curve, capped clock, normalized ladder,
  fee allocation, earning-time withdrawal fees, and proportional redemption.
  Source review corrected the default uncapped wallet configuration and the
  referral qualification check at binding rather than each payout.
- `bash scripts/check-audit.sh` passes: **505 Solidity tests / 67 suites**,
  **122 frontend tests**, **11 verifier tests**, **155 ABI declarations**,
  **36 production size checks**, independent oracle/governance and TypeScript/
  Vite. Existing compiler/frontend bundle warnings remain. Final TypeScript/Vite
  build after editorial amendments also passes; the exported HTML matches source.
- A temporary Node check validated script initialization and input handlers,
  embedded assets, anchor targets, curve calibration and monotonicity over 20,005
  samples, fee bounds, clock minimum/expiry/cap, ladder normalization, earned-fee
  survival, and complete redemption boundaries. No new permanent test suite or
  browser-automation QA was added for this document. Local preview refreshed.
- No game-contract, live configuration, deployment, or wallet changes.


## 2026-09-07 — Rolling Paper: anti-memecoin thesis and reincarnation

- Replaced the sidebar sigma mark with a decorative random Pepe on each document
  load, using the embedded existing PSP renderer and trait data. A static Pepe
  remains available without JavaScript; no wallet reads or NFT ID assumptions.
- Made “the anti-memecoin, memecoin” explicit on the cover and in the opening
  argument and fee discussion. Expanded death/reincarnation around retained
  community and history, separate round backing, preserved old claims, and
  voluntary re-entry instead of disposable copycat launches.
- `bash scripts/check-audit.sh` passes: **505 Solidity tests / 67 suites**,
  **122 frontend tests**, **11 verifier tests**, **155 ABI declarations**,
  **36 production size checks**, oracle/governance and TypeScript/Vite.
  Existing bundle warnings remain. Exported paper matches the standalone source.
- Temporary document checks pass; two controlled load seeds yield different
  sidebar Pepes, with exactly one randomization per load. Five DNA samples
  match the canonical project renderer byte-for-byte. Existing mathematical
  figure checks also pass. Local preview refreshed; no browser-automation QA
  or new permanent test suite was added for the editorial changes.


## 2026-09-07 — Fresh Base Sepolia deployment preparation

- Added `scripts/deployment/base-sepolia.mjs`. Its default is a disposable local
  Base Sepolia fork. Live writes require an explicit broadcast flag, named
  encrypted keystore, sender, chain/PoolManager checks and a clean reviewed
  revision rechecked before each deployment pass. Separate per-run receipts,
  cache, build inputs and exports preserve the existing release and UI config.
- Aligned scripts and `example.env` with the current playtest profile: two-hour
  predeposit, one-hour vest (six ten-minute epochs), two-hour clock, uncapped
  per-wallet deposits within the 500 mixETH global cap. Predeposit accepts one
  wei; active buys/tickets remain 0.005 mixETH and add up to 260 seconds per unit.
  Testnet embedded HTML remains read-only. Naming remains a separate rollout.
- Added shared deployment preflights, current-round reinvestor wiring checks,
  and recovery scripts that preserve reservations and completed birth phases.
  Fixed reservation gas estimation after an actual local broadcast exhausted
  the simulation-derived allowance. Both fresh/recovery paths now specify a
  15,000,000-gas reservation call. The bounded miner can still exhaust its search
  on an unlucky block; retry only the unfinished phase in a later block.
- The schema-3 manifest checks 17 executable artifacts except compiler-declared
  immutable slots, hook creation-code shards, reciprocal wiring, feature
  versions, fees and four-field timings at one block. Frontend history begins
  at a verified canonical factory CREATE receipt. Exports leave naming disabled
  and never copy deployment credentials into frontend configuration.
- Final deterministic gate passed: **513 Solidity tests / 68 suites**,
  **133 frontend tests**, **11 verifier tests**, **155 ABI declarations**,
  **36 production size checks**, independent oracle/governance and TypeScript/
  Vite. This includes eight deployment-script regressions and eleven new JS
  runner/manifest tests. Existing compiler/bundle warnings remain. The script
  test harness uses the shared helpers directly, avoiding an embedded copy of
  the complete deployment script.
- Successful local rehearsal: `out/releases/base-sepolia-rehearsal-2026-09-07-r4/`.
  **17/17 deployment receipts succeeded**; total gas **53,126,650**, largest
  transaction **9,049,335**. Forge preserved the reservation's explicit gas
  limit (`isFixedGasLimit=true`); that call used **4,341,384** gas. Both opt-in
  release tests passed against the freshly deployed contracts at local block
  **46,473,483**: predeposit/claim, block-hash art and uniqueness, atomic referral
  rollback/binding/reset, individual approvals, safe transfers, owner-attributed
  reinvestment, two rounds, old-round fees and exits.
- The rehearsal records source base `8805c023` plus the then-uncommitted changes
  (`sourceDirty=true`, `rehearsal=true`). Its node stopped afterwards; its
  addresses/frontend env are local evidence only. Public source verification
  remains part of the explicit live command. No public-chain transactions,
  mainnet/name-custody actions, production-contract edits, or active UI env
  changes were made. See `docs/audit/BASE-SEPOLIA-DEPLOY.md` for release/recovery
  commands and `result.json` in the rehearsal directory for completion status.


## 2026-09-07 — Referral sharing on X

- Added a shared post preview to the stake and predeposit referral areas: twenty
  quips with reroll, selected NFT art from on-chain DNA/descriptor, and the full
  registry/network-scoped referral URL. Testnet posts identify the playtest.
- Export prepares a crisp 828×828 PNG for the clipboard. X Web Intent prefills
  the quip and URL; the user pastes the image and submits the post. PNG download
  and a normal composer link handle clipboard denial and blocked popups.
  Wallet/staker/NFT/link changes reset the panel. Existing eligibility and
  compatible-registry guards remain. No X credentials or posting service added.
- Deterministic gate passed: **513 Solidity tests / 68 suites**, **139 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, independent oracle/governance and TypeScript/Vite. Six new frontend
  regressions cover uint256 referral scope, quip budget/reroll, network labels,
  canonical selected art including DNA zero, and retryable RPC failures.
- Chromium smoke check used mocked chain reads and intercepted X opening. Actual
  image clipboard read returned a 14,508-byte 828×828 PNG. Checked 375px/desktop
  layouts, denial/download fallback, reroll, selection and wallet resets, and
  eligibility guards. Inspected both the mobile panel and downloaded art.
  No X post or public-chain transaction was submitted. No contracts/env changed.


## 2026-09-07 — Fresh Base Sepolia release and local UI switch

- User authorized live deployment and UI rewiring. Deployed clean source
  **`c724d124e924973d2888c0ed185902c581dbb36b`** from an isolated checkout, preserving
  unrelated whitepaper/GATE-LOG work and old broadcast records. Used the existing
  testnet signer through a temporary encrypted keystore, removed after completion.
- Factory **`0xbbd703ebdab9f0dd4beaa9855d758028f115dacf`**, created in block
  **46,490,865**. **17/17 live receipts succeeded**, total gas **52,032,034**,
  largest transaction **9,049,335**. Genesis and the second-pass reinvestor are
  fully wired. The manifest pins block **46,490,893** and all feature versions.
- Deterministic gate: **513 Solidity tests / 68 suites**, **139 frontend tests**,
  **11 verifier tests**, **155 ABI declarations**, **36 production size checks**,
  independent oracle/governance and TypeScript/Vite passed. The clean Solidity
  compilation took 1,695 seconds. Existing compiler/bundle warnings remain.
- Both deployed-release tests passed on a local fork: fresh feature/round-reset
  canary and two-round lifecycle/old exits. Source verification returned **17/17
  creation/runtime matches** on Sourcify. These are executable-code matches
  (`bytecodeHash=none`), not metadata-backed exact-source matches.
- Public manifest, receipts and verification are under
  `docs/audit/deployments/base-sepolia-2026-09-07*.json`. Full run output was
  preserved in ignored `out/releases/base-sepolia-live-2026-09-07-c724d124/`.
- Backed up prior UI settings and applied the verified export to local dev and
  production overrides. Removed the historical hardcoded start block from the
  production defaults. The generated overrides supply the correct history start,
  factory, routers, mixETH, faucet and reinvestor plus primary/fallback public RPCs.
- Rebuilt and served at **http://127.0.0.1:4173/#/predeposit**. Chromium checked all
  five routes against the fresh factory/round 1, a live countdown and 500 mixETH
  headroom. A 390px mobile check showed no horizontal overflow; no page errors.
  Desktop and mobile screenshots were inspected. Browser-wallet gameplay remains
  the user's playtest; automated lifecycle writes were confined to the local fork.
- Live round 1 starts empty in predeposit. Public launch is available at the
  500 mixETH cap or after **2026-09-07 05:00:28 UTC**. Naming is disabled pending
  its separate Ethereum registrar/gate/verifier/custody release. Earlier contracts
  retain their balances/NFTs; hosted here.now previews were not changed.


## 2026-09-07 — Shared predeposit/play countdown presentation

- Predeposit now uses the same Clock instrument and shared full-width ClockBand
  as play, with a centered pixel-font title and dark timer stage above the forms.
  Its explicit deadline uses the existing PhaseEngine frame subscription without
  changing the global detonation deadline or subscribing to purchase injections.
- Deterministic gate passed: **513 Solidity tests / 68 suites**, **139 frontend
  tests**, **11 verifier tests**, **155 ABI declarations**, **36 production size
  checks**, independent oracle/governance and TypeScript/Vite. Contracts unchanged.
- Browser checks matched timer font, size, padding and borders between the pages,
  checked full-width layout, ticking and zero-clamped expiry, and found no mobile
  overflow at 390px. Desktop/mobile screenshots inspected. Built preview updated.
- Confirmed pending fees survive detonation and remain on the NFT. Graveyard
  unlock settles fees; failed payout preserves credit on the surviving NFT.
  Explicit claims remain available after withdrawal; transfers carry entitlement.

## 2026-09-07 — Predeposit layout and graveyard collections

- Removed the predeposit referral sharing panel, expanded deposit cards to the available width, and matched introductory copy to the body font. Incoming referral capture remains supported.
- Graveyard enumerates empty owned NFTs as well as funded positions. Unlocked NFTs appear in the dead pepe collection, with claim mixETH actions wherever pending fees remain. Art reads the selected round staker's on-chain DNA.
- Validation: deterministic check-audit.sh passed (513 Solidity tests across 68 suites, 139 frontend tests, verifier/ABI/size gates and production build). Final typography-only adjustment also production-built. Predeposit browser checks passed at 1280px and 390px with full-width deposit cards and no horizontal overflow. Live fresh deployment has no dead-round NFTs yet, so wallet collection transactions were not exercised on testnet.

## 2026-09-07 — Predeposit ticket stamps

- Replaced round, mode, cap and window pill tags with pixel-cut perforated stamps using PSP theme colors and type.
- check-audit.sh passed: 513 Solidity tests, 139 frontend tests, remaining verifier/ABI/size gates and production build. Browser checks at 1280px and 390px passed with no horizontal overflow; mobile screenshot inspected.

## 2026-09-07 — Ticket alignment and redundant status

- Standardized predeposit stamps to 30px with vertically centered text. Removed the duplicate predeposit-mode stamp while retaining round and relevant status stamps.
- Height change passed check-audit.sh and browser measurements at 1280px and 390px. Final conditional label removal production-built.

## 2026-09-07 — Stake identity layout, fees and Pepe deck

- Moved fee summary and claim/reinvest actions below the art/stat columns, with responsive full-width controls. Identity title is staked position(s).
- Added an accessible clickable Pepe deck using owned IDs and their on-chain DNA. Exposed cards promote to the top with a shuffle animation; large collections have cycling controls and reduced-motion preferences are respected.
- Earned fees use current positions.feesPaid plus pendingFeesOf; claims and reinvestments preserve the total. This is current-position accounting, not wallet lifetime history: contract withdrawal clears position feesPaid. Missing reads show a loading value.
- check-audit.sh passed: 513 Solidity tests, 141 frontend tests, verifier/ABI/size gates and production build. Added fee claim-invariance/missing-read tests. Temporary browser fixture checked two-Pepe edge clicks, action containment and no overflow at 1280px/390px; screenshots inspected. Fixture removed.

## 2026-09-07 — Bulk reinvest approval flow

- Bulk reinvest requests one explicitly labeled collection approval instead of per-NFT approval transactions. Subsequent calls use the existing atomic reinvestAll contract entry point. Individual-position approval scope remains unchanged.
- Minimum fee check runs before approval and is refreshed afterward. UI shows combined eligible fees and position count; withdrawing positions remain claim-only. First use requires approval and reinvest transactions; approved use requires one reinvest transaction.
- check-audit.sh passed, including 513 Solidity tests and 143 frontend tests. New tests cover single collection approval, reuse, ownership changes and wallet-session changes. Production UI rebuilt locally.

## 2026-09-07 — Ladder rank labels

- Display #1–#10 from seat order instead of cumulative ticket serials. Large purchases no longer overflow the rank label. Payout and ordering logic unchanged.
- check-audit.sh passed (513 Solidity, 143 frontend tests and remaining gates/build). Browser assertion confirmed all ten rank labels on the rebuilt local play page.

## 2026-09-07 — Explain withdrawing Pepe exclusion

- Verified connected playtest wallet on Base Sepolia: three owned positions, one withdrawing with 181.1689 mixETH pending; other two have 101.5757 mixETH combined. The different claim/reinvest amounts reflect contract eligibility.
- Added an adjacent explanation with withdrawing position count, excluded fees and the existing cancel-withdrawal path. No automatic cancellation or contract changes.
- check-audit.sh passed (513 Solidity, 143 frontend tests and remaining gates/build).

## 2026-09-07 — Refresh pepetesters activation preparation

- Rechecked mainnet parent custody, expiry and WNS runtime; signer address and private permissions verified. Updated verifier template for current Base Sepolia factory bbd703…dacf.
- DeployRemoteNames simulation passed: 3,922,741 estimated gas, 0.000349831654626551 ETH sampled estimate excluding custody/activation. No broadcast or custody change. Verifier/server tests: 11 passed.
- Added reviewable activation runbook and parent snapshot. Full gate rerun stopped during compilation; this preparation changes configuration/docs only, and the preceding full gate passed on unchanged contract/frontend source.

## 2026-09-07 — Activate pepetesters registry

- User explicitly authorized real deployment, domain custody transfer and admin recovery using the deployer in .env. Existing owner-only recoverParent already supplies the requested transfer-back function.
- Deployed Ethereum gate 0xd09deaaa17528748a781024213249d5c89bb6b11 and registrar 0xde0f25e61767bc115bf67915469a1e16fd0087aa. Deployer is admin of both. Four confirmed transactions, total 0.000127937699004926 ETH. Parent safely transferred, recovery simulated successfully, then registration enabled.
- Verified immutable configuration and runtime, plus Sourcify v2 creation/runtime matches for both contracts. Local permit service running with dedicated key and current Base Sepolia factory; UI env updated and production-built. Browser confirms enabled alias form; permit endpoint rejects absent commitment. No name minted on behalf of the user.
- Updated operation/recovery instructions and saved public receipts. Public HTTPS verifier hosting and a public UI republish remain separate; local setup is active.

## 2026-09-08 — predeposit starts at final staged wiring

Moved predeposit start from constructor time to first hook wiring. Deposits and
launch reject before wiring, and expiry remains false until initialized.
Delayed genesis and successor regressions cover 24-hour staged-birth pauses.
`bash scripts/check-audit.sh` passed: 514 Solidity tests / 68 suites, production
size limits, governance gate, independent sine oracle, ABI checks, frontend and
name-verifier tests, and TypeScript/Vite build. Deployment follows separately.

## 2026-09-08 — fresh Base Sepolia window-fix release

Source `2edcd348`; dry-run passed, 17/17 live deployment receipts succeeded.
Factory `0xa3958145ab9a87e01a10ca3f3c404f5898f41a2f` verified wiring and timing:
predepositStartTime equals final RoundDeployed timestamp 1788843992.
Both BaseSepoliaRelease fork lifecycle tests passed; Sourcify matched 17/17
creation/runtime pairs. Ethereum eligibility gate rotated to the fresh factory,
verified 1/1, registrar re-enabled, and local verifier restarted. UI build passed
with new addresses, retaining the existing registrar and namespace.

## 2026-09-08 — wallet atomic approval batches

- Frontend detects EIP-5792 atomic capability per account and target chain
  (`supported` or `ready`), including EIP-7702 upgrade-capable wallets.
- Swaps, predeposits, staking, position top-ups, and reinvestment combine
  required approvals and execution with `forceAtomic: true`. Unsupported
  wallets retain confirmed sequential writes. Submitted batches are never
  replayed as a fallback. Existing round/target checks apply to every call.
- Success requires one successful atomic receipt plus independent target-chain
  receipt confirmation. Toasts retain actual transaction explorer links.
- WalletChan connection entry uses its official `com.walletchan` EIP-6963
  announcement and icon from https://github.com/apoorvlathey/walletchan.
- `npm --prefix frontend test`: 160 passing; production build passed.
  Local browser smoke: WalletChan entry and icon visible. Real-wallet signing
  was not performed. Contracts and deployment addresses unchanged.

## 2026-09-08 — chosen predeposit claim art (source, not deployed)

- Added controller `claimPredepositPSPWithPepe(id)` and controller-only staker
  `claimGenesisShareWithPepe`. Selected and random claims share accounting.
  Exact selected art uses the existing permanent trait reservation registry.
- Tests cover exact preview DNA, duplicate claims, taken IDs, rendered-trait
  aliases, zero IDs, unauthorized callers, retryability, fee/principal parity,
  and claims/withdrawals after detonation.
- `bash scripts/check-audit.sh`: **523 Solidity tests / 69 suites**, **160
  frontend tests**, **11 name-verifier tests**, **157 ABI declarations**, **36
  production size checks**, oracle, no-governance and frontend build passed.
- Runtime bytes: PSPStaker 14,728; RoundController 11,970; StakerDeployer 16,066;
  ControllerDeployer 22,896. All within EIP-170.
- Mobile browser fixture: six candidates, selected-art state, pending controls
  disabled, claim-specific wording, and no overflow at 390px.
- Fresh deployment required. Existing deployed addresses were not changed.

## 2026-09-08 — chosen-art differential security review

- Independent authorization/collision, accounting, and frontend reviews of
  `8d10592a` found no new fund-loss or authorization flaw.
- Fixed two UI correctness issues: duplicate genesis picker in ordinary staking,
  and stale account/round responses mutating current claim display/selection.
- Added max-ID/double-claim, pre-launch retry, deferred payout/exact recovery,
  and full touched-storage rollback regressions through the chosen entry point.
- Final `bash scripts/check-audit.sh`: **527 Solidity tests / 69 suites**,
  **160 frontend tests**, **11 verifier tests**, **157 ABI declarations**,
  **36 production size checks**, oracle/governance and production build passed.
- Report: `docs/audit/PSP_DIFFERENTIAL_REVIEW_2026-09-08.md`.
  Contracts unchanged by this review; source feature remains undeployed.

## 2026-09-08 — reserve chosen art during predeposit

- `predepositWithPepe` reserves a funded depositor's ID and canonical art atomically.
  Top-ups keep the choice; both claim selectors honor it after launch/detonation.
- Shared occupied-ID/art indexes include reservations. Ordinary and automatic
  mints cannot consume them. Failed collisions roll back transfers and accounting.
- Predeposit UI includes the picker and reserved-face preview. Play's predeposit
  shortcut links to that page. Existing deployed controllers remain unchanged.
- `bash scripts/check-audit.sh` passed: **531 Solidity tests / 69 suites**,
  **160 frontend tests**, **11 verifier tests**, **159 ABI declarations**, **36
  production size checks**, independent oracle, no-governance and TS/Vite build.
- 390px browser picker fixture passed: six faces, selection, deposit wording,
  pending-state lock, and no horizontal overflow. No live transactions/deployment.
- See `docs/audit/2026-09-08-reserved-predeposit-art.md`.

## 2026-09-09 — 24-hour / 1,000 mixETH / 69:04:20 release inputs

- Global predeposit cap is 1,000 mixETH. Testnet profile uses 86,400 seconds
  before launch and a 248,660-second active clock cap. Wallets remain uncapped;
  one-hour withdrawal vest is preserved. Deposit art reservation v2 included.
- Updated cap fixtures, deployment checks, rolling paper examples, landing copy
  and footer paper link. The initial run exposed two stale 500-cap test fixtures;
  corrected fixture amounts and reran the complete gate.
- Full gate passed: 531 Solidity tests / 69 suites, 160 frontend tests,
  11 verifier tests, 159 ABI declarations, 36 production size checks, oracle,
  governance and frontend build. Deployment simulation succeeded without broadcast.
- Paper browser checks passed at 390/1280px: clock clamp 248,660 seconds,
  900 mixETH boot backing, zero-time rejection, no overflow or script errors.

## 2026-09-09 — deployed and published

Release `302e233c`: factory `0x182307cfd9d1fac0b2e69cb862e993314332d2cb`.
All 17 PSP receipts succeeded, 17/17 Sourcify matches, both deployed lifecycle
fork tests passed. Live profile and mobile UI checks passed. Existing WNS
registrar retained; its fresh gate targets this factory and registration is enabled.
Local name verifier updated. See `docs/audit/2026-09-09-release.md` and manifests.
UI: https://stormy-quill-wawf.here.now/ . Paper: https://deep-pepper-sy7v.here.now/ .
Footer links to the paper. Both are anonymous 24-hour publications.

## 2026-09-10 — expanded Studio art integration (source only)

- Added art release 2: 12/11/11/12/11/10/10/10 traits, 191,664,000 canonical
  combinations. Studio text recompiles byte-identically to its exported Solidity.
  Original art, descriptor, browser JSON, compiler and golden files are unchanged.
- New immutable SSTORE2 descriptor: runtime 9,470 bytes, initcode 23,781 bytes;
  art store 11,731 bytes including STOP. Versioned staker collision keys and
  round-aware UI previews; fresh deployment and source-verification scripts wired.
- `bash scripts/check-audit.sh` passed: **536 tests / 70 suites**, **160 frontend
  tests**, **11 verifier tests**, **161 ABI declarations**, **38 production size
  checks**, independent sine oracle, no-governance gate, TypeScript/Vite build.
  Log: `/tmp/expanded-gate.log`.
- Final focused `ExpandedPepeArtTest`: **6/6 passed**, including 256 fuzz cases,
  client/Solidity SVG parity for both versions, exact stored bytes and new metadata,
  version pinning, unknown-version rejection, expanded reservation/claim after
  detonation/transfer, and old aliases becoming distinct new-version art. This
  adds one test beyond the full run above (537 distinct tests covered). The
  focused pass also follows moving the new error declaration into the existing
  error block. Log: `/tmp/expanded-final-test.log`.
- Frozen Studio compiler tests passed. A 390px browser fixture verified six
  expanded previews, exact version-2 SVG, selection, pending lock and no overflow.
  Contact sheet inspected at `/tmp/expanded-preview.png`.
- No contracts deployed, no live addresses changed. See `docs/art/EXPANDED.md`.

## 2026-09-10 — fresh expanded-art deployment and compact predeposit UI

- Release `57f112a5`, factory `0xe4bf7a7450b580fef3a5965e4f3896e736e06dd2`.
- Deterministic gate: 537 Solidity tests / 70 suites, 160 frontend tests,
  11 verifier tests, 161 ABI declarations and 38 size checks passed; oracle,
  governance, TypeScript/Vite and expanded-art parity gates passed.
- Rehearsal and live-deployment lifecycle tests each passed 2/2.
- All 17 deployment receipts succeeded. Manifest checks bytecode, exact art
  storage and wiring. Profile: 24h predeposit, 1000 mixETH cap, 04:20:00 clock.
- Sourcify matched 16/17. Its Linux compiler segfaults on the new descriptor,
  including isolated-source retry. Local runtime and art bytes match.
- Desktop 1366×768 contains the predeposit controls; mobile390px has no
  horizontal overflow. UI rebuilt against confirmed contracts.
- Existing Ethereum registrar retained, gate rotated and local verifier
  rewired. See `docs/audit/2026-09-10-release.md` and deployment records.

## 2026-09-11 — linear ladder tickets (source only)

`bash scripts/check-audit.sh` passed: 540 Solidity tests / 70 suites,
165 frontend tests, 11 name-verifier tests, 164 ABI entries, 38 production
artifact size checks, independent sine oracle, art fixtures, no-governance
check, TypeScript and Vite build. CurveHook runtime: 23,536 bytes.

Tickets add 69 seconds. The price starts at 0.005 mixETH and rises linearly
by 0.42% of that base per additional mixETH in the pot after genesis.
Purchases use the pre-trade price. Tests cover fractional growth, zero-ticket
purchases, ten-ticket time additions, and stateful buy/sell sequences.
Both paper routes load, and the whitepaper interactive figures pass at
1440px and 390px, including the new pot-growth example.
Existing deployments retain their original rules. No deployment was sent.

## 2026-09-12 — Anvil ticket lifecycle

Local-only end-to-end verification: 16 deployment receipts succeeded; 42
checked action receipts (38 success, four expected reverts). Two rounds
exercised with 24h predeposit, 1,000 mixETH cap, 4h20m maximum clock and the
new 69-second linear tickets. Real V4 / clock / stateful local-fork suites:
35 passed. Isolated production UI passed at 1440px and 390px.
See `docs/audit/2026-09-12-anvil-tickets.md` for coverage and the zero-output
curve limit observed after the 10-million-mixETH stress buy.

## 2026-09-13: final spec, source and local verification

Default profile: three-day uncapped IBCO, 69:04:20 maximum clock, 69 seconds per whole ticket and a four-week withdrawal horizon. Constructor overrides remain available. The curve scales with each net IBCO raise, using a 7.5-times opening ramp and 800-times launch-price rise to the third wave. Locked earning PSP is displayed as lePSP.

The full deterministic gate passed: **553 Solidity tests / 72 suites**, **175 frontend tests**, **11 verifier tests**, **165 ABI declarations** and **38 production artifact size checks**. Independent oracle, art, governance, TypeScript and Vite checks passed. CurveHook runtime is **23,899 bytes**, with **677 bytes** of headroom.

Local Anvil verification passed: **16 deployment receipts**, **44 checked action receipts** (39 success, five expected reverts), two rounds and **35 local-fork tests**. Gross IBCOs of 2,000 and 5,000 mixETH scale the third-wave targets to 40,000 and 100,000 reserves. The delayed successor receives a fresh three-day window. Both frontend calculations match the actual curve tuples. Prototype tests: **25/25 passed**.

Includes full-precision claim and redemption arithmetic, invalid-deposit rollback, signed-128 swap bounds and protection against oversized factory donations. Existing public deployments remain unchanged. See [verification](docs/audit/2026-09-13-final-spec.md) and [the final spec](docs/FINAL-SPEC.md).

## September 13 — live alternative UI, 600-second clocks

553 Solidity tests / 72 suites, 177 frontend tests and 11 verifier tests pass.
The deterministic gate passes. A fresh Base Sepolia rehearsal and the live
deployment each pass both deployed-code lifecycle tests. All 17 live deployment
receipts succeed. The alternative UI uses actual contract state and transactions.
Browser checks cover reserved-art deposit, buy, genesis claim and graveyard
controls, with equal trade-panel heights and no mobile horizontal overflow.
See `docs/audit/2026-09-13-alt-ui.md`.

## 2026-09-13 — claimable referral rewards (source only)

- `bash scripts/check-audit.sh`: PASS. 569 Solidity tests / 74 suites,
  185 frontend tests, 11 name-verifier tests. Art, ABI (168 entries),
  independent curve oracle, governance exclusion, TypeScript and Vite build passed.
- Runtime size gate: PASS. CurveHook 24,019 bytes; ControllerDeployer
  17,834; PSPReferralRegistry 7,434; ReferralRegistryInitCode 8,131.
- Local deployment simulation: `PSP_ANVIL=1 PSP_TESTNET=0
  PSP_PREDEPOSIT_SEC=600 PSP_DET_SEC=600 forge script script/DeployPSP.s.sol`
  passed without broadcasting.
- Added funded referral escrow and wallet claims that survive NFT transfer,
  withdrawal, detonation and successor birth. Sixteen added contract tests
  cover rewards and creation-code helper behavior, including conservation fuzzing.
- Stake and graveyard use versioned claim controls with confirmed transactions.
  Creation-code helper is included in manifest and source-verification tooling.
- Existing on-chain deployments and hosted sites were not changed.
  See `docs/audit/2026-09-13-referral-rewards.md`.

2026-09-14 — DEPLOYMENT-SPEC FULL AGENTIC AUDIT (orchestrator + 4 fresh-eyes lanes, evm-cortex): NO Critical/High; 2 Medium (L-M1 vest 1-5s timing word strands pool — one-line fix pending; N-1 v2-descriptor-on-v1-factory duplicate art — procedure-gated), 5 Low, dynamic fee/ticket/clock/economic core PROVEN sound (bit-exact oracle 60/60 vs compiled SineMath, ~50k adversarial points, round trips −4.95%..−19%). GATES: branch AS PUSHED DID NOT COMPILE — SineCustodyInvariants.t.sol still on v1 field names; auditor migrated it (test-only) → forge 583 pass/1 env-fail/3 skip; deep fuzz P1/P2 @2000 runs green; slither 0H/0M; no-gov clean. Full report: audits/2026-09-13-deployment-spec/REPORT.md. Pre-mainnet: land the L-M1 guard + commit the harness migration + spec language for window/dust semantics.

2026-09-14 — AUDIT RESOLUTIONS LANDED: L-M1 FIXED in code — RoundController constructor now rejects VEST_DURATION < 6 (TimingsIncomplete, subsumes zero-check) at the decode site; guards all deployment paths incl. direct vessel births. Regression test test_C3_RejectsSubEpochalVest: vest 1-5s hand-assembled words each revert at decode, vest=6 boundary deploys (VEST_DURATION()==6). N-1 ACCEPTED procedurally (one eternal factory, Sept-9 descriptor never touched, future art = new version alongside; frontend soft-locks folded DNA KEYS across rounds for cross-round uniqueness — chosen-ID art is round-independent keccak(id), alias ids exist so key-lock not id-lock). GATES: forge test 584 pass / 1 known WNS_FORK_RPC_URL env-fail / 3 skip (C3 suite 9/9 incl. new regression + EIP-170 sizes unchanged: RoundController 12.8kB/24.6kB). Resolutions appended to audits/2026-09-13-deployment-spec/REPORT.md.

2026-09-14 — GRAVEYARD ONE-CLICK EXIT + BADGE RELIABILITY: (1) src/PSPGraveZap.sol NEW — exit(hook, staker, pepeIds, pspIn, minMixOut, deadline) one-tx exit: hook.claimPotFor(user) pot→user direct, staker.claimAllTo fees→user (zero-guarded), staker.withdrawFor per-pepe unlock PSP→owner, hook.redeemBacking fee-free pro-rata redemption with proceeds forwarded. Holds no funds; unstaked ids fail loud. (2) CurveHook: +claimPotFor(address) (pays the seat owner, anyone may call — third parties can only CREDIT the owner); claimPot/claimDeployerCredit deduped via _payMix → CurveHook 23,918B (WAS 24,019B pre-change; 500B-headroom gate green). (3) PSPStaker: +withdrawFor(pepeId) operator path — principal AND fees always to the OWNER (operators already hold strictly more power via NFT transfer; no new theft surface). (4) B6_GraveZap.t.sol 7/7 on the real-pool rig (real launch/buys/locks/detonation; minOut atomicity; stranger rejection; owner-only payouts; zero-fee skip; deadline). NOTE: harness router buys attribute seats to its internal swapper (trader = hookData identity) — B6 buys via zapIn.buyWithMix. (5) Frontend: graveyard badges now archive-state-independent (Transfer-log-derived settlement owner, 50k-block windows, per-hook winners cache) — BOTH public Base Sepolia RPCs prune historical state within days (all 3 dead rounds already unreadable via ownerOf-at-block); DeadRoundCard gained "exit round — one transaction" (VITE_GRAVE_ZAP-gated) with the exact line "claim X mixETH · unlock Y PSP · convert P PSP → Z mixETH", approvals bundled via writeWithApprovals (atomic wallets = one signature). vite/tsc build clean. LIVE-TESTNET CAVEAT: claimPotFor/withdrawFor exist only in NEW bytecode — deployed Sept-7-factory rounds keep the granular flow; the zap activates with the eternal factory deploy + VITE_GRAVE_ZAP.

2026-09-14 — SINGLE-SINE SPEC v3 (`single-sine-spec`): one continuous tilted-sine curve through IBCO and active trading; softened cube-root growth (1,000× launch spot by the tenth wave); pot-priced tickets at pot/10,000 with the active minimum exactly one spot; sqrt wavelength scaling (lam = 955·√(boot/450)); reserve domain target+64 waves with explicit SineV3Domain capacity errors; ONE shared read-only SineV3Table (12,128 B) pinned in the factory from genesis. Ticket-intent guard: 64-byte hookData {trader, maxTicketPrice} — guarded zap/registry routes revert TicketPriceMoved when the pot reprices between quote and settlement.

GATES (homebrew node 25 in PATH — /usr/local node 20 rejects --experimental-strip-types): forge **600 passed / 0 failed**; slither 0 High / 0 Medium; no-governance clean; sizes **42 artifacts** — CurveHook runtime **20,228 B** (24,019 pre-v3), SineV3Math 12,128 B; independent Decimal and generated-knot sine oracles match; **ABI 172**; **185 frontend + 11 name node tests**; tsc/vite build and build:alt green.

LOCAL ANVIL LIFECYCLE (fresh chain, disposable keys): **17/17 deployment receipts** — SineV3Math deploys in its own broadcast before the factory (fixes the nested-broadcast revert); **44 checked action receipts** (38 success, 6 expected reverts incl. the below-minimum buy and the domain-piercing whale overspend: below the tenth-wave target buys skim 10% to fees, so the overspend is gross·10/9 over the curve headroom); two rounds — 2,000-mix genesis (boot 1,800, lam 1,910, target 20,900, q0 ≈ 57,318 PSP, launch spot 0.02) and 5,000-mix rebirth (boot 4,500, lam 955·√10 ≈ 3,020, q0 ≈ 202,528, spot 0.05); sell fees reprice tickets without adding seats or time; **35 local-fork tests** green incl. the solvency invariant (64 runs / 2,048 calls, 0 reverts).

Settlement bug fixed en route: the sell inverter's proportional seed was subtracted from R instead of used as the candidate — sells of ~0.2% of supply reverted ZeroOutput (caught by the custody fuzz; now matches manual bisection to the wei). No public deployment, nothing published; existing rounds unchanged. Spec: docs/FINAL-SPEC.md; notes: docs/audit/2026-09-14-single-sine-v3.md.



2026-09-15 — SINGLE-SINE-SPEC REVIEW: RELEASE BLOCKED. Reviewed a80984c8 against the original handoff and e8d24e4f baseline, including the intervening graveyard router. Fixed locally: approved-zap fee redirection, incomplete sell inverse, buy-quote range checks, authenticated reinvestment hook, v3 deployment/manifest/source-verification tooling, inactive chart cache, exact dynamic minima, and stale explainer math. Tightened oracle tolerances without changing reference data. Three required adjacent-wei monotonicity regressions remain failing; fixed -16/+64 table bounds also remain an unapproved spec deviation.

GATES: bash scripts/check-audit.sh exits 1 — 607 Solidity tests pass, 3 fail, 0 skip, 81 suites (610 total). All failures are SineV3ReviewRegressionTest price/supply monotonicity pins. Remaining deterministic checks ran separately: art/renderer fixtures pass; no-governance clean; 42 production size checks pass; legacy oracle and v3 generated files match; ABI 172; frontend 207/207; name tests 11/11; TypeScript and normal/alternative Vite builds pass. Vite retains its large-chunk advisory. Runtimes: CurveHook 20,261 B; SineV3Math 12,162 B; PSPFactory 19,795 B; PSPReinvestor 5,297 B. No gate was weakened or failing assertion excluded.

LOCAL LIFECYCLE: fresh disposable Anvil on chain31337 — 18/18 deployment receipts, 46 checked actions (39 success, 7 expected revert), 27 runtime/data checks, two rounds. Maximum action gas 9,797,172. Separate funded real-V4 inverse regression passes; repaired wave63 sale uses 6,372,725 gas. Browser desktop/mobile checks pass for updated paper and explainers. Slither unavailable on PATH; no new static-analysis or live-fork result claimed. No public deployment, publication, live-address change, or historical broadcast replacement. Report: docs/audit/2026-09-15-single-sine-review.md. Durable receipt evidence: docs/audit/2026-09-15-single-sine-evidence/.

2026-09-15 — REVIEW FIXES + MONOTONE NUMERICAL CORE (external review + redesign): an external agent's review of `a80984c8` found 2 High / 3 Medium / 3 Low. All eight resolved. (1) **AUD-V3-1 non-monotone supply/price** — the GL8 moving-node partial and rounded closed form could DECREASE at adjacent reserve wei (measured: −12,733,333 PSP wei at the 500-mix calibration; price −3 wei at wave 16.5). Replaced with a **Bernstein monotone core**: `SineV3Primitive` (graded cells from phase −2320 to +16384 in 4-units, degree-17 density controls, floor de Casteljau — provably nondecreasing at adjacent wei; knots in 4 codehash-pinned immutable data shards, 21,993/22,001/22,001/18,705 B) and `SineV3Price` (monotone Bernstein quarters for s(x), exact floored cbrt, positive-coefficient Horner Taylor exp with ln2 range reduction — every rounded stage preserves order; **no wave cutoff**, phase bound = representability). `SineV3Math` runtime 14,182 B. All six review regression pins (SineV3ReviewRegression) PASS and stay in the suite. (2) **AUD-V3-2 sell underpayment** — Newton without forced bracket halving returned an unresolved bound (wave-63 sale paid 0.000006% of true output): ≤16 Newton steps then forced bisection, ≤1-wei bracket + minimality check on exit, fail-closed `SineV3InverseDidNotConverge`. (3) **AUD-V3-3 table-defined limits** — `BOOT_NET_MAX` REMOVED; domain now DERIVED (docs/audit/2026-09-15-single-sine-domain.md): negative edge −580.5 waves from the positive-opening-price inequality (boot < ~681.9M mixETH at p=1e18), positive edge +4096 waves from a certified sub-wei reciprocal tail; genesis admission requires Q ≥ share denominator (every positive deposit claims ≥ 1 wei, proven + tested incl. one-wei launches at both price endpoints). (4) **AUD-V3-5 GraveZap fee redirect** via arbitrary NFT ids — `ownerOf(id) == msg.sender` for every requested position. (5) AUD-V3-6 v2 remnants in deploy tooling (bounded PSP_SINE_PL, versioned manifest incl. shard identity); (6) AUD-V3-4 stale charts/minima (retries, exact live minimum, v2 math purged from all pages); (7) AUD-V3-7 quote bounds = execution bounds; (8) AUD-V3-8 reinvestor authenticates the round's hook before reads. GATES: `check-audit.sh` PASS — forge **715 gated suites** (89 suites; full run 725/93 incl. integration, 1 known WNS env-fail), three new validator legs (`sine_v3_price`, `sine_v3_small_reserve` 90-digit Simpson oracle at phases to −579, `sine_v3_primitive_validate`), sizes (CurveHook **20,361 B**), ABI, 208 frontend + 11 names, builds. LOCAL ANVIL LIFECYCLE: **21/21 deployment receipts** (14 creates incl. 4 shards, byte-identical to `sine_v3_data.json`), **46 action receipts** (39 ok / 7 expected reverts), every tx under the 2^24 gas cap, 35 local-fork tests incl. solvency invariant. Evidence: docs/audit/2026-09-15-single-sine-evidence/. Existing deployments unchanged; not deployed publicly. Review doc: docs/audit/2026-09-15-single-sine-review.md; fixes: docs/audit/2026-09-15-single-sine-fixes.md. The release block above is lifted by this entry: every finding is fixed, pinned, and gated.


## 2026-09-16 — evm-cortex re-audit artifacts (report-only)

- Audit commit `32659c22` on top of the reviewer's `471b0443` (pre-launch
  minimum fix). No src/ or script/ changes; adds
  `test/SineV3AuditPoC.t.sol` (+6 tests: buy/sell quote-vs-execution parity,
  TicketPriceMoved guard end-to-end, pre-fee ticket sampling, binding ladder
  minimum, sell-side dust guard) and
  `docs/audit/2026-09-16-single-sine-evm-cortex.md`. Verdict: no new
  exploitable findings.
- `bash scripts/check-audit.sh`: **PASS** — **721 Solidity tests / 90 suites**
  (715 + 6 over the Sept-15 baseline), **211 frontend tests**, names tests,
  art/ABI/sizes gates, all four sine generator checks, no-governance grep,
  tsc + vite build. The 6 PoCs were re-verified against `471b0443` before
  push (post-launch behavior unchanged by the pre-launch minimum fix).

## 2026-09-18 — Fable 5.1 audit pass (report + PoCs, no src changes)

- Third fresh-eyes review of `single-sine-spec` @ `e9a70d44` after Codex
  Astra and GLM 5.3. Full read of every live-path contract, deploy scripts and
  the Base Sepolia driver, plus the pre-launch window the Sept-16 report left
  uncovered. **No Critical/High/Medium.** Seven residual notes (1 Low: generic
  routers with empty hookData strand their pot seats — documentation item;
  6 Info), each pinned by a passing PoC. Report:
  `docs/audit/2026-09-18-single-sine-fable.md`.
- Adds `test/FableAuditPoC.t.sol` (+6 tests: router-seat stranding, referral
  self-rebate via NFT custody, owner genesis over a live round, rebirth
  pre-launch minimum + predeposit gas ~0.77–0.87M, stranger stakeFor,
  tiny-round dust round-trip fuzz @256 with custody invariants).
- GATES: full `forge test` **721 pass / 0 fail** on the pushed tree (+6 → 727
  with the PoCs; the two `test/integration` fork suites fail only on missing
  RPC credentials here); no-governance clean; sizes 50 artifacts pass
  (SineV3Math 14,182 B). Slither not installed on this machine — no new
  static result claimed (only src diff since the Sept-16 run is 471b0443's
  one-line `ticketPrice()` gate). Nothing deployed or published.

## 2026-09-18 — Fable 5.1 adversarial campaign (report addendum, no src changes)

- `test/FableBreakAttempts.t.sol` (+14 tests, 14/14 pass): A) 4-wallet random
  lifecycle (buys/sells/locks/top-ups/requests/cancels/vested withdraws/fee
  claims/NFT transfers/referral binds/time skips, solvency asserted every
  step) then detonation and a FULL exit by every wallet — PSP supply 0,
  reserve 0, staker 0 PSP, referral escrow 0, hook ≤ 1,000 wei dust; 49 runs
  in the gate, 401 runs once for the report, zero reverts. B) brick attempts:
  pending owner reservation at detonation + permissionless recovery, deep
  sells far below boot (257 runs, inverse always converges), withdraw at flat
  from every decay phase (257 runs), ladder claims vs pot across evictions,
  capacity edge (700k mixETH absorbed, buys fail closed, exits work), exact
  clock boundary, empty successor recoverable by anyone, vault-rate move
  invisible to settlement. T) theft attempts: double claims, 12 privileged
  entry points vs strangers, flat-sell vs redeem parity, spoofed hookData
  trader, late genesis claim after rebirth — all held.
- Verdict unchanged: no Critical/High/Medium; nothing in src/ touched. Gate
  forge count now 721 + 20 audit tests = 741. Report section added to
  `docs/audit/2026-09-18-single-sine-fable.md`.

## 2026-09-20 — DinoSAT gate entry for `0f08c032` (background run completed)

- Symbolic suite landed Sept-18 as `0f08c032` (fast-forward over `e9a70d44`):
  `test/dinosat/` — SineV3PriceSymbolic 16, SineV3MathSymbolic 10,
  SineV3PrimitiveSymbolic 11 (= 37) — plus `audits/DINOSAT-REPORT.md`.
  The 4 fuzz-tier falsifications were adjudicated wrapper-side before push
  (uint112 literal-typing inside an assert; two one-sided phase-displacement
  bounds restated two-sided; scaledExp clamp narrowed to the probed
  overflow-free domain) — zero `src/` changes; adjudication is report §4.
- `bash scripts/check-audit.sh` (PATH-corrected, background; stderr clean;
  log /tmp/psp-gate-final.log): **PASS** — **758 Solidity tests / 93 suites**
  (721 + 37 DinoSAT over the Sept-16 baseline), **211 frontend tests**,
  names 11/11, size gate 49 production artifacts, no-governance grep,
  tsc + both vite builds green. No gate weakened; no pin touched.
- Companion commit adds the `[profile.halmos]` foundry table (halmos run
  config for `test/dinosat`, inert for the default gate profile) that failed
  to ride with `0f08c032`.

## 2026-09-21 — formal verification and accounting checks

- Base: `38222f7f` on `single-sine-spec`, plus working-tree verification
  changes. No production Solidity changes or deployments.
- `bash scripts/check-audit.sh`: **PASS**, exit 0. **788 Solidity tests /
  97 suites**, no failures or skips; 211 frontend tests; names 11/11;
  50 production artifacts pass the size gate; 172 ABI functions/events
  match. Numerical validators, no-governance check, TypeScript and the
  normal Vite build pass. Vite still reports its chunk-size advisory.
- The gate ran eight formal-runner unit tests. After adding the credential
  exclusion test, the separate final runner suite passed **9/9**.
- Pinned Halmos/Z3 core: **8 quantified EVM properties proved**, **5
  concrete checks passed**, and both negative controls detected. The real
  constructor/runtime identity prerequisite passed. Final recorded source
  hashes match the working tree. Release compiler settings are used;
  default and formal runtime templates match for CurveHook and all three
  SineV3 libraries.
- Arithmetic models: **12 integer lemmas passed**, each with satisfiable
  assumptions; both deliberately incorrect models produced counterexamples.
  These are model proofs, not complete EVM refinement proofs.
- Fable checks now include all unpaid staking fees, principal custody,
  position weights and the exact capacity error. The legacy CurveMath
  harness also passed 29 tests with 2,000 runs per fuzz property, seed 1,
  after replacing restrictive input assumptions with equivalent bounds.
- Two direct EVM ticket properties exceeded 90-second deadlines; a fresh
  phase-monotonicity attempt exceeded 60 seconds. These remain unresolved.
  Complete curve, inverse and staking-state proofs are not claimed.
- Scope and reproduction: [FORMAL-VERIFICATION.md](docs/audit/FORMAL-VERIFICATION.md).
  Raw results: [formal evidence](docs/audit/2026-09-21-formal-evidence/),
  including `deterministic-gate.log`. Archived compiler configuration excludes
  RPC and explorer credentials.

2026-09-22 ~14:45 +08 — FORMAL ESCALATION CAMPAIGN (test-side only; no production changes): unresolved-scope assault on the EVM tier. Harness upgrades: ticket specs re-engineered to addition-form (via-IR lowers sub-under-<= into a SYMBOLIC-DIVISOR division — the single monster query per property; receipts preserved), wrap-guard + exhaustive concrete check of the top 10,003 pots on the etched runtime (test_ticket_interval_top_region_exhaustive), cell 712 added (symbolic check + fuzz + edge anchors + strict-knot list — with 711 it covers both graded cells the canonical buyOut launch row reads) and registered in the formal EXTENDED registry. Escalated attempts: 20x wall (1800s), 10-15x solver (300s, probes 1800s), z3 serial + 8-thread, bitwuzla 0.8.1, cvc5 1.2.1, yices 2.6.4 (halmos-native), isolated minimal-implementation diagnostic. RESULTS: ticket interval/adjacent + phase q1/q2 WALL_TIMEOUT at 30 min on the v2 harness; buyout pair re-blocked on halmos 0.3.3 NotConcreteError (symbolic EXTCODECOPY offset); NO counterexample from any engine at any budget; core 15/15 sanity green. Root cause + receipts + composition closures: docs/audit/2026-09-22-formal-escalation.md (+ evidence dir, incl. saved SMT2 queries from every timed-out run and aborted-first-run summary.json). GATES on the working tree: forge 790/790 PASS (97 suites, 0 skipped — +2 from the new tests: top-region exhaustive + fuzz_712); frontend 211 PASS; names 11; size gate 49 production artifacts (delta vs 50 on 9/21 is out/-glob accounting over test compilation units — every src/ file present and size-legal); ABI/art/no-governance/TS/Vite green (Vite chunk advisory unchanged). Working tree also carries the campaign docs; commits held for scoopy's publish signal.

2026-09-22 ~21:50 +08 — FRESH BASE SEPOLIA ROUND PREP (scoopy go; commits 7f3a0e2c receipts + a1004255 e2e rebirth drive, local). GATES: fresh check-audit.sh run exit 0 — forge **790/790 in 97 suites**, formal identity pass, art/no-governance/sizes/sine-oracles green, frontend node+tsc+vite green, build:alt green. SLITHER (first full run on the sine branch — the 0H/0M baseline was pre-sine deployment-spec; every entry since said "unavailable on PATH"): 287 findings = accepted triage set (all 3 High byte-identical to docs/audit triage CSVs) + 12 new Medium+ fingerprints, each adjudicated benign (phaseAt divide-before-multiply = floored decomposition, oracle bit-exact + seams proved; 2x uninitialized-local = zero-init language semantics; names-subsystem unused-return cluster + PSPGraveZap local = peripheral, prior-wave audited) — **no new real findings**. ANVIL E2E: **19/19 receipts** — genesis → predeposit ×2 → launch → buy → claims → detonate (82,719 gas halt+flatten+mark) → **AUD-3 permissionless rebirth** (reserveSpawn 2,661,982 gas + birthStep 9,815,487 / 8,923,103 / 531,444, every leg under Base Sepolia's ~16.78M per-tx cap) → round-2 == reservation → R2 predeposit/launch/buy → round-2 ALIVE. First drive of the true production rebirth path — the old script's in-tx-birth assumption never happens under a production gas cap (fixed in a1004255; reserveSpawn retries across blocks for fresh entropy since the bounded mine cheap-fails). Env note: this anvil build's evm_setTime disables automine — re-arm post-probe or forge wedges on receipts. RUNNER FORK REHEARSAL (scripts/deployment/base-sepolia.mjs @ a1004255, soak profile 3600/3600/3600/0, public RPC): **passed** — isolated cold-cache gate (97 suites) → fresh factory + 3-step genesis → staged addresses from receipts → reinvestor 2nd pass → manifest + frontend.env export → BaseSepoliaReleaseTest 2/2 on the deployed bytecode; 22 txs / 77,751,056 gas; receipts under out/releases/base-sepolia-rehearsal-2026-09-22T08-43-30-168Z/. LIVE DEPLOY staged: keystore psp-testnet (deployer 0x1d52…d88a, 0.2577 ETH) — awaiting scoopy's keystore import; live env staged at .env-live-deploy-staged. Push to origin still rides the publish signal.

2026-09-23 ~14:55 +08 — FRESH BASE SEPOLIA DEPLOYMENT (live, source `9d1528c2`, `single-sine-spec`). Runner `scripts/deployment/base-sepolia.mjs --broadcast --verify`, deployer `0x1d52…d88A` (key from `.env` via a temporary keystore, removed after). Settings from `.env`: predeposit 259200s, vest 2419200s, det 248660s, wallet cap 0, PL 75000000000000. GATES: check-audit.sh exit 0 (in-runner); 22 receipts confirmed (DeployPSP + DeployReinvestor); manifest verifier passed (wiring/bytecode/rules); BaseSepoliaReleaseTest 2/2 on a fork of the deployed state. Factory `0xa447e25584bd22df06835d82c69fa055f9093298` (creation block 47188861), round 1 controller `0x7bfae3aDa34D5d96f8e8cA35b28A05929c70BfcD`, hook `0x83D99926cE5d7E3045886F60E1e0dB5bdb0feA88`, reinvestor `0x3231ee56bcdb7615ff118488d3a0412fb0dfd6ca`. SOURCIFY: 18/23 matched; sineV3Data0-3 and descriptor failed with Sourcify-side solc segfaults (server compile, not a mismatch) — pending retry. Receipts: docs/audit/deployments/base-sepolia-2026-09-23*.json. Alt UI (`frontend/.env.alt.local`) switched to this factory.

2026-09-23 ~21:20 +08 — CAPPED LIFECYCLE-TEST DEPLOYMENT (live Base Sepolia, source `52206703`, branch `alt-ui-fx`). SPEC DEVIATION (user-approved, testing): `RoundController.PREDEPOSIT_CAP` restored to a 1000 mixETH total cap — public deposits over the remaining cap revert `CapExceeded`, factory carry exempt but counted, reaching the cap makes `launchPooledBuy` permissionless; deploy verifier, manifest lib, release test updated; 21 uncapped-pinned tests migrated (large boots now via exempt carry) + 2 new → forge 792/792 in 97 suites. Profile: IBCO 1800s, detonation window 1800s, vest 2419200s, no wallet cap. GATES: check-audit.sh exit 0 (in-runner); 22 receipts; manifest verifier passed; BaseSepoliaReleaseTest 2/2 on the deployed fork. Factory `0x9c24d9af0cd2a04796b36e8edf529822c1f1cd8b` (block 47201352), round 1 controller `0x7F7d6f846316F5489CB75a21bdbCE05eE011363A`, hook `0xAF5a957cf18d2A04109f15C43C100dd9c2B3AA88`, reinvestor `0x5c1c9d12cbba6ad42d71c7e317f103a9cc501b50`. SOURCIFY: first pass 10/23 — 12 request timeouts (incl. factory/controller/hook) + descriptor solc segfault; the resumed retry verified the timed-out contracts → 18/23. Remaining 5 (sineV3Data0-3, descriptor) fail with Sourcify-side solc segfaults on large sources, same as the 09-23 uncapped deploy. Alt UI wired to this factory. Receipts: docs/audit/deployments/base-sepolia-2026-09-23-capped*.json.

2026-09-25 ~00:15 +08 — ART RELEASE 3 (420 EDITION) DEPLOYMENT (live Base Sepolia, branch `alt-ui-fun`). On-chain pepe art release 3: PepeArt420 (14,760 storage bytes, 529M combos; joint/blunt/vape/leaf-chain/smoke-rings, rasta/bucket, munchies/cottonmouth, stoner eyes; palettes grew append-only, fixed slot 22 → leaf green unused by v2) + PepeDescriptor420; PEPE_DNA_VERSION 3 frozen per round from the descriptor; v1/v2 rounds and renderers untouched. GATES: check-audit.sh exit 0 (789s — incl. new gen_420_art --check, fixtures, sizes over 51 artifacts); in-runner gate green; manifest verifier passed (v3 art table); BaseSepoliaReleaseTest 2/2 on the deployed fork. Profile unchanged: 30m IBCO / 30m det window / 1000 mixETH total cap / no wallet cap. Factory `0x614cb7bf611f221f97f5eaE0f231311b9F3e7278` (block 47248489), round 1 controller `0x77E378146a9cb4da6e7B1747666025A72b9Afc57`, hook `0x94972b97DF192F78315fAE831a2954BD35c22a88`, reinvestor `0x5CcD4D436eEb3Af5E17c5C2dA05f3Da5817a8081`, mixETH `0xa0C616a4744968D65aA979Ae9B4b63986006E384`. Alt UI wired to this factory (client v3 renderer verified: RASTA dna renders the 420 leaf green, v2 does not). SOURCIFY 18/23 — the four sineV3Data shards and the descriptor fail with Sourcify-side solc segfaults (same class as both prior deploys). Receipts: docs/audit/deployments/base-sepolia-2026-09-24-420*.json.
2026-11-25 13:11 +08 — OPT-OUT AUTO-ROLL GATE (scoopy 11-24 "go": opt-in roll -> opt-out by default, survivor-greenlist branch, UNPUSHED). check-audit.sh GREEN exit 0: forge 831/831 PASS, 0 failed (105 suites, 49s wall / 412s CPU after cache); size gate 52 production artifacts OK (EIP-170); ABI gate 208 functions/events match Foundry artifacts (was 172 before the roll surface: +parkedShareOf/exitParkedShare/projectedBoot/greenPoolProjected/rolledBootMix/rolledSwept/survivorsFrozen/rolledEntitlement/projectedRoll/rollMix/rollPSP, -RolledBoot); frontend node tests 268/268 + names 11/11; tsc --noEmit exit 0 (both shells). anvil-e2e.sh GREEN exit 0 (run 4 of 4 today; runs 1+3 wedged in forge's receipt poller at the DeployPSP broadcast — forge 0.1%% CPU, zero sockets to anvil, sample = alloy PollerStream stuck in a dead keep-alive reqwest; the 1s mine-assist loop cannot see that class): alice's idle capital rides R2 by default 9001139411149045211 wei projected, sweep == projection to the wei (rollMix 18002278822298090424 == projectedRoll), +1 wei genesis fees, entitlement frozen across the sweep, claim mints open deposit + rolled green in ONE NFT (511k gas). Contract: PSPStaker sweepRolledMix redeems totalLocked via hook.redeemBacking + position-0 fees -> rolledBootMix; exitParkedPSP (owner-only, detonation..sweep window, reverts NotFlat / RollWindowClosed, RolledAway on withdraw after); RoundController exitParkedShare / parkedShareOf / projectedBoot / greenPoolProjected / RolledByDefault. Retrofit: 7 pre-v4 rebirth rigs needed riders to EXIT before the successor launch (opt-out means the harness's parked 100-mix boot otherwise rides and shifts spot/lambda pins: ClockDetonation dead-reserve test now pins reserve moves by exactly rollMix/rollPSP + fees; GreenlistIbco carry, RealV4Lifecycle donation, SineV3Inverse wave-63, TicketRulesV3 launch table + 0.01-mix, FableAuditPoC F6, FableBreakAttempts B7). Pin learned: 'nothing rode' must be rollPSP < 1e9 wei, NOT == 0 — the genesis lock keeps wei-level rounding dust (13,336 wei on a 250-mix round with 25 riders) + position-0 fees ride regardless. via-IR gotcha: ClockDetonationBoom.test_Redemption_Frozen_* sits at the stack ceiling — forge-std assertX(..., "msg") inlines event encoders (copy_memory_to_memory) and tipped it to 'Yul exception: size_20 is 3 too deep'; the added asserts use vm.assert* without messages and the one value surviving the launch lives in a storage scratch slot (sSweepFees). e2e bash gotcha: uint256 sums overflow bash's signed 64-bit $(( )) (18e18 wraps negative) — python3 does the add. Design note surfaced by the dust: the dying genesis lock = green AND open tranches, so unclaimed OPEN-tranche PSP rides into the successor's GREEN tranche (survivor capital only); wei-level only in every test seen, but a round dying with a large unclaimed open tranche would hand that value to survivors — flagged for scoopy, not changed.
2026-11-25 13:4x +08 — RULED (scoopy): all surviving positions auto-route to the next round's GREENLIST tranche for its IBCO — open-tranche unclaimed shares included, one destination. The 'open design flag' above is closed as CONFIRMED behavior; no contract change. FINAL-SPEC 'What rides' made explicit; SurvivorGreenlist.test_ParkedGenesisShare_RollsByDefault_ExitPaysOwner now pins an OPEN-tranche share landing in the successor's green pool exactly (staked == greenPSPSnapshot × entitlement / greenPoolMix; greenPoolMix > totalGreenMixETH) — file 18/18.

2026-11-25 ~19:05 +08 — RC1 AUDIT-FIX + RULES-V4 DEPLOY-READINESS GATE (scoopy 11-25 "go": launch-ready, judgement calls reported, branch `rc1`, UNPUSHED). Base `survivor-greenlist` tip `70ecfcda` + working tree; content commits on `rc1`: `60f58036` A-F1 fix + PoC, `1fdae843` runner/manifest/release test v4, `07e7acc5` frontend v4 reads, `260a21db` docs/env. GATE OF RECORD = rehearsal #3 (`node scripts/deployment/base-sepolia.mjs --out /tmp/psp-rc1-rehearsal-3`, RUNNER EXIT 0, 18:19–18:57): its check-audit.sh GREEN — forge 838/838 PASS, 0 failed (106 suites, 63.9s wall / 469s CPU); size gate 52 production artifacts OK; ABI gate 208 functions/events match; frontend node tests 271/271 + names 11/11; tsc --noEmit + Vite build OK (both shells). Fork deploy: 24 txs, 88,253,700 gas; reinvestor deployed against the confirmed round; manifest/bytecode/verify wiring passed, frontend settings exported; `BaseSepoliaReleaseTest` 2/2 on the FIXED bytecode (two-round auto-roll + old exits 43.0M gas; fresh features + reset 42.6M). A-F1 (CONFIRMED by PoC `test/HuskTransferAfterSweep.t.sol`, FAIL before / PASS after): a post-sweep husk transfer moved `_stakedByOwner` into the wallet-keyed `rolledClaimed` ledger → claim-then-sell double claim. Fix: `_transfer` leaves the stake book once `rolledSwept` (husks carry fees only), `SurvivorsNotFrozen` guard on `sweepRolledMix` (defense in depth; the factory already gates birth on the freeze), `SurvivorGreenlist::test_RollTrainLeft_PostSweep` re-pinned to the new rule. Rehearsal #1 (pre-fix source) caught three release-test expectation bugs (launch-time `greenPoolMix` snapshot read pre-launch; `rolledBootMix = rollMix + pendingFeesOf(0) + pendingFeesMixETH`; husk fee credit needs a trade after the reinvest) — test-side only. Rehearsal #2 FAILED `FactoryTest::test_EIP170_StakerDeployerHeadroom` (StakerDeployer 24,014 ≥ 24,000) → paid with REAL shrinks, pin untouched: `setRollSuccessor` factory-only (the controller disjunct had no caller) and the three strict `sendFees` sites share `_sendFees` → StakerDeployer 23,603, PSPStaker 21,546 (was 21,957); PSPFactory 23,197, RoundController 18,048. Stale NatSpec corrected (packing profile, legacy `PREDEPOSIT_CAP_PER_WALLET` slot, `setOpenWindow`). Frontend v4 reads: `predepositMinimum(v4)` = 1 wei (was the 0.005 buy floor), `predepositEntryIbco` ABI selection for the predeposits read, phase-aware pdMax (dead packed wallet cap no longer read). Docs: FINAL-SPEC header (rc1 status: the 09-15 review's eight findings resolved) + v4 settings table (1000 mixETH total cap, 10 mixETH open cap), runbook settings table + Round transition section, AGENTS.md amendment, TODO-SEPOLIA. Not changed (reported judgement calls): `roundTimings == 0` controllers ignore `openWindowSec` (only reachable by direct construction; the runner always packs non-zero); `openWindowSec` stays out of the reservation context hash; the dead `PSP_WALLET_CAP_MIX` slot is packed for manifest continuity and never forwarded; pre-sweep husk transfers keep carrying the roll (single-claim either way; the frozen survivor map is not updated by them).

2026-11-25 19:36 +08 — FRONTEND-vs-FINAL-CONTRACTS AUDIT (scoopy 11-25 "is the ui (the latest design) updated to be correct with the final contracts"; read-only three-lane audit of the AltShell + shared pages, every finding re-verified against src/*.sol and the out/ artifacts before fixing; branch `rc1`, UNPUSHED). Method: lifecycle reachability matrix (every external fn/error in out/{RoundController,PSPStaker,PSPFactory,CurveHook}.json vs frontend/src corpus), then semantic + copy review against FINAL-SPEC rules v4. VERDICT: NOT yet correct — ABI/reads matched (gate 208) but 5 behavior bugs + stale v2-era copy + 4 lifecycle gaps. FIXED (8 files): SwapCard.tsx pdGreen read predeposits[2]=claimed bool instead of [1]=greenAmount (bigint-bool mix would throw the classic /play page on every v3/v4 round in mode 0 — introduced in 07e7acc5); grave-view.tsx + Graveyard.tsx still rendered "unlock PSP" + one-tx exit after the roll sweep (withdraw reverts RolledAway, "try again" loop) -> gated on rollSwept with "rode into round N+1" copy; Stake.tsx "claim your genesis" stayed live after the survivor freeze (RolledByDefault) -> gated on staker.survivorsFrozen for a flat round; ibco-view.tsx window strip used greenSec during the open window, receipt read "not yet committed" for committed-unclaimed wallets; contractErrors.ts covered 0 of the v4 lifecycle errors and stakerAbi/factoryAbi carried no error signatures (raw hex for SurvivorsNotFrozen/CooldownLive/RolledAway/RolledByDefault/RollWindowClosed/CapExceeded/...) -> +43 signatures + messages (all no-arg, verified against artifacts), TicketPriceMoved signature restored (its comment was there, the entry was not), abi.ts Detonated comment still said "+ spawn". GATES: node tests 272/272 PASS (+1 new: lifecycle errors decode from controller/staker/factory/hook ABIs, raw revert data + viem message form), tsc --noEmit 0 errors (classic + VITE_ALT_UI=1), ABI gate 208 functions/events match Foundry artifacts. OPEN (reported to scoopy, design/copy calls, not applied): (1) freezeSurvivors unreachable in-app and SpawnRoundPanel has no cooldown/freeze step -> rebirth chain dead-ends on SurvivorsNotFrozen (now a readable message); (2) withdrawPredeposit (change-of-mind window) has no button anywhere; (3) no cooldown/roll-window phase anywhere in the UI or phase engine, survivor status never surfaced on stake/graveyard, exitParkedShare hidden pre-freeze though the contract opens it at flatTime; (4) AltShell copy is v2-era: landing "the IBCO runs for ${ibco} with public deposits / anyone can join", "shared in proportion to each deposit" (v4 = two tranches, green gets the first buy), ibco-view "same price for all / 1 price FOR EVERY FROG / identical", "your share if it fills" = pool-mixETH fraction not PSP, Instrument shows totalPredeposit not projectedBoot + "uncapped" on cap=0, no phase-2 hero, no per-wallet cap figure; (5) DOC DRIFT (not UI): FINAL-SPEC L29 "A large deposit cannot open the public launch early" vs RoundController.launchPooledBuy NatSpec+code: anyone may launch once the cap is reached. Legacy-only nits left alone: Predeposit.tsx legacy variant reads dead slot PREDEPOSIT_CAP_PER_WALLET=0 ("0 remaining"), ibco-view faces count hardcoded 191,664,000.

2026-11-25 21:26 +08 — FRONTEND RULES-V4 LIFECYCLE PARITY (scoopy 11-25 "go" on the OPEN items of the 19:36 audit; branch `rc1`, UNPUSHED). Closes OPEN (1)-(4) of the previous entry; (5) DOC DRIFT (FINAL-SPEC L29 vs launchPooledBuy NatSpec) still awaits scoopy's ruling, untouched. New: `frontend/src/lib/lifecycle.ts` pure state model (cooldownEndOf / rebirthStep / cooldownRemainingSec / shareClaimsOpen / rollExitOpen / survivorStanding) + `tests/lifecycle.test.mjs` (7); abi.ts +withdrawPredeposit, cooldownDuration, cooldownEnd, freezeSurvivors, survivor (gate 208 -> 213); useRound reads cooldownEnd/cooldownDuration/survivorsFrozen/rollSwept/survivor/projectedBoot. UI: SpawnRoundPanel gets the v4 rebirth chain (cooldown countdown -> freezeSurvivors -> spawn -> sweep, survivor count) so freezeSurvivors is reachable in-app; Predeposit.tsx + ibco-view get the change-of-mind button (withdrawPredeposit, v4+ only, until launch); Graveyard (useGraveyard/grave-view/Graveyard.tsx) derives exitOpen from flatTime (exitParkedShare opens at detonation, not at the freeze) and closes the claim at the freeze (RolledByDefault), cooldown copy; Stake.tsx + stake-view show survivor standing (pending through the cooldown -> frozen -> swept; a claim before the freeze takes a greenlist seat — verified against _setSurvivor call sites _stake/_claimGenesisShare/_transfer/withdraw and _greenlisted -> PREV_STAKER.survivor). Alt copy: landing two-window IBCO + withdraw + rebirth beat (aftermath + respawn), faces count from pepeFaceCount(DECORATIVE_ART_VERSION) = 529,056,528 (the hardcoded 191,664,000 was the v2 expanded art); classic Landing beats + a "surviving the blast" RULES row; Instrument header pot = projectedBoot (incl. rolled idle) with "incl. rolled idle capital" instead of "uncapped"; ibco-view receipt: per-tranche cuts ("your cut of the greenlist/open window" via trancheCutPct — green pool = greenPoolProjected == the green claim denominator at launch, open pool = the open window's own deposits) replacing the pool-fraction "your share if it fills" on v3+, plus a wallet-cap line per window. GATES: tsc -b 0 errors (classic + VITE_ALT_UI=1), Vite build OK (both shells), ABI gate 213 functions/events match Foundry artifacts, node tests 282/282 (+10: lifecycle 7, faces 1, withdraw gate 1, tranche cut 1). Left alone (legacy-only): Predeposit.tsx legacy variant's dead PREDEPOSIT_CAP_PER_WALLET read. Pins: greenPoolProjected reverts on v3 controllers (own read batch, rules4-gated); a rider's rolled capital sits in greenPoolProjected but not in the wallet's greenAmount, so its IBCO cut excludes the ride (shown separately in the hero).

2026-11-28 02:25 +08 — PLEMEN RC1 DISPOSITIONS APPLIED (scoopy 11-27 rulings, H-01 clarified 11-27 "green is however big it needs to be and is first; only the genesis round needs the 500/500 split; open always has a 500 cap but green can be smaller or bigger after round one"; branch `rc1`, UNPUSHED). H-01 FIXED as ruled: the green tranche takes the cheapest prefix of the round's OWN wave — greenPSPSnapshot = sineGenesisPrefixPSP(curveBoot, greenCurveBoot) = supplyWad(R = green reserve, boot = full post-fee boot, lam = lamAt(full boot)); the open tranche the segment above it (non-sine path unchanged: computeBuyOutput from supply 0 already is the prefix). Before, green was priced as its own smaller genesis buy with its own lam — the DEARER segment whenever green < open. Measured on test/GreenBuysFirst.t.sol (production pL 75e12): 500/500 → green 27,784 vs open 13,273 PSP per mixETH (was 15,423 vs 25,635: green went from −39.8% to +109% vs open); green 100 / open 500 → 25,181 vs 14,649; roll 630 + fresh 500/21 / open 500 → 29,495 vs 12,950. New OPEN_POOL_CAP = 500 on the open tranche in every round (was implicit 1000 − green, so a 100-green round could take 900 open); _capReached also fires when the open pool is full after the green window (nothing more can enter → permissionless launch like the 1000 cap); carry stays exempt but counts toward the open pool; fresh green seats stay 500/N per wallet, the roll is uncapped → green above 500 after round one (pin: 21 survivors roll 630). M-01 FIXED (his invariant: all surviving funds auto-roll): a csv genesis only when no round exists or the latest round is dead, frozen and has zero survivors (RoundNotDestroyed / SurvivorsNotFrozen / new SurvivorsMustRoll); HtmlUpdated(bytes32 indexed contentHash). M-02 / M-03 CLOSED as ruled, no code change. M-04 OPEN (ladder pot claimable by a last-second min buyer) — needs a ruling. LOWS FIXED: L-01 stakeFor rejects address(0)/never-minted ids (ghost survivors), L-04 openWindowSec in the context hash at all three sites (mid-flight change → ReservationStale), L-08 withdrawPredeposit restores totalPredepositors/greenDepositors, L-09 self-transfer keeps the survivor flag, L-11 NFT sent to the controller reverts BadNftTransfer. LOWS LEFT (complexity / design): L-02/03/05/06/07/10/12/13-23. TESTS: +test/PlamenRc1Fixes.t.sol (11 pins), +test/GreenBuysFirst.t.sol (3); re-pinned GreenlistIbco split-launch to the prefix formula + the shared-cap boundary on a 2-entry csv; the all-open pools to 500 (PredepositWindow ×4, ZapPredeposit 49+10, TicketRulesV3 public leg 500 + carry with the predecessor's floor-dust roll netted out and the factory's exited carry drained); the 8 tests that leaned on mid-game genesis (FableAuditPoC F3 and auditorC C-2 — PoCs of this exact owner vector — now assert RoundNotDestroyed and a normal forward chain; FableBreakAttempts B1 + StagedGenesis FullFlow flipped; GreenlistIbco/B5j/B7a/SineCustodyInvariants get a fresh factory; gas spreads measure true genesis births on fresh factories). CurveHook runtime changed → hook proof fixture regenerated (scripts/formal/generate_hook_fixture.py) and the CREATE2 salt re-mined 24_570 → 18_994. FRONTEND: open-phase headroom follows OPEN_POOL_CAP (abi +1 → 214; read lane in the mode-0 batch, revert → undefined on older controllers; openPhaseCap = greenTotal + 500 once green is final; MAX, remaining and the progress bar agree with the contract when green < 500). DOCS: FINAL-SPEC table + roll paragraph, AGENTS.md round shape. GATES: forge 108 suites 852/852; size gate 52 artifacts (CurveHook 20,649, PSPFactory 23,684); sine vectors / generated files / monotone price all match; ABI gate 214; tsc -b 0 errors (classic + VITE_ALT_UI=1); node tests 283/283 + names 11/11; Vite built. COMMITS on rc1 (unpushed): b25b1390 M-01 + L-04, fa101f2c L-01/L-09/L-11, e417ca7e L-08, dd017d5a test re-pins, 1f320fa3 H-01, 15d3b47b H-01 pins, 18bfdfd9 frontend, 59668602 docs, dd46d408 open-cap re-pins + fixture.
2026-11-28 08:34 +08 — M-04 RULED: LADDER POT ACCEPTED AS A DOCUMENTED PRIZE (scoopy 2026-11-28: "accept as documented prize. if someone swoops in with 10 ticket seat buys, it extends the clock over 11 minutes, giving others opportunities to buy tickets and win the pot seats"; branch `rc1`, UNPUSHED; base = previous entry `67e69139`). DOCS-ONLY, no gate run: the gate of record stays the previous entry (forge 852/852, 108 suites; size gate 52; ABI 214; frontend node 283 + names 11; tsc clean both shells). `0c4c35ce` adds one paragraph to FINAL-SPEC's ladder section stating the accepted design: seats pay by position only (pay-in and holding time never enter the payout), ten late tickets at pot/10,000 each take the whole pot, the counter-window is the clock (GameRules.SECONDS_PER_UNIT = 69, capped by the 69:04:20 ceiling: 10 tickets = 690 s = 11 min 30 s, 1 ticket = 69 s), seats are the last ten tickets (tickets[ticketCount % 10]) so ten later tickets take every seat, one minimum buy per 69 s holds a round open, earlier ticket holders lose the prize and not principal. Checked against src before closing (CurveHook _handleBuy: units = mixETHInput / ticketPrice, added = min(units x 69 s, headroom), ring write). The auditor's proportional-to-pay-in diff is NOT applied. Plamen Mediums all dispositioned: M-01 fixed, M-02/M-03 closed as design, M-04 accepted; dated disposition note prepended to the report. Not changed (reported judgement calls): none.
2026-11-28 21:26 +08 — RC1 PUSHED (scoopy 2026-11-28 "push it"; branch `rc1` -> `origin/rc1`, PUSHED; content tip `3d721179` = the 12 commits past the audited `d2064869`). No gate run: the gate of record stays the 2026-11-28 02:25 entry (forge 852/852, 108 suites; size gate 52; ABI 214; frontend node 283 + names 11; tsc clean both shells). `rc1` was a new remote branch (origin had none). The first plain `git push` hung on this box (known github.com push hang); the push landed through the gh credential helper, and the three push-fix configs (http.version HTTP/1.1, http.postBuffer 157286400, gh credential helper) are now set repo-locally so later pushes do not hang. Not in the repo: the Plamen report + PoCs (~/clawd/audits, ~/clawd/audit-runs). This entry follows in the next push.
2026-11-28 23:36 +08 — PLAMEN RC1 AUDIT PUBLISHED (scoopy 2026-11-28 "push it"; branch `rc1`, PUSHED). DOCS-ONLY, no gate run: the gate of record stays the 2026-11-28 02:25 entry (forge 852/852, 108 suites; size gate 52; ABI 214; frontend node 283 + names 11; tsc clean both shells). The Plamen thorough audit of `rc1@d2064869` (0 Critical / 1 High / 4 Medium / 23 Low / 33 Informational, 39 leads refuted) is now in the repo under `audits/2026-11-27-rc1-plamen-scan/`: the report with the dated dispositions note, the operator verification, and the auditor's PoC files verbatim (`poc/`: seven Foundry files plus the Medusa harness; no mockCall, vm.store or etch). `audits/` is outside forge's compile set: `forge build` with the files staged reported "No files changed, compilation skipped", so the gate neither compiles nor counts them. Recorded at `d2064869`: ten non-invariant PoC suites 61/61; invariant campaigns 30/4 and 37/3 with FAIL_ON_REVERT=false (F_SR2 = L-01, since fixed; I3, I9, I9b are harness artifacts). Re-run unmodified on this branch (tip `725b5902`): 46 passed, 15 failed, all accounted for by the fixes (H-01: 6, M-01: 3, L-01: 5; listed in the scan's README). Post-fix behavior is pinned by `test/PlamenRc1Fixes.t.sol` and `test/GreenBuysFirst.t.sol`. Two corrections made to the team's own notes at publish time: the dispositions note said the branch was unpushed, and the operator verification counted nine non-invariant suites (ten). This supersedes the "Not in the repo" line of the 21:26 entry. Secrets sweep of the published files before the push: clean.


2026-12-17 17:35 +08 — OPEN INITIAL IBCO GATE (scoopy 12-17: the round-1 IBCO needs no whitelist — 1k cap / 7-day window, whichever is first; every later round's greenlist = all surviving pepes after a 1-day cooldown, auto-rolled; every other call decided with a bias to simplicity/security; branch `rc1`, eight commits on top of `e444d305`, PUSHED after this entry). Design: a round with no greenlist (`GREEN_PER_WALLET == 0`) is ONE open pool capped at PREDEPOSIT_CAP 1000 mixETH; OPEN_POOL_CAP 500 now bounds only the open tranche beside a greenlist; its window is the new factory knob `genesisOpenWindowSec` (default 7 days, 60 s floor, owner setter), taken by any genesis reservation with no csv greenlist; `OPEN_DURATION` follows the factory knob on every profile (a `timings == 0` factory no longer pins 1 day). `PSP_GREEN_CSV` retired on every forge entry point. Byte budget paid by real shrinks (`_reserveRebirth`, `_contextHash`): PSPFactory 23,684 -> 23,358, EIP-170 pin untouched. Commits: `51c3cd06` contracts + pins, `284d3f0e` deploy path, `c75fa4e2` frontend, `2b055ab9` docs, `a4e3ff01` e2e gas buffer, `d535ab41` Plamen audit dispositions addendum (L-14 / L-15 / L-22 stay open before mainnet), `bb618eac` fresh-eyes review follow-up (manifest genesis predicate, csv guard in `_validateModes`, phase-cap text in both shells, landing copy, NatSpec drift), `8d93cd47` docs (second forge pass needs the same window envs). GATE OF RECORD = rehearsal #7 (`node scripts/deployment/base-sepolia.mjs --out /tmp/psp-rc1-rehearsal-7`, RUNNER EXIT 0, 16:51–17:34, fork block 72876117, revision `8d93cd47`; `sourceDirty` is true only from tracked `broadcast/*/run-latest.json` churn and one untracked old audit note, `git status` otherwise clean): its check-audit.sh GREEN — forge 859/859 PASS, 0 failed (109 suites); size gate 52 production artifacts OK; ABI gate 216 functions/events match Foundry artifacts; frontend node tests 283/283 + names 11/11; tsc + Vite OK (both shells). Fork deploy: 24 txs, 82,348,591 gas; deployed round 1 reads GREEN_PER_WALLET 0, OPEN_DURATION 604800, PREDEPOSIT_CAP 1000e18; reinvestor deployed against the confirmed round (1 tx, 1,330,807 gas); manifest / bytecode / verify wiring passed, frontend settings exported; `BaseSepoliaReleaseTest` 2/2 on the deployed bytecode (two-round auto-roll + old exits 43.3M gas; fresh features + reset 42.2M). In-repo gate on the same tip (`/tmp/psp-gate9.log`): same numbers, alt build OK. anvil-e2e.sh on the final tree: 2/2 clean, 17 receipts each. Rehearsals #4–#6 died at the first network check (`HTTP request failed.`): background shells on this box do not inherit `NODE_EXTRA_CA_CERTS` behind the TLS interception (cause `UNABLE_TO_GET_ISSUER_CERT_LOCALLY`); re-run with the two cert envs exported. No testnet deployment was performed.


2026-12-18 00:05 +08 — ORIGINAL UI SHELL RETIRED (scoopy 12-17: the alt shell is the UI we are going with; branch `production`, PUSHED). `App.tsx` mounts `AltShell` unconditionally; `VITE_ALT_UI`, `dev:alt` / `build:alt` and the `/trade` alias are gone, so the default `npm run build` (the one the gate and the release runbook call) is the alt shell. Dual-variant files keep every hook and drop the classic branch (Stake, Predeposit, Graveyard, SwapCard -> AltTrade, CurveChart, DetonateButton); 31 classic-only modules and `lib/playRoundState` (+ its 5 tests) removed; `PepeEntry` moved to `lib/pepeEntry.ts`; the dead csv-greenlist upload state left the Predeposit page. GATES on the committed tree (`check-audit.sh` exit 0, `/tmp/psp-gate10.log`; the last four edits after it were comment-only and re-checked with tsc + node tests): forge 859/859 PASS, 0 failed (109 suites); size gate 52 production artifacts OK; ABI gate 216 functions/events match Foundry artifacts; frontend node tests 278/278 (283 minus the 5 retired playRoundState pins) + names 11/11; tsc -b + Vite build OK. Regression check: rendered text of `#/`, `#/play`, `#/stake`, `#/graveyard` on the read-only fixture is identical to the two-shell build before the change (timer digits masked); fixture-only preview republished. No contract, script or deployment change: rehearsal #7 on `8d93cd47` remains the deploy gate of record. AGENTS.md was not edited (protected): the dated amendment block is proposed in the handoff, the rule is landed in FINAL-SPEC and the runbook.
