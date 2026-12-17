// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";

import {HookMiner} from "./utils/HookMiner.sol";
import {PSPToken} from "./PSPToken.sol";
import {CurveHook} from "./CurveHook.sol";
import {RoundController} from "./RoundController.sol";
import {PSPStaker} from "./PSPStaker.sol";
import {CurveMath} from "./libraries/CurveMath.sol";
import {HookDeployer} from "./HookDeployer.sol";
import {ControllerDeployer, TokenDeployer} from "./ControllerDeployer.sol";
import {StakerDeployer} from "./StakerDeployer.sol";
import {IRoundController} from "./interfaces/IRoundController.sol";

/// @title PSPFactory — Deploys and manages PSP rounds
/// @notice Each round gets fresh contracts. ETH (as mixETH) is carried from destruction to next round.
contract PSPFactory is Ownable2Step {
    using LPFeeLibrary for uint24;
    using SafeERC20 for IERC20;

    error RoundNotFound();
    error RoundNotDestroyed();
    error ZeroAddress();
    error NotRoundController(); // only the round's own controller may markDestroyed (I-4)
    error HookAddressMismatch();
    error RoundAlreadyDestroyed();
    error NotLatestRound(); // spawn chains strictly forward: latest destroyed round only
    error GameConfigUnset(); // no round has been deployed yet — no curve to inherit

    event RoundDeployed(uint256 indexed roundId, address token, address controller, address hook, address staker);
    event ETHCarried(uint256 indexed fromRound, uint256 indexed toRound, uint256 mixETHAmount);
    event HtmlUpdated(bytes32 indexed contentHash);

    struct Round {
        PSPToken token;
        RoundController controller;
        CurveHook hook;
        bool destroyed;
        string name;
        string symbol;
    }

    struct RoundParams {
        string name;
        string symbol;
        CurveMath.CurveConfig curveConfig;
    }

    IPoolManager public immutable poolManager;
    IERC20 public immutable mixETH;
    /// @dev EIP-170: holds the CurveHook creation-code literal so the factory
    ///      stays under the 24,576-byte limit (see HookDeployer docs)
    HookDeployer public immutable hookDeployer;
    /// @dev EIP-170: holds RoundController's + PSPToken's creation code
    ControllerDeployer public immutable controllerDeployer;

    /// @dev EIP-170 vessel (2026-08-23): carries PSPStaker's creation code
    ///      so RoundController's creation program (embedded in the
    ///      ControllerDeployer above) stays lean.
    StakerDeployer public immutable stakerDeployer;

    /// @dev EIP-170 vessel for PSPToken's creation code. ONE instance from
    ///      construction, shared by every round (was: a fresh throwaway
    ///      deployer per round, 1.07M gas each). Carries the salted
    ///      deploy/predict pair the staged spawn needs.
    TokenDeployer public immutable tokenDeployer;

    /// @dev Global pepe-art descriptor wired into every round's staker at
    ///      construction (DNA → SVG + metadata). Zero until the factory
    ///      owner sets it; rounds deployed before then carry no art.
    address public descriptor;

    /// @notice Wire the generative-art renderer for all future rounds.
    function setDescriptor(address descriptor_) external onlyOwner {
        descriptor = descriptor_;
    }

    uint256 public currentRoundId;
    mapping(uint256 => Round) public rounds;
    int24 public constant tickSpacing = 60;

    /// @dev Curve inherited by every spawned round. Captured from the last
    ///      explicit deployRound() call — no drift between genesis round and
    ///      its descendants.
    CurveMath.CurveConfig public gameCurve;

    /// @notice Sine flavor v3 (2026-09-14): when armed, every round's hook
    ///         settles on the one continuous tilted-sine curve evaluated by
    ///         the shared SineV3Math helper. Survives rebirths like gameCurve.
    uint128 public gameSinePL;
    bool public useSine;
    /// @dev The shared, read-only v3 settlement helper (deployed once by the
    ///      deploy script, immutable here from construction). Every round's
    ///      hook is pinned to this exact table at birth.
    address public immutable sineV3Table;

    /// @dev Owner arms the v3 sine flavor for current + future rounds. The
    ///      launch spot price P_L bounds mirror the hook's configureSineV3.
    function configureSineV3(uint128 pL) external onlyOwner {
        if (pL < 1e9 || pL > 1e18) revert InvalidSineParams();
        gameSinePL = pL;
        useSine = true;
    }

    error InvalidSineParams();

    /// @dev Fresh referral graph per round; wallet entries bind once for that round.
    mapping(uint256 => address) public referralRegistryOf;

    // ─────────────── Rounds-survived ledger (rules v4) ───────────────
    /// @notice Total rounds each wallet has survived (staked through the
    ///         cooldown) — bumped once per round on the wallet's first
    ///         green deposit, by that round's controller. The clout counter.
    mapping(address => uint256) public survivedRounds;
    /// @dev Last round a wallet was counted for — one bump per round.
    mapping(address => uint256) public survivedLastRoundIn;
    /// @dev RoundControllers → their round id (bumpSurvived authorization).
    mapping(address => uint256) public controllerRoundId;

    event Survived(address indexed wallet, uint256 indexed roundId, uint256 newTotal);

    /// @notice RoundController hook: count `wallet` as a survivor of the
    ///         caller's round. Called on the wallet's first green deposit.
    function bumpSurvived(address wallet) external {
        uint256 rid = controllerRoundId[msg.sender];
        if (rid == 0 || rounds[rid].controller != RoundController(msg.sender)) revert NotRoundController();
        if (survivedLastRoundIn[wallet] == rid) return;
        survivedLastRoundIn[wallet] = rid;
        survivedRounds[wallet] += 1;
        emit Survived(wallet, rid, survivedRounds[wallet]);
    }

    /// @dev Minimum locked PSP to qualify as a referrer (skin in the game).
    uint256 public constant REFERRAL_MIN_STAKE = 1000e18;

    /// @dev Ring-fenced side pot REMOVED (2026-08-19) — the 25bps pot fee is
    ///      dead; the referral leg (5% of the fee, §3 REVISED 2026-09-01)
    ///      pays out live in mixETH. The whole factory balance is the
    ///      generic carry.

    /// @dev Naming for spawned rounds: "<baseName> <id>" / "<baseSymbol><id>".
    string public baseName = "Positive Sum Pepes";
    string public baseSymbol = "PSP";

    /// @dev The walk-away test: the full front-end, served from the contract.
    ///      Anyone can fetch html() over any RPC and render it locally with
    ///      zero backend. Updatable by owner so the UI can evolve without a
    ///      redeploy; the deployed UI keeps working forever either way.
    string private _html;

    /// @dev `_timings == 0` → mainnet defaults, forwarded to every round's
    ///      RoundController. See RoundController "Timing profile".
    ///      `deployerCutTo` (CLOCK-REDESIGN §3): the recipient of every
    ///      spawned hook's immutable 1% unattributed-fee rake — wired from
    ///      the deploy script's broadcaster (testnet: the throwaway
    ///      deployer; mainnet: scoopy's address, documented in DeployPSP).
    constructor(IPoolManager _poolManager, IERC20 _mixETH, HookDeployer _hookDeployer, ControllerDeployer _controllerDeployer, StakerDeployer _stakerDeployer, address _sineV3Table, uint256 _timings, address _deployerCutTo)
        Ownable(msg.sender)
    {
        if (address(_poolManager) == address(0)) revert ZeroAddress();
        if (address(_mixETH) == address(0)) revert ZeroAddress();
        if (address(_hookDeployer) == address(0)) revert ZeroAddress();
        if (address(_controllerDeployer) == address(0)) revert ZeroAddress();
        if (address(_stakerDeployer) == address(0)) revert ZeroAddress();
        if (_sineV3Table == address(0) || _sineV3Table.code.length == 0) revert ZeroAddress();
        if (_deployerCutTo == address(0)) revert ZeroAddress(); // the 1% rake needs a home
        poolManager = _poolManager;
        mixETH = _mixETH;
        hookDeployer = _hookDeployer;
        tokenDeployer = new TokenDeployer();
        controllerDeployer = _controllerDeployer;
        stakerDeployer = _stakerDeployer;
        sineV3Table = _sineV3Table;
        roundTimings = _timings;
        deployerCutTo = _deployerCutTo;
    }

    uint256 public immutable roundTimings;
    address public immutable deployerCutTo;

    // ─────────────── Walk-away UI ───────────────

    function setHtml(string calldata h) external onlyOwner {
        _html = h;
        emit HtmlUpdated(keccak256(bytes(h)));
    }

    function html() external view returns (string memory) {
        return _html;
    }

    /// @notice Deploy a new PSP round with all contracts wired together
    /// @dev Composed path (owner): reserve + birth in one tx — for chains
    ///      without a per-tx gas cap (mainnet, local anvil). On capped
    ///      chains use reserveGenesis + 3× birthStep instead. Carries the
    ///      flag-mine tail (~0.03% of draws exhaust the 131k bound and
    ///      revert the whole tx — retry with fresh block entropy; state
    ///      rolls back clean).
    function deployRound(RoundParams calldata params)
        external
        onlyOwner
        returns (uint256 roundId, address hookAddr)
    {
        gameCurve = params.curveConfig;
        _reserve(0, params.name, params.symbol);
        _birthContracts();
        _birthPeriphery();
        _birthWire();
        return (currentRoundId, address(rounds[currentRoundId].hook));
    }

    // ─────────────── staged spawn (2026-08-30) ───────────────
    //
    // deployRound used to birth an entire round in one tx: six contract
    // creations + on-chain flag mining. Measured (DeployGasSpread.t.sol):
    // ~12.06M of constant deposits plus a geometric mining tail observed
    // to +8.4M — 5/12 draws breach Base Sepolia's 15M per-tx cap, 2/12
    // breach mainnet's 16.78M. Payload cuts can't fix a lottery; staging
    // kills it:
    //
    //   reserveSpawn — predict EVERY round address via create2 (salts
    //     from block-context entropy, so nothing is computable before the
    //     block that runs it), bounded-mine the hook salt, commit. No
    //     deposits exist, so exhaustion reverts CHEAP and the next block
    //     re-rolls the salt space. Worst case ~6.5M.
    //   birthRound — execute the six create2s with the committed salts +
    //     wiring + pool init. Every byte of gas is deterministic: zero
    //     mining, zero variance, ~11M flat.
    //
    // Squatting a committed address requires the identical deployer +
    // salt + initcode hash — i.e. deploying the IDENTICAL canonical
    // contract — so birth treats "prediction already occupied" as
    // "someone helped" and wires it (idempotent). Landing different code
    // there is a 160-bit preimage break.
    //
    // No admin exists to wire or renounce: both stages are permissionless
    // and guarded (one active reservation; latest-destroyed-round only;
    // config committed by hash so mid-flight gameCurve changes fail
    // closed with ReservationStale instead of birthing a mismatched set).

    /// @dev Greenlist-IBCO (rules v4): the csv greenlist is ROUND 1 ONLY —
    ///      owner sets before the genesis reserve/deploy; every later
    ///      round's greenlist is the previous round's frozen survivor map,
    ///      read trustlessly at birth. Cleared on successful birth — one
    ///      shot per round.
    bytes32 public nextGreenRoot;
    uint256 public nextGreenCount;
    /// @dev Open-phase window of every rebirth and of a csv genesis (default
    /// 1 day; the green window rides the packed timings slot [0]).
    uint64 public openWindowSec = 1 days;
    /// @dev Open window of a fresh genesis (fromRoundId == 0: round 1, or a
    ///      re-genesis after a wipeout) that has no csv greenlist (default 7
    ///      days, scoopy 2026-12-17): the whole window is ONE open
    ///      pool capped at the controller's PREDEPOSIT_CAP — cap or window,
    ///      whichever is first.
    uint64 public genesisOpenWindowSec = 7 days;
    /// @dev Rules v4: post-detonation exit cooldown every round runs
    ///      before its survivors freeze. Passed to each controller at
    ///      birth; 0 = legal (freeze allowed the instant the round dies —
    ///      fastest rebirth).
    uint64 public cooldownWindowSec = 1 days;

    struct SpawnReservation {
        uint128 fromRoundId; // destroyed round whose carry seeds this one (0 = owner genesis)
        uint128 newRoundId;
        bytes32 tokenSalt;
        bytes32 controllerSalt;
        bytes32 hookSalt;
        address token;      // predictions — birth verifies each
        address controller;
        address hook;
        bytes32 contextHash; // keccak(config-with-timings, descriptor, name, symbol, green)
        bytes32 greenRoot;   // csv greenlist snapshot at reserve time
        uint256 greenCount;
        bool active;
        string name;        // exact ERC20 naming — birth spans multiple txs now
        string symbol;
        uint8 phase;        // 0 none/born · 1 contracts · 2 periphery · 3 wire
    }

    SpawnReservation public reservation;

    /// @dev Hook flag-mine bound. 14-bit match ⇒ geometric: median ~2^13
    ///      candidates (~1.1M gas @ ~87 gas/iter, measured). 131,072 gives
    ///      ~0.03% exhaustion (e^-8) — worst-case reserve ≈ 12.2M, inside
    ///      every per-tx cap — and exhaustion reverts the deposit-free
    ///      reserve anyway.
    uint256 public constant HOOK_SCAN_CAP = 131_072;

    event SpawnReserved(
        uint256 indexed newRoundId,
        address indexed token,
        address indexed controller,
        address hook,
        address staker,
        address registry,
        bytes32 hookSalt
    );

    error ReservationActive();
    error WindowTooShort(); // an open or genesis window under 60s
    error SurvivorsNotFrozen(); // rules v4: rebirth requires staker.freezeSurvivors past cooldown
    error SurvivorsMustRoll(); // rules v4: a fresh genesis cannot displace a frozen survivor set (Plamen rc1 M-01)
    error NoReservation();
    error ReservationStale();
    error PredictMismatch();

    /// @dev Birth phases — each is one self-contained tx under every known
    ///      per-tx cap (Base Sepolia operator cap ≈ 16.78M, 2^24; the
    ///      composed birth is ~18.6-21M post-clock-redesign, 2026-09-03
    ///      fork measurement, so genesis/rebirth on capped chains MUST go
    ///      through birthStep)."
    uint8 internal constant PHASE_CONTRACTS = 1; // token + controller (+ staker in ctor) ≈ 7.7M
    uint8 internal constant PHASE_PERIPHERY = 2; // registry + hook ≈ 7.5M
    uint8 internal constant PHASE_WIRE = 3;      // context re-check + wiring + sine + pool init < 1M

    /// @notice Stage 1 (permissionless): commit the next round's full
    ///         address set. Rebirth-path only — genesis goes through
    ///         reserveGenesis / deployRound.
    function reserveSpawn(uint256 fromRoundId) external {
        _reserveRebirth(fromRoundId);
    }

    /// @dev Shared gate + reserve of both permissionless rebirth entries
    ///      (reserveSpawn, spawnNextRound): latest destroyed round, frozen
    ///      survivors, configured curve, no live reservation.
    function _reserveRebirth(uint256 fromRoundId) internal {
        Round storage from = rounds[fromRoundId];
        if (address(from.token) == address(0)) revert RoundNotFound();
        if (!from.destroyed) revert RoundNotDestroyed();
        if (fromRoundId != currentRoundId) revert NotLatestRound();
        _requireSurvivorsFrozen(fromRoundId);
        if (gameCurve.zones.length == 0) revert GameConfigUnset();
        if (reservation.active) revert ReservationActive();
        uint256 newRoundId = currentRoundId + 1;
        _reserve(
            uint128(fromRoundId),
            string.concat(baseName, " ", _itoa(newRoundId)),
            string.concat(baseSymbol, _itoa(newRoundId))
        );
    }

    /// @notice Stage 1 of GENESIS (owner only): set the game curve and
    ///         commit round 1's full address set, then finish with up to
    ///         three permissionless birthStep() txs. Exists because the
    ///         post-clock-redesign composed birth is ~18.6-21M — over Base
    ///         Sepolia's ≈16.78M per-tx cap — while every split leg is
    ///         comfortably under it.
    function reserveGenesis(RoundParams calldata params) external onlyOwner {
        gameCurve = params.curveConfig;
        _reserve(0, params.name, params.symbol);
    }

    /// @notice Execute the NEXT unfinished phase of the reserved birth.
    ///         Permissionless — squatting a committed address requires the
    ///         identical deployer + salt + initcode hash, so a third party
    ///         can only "help" by deploying the canonical contract early.
    ///         Phases (each its own tx, deterministic, zero mining):
    ///           1 CONTRACTS — token + controller (+ staker in ctor)
    ///           2 PERIPHERY — registry + hook at the mined salt
    ///           3 WIRE      — context re-check, wiring, sine, pool init
    ///         Reverts NoReservation once the round is born.
    function birthStep() external {
        SpawnReservation storage r = reservation;
        if (!r.active) revert NoReservation();
        if (r.phase == PHASE_CONTRACTS) {
            _birthContracts();
            r.phase = PHASE_PERIPHERY;
        } else if (r.phase == PHASE_PERIPHERY) {
            _birthPeriphery();
            r.phase = PHASE_WIRE;
        } else if (r.phase == PHASE_WIRE) {
            _birthWire();
        } else {
            revert NoReservation();
        }
    }

    function reservationActive() external view returns (bool) {
        return reservation.active;
    }

    function reservationPhase() external view returns (uint8) {
        return reservation.phase;
    }

    /// @notice Stage 2 (permissionless): birth the reserved round in ONE tx.
    ///         Composed convenience over birthStep — only for chains whose
    ///         per-tx gas cap holds the whole birth (mainnet, anvil).
    function birthRound() external returns (uint256 roundId, address hookAddr) {
        if (!reservation.active) revert NoReservation();
        while (reservation.active) {
            this.birthStep(); // external self-call: composed convenience loop
        }
        roundId = currentRoundId;
        hookAddr = address(rounds[roundId].hook);
    }
    /// @notice Set the csv greenlist for ROUND 1 (root + count). Ignored by
    ///         every rebirth — survivor greenlists are trustless (rules v4).
    ///         No deploy script calls this: the initial IBCO is open.
    function setNextGreenlist(bytes32 root, uint256 count) external onlyOwner {
        nextGreenRoot = root;
        nextGreenCount = count;
    }

    /// @notice Set the open-phase window length (seconds, min 60) of FUTURE
    ///         rebirths (and of a round-1 csv greenlist). A whitelist-free
    ///         round 1 takes `genesisOpenWindowSec` instead.
    function setOpenWindow(uint64 sec) external onlyOwner {
        if (sec < 60) revert WindowTooShort();
        openWindowSec = sec;
    }

    /// @notice Set the open window of the whitelist-free round-1 IBCO
    ///         (seconds, min 60).
    function setGenesisOpenWindow(uint64 sec) external onlyOwner {
        if (sec < 60) revert WindowTooShort();
        genesisOpenWindowSec = sec;
    }

    /// @notice Set the post-detonation exit cooldown for FUTURE rounds
    ///         (rules v4). 0 = no cooldown (survivors may freeze immediately
    ///         at detonation); otherwise at least 60s.
    function setCooldownWindow(uint64 sec) external onlyOwner {
        if (sec != 0 && sec < 60) revert WindowTooShort();
        cooldownWindowSec = sec;
    }

    /// @notice Owner escape hatch: void a reservation whose committed
    ///         context went stale (gameCurve, descriptor, a window knob or
    ///         the greenlist changed mid-flight). Re-reserving with the new
    ///         context follows.
    function voidReservation() external onlyOwner {
        if (!reservation.active) revert NoReservation();
        reservation.active = false;
    }

    /// @dev Prediction + bounded mining. No contracts are created here.
    function _reserve(uint128 fromRoundId, string memory name, string memory symbol) internal {
        if (reservation.active) revert ReservationActive();
        if (fromRoundId == 0) _requireGenesisAllowed();
        uint256 newRoundId = currentRoundId + 1;

        CurveMath.CurveConfig memory cfg = gameCurve;
        cfg.timings = roundTimings;

        // Salts: block-context keyed (C-1 posture — unknowable before the
        // block that runs the reserve), one root, role-separated twigs.
        bytes32 root = keccak256(abi.encode(block.prevrandao, block.timestamp, block.number, newRoundId));
        bytes32 tokenSalt = keccak256(abi.encode(root, "token"));
        bytes32 controllerSalt = keccak256(abi.encode(root, "controller"));

        address token = tokenDeployer.predictToken(tokenSalt, name, symbol, address(this));
        // Rules v4: csv greenlist rides GENESIS only; rebirths carry the
        // previous round's frozen survivor staker instead (read at birth).
        bytes32 greenRootC = fromRoundId == 0 ? nextGreenRoot : bytes32(0);
        uint256 greenCountC = fromRoundId == 0 ? nextGreenCount : 0;
        PSPStaker prevStaker =
            fromRoundId == 0 ? PSPStaker(address(0)) : PSPStaker(rounds[fromRoundId].controller.stakerAddress());
        uint64 openSec = _openWindowFor(fromRoundId, greenCountC);
        address controller = controllerDeployer.predictController(
            controllerSalt,
            PSPToken(token),
            mixETH,
            cfg,
            address(this),
            descriptor,
            stakerDeployer,
            uint64(cfg.timings & CurveMath.TIMINGS_MASK), // green window
            openSec,
            greenRootC,
            greenCountC,
            0, // open per-wallet default (10 mixETH) lives in the controller
            cooldownWindowSec,
            prevStaker
        );
        // staker + registry salts derive from the predicted controller —
        // the same derivation the controller's own constructor applies.
        bytes32 stakerSalt = keccak256(abi.encode(controller, "psp-staker"));
        address staker = stakerDeployer.predictStaker(
            stakerSalt, IERC20(token), IRoundController(controller), descriptor
        );
        bytes32 registrySalt = keccak256(abi.encode(controller, "psp-registry"));
        address registry = controllerDeployer.predictRegistry(
            registrySalt,
            staker,
            REFERRAL_MIN_STAKE,
            fromRoundId == 0 ? address(0) : referralRegistryOf[fromRoundId]
        );

        (address hook, bytes32 hookSalt) =
            hookDeployer.mineHook(poolManager, controller, registry, cfg, deployerCutTo, HOOK_SCAN_CAP);

        reservation = SpawnReservation({
            fromRoundId: fromRoundId,
            newRoundId: uint128(newRoundId),
            tokenSalt: tokenSalt,
            controllerSalt: controllerSalt,
            hookSalt: hookSalt,
            token: token,
            controller: controller,
            hook: hook,
            contextHash: _contextHash(cfg, name, symbol, greenRootC, greenCountC, openSec),
            greenRoot: greenRootC,
            greenCount: greenCountC,
            active: true,
            name: name,
            symbol: symbol,
            phase: PHASE_CONTRACTS
        });

        emit SpawnReserved(newRoundId, token, controller, hook, staker, registry, hookSalt);
    }

    /// @dev Context of everything a birth depends on. Checked at reserve,
    ///      before the first create AND re-checked at wire time, so a
    ///      mid-flight config/descriptor/window/greenlist change fails closed
    ///      (ReservationStale) instead of wiring a mismatched set.
    function _contextHash(
        CurveMath.CurveConfig memory cfg,
        string memory name,
        string memory symbol,
        bytes32 greenRoot,
        uint256 greenCount,
        uint64 openSec
    ) internal view returns (bytes32) {
        return keccak256(
            abi.encode(cfg, descriptor, name, symbol, useSine, gameSinePL, sineV3Table, greenRoot, greenCount, cooldownWindowSec, openSec)
        );
    }

    function _configWithTimings() internal view returns (CurveMath.CurveConfig memory cfg) {
        cfg = gameCurve;
        cfg.timings = roundTimings;
    }

    /// @dev Rules v4 rebirth gate: the dying round's survivor map must be
    ///      frozen (staker.freezeSurvivors, past the cooldown) before any
    ///      successor can be reserved — the frozen map IS the successor's
    ///      greenlist and its size, so birth must never race the snapshot.
    function _requireSurvivorsFrozen(uint256 fromRoundId) internal view {
        if (fromRoundId == 0) return; // genesis has no predecessor
        if (!PSPStaker(rounds[fromRoundId].controller.stakerAddress()).survivorsFrozen()) {
            revert SurvivorsNotFrozen();
        }
    }

    /// @dev Open window a reservation commits: a genesis reservation
    ///      (fromRoundId == 0) takes the genesis window exactly when it has
    ///      no csv greenlist (one open pool); a csv genesis and every rebirth
    ///      take the open window.
    function _openWindowFor(uint128 fromRoundId, uint256 greenCount) internal view returns (uint64) {
        return fromRoundId == 0 && greenCount == 0 ? genesisOpenWindowSec : openWindowSec;
    }

    /// @dev Rules v4: surviving capital always rolls into the successor's
    ///      green tranche (no opt-in), so a fresh genesis — which carries
    ///      no roll link — may only be reserved while no round exists or
    ///      after the latest round died with nobody left to roll (Plamen rc1
    ///      M-01).
    function _requireGenesisAllowed() internal view {
        Round storage latest = rounds[currentRoundId];
        if (address(latest.token) == address(0)) return;
        if (!latest.destroyed) revert RoundNotDestroyed();
        PSPStaker staker = PSPStaker(latest.controller.stakerAddress());
        if (!staker.survivorsFrozen()) revert SurvivorsNotFrozen();
        if (staker.survivorCount() != 0) revert SurvivorsMustRoll();
    }

    /// @dev Birth phase 1: token + controller (+ staker in the controller's
    ///      constructor). Deterministic — committed salts, zero mining.
    function _birthContracts() internal {
        SpawnReservation storage r = reservation;
        CurveMath.CurveConfig memory cfg = _configWithTimings();
        uint64 openSec = _openWindowFor(r.fromRoundId, r.greenCount);
        if (_contextHash(cfg, r.name, r.symbol, r.greenRoot, r.greenCount, openSec) != r.contextHash) {
            revert ReservationStale();
        }

        // 1. token
        PSPToken token = PSPToken(r.token);
        if (address(token).code.length == 0) {
            address t = address(
                tokenDeployer.deployTokenAt(r.tokenSalt, r.name, r.symbol, address(this))
            );
            if (t != r.token) revert PredictMismatch();
        }

        // 2. controller (+ staker in its constructor, salted from the
        //    controller's own predicted address)
        RoundController controller = RoundController(r.controller);
        if (address(controller).code.length == 0) {
            address c = address(
                controllerDeployer.deployControllerAt(
                    r.controllerSalt,
                    token,
                    mixETH,
                    cfg,
                    address(this),
                    descriptor,
                    stakerDeployer,
                    uint64(cfg.timings & CurveMath.TIMINGS_MASK), // green window
                    openSec,
                    r.greenRoot,
                    r.greenCount,
                    0, // open per-wallet default (10 mixETH) lives in the controller
                    cooldownWindowSec,
                    r.fromRoundId == 0
                        ? PSPStaker(address(0))
                        : PSPStaker(rounds[r.fromRoundId].controller.stakerAddress())
                )
            );
            if (c != r.controller) revert PredictMismatch();
        }
    }

    /// @dev Birth phase 2: token↔controller handshake, referral registry,
    ///      hook at the mined salt, sine arming.
    function _birthPeriphery() internal {
        SpawnReservation storage r = reservation;
        PSPToken token = PSPToken(r.token);
        RoundController controller = RoundController(r.controller);

        // 3. wire controller as token's controller
        token.setController(address(controller));

        // 3b. referral registry (rules v4: wired to the previous round's
        //     registry for cross-round referral carry)
        bytes32 registrySalt = keccak256(abi.encode(r.controller, "psp-registry"));
        address prevRegistry = r.fromRoundId == 0 ? address(0) : referralRegistryOf[r.fromRoundId];
        address registry = controllerDeployer.predictRegistry(
            registrySalt, controller.stakerAddress(), REFERRAL_MIN_STAKE, prevRegistry
        );
        if (registry.code.length == 0) {
            registry = controllerDeployer.deployRegistryAt(
                registrySalt, controller.stakerAddress(), REFERRAL_MIN_STAKE, prevRegistry
            );
        }
        referralRegistryOf[r.newRoundId] = registry;

        // 4. hook at the mined salt
        CurveHook hook = CurveHook(r.hook);
        if (address(hook).code.length == 0) {
            address h = hookDeployer.deployHookAt(
                r.hookSalt, poolManager, address(controller), registry, _configWithTimings(), deployerCutTo
            );
            if (h != r.hook) revert PredictMismatch();
        }

        // Sine flavor v3: arm THIS round's hook before pool init with the
        // factory's exact helper address (guards inside configureSineV3
        // enforce pre-init + factory identity).
        if (useSine) hook.configureSineV3(gameSinePL, sineV3Table);
    }

    /// @dev Birth phase 3: stale-context re-check (fail closed before ANY
    ///      irreversible wiring), final wiring, carry, pool init, record.
    ///      Pool initialization is factory-only (AUD-18), so another caller
    ///      cannot consume it between phases. A revert rolls back this entire
    ///      transaction, including writes inside the pool manager.
    function _birthWire() internal returns (uint256 roundId, address hookAddr) {
        SpawnReservation storage r = reservation;
        CurveMath.CurveConfig memory cfg = _configWithTimings();
        if (_contextHash(cfg, r.name, r.symbol, r.greenRoot, r.greenCount, _openWindowFor(r.fromRoundId, r.greenCount)) != r.contextHash) {
            revert ReservationStale();
        }

        PSPToken token = PSPToken(r.token);
        RoundController controller = RoundController(r.controller);
        CurveHook hook = CurveHook(r.hook);
        hookAddr = r.hook;

        // 5. wiring
        controller.setHook(hook);
        controller.setFactoryRoundId(r.newRoundId);

        // Rules v4 auto-roll: the newborn successor becomes the dying round's
        // sole roll sweeper (set once, directly on the dying round's staker).
        if (r.fromRoundId != 0) {
            PSPStaker(rounds[r.fromRoundId].controller.stakerAddress()).setRollSuccessor(address(controller));
        }

        // Factory-held funds join the successor's uncapped pooled buy.
        // Old-round redemption backing remains in its hook. Seed before pool
        // init so a failing transfer rolls back the full wiring step.
        uint256 carry;
        if (r.fromRoundId != 0) {
            carry = mixETH.balanceOf(address(this));
            if (carry > 0) {
                mixETH.forceApprove(address(controller), carry);
                // Unsolicited donations may exceed the arithmetic domain.
                // Retain them here rather than blocking every future birth.
                try controller.seedCarry(carry) {} catch {
                    mixETH.forceApprove(address(controller), 0);
                    carry = 0;
                }
            }
        }

        // 6. initialize V4 pool (price 1:1 — the hook owns pricing)
        Currency currency0 = Currency.wrap(address(mixETH));
        Currency currency1 = Currency.wrap(address(token));
        if (currency0 > currency1) {
            (currency0, currency1) = (currency1, currency0);
        }
        PoolKey memory key = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: 0x800000, // dynamic fee flag
            tickSpacing: tickSpacing,
            hooks: hook
        });
        poolManager.initialize(key, 79228162514264337593543950336); // sqrt(1) in Q64.96

        // 7. record — infallible ops only after initialize
        rounds[r.newRoundId] = Round({
            token: token,
            controller: controller,
            hook: hook,
            destroyed: false,
            name: r.name,
            symbol: r.symbol
        });
        currentRoundId = r.newRoundId;
        controllerRoundId[address(controller)] = r.newRoundId;
        if (r.fromRoundId != 0) {
            emit ETHCarried(r.fromRoundId, r.newRoundId, carry);
        }
        emit RoundDeployed(
            r.newRoundId, address(token), address(controller), address(hook), controller.stakerAddress()
        );

        reservation.active = false; // record kept for history/UI; slot reused next round
        // Greenlist csv was consumed by this birth — one shot per round.
        nextGreenRoot = bytes32(0);
        nextGreenCount = 0;
        r.phase = 0;
        return (r.newRoundId, hookAddr);
    }

    /// @notice One-tx rebirth (permissionless): reserve + birth composed.
    /// @dev Kept for callers that want reserve + birth in a single tx and
    ///      accept the ~2% mining-exhaustion bounce (clean revert, retry with
    ///      fresh entropy). Still gated on the frozen survivor map, so it only
    ///      works after the cooldown; detonate() no longer calls it (rules v4).
    function spawnNextRound(uint256 fromRoundId) external returns (uint256 newRoundId, address hookAddr) {
        _reserveRebirth(fromRoundId);
        _birthContracts();
        _birthPeriphery();
        _birthWire();
        return (currentRoundId, address(rounds[currentRoundId].hook));
    }

    /// @notice Spawn the next round from the latest destroyed one — permissionless.
    /// @dev The game loop's rebirth step, now staged by default: the dying
    ///      round's detonate() composes markDestroyed + spawnNextRound (see
    ///      RoundController), and reserveSpawn/birthRound remain callable
    ///      by anyone for split or retry flows.

    /// @dev Minimal uint → decimal string (round ids are small; loop is short)
    function _itoa(uint256 v) internal pure returns (string memory) {
        if (v == 0) return "0";
        uint256 digits;
        for (uint256 x = v; x > 0; x /= 10) digits++;
        bytes memory b = new bytes(digits);
        for (uint256 i = digits; i > 0; i--) {
            b[i - 1] = bytes1(uint8(48 + (v % 10)));
            v /= 10;
        }
        return string(b);
    }

    // ─────────────── (side pot removed 2026-08-19) ───────────────
    // creditSidePot deleted with the pot — nothing credits a ring-fenced
    // reserve anymore; the whole factory balance is the generic carry.

    /// @notice Mark a round as destroyed (called by its controller during destruction)
    function markDestroyed(uint256 roundId) external {
        Round storage round = rounds[roundId];
        if (msg.sender != address(round.controller)) revert NotRoundController();
        round.destroyed = true;
    }

    function getRound(uint256 roundId) external view returns (Round memory) {
        return rounds[roundId];
    }

    // ─────────────── UI round views (scoopy 2026-08-29) ───────────────
    // Everything a frontend needs to build the site for the CURRENT round
    // (or any historical one), queryable by round number. Rebirth itself
    // was already permissionless (finalizeCarpet → spawnNextRound deploys
    // round n+1 with a fresh PSP-n token seeded with the carry — the game
    // loop needs no extra "initialize" call).

    /// @notice Number of the current (latest deployed) round.
    function currentRound() external view returns (uint256) {
        return currentRoundId;
    }

    /// @notice PSP token of a round — round 1 PSP, round 2 PSP2, …
    function pspRoundToken(uint256 roundId) external view returns (address) {
        address t = address(rounds[roundId].token);
        if (t == address(0)) revert RoundNotFound();
        return t;
    }

    /// @notice The V4 pool key of a round (sorted currencies + hook).
    function roundPool(uint256 roundId)
        external
        view
        returns (address currency0, address currency1, uint24 fee, int24 spacing, address hook)
    {
        Round storage r = rounds[roundId];
        if (address(r.token) == address(0)) revert RoundNotFound();
        currency0 = address(mixETH);
        currency1 = address(r.token);
        if (currency0 > currency1) (currency0, currency1) = (currency1, currency0);
        return (currency0, currency1, 0x800000, tickSpacing, address(r.hook));
    }

    /// @notice One-call round summary for UIs: every contract + lifecycle
    ///         flag for a round, including the live phase timings the
    ///         controller carries (predeposit/vest — CLOCK-REDESIGN §4
    ///         dropped the vote/flat-exit slots with governance and the
    ///         exit window).
    function roundInfo(uint256 roundId)
        external
        view
        returns (
            address token,
            address controller,
            address hook,
            address staker,
            address referralRegistry,
            string memory name,
            string memory symbol,
            bool destroyed,
            uint256 greenDuration,
            uint256 openDuration,
            uint256 vestDuration
        )
    {
        Round storage r = rounds[roundId];
        if (address(r.token) == address(0)) revert RoundNotFound();
        RoundController c = r.controller;
        return (
            address(r.token),
            address(c),
            address(r.hook),
            c.stakerAddress(),
            referralRegistryOf[roundId],
            r.name,
            r.symbol,
            r.destroyed,
            c.GREEN_DURATION(),
            c.OPEN_DURATION(),
            c.VEST_DURATION()
        );
    }
}
