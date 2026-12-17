// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {PSPToken} from "./PSPToken.sol";
import {CurveHook} from "./CurveHook.sol";
import {PSPStaker} from "./PSPStaker.sol";
import {StakerDeployer} from "./StakerDeployer.sol";
import {CurveMath} from "./libraries/CurveMath.sol";
import {IRoundController} from "./interfaces/IRoundController.sol";

/// @dev Factory-side rounds-survived ledger (rules v4): the controller
///      bumps it on a survivor's first green deposit of each round.
interface ISurvivedLedger {
    function bumpSurvived(address wallet) external;
}

/// @title RoundController — Lifecycle management for one PSP round
/// @notice Handles predeposit, locking, fee distribution, yield reinvestment, and detonation.
///         Staking itself lives in PSPStaker (ERC-721 positions) — born in
///         this contract's constructor, fed by addFees. Death is the clock's
///         (CLOCK-REDESIGN §4): at detonationAt zero, detonate() is the one
///         permissionless kill switch — governance is gone.
contract RoundController is IRoundController, Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using CurveMath for CurveMath.CurveConfig;

    // ─────────────── Errors ───────────────
    error NotHook();
    error NotActive();
    error ClockStillLive(); // CLOCK-REDESIGN §4: detonate() before the clock struck zero
    error NotPredeposit();
    error PredepositClosed();
    error PredepositCapacityExceeded();
    error ZeroAmount();
    error ZeroAddress();
    error FactoryMarkFailed();
    // FactorySpawnFailed removed (2026-09-03): detonate() now TOLERATES a
    // failed spawn leg — on per-tx-capped chains the composed successor
    // birth can exceed the cap, and the round must still flatten, open
    // every lock and mark itself destroyed. The rebirth is then finished
    // permissionlessly via factory.reserveSpawn + 3× birthStep; Detonated
    // carries nextRound = address(0) for that case.
    error TimingsIncomplete(); // 2026-08-19: packed profile must fill every timing slot
    error ProtectedToken(); // L-3: sweep() protection has its own error, not ZeroAddress
    error ZeroShare(); // L-4: predeposit share rounded to 0 — claim refused, flag not set
    error PredepositOpen(); // window still live and cap not reached — only owner may launch early
    error CapExceeded(); // a public deposit would pass PREDEPOSIT_CAP, or the open tranche OPEN_POOL_CAP
    error NotGreenlisted(); // green-phase deposit without membership (root or prev-round PSP)
    error GreenCapExceeded(); // green-phase deposit past 500/N per wallet
    error WrongPhase(); // deposit outside its phase's window
    error WalletCapExceeded(); // per-wallet predeposit cap (scoopy 2026-08-29 — sybil friction)
    error NotFactory(); // carry seeding is factory-only
    error PrevNotFrozen(); // rules v4: survivor greenlist must be snapshotted before birth
    error RolledByDefault(); // rules v4 opt-out: post-freeze a parked share rolls; exitParkedShare() to leave
    error RollWindowClosed(); // exit after the successor's launch sweep — the capital rode the roll

    // ─────────────── Events ───────────────
    event Predeposited(address indexed user, uint256 ethAmount, uint256 mixETHAmount);
    event CarrySeeded(uint256 mixETHAmount);
    event Launched(uint256 totalMixETH, uint256 totalPSP);
    // Locked/Unlocked/Relocked/FeesClaimed/FeesForfeited moved to PSPStaker
    // (2026-08-19) with the position NFTs. Pot events removed with the pot.
    //
    // CLOCK-REDESIGN §4 (2026-09-01): the carpet-bomb governance events
    // (CarpetBombProposed/Voted/CarpetBombExecuted/RoundFinalized) died with
    // the vote — the detonation clock replaced them. Detonated is the one
    // death event now.
    event Detonated(address indexed by, uint256 potDistributed, address nextRound);
    event FeesAdded(uint256 mixETHAmount);

    // ─────────────── Immutables ───────────────
    PSPToken public immutable pspToken;
    IERC20 public immutable mixETH;
    CurveMath.CurveConfig public curveConfig;
    address public immutable factory;

    // ─────────────── Staker (ERC-721 positions) ───────────────
    /// @dev Born in the constructor: PSPStaker is the position ledger, the
    ///      fee accumulator, and the NFT. Fee claims pull from the hook via
    ///      sendFees (hook whitelists it as stakerClaimant). The referral
    ///      registry reads it for the min-stake gate.
    PSPStaker public immutable staker;

    // ─────────────── Hook ref ───────────────
    CurveHook public hook;

    // ─────────────── Predeposit ───────────────
    struct DepositInfo {
        uint256 mixETHAmount;
        uint256 greenAmount; // greenlist tranche (first genesis buy)
        bool claimed;
    }
    mapping(address => DepositInfo) public predeposits;
    uint256 public totalPredepositMixETH;
    uint256 public totalGreenMixETH; // green tranche pool (first genesis buy)
    uint256 public greenDepositors;
    uint256 public totalPredepositors;
    uint256 public totalInitialPSP; // snapshot of PSP minted at launch
    bool public predepositClosed;

    /// @dev Greenlist-IBCO (rules v4, scoopy 2026-10-19 / 2026-11-27 /
    ///      2026-12-17): the greenlist is ONE thing — the PREVIOUS round's
    ///      frozen survivor map (staked positions not exited during the
    ///      post-detonation cooldown). A successor's window therefore splits
    ///      into GREEN (survivors, per-wallet 500/N, however big the roll +
    ///      greenlist make it) then OPEN (everyone, OPEN_PER_WALLET each,
    ///      OPEN_POOL_CAP in total). The successor is born only after that
    ///      map froze (factory reserveSpawn gate), so nobody can
    ///      green-deposit and exit within the same cooldown. The INITIAL IBCO
    ///      has no whitelist: with no greenlist members the whole window is
    ///      ONE open pool capped at PREDEPOSIT_CAP (1000 mixETH) — cap or
    ///      window, whichever is first (scoopy 2026-12-17). A rebirth nobody
    ///      survived into is the same one open pool, on the rebirth window.
    ///      A csv root can
    ///      still seat a round-1 greenlist; no deploy script sets one.
    ///      Launch is ONE curve wave — the green pool its cheapest prefix,
    ///      the open pool the segment above — both inside launchPooledBuy
    ///      (atomic, so nobody can frontrun between).
    uint256 public immutable GREEN_DURATION; // default 1 day
    uint256 public immutable OPEN_DURATION; // 7 days on the initial IBCO, 1 day after
    /// @notice Keccak Merkle root of the csv greenlist (round 1 only;
    ///         empty = zero root).
    bytes32 public immutable GREEN_ROOT;
    /// @notice Green-phase per-wallet cap: 500 mixETH / N. Round 1: N = csv
    ///         entries. Later rounds: N = previous round's frozen survivor
    ///         count. 0 disables the green phase, and with it OPEN_POOL_CAP:
    ///         one open pool bounded by PREDEPOSIT_CAP alone.
    uint256 public immutable GREEN_PER_WALLET;
    /// @notice Open-phase per-wallet cap (default 10 mixETH — whale friction).
    uint256 public immutable OPEN_PER_WALLET;
    /// @notice Previous round's staker — its frozen survivor map is the
    ///         trustless greenlist (staked positions that lived through the
    ///         cooldown). Zero on round 1 (csv root then).
    PSPStaker public immutable PREV_STAKER;
    /// @notice This round's post-detonation exit cooldown, verbatim from the
    ///         factory's cooldownWindowSec (0 = none: survivors may freeze
    ///         the instant the round dies). Governs THIS round's successor.
    uint256 public immutable COOLDOWN_DURATION;
    /// @notice Total pooled IBCO cap for public deposits — and the whole
    ///         pool of a round with no greenlist (the initial IBCO). Factory
    ///         carry is exempt from the check but counts toward the total.
    uint256 public constant PREDEPOSIT_CAP = 1000 ether;
    /// @notice Total cap of the OPEN tranche beside a green tranche: it
    ///         never takes more than 500 mixETH however small the green
    ///         tranche is (scoopy 2026-11-27). A round with no greenlist is
    ///         one open pool — PREDEPOSIT_CAP alone bounds it. Factory carry
    ///         is exempt.
    uint256 public constant OPEN_POOL_CAP = 500 ether;
    /// @notice Version 4: greenlist = round-1 csv root, then survivors only.
    uint256 public constant PREDEPOSIT_RULES_VERSION = 4;
    /// @dev Genesis pooled buy routes this share of the boot into the hook's
    ///      ladder pot at launch (mirrors the sine pre-wave fee). The rest
    ///      seeds the curve; predepositors claim their pro-rata of the PSP
    ///      that 90% bought.
    uint256 public constant GENESIS_POT_FEE_BPS = 1000; // 10%
    /// @dev LEGACY getter: packed timing slot [3], whole mixETH. Not enforced
    ///      under rules v3/v4 — the public open-phase cap is OPEN_PER_WALLET
    ///      (scoopy 2026-08-29: \"10 mixETH per wallet — can be sybilled but
    ///      at least that adds some friction\"); the factory carry (seedCarry)
    ///      is exempt — it IS the bootstrap. The factory passes 0 here for
    ///      every round, so old UIs reading it see no cap.
    uint256 public immutable PREDEPOSIT_CAP_PER_WALLET; // 0 = off
    uint256 public predepositStartTime;

    /// @notice Rolled boot (rules v4 opt-out auto-roll): the previous round's
    ///         idle capital — every position and parked share nobody exited —
    ///         swept into this round's green tranche at launch.
    uint256 public rolledBootMix;
    /// @notice The green tranche's claim denominator (fresh green deposits +
    ///         rolled boot; carry excluded — its PSP subsidizes the tranche).
    uint256 public greenPoolMix;
    /// @dev One-time flag for a rolled wallet's IBCO claim (rolled wallets
    ///      may also hold fresh deposits; flags are independent).
    mapping(address => bool) public rolledClaimed;

    error ExceedsDeposit();

    // ─────────────── Locking (vlCVX-style) ───────────────
    // (2026-08-19) the lock ledger, accumulator, and fee claims moved to
    // PSPStaker (ERC-721 positions). The controller keeps the timing
    // immutables — the staker reads them through IRoundController.
    uint256 public immutable VEST_DURATION; // 4 weeks (six-epoch decay horizon)
    uint256 public constant PRECISION = 1e18;

    /// @dev detonation time — nonzero means the round is flat and every
    ///      lock is open for immediate exit at average backing. Set by
    ///      detonate(); STAYS as the analytics anchor (exit-window
    ///      reporting) now that the 3d FLAT_EXIT_WINDOW concept is
    ///      superseded by indefinite redemption (CLOCK-REDESIGN §4).
    uint256 public flatTime;

    // ─────────────── (side pot removed 2026-08-19) ───────────────
    /// @dev Genesis mint — the claimable pool behind claimPredepositPSP().
    ///      Snapshot at launch, never mutates. The referral system replaced
    ///      the pot: its carve-out pays out live in mixETH, nothing
    ///      accumulates here.
    uint256 public genesisPSPSnapshot;
    /// @dev Per-tranche PSP at launch: green depositors share greenPSPSnapshot
    ///      pro-rata (the curve's first, cheapest segment), open depositors
    ///      the remainder above it.
    uint256 public greenPSPSnapshot;
    uint256 public openPSPSnapshot;

    // ─────────────── Factory round tracking ───────────────
    uint256 public factoryRoundId;

    // ─────────────── Governance — REMOVED (CLOCK-REDESIGN §4, 2026-09-01) ───────────────
    // The propose/vote/execute kill trio, the proposal bookkeeping (struct,
    // epoch counter, per-pepe and per-wallet vote maps), and the vote /
    // flat-exit timing slots + quorum/majority constants all died here
    // (names deliberately unrepeatable — the no-governance grep gate hunts
    // them). The detonation clock (CurveHook.detonationAt) is the ONLY
    // death authority: at zero, detonate() flattens the round, opens every
    // lock, and births the successor. No quorum, no votes, no window.

    // ─────────────── Constructor ───────────────
    /// @dev `_config.timings == 0` → production defaults: 1-day green,
    ///      28-day vest, legacy wallet-cap getter 0.
    ///      Non-zero: four TIMINGS_WIDTH-bit slots decode verbatim
    ///      (CurveMath.packTimings / packTimingsCapped): [0] green window,
    ///      [1] vest, [2] detonation window (hook-owned), [3] legacy wallet
    ///      cap. The open window always follows `_openSec` (the factory's
    ///      open-window knob on every profile; 0 → 1 day). The green window
    ///      and the vest horizon must be non-zero —
    ///      a zero green window or a vest under six seconds reverts TimingsIncomplete (2026-08-19 lesson: the
    ///      pre-guard 5x64 layout let a slot truncate to zero silently). The
    ///      wallet-cap slot is exempt (0 is legal); the enforced open-phase
    ///      cap is `_openPerWalletWad` (0 → 10 mixETH), not that slot.
    constructor(
        PSPToken _pspToken,
        IERC20 _mixETH,
        CurveMath.CurveConfig memory _config,
        address _factory,
        address _descriptor,
        StakerDeployer _stakerDeployer,
        uint64 _greenSec,
        uint64 _openSec,
        bytes32 _greenRoot,
        uint256 _csvCount,
        uint256 _openPerWalletWad,
        uint64 _cooldownSec,
        PSPStaker _prevStaker
    ) Ownable(_factory) {
        // Packed profile decode — `_config.timings == 0` → production defaults.
        // Branch form (not per-field fallbacks) keeps the creation code —
        // embedded inside ControllerDeployer — under EIP-170's 24.5kB cap.
        uint256 t = _config.timings;
        if (t == 0) {
            GREEN_DURATION = 1 days;
            VEST_DURATION = 28 days;
            PREDEPOSIT_CAP_PER_WALLET = 0; // legacy getter; OPEN_PER_WALLET governs
        } else {
            // Widths DERIVED in CurveMath (TIMINGS_COUNT=4, TIMINGS_WIDTH=64):
            // [0] green window, [1] vest, [2] detonation window (hook-owned),
            // [3] legacy wallet cap (whole mixETH). The layout guard +
            // roundtrip test pin the packing (LESSONS 2026-08-24 / 2026-08-18).
            GREEN_DURATION = t & CurveMath.TIMINGS_MASK; // slot [0] = green
            VEST_DURATION = (t >> CurveMath.TIMINGS_WIDTH) & CurveMath.TIMINGS_MASK;
            PREDEPOSIT_CAP_PER_WALLET =
                ((t >> (3 * CurveMath.TIMINGS_WIDTH)) & CurveMath.TIMINGS_MASK) * 1e18;
            // 2026-08-19 tripwire: a truncated slot deployed silently once —
            // never again. (Wallet cap exempt: zero is legal.)
            // 2026-09-13 (audit L-M1): vest < 6 also reverts — epochSize()
            // = VEST_DURATION / 6 truncates to 0 below six seconds and every
            // epoch path panics 0x11 (division by zero), first inside
            // launchPooledBuy, stranding the predeposit pool with no abort.
            if (GREEN_DURATION == 0 || VEST_DURATION < 6) {
                revert TimingsIncomplete();
            }
        }
        OPEN_DURATION = _openSec == 0 ? 1 days : _openSec;
        // Greenlist sizing (rules v4): round 1 counts csv entries; every
        // later round counts the previous round's FROZEN survivors (birth is
        // gated on the freeze, so the count is final here). N = 0 → no green
        // phase — the whole window is open.
        uint256 n = _csvCount;
        if (address(_prevStaker) != address(0)) {
            if (!_prevStaker.survivorsFrozen()) revert PrevNotFrozen();
            n = _prevStaker.survivorCount();
        }
        GREEN_ROOT = _greenRoot;
        GREEN_PER_WALLET = n == 0 ? 0 : 500 ether / n;
        OPEN_PER_WALLET = _openPerWalletWad == 0 ? 10 ether : _openPerWalletWad;
        PREV_STAKER = _prevStaker;
        COOLDOWN_DURATION = _cooldownSec; // verbatim: 0 = no cooldown (fastest rebirth)
        if (address(_pspToken) == address(0)) revert ZeroAddress();
        if (address(_mixETH) == address(0)) revert ZeroAddress();
        if (_factory == address(0)) revert ZeroAddress();
        pspToken = _pspToken;
        mixETH = _mixETH;
        // Validate here (not the factory): CurveMath.validate inlines the
        // entire curve engine into the caller — the factory blew past EIP-170's
        // 24KB limit. The controller needs CurveMath anyway for launch pricing.
        CurveMath.validate(_config);
        curveConfig = _config;
        factory = _factory;
        // The final factory wiring step starts the public window.
        // Birth the staker: ERC-721 position ledger + fee accumulator. Born
        // here (not factory) so `staker` is immutable and the hook can cache
        // it as stakerClaimant at its own construction. Deployed through the
        // StakerDeployer vessel (EIP-170, 2026-08-23): PSPStaker's creation
        // code no longer embeds in this contract's creation program.
        // Salted create2 (2026-08-30): the salt derives from this
        // controller's own address, which is itself create2-predicted by
        // the factory — the whole round's address set (token, controller,
        // staker, registry, hook) is computable before anything deploys.
        staker = _stakerDeployer.deployStakerAt(
            keccak256(abi.encode(address(this), "psp-staker")),
            IERC20(address(_pspToken)),
            IRoundController(address(this)),
            _descriptor
        );
    }

    // ─────────────── Modifiers ───────────────
    modifier onlyHook() {
        if (msg.sender != address(hook)) revert NotHook();
        _;
    }

    // ─────────────── Hook Setup ───────────────
    function setHook(CurveHook _hook) external onlyOwner {
        if (address(_hook) == address(0)) revert ZeroAddress();
        // Start once, in the final birth transaction. Retries cannot reset it.
        if (address(hook) == address(0)) predepositStartTime = block.timestamp;
        hook = _hook;
    }

    function setFactoryRoundId(uint256 _roundId) external onlyOwner {
        factoryRoundId = _roundId;
    }

    // ─────────────── IRoundController Implementation ───────────────

    function getPSP() external view returns (address) { return address(pspToken); }
    function getMixETH() external view returns (Currency) { return Currency.wrap(address(mixETH)); }
    function getCurveConfig() external view returns (CurveMath.CurveConfig memory) { return curveConfig; }

    /// @dev DISPLAY ONLY — NK24 F1: mixETH is the sole unit of account.
    ///      This view exists solely for the Predeposited event field and
    ///      CurveHook.totalReserveETH(). Never call it in any settlement,
    ///      mint, burn, fee, or accounting path.
    function mixETHToETH(uint256 mixETHAmount) public view returns (uint256) {
        if (mixETHAmount == 0) return 0;
        // ERC-4626: assets = shares * totalAssets / totalSupply
        uint256 totalAssets = _getTotalAssets();
        uint256 totalSupply = mixETH.totalSupply();
        if (totalSupply == 0) return mixETHAmount; // 1:1 if no supply yet
        return Math.mulDiv(mixETHAmount, totalAssets, totalSupply);
    }

    function _getTotalAssets() internal view returns (uint256) {
        // Try standard ERC-4626 totalAssets, fallback to balance
        (bool success, bytes memory data) = address(mixETH).staticcall(
            abi.encodeWithSelector(0x01e1d114) // totalAssets()
        );
        if (success && data.length >= 32) {
            return abi.decode(data, (uint256));
        }
        return mixETH.balanceOf(address(this));
    }

    // ── Swap support (called by hook) ──

    function mintPSPForSwap(uint256 amount) external onlyHook {
        pspToken.mint(address(hook), amount);
    }

    function burnPSPForSwap(uint256 amount) external onlyHook {
        pspToken.burn(address(hook), amount);
    }

    /// @notice Add swap fees to the accumulator (mixETH-denominated — NK24 unit fix)
    /// @dev 2026-08-19: forwards to PSPStaker's accumulator (hook → controller
    ///      → staker chain; the staker validates both hops).
    function addFees(uint256 mixETHAmount) external onlyHook {
        staker.addFees(mixETHAmount);
        emit FeesAdded(mixETHAmount);
    }

    /// @dev IRoundController views for PSPStaker/CurveHook wiring.
    function stakerAddress() external view returns (address) { return address(staker); }
    function hookAddress() external view returns (address) { return address(hook); }

    /// @dev Rules v4: the staker's freezeSurvivors gate reads this.
    function cooldownDuration() external view returns (uint256) { return COOLDOWN_DURATION; }

    /// @notice When the cooldown ends and survivors may freeze (0 pre-detonation).
    function cooldownEnd() external view returns (uint256) {
        return flatTime == 0 ? 0 : flatTime + COOLDOWN_DURATION;
    }

    // ─────────────── Predeposit ───────────────

    /// @notice The depositor's fixed art choice, shared by all their deposits.
    mapping(address => uint256) public predepositPepe;

    /// @notice Deposit and reserve the exact Pepe that the later claim will mint.
    function predepositWithPepe(uint256 mixETHAmount, uint256 pepeId) external nonReentrant {
        uint256 selected = predepositPepe[msg.sender];
        if (selected != 0 && selected != pepeId) revert PredepositClosed();
        _predepositFor(msg.sender, mixETHAmount, false, new bytes32[](0));
        if (selected == 0) {
            staker.reserveGenesisPepe(msg.sender, pepeId);
            predepositPepe[msg.sender] = pepeId;
        }
    }

    /// @notice Open-phase deposit (rules v3; the legacy name routes here).
    function predeposit(uint256 mixETHAmount) external nonReentrant {
        _predepositFor(msg.sender, mixETHAmount, false, new bytes32[](0));
    }

    /// @notice Deposit on behalf of a beneficiary (e.g. the ETH zap router:
    ///         it wraps ETH into mixETH and deposits, but the PSP must be
    ///         credited to the human, not the router).
    /// @dev Identical accounting to predeposit(); permissionless by design
    ///      (same as ERC-4626 depositFor — depositing FOR someone can only
    ///      credit them, never debit).
    function predepositFor(address beneficiary, uint256 mixETHAmount) external nonReentrant {
        _predepositFor(beneficiary, mixETHAmount, false, new bytes32[](0));
    }

    /// @notice Greenlist phase deposit (rules v4): round 1 takes a csv
    ///         Merkle proof; every later round needs no proof at all —
    ///         membership is the previous round's frozen survivor map
    ///         (pass an empty proof).
    function predepositGreen(uint256 mixETHAmount, bytes32[] calldata proof) external nonReentrant {
        _predepositFor(msg.sender, mixETHAmount, true, proof);
    }

    /// @notice Greenlist deposit reserving a chosen pepe (art version 2+).
    function predepositGreenWithPepe(uint256 mixETHAmount, uint256 pepeId, bytes32[] calldata proof)
        external
        nonReentrant
    {
        uint256 selected = predepositPepe[msg.sender];
        if (selected != 0 && selected != pepeId) revert PredepositClosed();
        _predepositFor(msg.sender, mixETHAmount, true, proof);
        if (selected == 0) {
            staker.reserveGenesisPepe(msg.sender, pepeId);
            predepositPepe[msg.sender] = pepeId;
        }
    }

    function _predepositFor(address beneficiary, uint256 mixETHAmount, bool green, bytes32[] memory proof)
        internal
    {
        if (address(hook) == address(0)) revert NotPredeposit();
        if (predepositClosed) revert PredepositClosed();
        if (mixETHAmount == 0) revert ZeroAmount();
        uint8 ph = phase();
        if (green) {
            if (ph != 0) revert WrongPhase();
            if (!_greenlisted(beneficiary, proof)) revert NotGreenlisted();
            // Rules v4: the first survivor deposit of the round bumps the
            // factory's cross-round survived ledger (clout counter).
            if (address(PREV_STAKER) != address(0)) {
                ISurvivedLedger(factory).bumpSurvived(beneficiary);
            }
            if (predeposits[beneficiary].greenAmount + mixETHAmount > GREEN_PER_WALLET) {
                revert GreenCapExceeded();
            }
        } else {
            if (ph == 0 && GREEN_PER_WALLET != 0) revert WrongPhase();
            if (ph == 2) revert WrongPhase();
            // The 2026-09-03 packed wallet-cap slot retires into the
            // open-phase cap (10 mixETH default; whale friction, not sybil
            // resistance).
            uint256 openCap = OPEN_PER_WALLET;
            if (openCap != 0
                && predeposits[beneficiary].mixETHAmount - predeposits[beneficiary].greenAmount
                    + mixETHAmount > openCap
            ) {
                revert WalletCapExceeded();
            }
            // A round with no greenlist (the initial IBCO, or a successor
            // nobody survived into) is ONE open pool: PREDEPOSIT_CAP alone.
            if (GREEN_PER_WALLET != 0 && totalPredepositMixETH - totalGreenMixETH + mixETHAmount > OPEN_POOL_CAP) {
                revert CapExceeded();
            }
        }
        if (totalPredepositMixETH + mixETHAmount > PREDEPOSIT_CAP) revert CapExceeded();

        // PD-1: predeposit accepts every positive amount. The minimum gross
        // purchase applies to active curve buys, not pooled predeposits.

        // Use balanceBefore/After to support fee-on-transfer tokens safely
        uint256 balBefore = mixETH.balanceOf(address(this));
        mixETH.safeTransferFrom(msg.sender, address(this), mixETHAmount);
        uint256 balAfter = mixETH.balanceOf(address(this));
        uint256 actualAmount = balAfter - balBefore;
        if (actualAmount == 0) revert ZeroAmount();

        _recordPredeposit(beneficiary, actualAmount, green);
    }

    /// @notice Factory-only carry seeding from the factory's own balance.
    /// @dev Carry joins the pooled buy as an OPEN deposit of record: exempt
    ///      from the cap checks but counted toward them, so a carry at or
    ///      above PREDEPOSIT_CAP makes the round launchable at once.
    function seedCarry(uint256 mixETHAmount) external nonReentrant {
        if (msg.sender != factory) revert NotFactory();
        if (mixETHAmount == 0) revert ZeroAmount();

        uint256 balBefore = mixETH.balanceOf(address(this));
        mixETH.safeTransferFrom(msg.sender, address(this), mixETHAmount);
        uint256 balAfter = mixETH.balanceOf(address(this));
        uint256 actualAmount = balAfter - balBefore;
        if (actualAmount == 0) revert ZeroAmount();

        _recordPredeposit(msg.sender, actualAmount, false);
        emit CarrySeeded(actualAmount);
    }

    /// @notice Receive side-pot mixETH from the factory (previous round's pot
    ///         redemption). Cap-exempt like carry, but ring-fenced: it buys NO
    ///         predeposit shares — it thickens the curve for everyone at launch.
    /// @dev DEAD (2026-08-19): the side pot is gone. Kept as a no-op so old
    ///      finalizeCarpet replays can't brick — funds sent here ride the
    ///      generic carry at finalize instead.
    function potDeposit(uint256 mixETHAmount) external nonReentrant {
        if (msg.sender != factory) revert NotFactory();
        if (mixETHAmount == 0) revert ZeroAmount();
        // accept and hold: joins the curve at launch via totalBoot accounting
        uint256 balBefore = mixETH.balanceOf(address(this));
        mixETH.safeTransferFrom(msg.sender, address(this), mixETHAmount);
        uint256 actualAmount = mixETH.balanceOf(address(this)) - balBefore;
        if (actualAmount == 0) revert ZeroAmount();
        uint256 oldBoot = totalPredepositMixETH + carryBonusMixETH;
        if (actualAmount > type(uint256).max - oldBoot) revert PredepositCapacityExceeded();
        _validateBootstrap(oldBoot + actualAmount, totalPredepositMixETH);
        carryBonusMixETH += actualAmount;
    }

    /// @dev mixETH held here outside predeposit shares (old pot deposits) —
    ///      joins totalBoot at launch, thickening the curve for everyone.
    uint256 public carryBonusMixETH;

    /// @dev AUD-V3-3: the immutable helper checks price and integral capacity.
    ///      Genesis minting, staking and allocation use uint256, not V4's
    ///      signed128 swap deltas. Re-run the exact genesis calculation that
    ///      launch and hook initialization use; reject a zero allocation.
    ///      Requiring Q >= the share denominator also proves that every
    ///      positive contribution receives at least one PSP wei. A later
    ///      deposit or bonus must preserve that property for earlier users.
    ///      `shareDenominator` includes seedCarry shares, but excludes the
    ///      legacy potDeposit bonus, which creates no predeposit shares.
    function _validateBootstrap(uint256 totalBoot, uint256 shareDenominator) private view {
        if (!hook.sineConfigured()) return;
        uint256 netBoot = totalBoot - Math.mulDiv(totalBoot, GENESIS_POT_FEE_BPS, 10000);
        try hook.sineGenesisPSP(netBoot) returns (uint256 genesisPSP) {
            if (genesisPSP == 0 || genesisPSP < shareDenominator) revert PredepositCapacityExceeded();
        } catch {
            revert PredepositCapacityExceeded();
        }
    }

    function _recordPredeposit(address depositor, uint256 amount, bool greenTranche) internal {
        uint256 oldBoot = totalPredepositMixETH + carryBonusMixETH;
        if (amount > type(uint256).max - oldBoot) revert PredepositCapacityExceeded();
        uint256 sharesAfter = totalPredepositMixETH + amount;
        _validateBootstrap(oldBoot + amount, sharesAfter);
        if (predeposits[depositor].mixETHAmount == 0) totalPredepositors++;
        if (greenTranche && predeposits[depositor].greenAmount == 0) greenDepositors++;
        if (greenTranche) {
            predeposits[depositor].greenAmount += amount;
            totalGreenMixETH += amount;
        }
        predeposits[depositor].mixETHAmount += amount;
        totalPredepositMixETH += amount;

        // Predeposited.ethAmount is display-only (current rate) — accounting
        // is purely mixETH-denominated
        emit Predeposited(depositor, mixETHToETH(amount), amount);
    }

    /// @notice Take an IBCO deposit back out before launch (rules v4): the
    ///         change-of-mind window for EVERY depositor, greenlisted or not.
    ///         Full refund — pre-launch there is no curve, so no pro-rata is
    ///         needed; the launch transaction is the hard cutoff. Caps key off
    ///         current balances, so a withdraw-then-redeposit cycle can never
    ///         exceed what a straight deposit could.
    function withdrawPredeposit(uint256 mixETHAmount) external nonReentrant {
        if (predepositClosed) revert PredepositClosed();
        DepositInfo storage dep = predeposits[msg.sender];
        if (mixETHAmount == 0) revert ZeroAmount();
        if (mixETHAmount > dep.mixETHAmount) revert ExceedsDeposit();
        uint256 greenPart = mixETHAmount < dep.greenAmount ? mixETHAmount : dep.greenAmount;
        dep.greenAmount -= greenPart;
        dep.mixETHAmount -= mixETHAmount;
        totalGreenMixETH -= greenPart;
        totalPredepositMixETH -= mixETHAmount;
        if (greenPart != 0 && dep.greenAmount == 0) greenDepositors--;
        if (dep.mixETHAmount == 0) totalPredepositors--;
        mixETH.safeTransfer(msg.sender, mixETHAmount);
    }

    /// @dev Window state, shared by launchPooledBuy and the UI. Full = the
    ///      total cap (the whole pool of a no-greenlist round), or — beside a
    ///      green tranche, once the green window has closed — the open
    ///      tranche at OPEN_POOL_CAP: nothing more can enter either way.
    function _capReached() internal view returns (bool) {
        return totalPredepositMixETH >= PREDEPOSIT_CAP
            || (GREEN_PER_WALLET != 0 && phase() != 0 && totalPredepositMixETH - totalGreenMixETH >= OPEN_POOL_CAP);
    }

    /// @notice IBCO phase: 0 = green, 1 = open, 2 = over.
    function phase() public view returns (uint8) {
        if (address(hook) == address(0)) return 0;
        if (GREEN_PER_WALLET == 0) {
            // No greenlist members: the whole window is open.
            return block.timestamp < predepositStartTime + OPEN_DURATION ? 1 : 2;
        }
        if (block.timestamp < predepositStartTime + GREEN_DURATION) return 0;
        if (block.timestamp < predepositStartTime + GREEN_DURATION + OPEN_DURATION) return 1;
        return 2;
    }

    /// @dev Greenlist membership (rules v4): rounds ≥2 read the previous
    ///      round's frozen survivor map — no proof, no operator, no root.
    ///      Round 1 (no previous staker) verifies a Merkle proof against
    ///      GREEN_ROOT (the csv).
    function _greenlisted(address who, bytes32[] memory proof) internal view returns (bool) {
        if (address(PREV_STAKER) != address(0)) return PREV_STAKER.survivor(who);
        if (GREEN_ROOT == bytes32(0) || proof.length == 0) return false;
        bytes32 leaf = keccak256(abi.encodePacked(who));
        for (uint256 i; i < proof.length; ++i) {
            leaf = leaf < proof[i]
                ? keccak256(abi.encodePacked(leaf, proof[i]))
                : keccak256(abi.encodePacked(proof[i], leaf));
        }
        return leaf == GREEN_ROOT;
    }

    function _windowOver() internal view returns (bool) {
        return address(hook) != address(0) && phase() == 2;
    }

    /// @notice Everything a front-end needs about the predeposit phase.
    function predepositState()
        external
        view
        returns (
            uint256 total,
            uint256 cap,
            uint256 startTime,
            bool closed,
            bool capReached,
            bool windowOver,
            bool launchable,
            uint8 phaseNow,
            uint256 greenTotal,
            uint256 greenPerWallet,
            uint256 openPerWallet
        )
    {
        capReached = _capReached();
        windowOver = _windowOver();
        return (
            totalPredepositMixETH,
            PREDEPOSIT_CAP,
            predepositStartTime,
            predepositClosed,
            capReached,
            windowOver,
            (capReached || windowOver) && !predepositClosed,
            phase(),
            totalGreenMixETH,
            GREEN_PER_WALLET,
            OPEN_PER_WALLET
        );
    }

    /// @notice Launch the bonding curve with the pooled predeposit.
    /// @dev Anyone may launch after the window or once nothing more can
    ///      enter (the total cap, or a full open tranche beside a greenlist).
    ///      The owner may launch early.
    function launchPooledBuy() external nonReentrant {
        if (address(hook) == address(0)) revert NotPredeposit();
        if (predepositClosed) revert PredepositClosed();
        if (msg.sender != owner() && !_windowOver() && !_capReached()) revert PredepositOpen();
        predepositClosed = true;

        // Rules v4 opt-out auto-roll: sweep the previous round's idle capital
        // (whole locked PSP redeemed fee-free) into this round's green
        // tranche. One-time and atomic with the launch — it also closes that
        // round's exit window. From here rolled wallets are ordinary IBCO
        // participants whose claims derive from the previous staker's frozen
        // rollPSP/rollMix per wallet (rolledEntitlement).
        if (address(PREV_STAKER) != address(0)) {
            rolledBootMix = PREV_STAKER.sweepRolledMix();
        }

        // Boot pool = public predeposit + rolled escrow + any carry bonus (old-pot deposits).
        uint256 totalBoot = totalPredepositMixETH + carryBonusMixETH + rolledBootMix;

        // GREEN BUYS FIRST (rules v4, scoopy 2026-11-27): ONE genesis wave
        // for the whole boot. The green tranche takes its cheapest prefix —
        // Q(R = greenCurveBoot) on the round's own curve — and the open
        // tranche the segment above it: F(greenBoot) then F(totalBoot) −
        // F(greenBoot) on the same wavelength. Each tranche pays the 10%
        // pre-wave pot fee on its own boot. The green pool is however big
        // the greenlist + roll make it (500 only in the csv genesis round);
        // rolled escrow rides it: survivor capital, not a fresh raise.
        uint256 greenBootRaw = totalGreenMixETH + _greenCarry() + rolledBootMix;
        // Claim denominator: the green tranche's OWN deposits (fresh green +
        // rolled). greenPSPSnapshot above already contains any carry boot —
        // the carry subsidy must flow to the tranche pro-rata, not be
        // orphaned in the genesis lock by an inflated denominator.
        greenPoolMix = totalGreenMixETH + rolledBootMix;
        uint256 greenCurveBoot =
            greenBootRaw - Math.mulDiv(greenBootRaw, GENESIS_POT_FEE_BPS, 10000);
        uint256 potFee = Math.mulDiv(totalBoot, GENESIS_POT_FEE_BPS, 10000);
        uint256 curveBoot = totalBoot - potFee;

        // Transfer boot mixETH to hook (hook holds all curve reserves + fees)
        mixETH.safeTransfer(address(hook), totalBoot);

        // NK24 fix: the curve's unit of account is mixETH — the genesis buy is
        // computed directly from the boot amount. Sine flavor: genesis supply
        // is the wave's predeposit integral (closed form, no Newton); the hook
        // materializes the identical curve in initializeCurve below.
        uint256 initialPSP = hook.sineConfigured()
            ? hook.sineGenesisPSP(curveBoot)
            : CurveMath.computeBuyOutput(curveBoot, 0, curveConfig);
        if (initialPSP == 0) revert ZeroAmount();

        // Green's PSP: the first segment of the round's own curve, up to the
        // green tranche's curve boot. Open's: the remainder. Each tranche's
        // depositors share their own segment pro-rata (see _claimPredepositPSP).
        greenPSPSnapshot = greenCurveBoot == 0
            ? 0
            : (hook.sineConfigured()
                ? hook.sineGenesisPrefixPSP(curveBoot, greenCurveBoot)
                : CurveMath.computeBuyOutput(greenCurveBoot, 0, curveConfig));
        openPSPSnapshot = initialPSP - greenPSPSnapshot;

        // Snapshot for proportional claims (prevents donation attacks)
        totalInitialPSP = initialPSP;
        genesisPSPSnapshot = initialPSP;

        // Initialize the hook's curve state with the post-fee boot, and
        // route the genesis fee into the ladder pot
        hook.initializeCurve(curveBoot, initialPSP, potFee);

        // Mint PSP to this contract, then move the whole claimable pool into
        // the staker's genesis lock
        _distributeInitialPSP(initialPSP);

        // NK24 genesis-lock fix: the controller locks ALL claimable initial
        // PSP in this same transaction as the genesis buy — totalLocked
        // covers the entire claimable supply from the first post-launch
        // block, so swap fees distribute pro-rata across all predepositors;
        // the first-locker solo fee-capture window cannot exist. The lock
        // lives at the staker's own address (virtual position: never an NFT,
        // never transferable); predepositors claim out of it lazily via
        // claimPredepositPSP() → staker.claimGenesisShare().
        IERC20(address(pspToken)).safeTransfer(address(staker), initialPSP);
        staker.lockGenesis(initialPSP);

        // Activate the hook
        hook.setMode(CurveHook.Mode.Active);

        emit Launched(totalBoot, initialPSP);
    }

    /// @dev Carry joins the OPEN tranche (factory dust is not a greenlist
    ///      deposit) — unless the open pool is empty, when it rides buy #1 so
    ///      a carry-only round still launches.
    function _greenCarry() internal view returns (uint256) {
        return totalPredepositMixETH == totalGreenMixETH ? carryBonusMixETH : 0;
    }

    function _distributeInitialPSP(uint256 initialPSP) internal {
        // Mint all PSP to this contract, then distribute
        pspToken.mint(address(this), initialPSP);

        // For simplicity and gas, depositors claim manually
        // Alternatively, do a loop (gas-expensive for many depositors)
        // For now, depositors call claimPredepositPSP()
    }

    /// @notice Claim predeposit PSP with reserved art, or automatic art if none was selected.
    /// @dev The share and its accrued fees move out of the virtual genesis
    ///      position into a fresh NFT. PSP stays in the staker; the normal
    ///      withdrawal-request rules apply, and detonation opens the lock.
    function claimPredepositPSP() external nonReentrant {
        _claimPredepositPSP(0, false);
    }

    /// @notice Version 2 reserves art during deposit and honors it on every claim route.
    uint256 public constant PREDEPOSIT_ART_VERSION = 2;

    /// @notice Claim into the exact unminted Pepe selected from the art picker.
    /// @dev A taken ID or trait combination reverts the entire claim, preserving
    ///      the depositor's allocation and accrued fees for another selection.
    function claimPredepositPSPWithPepe(uint256 pepeId) external nonReentrant {
        _claimPredepositPSP(pepeId, true);
    }

    function _claimPredepositPSP(uint256 pepeId, bool chosen) private {
        // Opt-out auto-roll (scoopy 2026-11-24): once this round's survivors
        // froze, an unclaimed IBCO share rides the roll by default — no NFT
        // is minted into a round whose greenlist already froze, and after the
        // sweep its PSP is gone. The explicit exit is exitParkedShare().
        if (staker.survivorsFrozen()) revert RolledByDefault();
        uint256 reserved = predepositPepe[msg.sender];
        if (reserved != 0) {
            if (chosen && pepeId != reserved) revert PredepositClosed();
            pepeId = reserved;
            chosen = true;
        }
        DepositInfo storage dep = predeposits[msg.sender];

        // L-4: compute and validate the share BEFORE flipping the claimed
        // flag — a dust depositor whose share truncates to 0 must not be
        // irreversibly marked claimed. Reverting here leaves flags untouched.
        // Rules v3/v4: green depositors (and rolled survivor capital) own the
        // first genesis buy's segment, open depositors the second's.
        (uint256 fresh, uint256 rolledPsp) = _unclaimedSharesOf(msg.sender, dep);
        if (fresh == 0 && rolledPsp == 0) {
            if (dep.claimed && rolledPsp == 0) revert PredepositClosed();
            if (dep.mixETHAmount == 0) revert ZeroAmount();
            revert ZeroShare();
        }

        dep.claimed = true;
        if (rolledPsp != 0) {
            rolledClaimed[msg.sender] = true;
            // The roll was this wallet's green entry — count the return.
            ISurvivedLedger(factory).bumpSurvived(msg.sender);
        }

        // Move the share (and its accrued fees) from the staker's genesis
        // lock into a fresh NFT. Accrued-fee accounting and
        // deferred-payout handling live in the staker.
        if (chosen) staker.claimGenesisShareWithPepe(msg.sender, fresh + rolledPsp, pepeId);
        else staker.claimGenesisShare(msg.sender, fresh + rolledPsp);
    }

    /// @dev The unclaimed IBCO entitlement of `user`, in PSP: the fresh
    ///      green/open tranche segments plus any unclaimed rolled entitlement
    ///      (rules v4 opt-out — the previous round's idle capital rides the
    ///      green tranche; its mixETH entitlement converts at this round's
    ///      green tranche price).
    function _unclaimedSharesOf(address user, DepositInfo storage dep)
        internal
        view
        returns (uint256 fresh, uint256 rolled)
    {
        uint256 greenPool = totalGreenMixETH + rolledBootMix;
        if (!dep.claimed) {
            if (dep.greenAmount > 0) {
                fresh = Math.mulDiv(greenPSPSnapshot, dep.greenAmount, greenPool);
            }
            uint256 openAmount = dep.mixETHAmount - dep.greenAmount;
            if (openAmount > 0) {
                fresh += Math.mulDiv(
                    openPSPSnapshot, openAmount, totalPredepositMixETH - totalGreenMixETH
                );
            }
        }
        if (!rolledClaimed[user] && rolledBootMix != 0) {
            uint256 rolledMixETH = PREV_STAKER.rolledEntitlement(user);
            if (rolledMixETH != 0) {
                rolled = Math.mulDiv(greenPSPSnapshot, rolledMixETH, greenPool);
            }
        }
    }

    /// @notice This wallet's unclaimed IBCO share, in PSP: fresh green/open
    ///         segments plus any unclaimed rolled entitlement. What rolls by
    ///         default when the round dies and what exitParkedShare pays out.
    function parkedShareOf(address user) external view returns (uint256) {
        (uint256 fresh, uint256 rolled) = _unclaimedSharesOf(user, predeposits[user]);
        return fresh + rolled;
    }

    /// @notice Exit the default roll for this wallet's unclaimed IBCO shares
    ///         (rules v4 opt-out auto-roll): OWNER-ONLY, open from detonation
    ///         until the successor's launch sweep. The share's PSP redeems
    ///         fee-free against the flat curve and pays out in mixETH with its
    ///         accrued fees. Doing nothing rolls it into the successor; no
    ///         permissionless path can force an exit.
    function exitParkedShare() external nonReentrant {
        if (flatTime == 0 || staker.rolledSwept()) revert RollWindowClosed();
        DepositInfo storage dep = predeposits[msg.sender];
        (uint256 fresh, uint256 rolledPsp) = _unclaimedSharesOf(msg.sender, dep);
        // Roll-THROUGH: an unclaimed rolled entitlement from the previous
        // round is part of this wallet's parked share and exits with it.
        uint256 share = fresh + rolledPsp;
        if (share == 0) revert ZeroShare();
        dep.claimed = true;
        rolledClaimed[msg.sender] = true;
        staker.exitParkedPSP(msg.sender, share);
    }

    /// @notice The launch boot including the previous round's idle capital:
    ///         fresh predeposit + carry bonus + its roll projection (==
    ///         rolledBootMix once swept). Rolled boot never counts toward
    ///         PREDEPOSIT_CAP — this is the displayed IBCO total, not the
    ///         launch trigger.
    function projectedBoot() external view returns (uint256) {
        return totalPredepositMixETH + carryBonusMixETH + _prevRoll();
    }

    /// @notice The green tranche pool including the previous round's idle
    ///         capital (== greenPoolMix once swept).
    function greenPoolProjected() external view returns (uint256) {
        return totalGreenMixETH + _prevRoll();
    }

    function _prevRoll() private view returns (uint256) {
        return address(PREV_STAKER) == address(0) ? 0 : PREV_STAKER.projectedRoll();
    }

    // ─────────────── Locking (moved to PSPStaker, 2026-08-19) ───────────────
    // lock/unlock/relock/claimFees now live on the PSPStaker ERC-721 contract
    // born in this controller's constructor. This contract no longer touches
    // PSP after moving the genesis pool to the staker at launch.

    // ─────────────── Detonation (CLOCK-REDESIGN §4 — replaces governance) ───────────────

    /// @notice Kill the round at zero: flatten, open every lock, mark the
    ///         factory destroyed. PERMISSIONLESS, one tx, no quorum — the
    ///         clock is the only authority.
    /// @dev Gated by the hook's detonation clock and idempotent via the
    ///      mode check (after detonation the hook is Flat, so a second call
    ///      reverts at setMode's transition guard — nothing double-spends).
    ///      In one tx:
    ///        1. pot frozen — the mode leaves Active (curve trades already
    ///           halted at zero by the hook; Flat sells are fee-free), so
    ///           potBalance becomes the final distribution base forever;
    ///        2. hook.setMode(Flat) — the curve flattens to average backing;
    ///        3. flatTime set — every staker lock opens immediately (the
    ///           staker's withdraw bypasses the vest decay while flat);
    ///        4. factory markDestroyed — the post-detonation COOLDOWN starts:
    ///           positions exit freely until flatTime + COOLDOWN_DURATION,
    ///           then anyone freezes the survivor map (staker.freezeSurvivors)
    ///           and the successor is born permissionlessly through
    ///           factory.reserveSpawn + 3× birthStep. Detonation no longer
    ///           spawns in-tx (rules v4): the successor's greenlist is the
    ///           frozen survivor map, so birth MUST wait out the cooldown.
    ///           The hook itself stays Flat forever: redemption is indefinite.
    function detonate() external nonReentrant {
        CurveHook h = hook;
        if (address(h) == address(0) || h.mode() != CurveHook.Mode.Active) revert NotActive();
        if (block.timestamp < h.detonationAt()) revert ClockStillLive();

        // 1+2. flatten — the pot freezes with the mode change (snapshot for
        // the event before it does)
        h.setMode(CurveHook.Mode.Flat);
        uint256 pot = h.potBalance();
        flatTime = block.timestamp;

        // 3. mark destroyed on the factory (the rebirth chain needs the flag;
        //    EIP-170: precomputed selector for markDestroyed(uint256))
        (bool okMark,) = factory.call(abi.encodeWithSelector(bytes4(0x723c5612), factoryRoundId));
        if (!okMark) revert FactoryMarkFailed();

        // Rules v4: nextRound is always zero here — the successor is born
        // after the cooldown, by whoever freezes + reserves + births.
        emit Detonated(msg.sender, pot, address(0));
    }

    // ─────────────── Safety ───────────────

    // L-3: emergencyPause() removed. It was a no-op behind onlyOwner — a name
    // promising a pause that does not exist (dead code, misleading surface).

    function sweep(address token) external onlyOwner {
        // L-3: ZeroAddress is reserved for the actual zero-address case;
        // protected tokens revert with their own error.
        if (token == address(0)) revert ZeroAddress();
        // PSP is permanently protected: it is user principal (locked PSP
        // and unclaimed predeposit allocations) custodied here forever.
        if (token == address(pspToken)) revert ProtectedToken();
        // mixETH is protected only until launch (I-1): pre-launch the
        // controller custodies accounted predeposits; launchPooledBuy then
        // transfers exactly totalPredepositMixETH to the hook, leaving the
        // accounted balance at zero. Any mixETH still here afterwards is
        // stray (donations, misroutes) with no user claim on it — rescuable.
        if (token == address(mixETH) && !predepositClosed) revert ProtectedToken();
        uint256 balance = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransfer(owner(), balance);
    }
}
