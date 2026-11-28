// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Plamen audit — verification PoCs for H-04 (stakeFor to address(0)),
///      H-05 (nominal ledgers vs a fee-on-transfer quote token), H-06 (single
///      owner EOA displaces rebirth / serves arbitrary UI).
///      Deployment mirrors test/plamen-poc/PocEconomic.t.sol. Every test
///      asserts the HARM claimed by its hypothesis, not only the mechanism.

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager, SwapParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {Vm} from "forge-std/Vm.sol";

import {SineV3Math} from "../../src/SineV3Math.sol";
import {CurveMath} from "../../src/libraries/CurveMath.sol";
import {Curve1Zones} from "../../src/curves/Curve1Zones.sol";
import {PSPToken} from "../../src/PSPToken.sol";
import {RoundController} from "../../src/RoundController.sol";
import {CurveHook} from "../../src/CurveHook.sol";
import {PSPFactory} from "../../src/PSPFactory.sol";
import {HookDeployer} from "../../src/HookDeployer.sol";
import {ControllerDeployer} from "../../src/ControllerDeployer.sol";
import {StakerDeployer} from "../../src/StakerDeployer.sol";
import {PSPStaker} from "../../src/PSPStaker.sol";
import {PSPReferralRegistry} from "../../src/PSPReferralRegistry.sol";
import {MockMixETH} from "../mocks/MockMixETH.sol";
import {MockPoolManager} from "../mocks/MockPoolManager.sol";
import {Greenlist} from "../helpers/Greenlist.sol";
import {SineV3TestData} from "../helpers/SineV3TestData.sol";

interface IFot {
    function fotBps() external view returns (uint256);
}

/// @dev ERC-20 whose zero-receiver transfer CREDITS address(0) instead of
///      reverting (the D-1 premise: a quote token that is not OZ ERC20).
contract PermissiveMix is MockMixETH {
    uint256 public zeroSink;

    function transfer(address to, uint256 a) public override returns (bool) {
        if (to == address(0)) {
            _transfer(msg.sender, address(this), a);
            zeroSink += a;
            return true;
        }
        return super.transfer(to, a);
    }

    function transferFrom(address from, address to, uint256 a) public override returns (bool) {
        if (to == address(0)) {
            _spendAllowance(from, msg.sender, a);
            _transfer(from, address(this), a);
            zeroSink += a;
            return true;
        }
        return super.transferFrom(from, to, a);
    }

    function balanceOf(address a) public view override returns (uint256) {
        if (a == address(0)) return zeroSink;
        return super.balanceOf(a);
    }
}

/// @dev Fee-on-transfer mixETH (same shape as the Medusa harness's FoTMix).
contract StoFotMix is MockMixETH {
    uint256 public fotBps;

    function setFot(uint256 bps) external {
        fotBps = bps;
    }

    function _fee(uint256 a) internal view returns (uint256) {
        return a - a * fotBps / 10000;
    }

    function transfer(address to, uint256 a) public override returns (bool) {
        return super.transfer(to, _fee(a));
    }

    function transferFrom(address f, address t, uint256 a) public override returns (bool) {
        return super.transferFrom(f, t, _fee(a));
    }
}

/// @dev Minimal unlock/swap router: sync -> pay (grossed up for FoT) -> settle
///      -> swap -> take. The PoolManager mock must END UP holding exactly the
///      amount the hook will take, otherwise the mock's lenient accounting
///      reverts before the hook logic under test runs.
contract StoRouter {
    IPoolManager public immutable pm;
    IERC20 public immutable mix;

    constructor(IPoolManager _pm, IERC20 _mix) {
        pm = _pm;
        mix = _mix;
    }

    function buy(PoolKey calldata key, uint256 mixIn, address to, address trader, uint256 maxTp)
        external
        returns (uint256)
    {
        // pull enough that, after the inbound fee, the router can still deliver
        // the grossed-up amount the PoolManager must end up holding
        uint256 b = _fot();
        uint256 pull = mixIn;
        if (b != 0) pull = (mixIn * 1e8 + (10000 - b) * (10000 - b) - 1) / ((10000 - b) * (10000 - b));
        mix.transferFrom(msg.sender, address(this), pull);
        return abi.decode(pm.unlock(abi.encode(key, mixIn, to, trader, maxTp, uint8(0))), (uint256));
    }

    function sell(PoolKey calldata key, uint256 pspIn, address to, address trader) external returns (uint256) {
        IERC20(Currency.unwrap(
            Currency.unwrap(key.currency0) == address(mix) ? key.currency1 : key.currency0
        )).transferFrom(msg.sender, address(this), pspIn);
        return abi.decode(pm.unlock(abi.encode(key, pspIn, to, trader, uint256(0), uint8(1))), (uint256));
    }

    function _fot() internal view returns (uint256) {
        try IFot(address(mix)).fotBps() returns (uint256 b) {
            return b;
        } catch {
            return 0;
        }
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(pm)) revert("not pm");
        (PoolKey memory key, uint256 amt, address to, address trader, uint256 maxTp, uint8 dir) =
            abi.decode(data, (PoolKey, uint256, address, address, uint256, uint8));
        // zeroForOne iff the paid currency (mixETH on buys) sorts first
        bool mixIsC0 = Currency.unwrap(key.currency0) == address(mix);
        bool fwd = (dir == 0) == mixIsC0;
        Currency payCur = fwd ? key.currency0 : key.currency1;
        pm.sync(payCur);
        uint256 send = amt;
        uint256 b = fwd ? _fot() : 0;
        if (b != 0) send = (amt * 10000 + (10000 - b) - 1) / (10000 - b); // gross up: PM must hold `amt`
        IERC20(Currency.unwrap(payCur)).transfer(address(pm), send);
        pm.settle();
        BalanceDelta d = pm.swap(
            key,
            SwapParams({
                amountSpecified: -int256(amt),
                sqrtPriceLimitX96: fwd ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1,
                zeroForOne: fwd
            }),
            trader == address(0) ? bytes("") : (maxTp == 0 ? abi.encode(trader) : abi.encode(trader, maxTp))
        );
        int256 outDelta = fwd ? d.amount1() : d.amount0();
        require(outDelta > 0, "no out");
        pm.take(fwd ? key.currency1 : key.currency0, to, uint256(int256(outDelta)));
        return abi.encode(uint256(int256(outDelta)));
    }
}

/// @dev Shared deployment + lifecycle helpers (same profile as PocEconomic).
abstract contract StoBase is Test {
    uint256 internal constant GREEN_SEC = 1 days;
    uint256 internal constant OPEN_SEC = 1 days;
    uint256 internal constant VEST_SEC = 28 days;
    uint256 internal constant DET_SEC = 69 hours + 4 minutes + 20 seconds;
    uint256 internal constant N_GREEN = 10; // csv count 10 -> GREEN_PER_WALLET = 50 mixETH
    uint256 internal constant N_OPEN = 100;

    IERC20 internal mix;
    MockPoolManager internal pm;
    PSPFactory internal factory;
    StoRouter internal router;
    PSPToken internal token;
    RoundController internal c;
    CurveHook internal hook;
    PSPStaker internal st;
    address[N_GREEN] internal green;
    address[N_OPEN] internal openW;
    address[] internal csv;
    address internal M = makeAddr("M"); // honest buyer
    address internal A = makeAddr("A"); // attacker
    address internal ownerEoa = makeAddr("ownerEoa"); // factory owner: a bare EOA

    uint256 internal greenTotal;
    uint256 internal openTotal;
    uint256 internal greenDepEach;

    function _setup(IERC20 mixToken) internal {
        mix = mixToken;
        pm = new MockPoolManager();
        // deployed by the test contract, ownership handed to a bare EOA (Ownable2Step)
        factory = new PSPFactory(
            IPoolManager(address(pm)),
            mix,
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3TestData.deploy())),
            CurveMath.packTimingsCapped(GREEN_SEC, VEST_SEC, DET_SEC, 0),
            ownerEoa
        );
        factory.transferOwnership(ownerEoa);
        vm.prank(ownerEoa);
        factory.acceptOwnership();
        vm.startPrank(ownerEoa);
        factory.setOpenWindow(uint64(OPEN_SEC));
        factory.setCooldownWindow(uint64(1 days));
        factory.configureSineV3(75_000_000_000_000);
        vm.stopPrank();

        csv = new address[](N_GREEN);
        for (uint256 i; i < N_GREEN; ++i) {
            green[i] = makeAddr(string.concat("G", vm.toString(i)));
            csv[i] = green[i];
        }
        for (uint256 i; i < N_OPEN; ++i) openW[i] = makeAddr(string.concat("O", vm.toString(i)));
        vm.prank(ownerEoa);
        factory.setNextGreenlist(Greenlist.rootOf(csv), N_GREEN);

        router = new StoRouter(IPoolManager(address(pm)), mix);
        for (uint256 i; i < N_GREEN; ++i) _fund(green[i], 1_000e18);
        for (uint256 i; i < N_OPEN; ++i) _fund(openW[i], 100e18);
        _fund(M, 1_000e18);
        _fund(A, 1_000e18);

        CurveMath.CurveConfig memory cfg = Curve1Zones.config();
        cfg.timings = factory.roundTimings();
        vm.prank(ownerEoa);
        factory.reserveGenesis(PSPFactory.RoundParams({name: "Positive Sum Pepes", symbol: "PSP", curveConfig: cfg}));
        _birthAll();
        _bind(1);
        for (uint256 i; i < N_GREEN; ++i) _approve(green[i]);
        for (uint256 i; i < N_OPEN; ++i) _approve(openW[i]);
        _approve(M);
        _approve(A);
    }

    function _res() internal view returns (PSPFactory.SpawnReservation memory r) {
        (
            uint128 fromRoundId,
            uint128 newRoundId,
            bytes32 tokenSalt,
            bytes32 controllerSalt,
            bytes32 hookSalt,
            address token_,
            address controller,
            address hook_,
            bytes32 contextHash,
            bytes32 greenRoot,
            uint256 greenCount,
            bool active,
            string memory name,
            string memory symbol,
            uint8 phase
        ) = factory.reservation();
        r = PSPFactory.SpawnReservation({
            fromRoundId: fromRoundId,
            newRoundId: newRoundId,
            tokenSalt: tokenSalt,
            controllerSalt: controllerSalt,
            hookSalt: hookSalt,
            token: token_,
            controller: controller,
            hook: hook_,
            contextHash: contextHash,
            greenRoot: greenRoot,
            greenCount: greenCount,
            active: active,
            name: name,
            symbol: symbol,
            phase: phase
        });
    }

    function _birthAll() internal {
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
    }

    function _bind(uint256 id) internal {
        PSPFactory.Round memory r = factory.getRound(id);
        token = r.token;
        c = r.controller;
        hook = r.hook;
        st = PSPStaker(c.stakerAddress());
    }

    // ───────────── wallet helpers ─────────────

    function _fund(address who, uint256 amt) internal {
        (bool ok,) = payable(address(mix)).call(abi.encodeWithSignature("faucet(uint256)", amt));
        assertTrue(ok, "faucet");
        mix.transfer(who, amt);
        vm.startPrank(who);
        mix.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function _approve(address who) internal {
        vm.startPrank(who);
        mix.approve(address(c), type(uint256).max);
        token.approve(address(router), type(uint256).max);
        token.approve(address(hook), type(uint256).max);
        token.approve(address(st), type(uint256).max);
        vm.stopPrank();
    }

    function _keyOf(CurveHook hk) internal view returns (PoolKey memory k) {
        Currency c0 = Currency.wrap(address(mix));
        Currency c1 = Currency.wrap(hk.controller().getPSP());
        if (c0 > c1) (c0, c1) = (c1, c0);
        k = PoolKey(c0, c1, 0x800000, 60, IHooks(address(hk)));
    }

    function _buy(address who, uint256 amt) internal returns (uint256) {
        PoolKey memory k = _keyOf(hook);
        vm.prank(who);
        return router.buy(k, amt, who, who, 0);
    }

    function _buyAttributed(address who, uint256 amt) internal returns (uint256) {
        PoolKey memory k = _keyOf(hook);
        uint256 tp = hook.ticketPrice();
        vm.prank(who);
        return router.buy(k, amt, who, who, tp);
    }

    // ───────────── lifecycle helpers ─────────────

    /// @dev Round raise on `ctrl`: `g` mixETH green (<= 50 each), `o` open (10 each), launch.
    function _raiseOn(RoundController ctrl, uint256 g, uint256 o) internal {
        greenTotal = g;
        openTotal = o;
        uint256 nG = g == 0 ? 0 : g / 50e18 + (g % 50e18 == 0 ? 0 : 1);
        greenDepEach = g == 0 ? 0 : g / nG;
        for (uint256 i; i < nG; ++i) {
            uint256 amt = i == nG - 1 ? g - greenDepEach * (nG - 1) : greenDepEach;
            vm.prank(green[i]);
            if (address(ctrl) == address(c)) {
                ctrl.predepositGreen(amt, Greenlist.proofOf(csv, green[i]));
            } else {
                ctrl.predepositGreen(amt, new bytes32[](0)); // round >= 2: survivor map
            }
        }
        vm.warp(ctrl.predepositStartTime() + GREEN_SEC + 1);
        uint256 nO = o == 0 ? 0 : o / 10e18;
        for (uint256 i; i < nO; ++i) {
            vm.prank(openW[i]);
            ctrl.predeposit(10e18);
        }
        vm.warp(ctrl.predepositStartTime() + GREEN_SEC + OPEN_SEC + 1);
        ctrl.launchPooledBuy();
        assertEq(uint8(CurveHook(ctrl.hookAddress()).mode()), uint8(CurveHook.Mode.Active), "not Active");
    }

    function _raiseDefault() internal {
        _raiseOn(c, 250e18, 100e18);
    }

    function _detonate() internal {
        if (block.timestamp < hook.detonationAt()) vm.warp(hook.detonationAt());
        c.detonate();
        assertEq(uint8(hook.mode()), uint8(CurveHook.Mode.Flat), "not Flat");
    }

    function _exitParked(address who) internal returns (uint256) {
        uint256 b = mix.balanceOf(who);
        vm.prank(who);
        c.exitParkedShare();
        return mix.balanceOf(who) - b;
    }

    function _freezeAndSpawn() internal {
        vm.warp(c.flatTime() + c.cooldownDuration() + 1);
        vm.prank(green[5]);
        st.freezeSurvivors();
        factory.reserveSpawn(factory.currentRoundId());
        _birthAll();
        assertEq(factory.currentRoundId(), 2, "successor not born");
    }

    function _amount(uint256 id) internal view returns (uint256) {
        (uint256 am,,,,) = st.positions(id);
        return am;
    }

    function _ownerOf(uint256 id) internal view returns (address) {
        try st.ownerOf(id) returns (address o) {
            return o;
        } catch {
            return address(0);
        }
    }

    /// @dev approvals for a successor round `c2`.
    function _approve2(address who, RoundController c2) internal {
        vm.startPrank(who);
        mix.approve(address(c2), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev genesis-share claim + fee claim; returns mixETH received.
    function _claimWithFees(address who) internal returns (uint256) {
        uint256 b = mix.balanceOf(who);
        vm.prank(who);
        c.claimPredepositPSP();
        uint256 id = st.tokenOfOwnerByIndex(who, 0);
        vm.prank(who);
        try st.claimFees(id) {} catch {}
        return mix.balanceOf(who) - b;
    }

    /// @dev caller sets the prank; fee claim on `who`'s first pepe.
    function _claimFees(address who) internal returns (uint256) {
        uint256 id = st.tokenOfOwnerByIndex(who, 0);
        uint256 b = mix.balanceOf(who);
        st.claimFees(id);
        return mix.balanceOf(who) - b;
    }

    function _tail(bytes memory d) internal pure returns (bytes memory t) {
        t = new bytes(d.length - 4);
        for (uint256 i; i < t.length; ++i) t[i] = d[i + 4];
    }

    function _revertString(bytes memory d) internal pure returns (string memory) {
        if (d.length < 4) return "empty";
        bytes4 sel = bytes4(d);
        if (sel == 0x08c379a0) return abi.decode(_tail(d), (string)); // Error(string)
        if (sel == 0x4e487b71) return string.concat("Panic 0x", _hex(abi.decode(_tail(d), (uint256))));
        return string.concat("selector 0x", _hex(uint256(uint32(sel))));
    }

    function _hex(uint256 v) internal pure returns (string memory) {
        if (v == 0) return "00";
        bytes memory b = new bytes(2);
        uint256 n;
        uint256 x = v;
        while (x != 0) {
            n++;
            x >>= 4;
        }
        b = new bytes(n);
        for (uint256 i; i < n; ++i) {
            uint256 d = (v >> (4 * (n - 1 - i))) & 0xf;
            b[i] = bytes1(uint8(d + (d < 10 ? 48 : 87)));
        }
        return string(b);
    }
}

// ═══════════════════════════ H-04 — default (OZ) mixETH ═══════════════════════════

contract PocStakerOz is StoBase {
    function setUp() public virtual {
        _setup(IERC20(address(new MockMixETH())));
    }

    /// @dev Harm premise (branch 1, OZ token): predepositors' accrued fees
    ///      leave the genesis position. Expected: the transfer to address(0)
    ///      reverts, so the whole call is harmless.
    function test_H04_b1_defaultToken_stakeForGenesis_reverts() public {
        _raiseDefault();
        vm.warp(block.timestamp + 1 hours);
        _buy(M, 5e18);
        _buy(M, 5e18);
        uint256 pspA = _buy(A, 5e18);
        uint256 credited = st.totalFeesReceived() - st.pendingFeesMixETH();
        console2.log("H04b1 staker fees credited to genesis (mix wei)", credited);
        console2.log("H04b1 genesis amount PSP", _amount(0));
        vm.prank(A);
        (bool ok, bytes memory d) = address(st).call(abi.encodeCall(st.stakeFor, (address(0), 0, 1)));
        console2.log("H04b1 stakeFor(0, genesis) ok (1 yes)", ok ? 1 : 0);
        console2.log("H04b1 revert reason", _revertString(d));
        bytes memory expected = abi.encodeWithSelector(bytes4(keccak256("ERC20InvalidReceiver(address)")), address(0));
        // OZ ERC20._transfer refuses the zero receiver -> no fee leaves the hook
        assertFalse(ok, "H04b1: stakeFor to genesis did NOT revert");
        assertEq(d, expected, "H04b1: unexpected revert reason");
        assertGt(credited, 0, "H04b1: no fees accrued (test vacuous)");
        assertEq(mix.balanceOf(address(0)), 0, "H04b1: fees reached address(0)");
        assertEq(st.survivorCount(), 0, "H04b1: ghost survivor created");
    }

    /// @dev Harm premise (branch 2, OZ token): a permissionless call creates a
    ///      survivor for address(0) and shrinks the successor's green cap.
    function test_H04_b2_ghostSurvivor_shrinksGreenCap() public {
        _round1ToFreeze(true);
        uint256 nWithGhost = st.survivorCount();
        assertTrue(st.survivor(address(0)), "H04b2: address(0) is not a survivor");
        console2.log("H04b2 survivorCount WITH ghost (n/a = genesis lock is not a survivor)", nWithGhost);
        console2.log("H04b2 survivor(address(0)) (1 yes)", st.survivor(address(0)) ? 1 : 0);
        console2.log("H04b2 ghost position amount PSP", _amount(GHOST_ID));
        console2.log("H04b2 totalWeight / ghost weight", st.totalWeight());
        _birthAll();
        assertEq(factory.currentRoundId(), 2, "successor not born");
        RoundController c2 = factory.getRound(2).controller;
        uint256 capAttack = c2.GREEN_PER_WALLET();
        uint256 capHonest = 500e18 / (nWithGhost - 1);
        console2.log("H04b2 green cap per survivor WITHOUT ghost (mix wei)", capHonest);
        console2.log("H04b2 green cap per survivor WITH ghost    (mix wei)", capAttack);
        console2.log("H04b2 honest-survivor green allowance lost (mix wei)", capHonest - capAttack);
        // HARM: a legitimate survivor's green allowance in the successor is reduced
        assertEq(capAttack, 500e18 / nWithGhost, "cap not 500/(N+1)");
        assertLt(capAttack, capHonest, "H04b2 HARM: honest survivor's green allowance not reduced");
        _approve2(green[0], c2);
        vm.prank(green[0]);
        vm.expectRevert(RoundController.GreenCapExceeded.selector);
        c2.predepositGreen(capHonest, new bytes32[](0)); // the honest allowance now reverts
        vm.prank(green[0]);
        c2.predepositGreen(capAttack, new bytes32[](0)); // the reduced one is the new max
    }

    uint256 internal constant GHOST_ID = 999_999;

    /// @dev round 1 -> detonate -> cooldown -> freeze. `ghost`: A stakes 1 wei
    ///      into never-minted id GHOST_ID for address(0) before detonation.
    function _round1ToFreeze(bool ghost) internal {
        _raiseDefault();
        vm.prank(green[0]);
        c.claimPredepositPSP();
        vm.prank(green[1]);
        c.claimPredepositPSP();
        vm.prank(green[2]);
        c.claimPredepositPSP();
        vm.warp(block.timestamp + 1 hours);
        uint256 pspM = _buy(M, 5e18);
        vm.prank(M);
        st.lock(pspM);
        _buy(A, 5e18);
        uint256 nBefore = st.survivorCount();
        if (ghost) {
            assertEq(_ownerOf(GHOST_ID), address(0), "id minted?");
            vm.prank(A);
            st.stakeFor(address(0), GHOST_ID, 1);
            assertEq(st.survivorCount(), nBefore + 1, "ghost did not add a survivor");
        }
        _detonate();
        // unclaimed open depositor leaves before the freeze
        _exitParked(openW[1]);
        vm.warp(c.flatTime() + c.cooldownDuration() + 1);
        vm.prank(green[5]);
        st.freezeSurvivors();
        factory.reserveSpawn(factory.currentRoundId());
        assertEq(st.survivorCount(), ghost ? nBefore + 1 : nBefore, "survivor count changed");
        assertEq(uint256(_res().fromRoundId), 1, "reservation not a rebirth");
    }

    /// @dev N = 0 corner: the only staker exits -> honest successor has NO
    ///      green phase; with the ghost it gets a 1-day green phase that
    ///      nobody can deposit into.
    function test_H04_b2_N0corner_control() public {
        _raiseDefault();
        vm.warp(block.timestamp + 1 hours);
        uint256 pspM = _buy(M, 5e18);
        vm.prank(M);
        st.lock(pspM);
        _detonate();
        _exitM();
        console2.log("H04N0 control survivorCount", st.survivorCount());
        _freezeAndSpawn();
        RoundController c2 = factory.getRound(2).controller;
        console2.log("H04N0 control GREEN_PER_WALLET", c2.GREEN_PER_WALLET());
        console2.log("H04N0 control phase", c2.phase());
        assertEq(c2.GREEN_PER_WALLET(), 0, "control: expected no green phase");
        assertEq(c2.phase(), 1, "control: expected open phase");
        _approve2(openW[0], c2);
        vm.prank(openW[0]);
        c2.predeposit(10e18); // anyone can deposit immediately
    }

    function _exitM() internal {
        uint256 id = st.tokenOfOwnerByIndex(M, 0);
        vm.prank(M);
        st.withdraw(id);
        assertEq(_amount(id), 0, "M still staked");
    }

    function test_H04_b2_N0corner_ghost() public {
        _raiseDefault();
        vm.warp(block.timestamp + 1 hours);
        uint256 pspM = _buy(M, 5e18);
        vm.prank(M);
        st.lock(pspM);
        _buy(A, 5e18);
        vm.prank(A);
        st.stakeFor(address(0), GHOST_ID, 1);
        _detonate();
        _exitM();
        console2.log("H04N0 ghost survivorCount", st.survivorCount());
        _freezeAndSpawn();
        RoundController c2 = factory.getRound(2).controller;
        console2.log("H04N0 ghost GREEN_PER_WALLET", c2.GREEN_PER_WALLET());
        console2.log("H04N0 ghost phase", c2.phase());
        assertEq(st.survivorCount(), 1, "ghost is not the only survivor");
        assertEq(c2.GREEN_PER_WALLET(), 500e18, "ghost did not create a 500-mixETH green cap");
        assertEq(c2.phase(), 0, "ghost did not create a green phase");
        // every real wallet reverts in that green phase
        _approve2(openW[0], c2);
        _approve2(green[0], c2);
        vm.prank(openW[0]);
        vm.expectRevert(RoundController.WrongPhase.selector);
        c2.predeposit(10e18);
        vm.prank(green[0]);
        vm.expectRevert(RoundController.NotGreenlisted.selector);
        c2.predepositGreen(1e18, new bytes32[](0));
        vm.prank(openW[0]);
        vm.expectRevert(RoundController.NotGreenlisted.selector);
        c2.predepositGreen(1e18, new bytes32[](0));
    }

    /// @dev RELAXED VARIANT of branch 1 under the OZ token: dilute the genesis
    ///      position before any fee exists (no payout -> no zero-receiver
    ///      transfer). Result: unreachable — nobody holds liquid PSP before the
    ///      first trade, and the first trade itself accrues fees on position 0.
    function test_H04_c_defaultToken_relaxedVariant_dilution_unreachable() public {
        _raiseDefault();
        vm.prank(openW[0]);
        c.claimPredepositPSP(); // PSP stays inside the staker ledger
        uint256 idA = st.tokenOfOwnerByIndex(openW[0], 0);
        uint256 pspA = _amount(idA);
        console2.log("H04c attacker share PSP (in staker ledger, not liquid)", pspA);
        console2.log("H04c attacker liquid PSP", token.balanceOf(openW[0]));
        assertEq(token.balanceOf(openW[0]), 0, "attacker holds liquid PSP pre-trade");
        vm.prank(openW[0]);
        (bool ok0, bytes memory d0) = address(st).call(abi.encodeCall(st.stakeFor, (address(0), 0, pspA)));
        console2.log("H04c pre-trade attempt ok (1 yes)", ok0 ? 1 : 0);
        console2.log("H04c pre-trade attempt revert", _revertString(d0));
        assertFalse(ok0, "H04c: pre-trade dilution succeeded");
        // the attacker must trade first to hold PSP -> fees exist -> zero-receiver revert
        vm.warp(block.timestamp + 1 hours);
        uint256 liquid = _buy(openW[0], 5e18);
        assertGt(st.totalFeesReceived(), 0, "no fees after trade");
        vm.prank(openW[0]);
        (bool ok1, bytes memory d1) = address(st).call(abi.encodeCall(st.stakeFor, (address(0), 0, liquid)));
        console2.log("H04c post-trade attempt ok (1 yes)", ok1 ? 1 : 0);
        console2.log("H04c post-trade attempt revert", _revertString(d1));
        bytes memory expected = abi.encodeWithSelector(bytes4(keccak256("ERC20InvalidReceiver(address)")), address(0));
        assertFalse(ok1, "H04c: post-trade dilution succeeded");
        assertEq(d1, expected, "H04c: unexpected reason");
        assertEq(_amount(0) > 0 && st.survivor(address(0)) ? 1 : 0, 0, "ghost survivor");
    }


    /// @dev claim + fee claim; returns mixETH received.

    /// @dev Fuzz: never-minted id x amount. The ghost survivor appears for
    ///      every (id, amount) and shrinks the successor's green cap.
    function testFuzz_H04_b2_ghostSurvivor(uint120 idRaw, uint96 amtRaw) public {
        uint256 id = bound(uint256(idRaw), 1, type(uint120).max);
        _raiseDefault();
        vm.prank(green[0]);
        c.claimPredepositPSP();
        vm.warp(block.timestamp + 1 hours);
        uint256 pspM = _buy(M, 5e18);
        vm.prank(M);
        st.lock(pspM);
        uint256 pspA = _buy(A, 5e18);
        uint256 amt = bound(uint256(amtRaw), 1, pspA);
        uint256 n = st.survivorCount();
        vm.assume(_ownerOf(id) == address(0));
        vm.prank(A);
        st.stakeFor(address(0), id, amt);
        assertTrue(st.survivor(address(0)), "no ghost survivor");
        assertEq(st.survivorCount(), n + 1, "count");
        assertEq(st.stakedTotalOf(address(0)), amt, "ghost stake");
        _detonate();
        vm.warp(c.flatTime() + c.cooldownDuration() + 1);
        vm.prank(green[5]);
        st.freezeSurvivors();
        factory.reserveSpawn(1);
        _birthAll();
        RoundController c2 = factory.getRound(2).controller;
        assertLt(c2.GREEN_PER_WALLET(), 500e18 / n, "HARM: cap not reduced");
        console2.log("H04fuzz id / amount", id);
        console2.log("H04fuzz amount", amt);
        console2.log("H04fuzz cap honest / with ghost", 500e18 / n);
        console2.log("H04fuzz cap with ghost", c2.GREEN_PER_WALLET());
    }
}

// ═══════════════════════════ H-04 — permissive (non-OZ) mixETH ═══════════════════════════

contract PocStakerPermissive is StoBase {
    PermissiveMix internal mixP;

    function setUp() public {
        mixP = new PermissiveMix();
        _setup(IERC20(address(mixP)));
    }

    /// @dev Harm premise (branch 1, token credits address(0)): position 0's
    ///      accrued fees move to address(0) and predepositors get nothing.
    function test_H04_b1_permissiveToken_genesisFeesToZero() public {
        _raiseDefault();
        vm.warp(block.timestamp + 1 hours);
        _buy(M, 5e18);
        _buy(M, 5e18);
        uint256 pspA = _buy(A, 5e18);
        uint256 credited = st.totalFeesReceived() - st.pendingFeesMixETH();
        // control twin: an identical depositor that claims BEFORE the attack
        uint256 paidTwin = _claimWithFees(green[0]);
        console2.log("H04b1p twin (claims before attack) fees paid (mix wei)", paidTwin);
        assertGt(paidTwin, 0, "H04b1p: twin received nothing (test vacuous)");
        _buy(M, 5e18); // new fees accrue on the genesis position
        console2.log("H04b1p staker fees credited total (mix wei)", st.totalFeesReceived() - st.pendingFeesMixETH());
        // attack
        uint256 sinkBefore = mix.balanceOf(address(0));
        vm.prank(A);
        st.stakeFor(address(0), 0, 1);
        uint256 burned = mix.balanceOf(address(0)) - sinkBefore;
        uint256 sinkDelta = mixP.zeroSink();
        console2.log("H04b1p mixETH moved to address(0) by the attack (mix wei)", sinkDelta);
        // victim twin: same-size depositor, claims AFTER the attack
        uint256 paidVictim = _claimWithFees(green[1]);
        console2.log("H04b1p victim (claims after attack) fees paid (mix wei)", paidVictim);
        // HARM: predepositors' accrued fee stream left the hook to address(0)
        assertGt(burned, 0, "H04b1p HARM: nothing moved to address(0)");
        assertEq(burned, sinkDelta, "sink delta mismatch");
        assertEq(paidVictim, 0, "H04b1p HARM: victim still received fees");
    }
}

// ═══════════════════════════ H-05 — fee-on-transfer quote token ═══════════════════════════

abstract contract PocTokenH05Base is StoBase {
    uint256 internal fotInit;
    bytes internal rClaim;
    bytes internal rAttr;
    bytes internal rExit;
    bytes internal rLaunch;
    uint256 internal balBeforeClaim;
    uint256 internal balAfterClaim;

    function setUp() public virtual {
        StoFotMix t = new StoFotMix();
        _setup(IERC20(address(t)));
        t.setFot(fotInit);
    }

    /// @dev Four-bucket partition of the hook, as in the Medusa harness.
    function _hookEncumbered() internal view returns (uint256) {
        return hook.reserveMixETH() + (hook.potBalance() - hook.potPaid())
            + (hook.deployerCredit() - hook.deployerCreditPaid());
    }

    function _shortfall() internal view returns (uint256) {
        uint256 enc = _hookEncumbered();
        uint256 bal = mix.balanceOf(address(hook));
        return enc > bal ? enc - bal : 0;
    }

    /// @dev mixETH the hook can pay out as fees: balance minus escrows (0 if short).
    function _feeSlack() internal view returns (uint256) {
        uint256 enc = _hookEncumbered();
        uint256 bal = mix.balanceOf(address(hook));
        return bal > enc ? bal - enc : 0;
    }

    /// @dev mixETH the staker ledger owes (nominal): fees credited, none paid yet.
    function _feeOwed() internal view returns (uint256) {
        return st.totalFeesReceived() - st.pendingFeesMixETH();
    }

    function _call(address target, bytes memory data) internal returns (bool ok, bytes memory d) {
        (ok, d) = target.call(data);
    }

    /// @dev Full harm flow; returns (claimOk, attributedOk, exitOk, launchOk).
    function _h05(uint256 tradeAmt)
        internal
        returns (bool claimOk, bool attrOk, bool exitOk, bool launchOk)
    {
        _raiseDefault();
        PSPReferralRegistry reg = hook.referralRegistry();
        vm.prank(green[0]);
        c.claimPredepositPSP(); // NFT position (fee claimant) + referrer
        vm.prank(green[1]);
        c.claimPredepositPSP(); // NFT position (flat redeemer)
        uint256 id0 = st.tokenOfOwnerByIndex(green[0], 0);
        vm.warp(block.timestamp + 1 hours);
        _buy(M, tradeAmt);
        console2.log("H05 hook balance (mix wei)", mix.balanceOf(address(hook)));
        console2.log("H05 hook encumbered R + pot + deployerCredit (mix wei)", _hookEncumbered());
        console2.log("H05 hook SHORTFALL after first trade (mix wei)", _shortfall());
        console2.log("H05 staker fees credited nominal (mix wei)", st.totalFeesReceived() - st.pendingFeesMixETH());
        // (1) fee claim by an NFT holder
        balBeforeClaim = mix.balanceOf(green[0]);
        console2.log("H05 green[0] balance before claim (mix wei)", balBeforeClaim);
        vm.prank(green[0]);
        (bool ok1, bytes memory d1) = address(st).call(abi.encodeCall(st.claimFees, (id0)));
        claimOk = ok1;
        console2.log("H05 (1) claimFees ok (1 yes)", ok1 ? 1 : 0);
        console2.log("H05 (1) hook fee-paying slack (mix wei)", _feeSlack());
        console2.log("H05 (1) staker ledger owes nominal (mix wei)", _feeOwed());
        console2.log("H05 (1) FEE DEFICIT nominal-owed minus slack (mix wei)", _feeOwed() > _feeSlack() ? _feeOwed() - _feeSlack() : 0);
        balAfterClaim = mix.balanceOf(green[0]);
        console2.log("H05 (1) green[0] fees paid by claimFees (mix wei)", balAfterClaim - balBeforeClaim);
        if (!ok1) console2.log("H05 (1) claimFees revert", _revertString(d1));
        rClaim = d1;
        // (2) attributed trade -> the registry credit must be backed
        vm.prank(M);
        reg.record(id0);
        PoolKey memory k = _keyOf(hook);
        uint256 tp = hook.ticketPrice();
        vm.prank(M);
        (bool ok2, bytes memory d2) =
            address(router).call(abi.encodeCall(router.buy, (k, tradeAmt, M, M, tp)));
        attrOk = ok2;
        console2.log("H05 (2) attributed trade ok (1 yes)", ok2 ? 1 : 0);
        if (!ok2) console2.log("H05 (2) attributed trade revert", _revertString(d2));
        rAttr = d2;
        if (ok2) console2.log("H05 (2) referrer outstanding after trade (mix wei)", reg.totalReferralOutstanding());
        // flat: is principal recoverable? (fee-free redemption)
        _detonate();
        uint256 psp1 = token.balanceOf(green[1]);
        uint256 id1 = st.tokenOfOwnerByIndex(green[1], 0);
        vm.prank(green[1]);
        st.withdraw(id1);
        psp1 = token.balanceOf(green[1]);
        uint256 b1 = mix.balanceOf(green[1]);
        vm.prank(green[1]);
        uint256 nominal = hook.redeemBacking(psp1);
        uint256 received = mix.balanceOf(green[1]) - b1;
        console2.log("H05 (4) redeemBacking nominal out (mix wei)", nominal);
        console2.log("H05 (4) redeemBacking actually received (mix wei)", received);
        console2.log("H05 (4) hook shortfall after redemption (mix wei)", _shortfall());
        console2.log("H05 (4) hook balance / nominal reserve (mix wei)", mix.balanceOf(address(hook)));
        console2.log("H05 (4) hook nominal reserve (mix wei)", hook.reserveMixETH());
        console2.log("H05 (4) pot nominal outstanding (mix wei)", hook.potBalance() - hook.potPaid());
        console2.log("H05 (4) genesis accrued fees not yet paid (mix wei)", st.accruedFees(0));
        // (3) parked-share exit of an unclaimed depositor, flat-only: principal
        //     + STRICT fee leg (exitParkedPSP -> _sendFees)
        uint256 b4 = mix.balanceOf(openW[1]);
        vm.prank(openW[1]);
        (bool ok3, bytes memory d3) = address(c).call(abi.encodeCall(c.exitParkedShare, ()));
        exitOk = ok3;
        console2.log("H05 (3) exitParkedShare ok (1 yes)", ok3 ? 1 : 0);
        if (!ok3) console2.log("H05 (3) exitParkedShare revert", _revertString(d3));
        rExit = d3;
        if (ok3) console2.log("H05 (3) unclaimed depositor received (mix wei, net of token fee)", mix.balanceOf(openW[1]) - b4);
        // (5) successor launch (sweep of the dead round)
        vm.warp(c.flatTime() + c.cooldownDuration() + 1);
        vm.prank(green[5]);
        st.freezeSurvivors();
        factory.reserveSpawn(1);
        _birthAll();
        RoundController c2 = factory.getRound(2).controller;
        console2.log("H05 (5) roll projection of the dead round (mix wei)", st.projectedRoll());
        console2.log("H05 (5) survivors / c2 green cap / phase", st.survivorCount());
        console2.log("H05 (5) c2 GREEN_PER_WALLET", c2.GREEN_PER_WALLET());
        console2.log("H05 (5) c2 phase", c2.phase());
        console2.log("H05 (5) now / c2 predepositStartTime", block.timestamp);
        console2.log("H05 (5) c2 predepositStartTime", c2.predepositStartTime());
        console2.log("H05 (5) dead genesis accrued fees + pending (mix wei)", st.accruedFees(0) + st.pendingFeesMixETH());
        _approveTok2(green[0], c2);
        for (uint256 i; i < 10; ++i) _approveTok2(openW[i], c2);
        vm.prank(green[0]);
        c2.predepositGreen(50e18, new bytes32[](0));
        vm.warp(c2.predepositStartTime() + GREEN_SEC + 1);
        for (uint256 i; i < 10; ++i) {
            vm.prank(openW[i]);
            c2.predeposit(10e18);
        }
        vm.warp(c2.predepositStartTime() + GREEN_SEC + OPEN_SEC + 1);
        (bool ok4, bytes memory d4) = address(c2).call(abi.encodeCall(c2.launchPooledBuy, ()));
        launchOk = ok4;
        console2.log("H05 (5) successor launchPooledBuy ok (1 yes)", ok4 ? 1 : 0);
        if (!ok4) console2.log("H05 (5) successor launch revert", _revertString(d4));
        rLaunch = d4;
        console2.log("H05 dead-hook balance / rolledSwept (mix wei)", mix.balanceOf(address(hook)));
        console2.log("H05 dead round rolledSwept (1 yes)", st.rolledSwept() ? 1 : 0);
    }

    function _approveTok2(address who, RoundController c2) internal {
        CurveHook hk = CurveHook(payable(c2.hookAddress()));
        vm.startPrank(who);
        mix.approve(address(c2), type(uint256).max);
        PSPToken(c2.getPSP()).approve(address(hk), type(uint256).max);
        PSPToken(c2.getPSP()).approve(c2.stakerAddress(), type(uint256).max);
        vm.stopPrank();
    }
}

contract PocTokenFot is PocTokenH05Base {
    function setUp() public override {
        fotInit = 500; // 5 %
        super.setUp();
    }

    /// @dev HARM: stakers cannot claim accrued fees, attributed swaps and
    ///      parked exits revert, and no successor can launch.
    function test_H05_fot_harm() public {
        (bool claimOk, bool attrOk, bool exitOk, bool launchOk) = _h05(5e18);
        assertTrue(IFot(address(mix)).fotBps() == 500, "fot off");
        assertFalse(claimOk, "H05 HARM: claimFees did not revert");
        assertFalse(attrOk, "H05 HARM: attributed trade did not revert");
        assertFalse(exitOk, "H05 HARM: exitParkedShare did not revert");
        assertFalse(launchOk, "H05 HARM: successor launched");
        // the reverts are the predicted ones: hook arithmetic underflow (0x11) /
        // registry UnbackedRewards
        assertEq(bytes4(rClaim), bytes4(0x4e487b71), "claimFees: not Panic");
        assertEq(abi.decode(_tail(rClaim), (uint256)), 0x11, "claimFees: not arithmetic underflow");
        assertEq(bytes4(rAttr), PSPReferralRegistry.UnbackedRewards.selector, "attributed trade: not UnbackedRewards");
        assertEq(bytes4(rExit), bytes4(0x4e487b71), "exitParkedShare: not Panic");
        assertEq(bytes4(rLaunch), bytes4(0x4e487b71), "successor launch: not Panic");
        console2.log("H05 (1) revert code", _hex(uint256(bytes32(rClaim))));
        assertGt(_shortfall(), 0, "no shortfall");
    }

    /// @dev Fuzz: fee bps 1..1000 x trade volume. Property: the halt binds
    ///      exactly while the hook is short (f*T > staker fee leg of volume).
    function testFuzz_H05_feeBps_volume(uint16 bpsRaw, uint8 tradesRaw) public {
        uint256 bps = bound(uint256(bpsRaw), 0, 1000);
        uint256 trades = bound(uint256(tradesRaw), 1, 12);
        payable(address(mix)).call(abi.encodeWithSignature("setFot(uint256)", bps));
        _raiseDefault();
        vm.prank(green[0]);
        c.claimPredepositPSP();
        uint256 id0 = st.tokenOfOwnerByIndex(green[0], 0);
        vm.warp(block.timestamp + 1 hours);
        for (uint256 i; i < trades; ++i) _buy(M, 5e18);
        uint256 s = _shortfall();
        uint256 balBefore = mix.balanceOf(green[0]);
        uint256 slackBefore = _feeSlack();
        vm.prank(green[0]);
        (bool ok, bytes memory d) = address(st).call(abi.encodeCall(st.claimFees, (id0)));
        console2.log("H05fuzz fee bps / trades of 5 mixETH", bps);
        console2.log("H05fuzz trades", trades);
        uint256 deficit = _feeOwed() > _feeSlack() ? _feeOwed() - _feeSlack() : 0;
        console2.log("H05fuzz shortfall / underflow (mix wei)", s);
        console2.log("H05fuzz fee deficit owed-minus-slack (mix wei)", deficit);
        console2.log("H05fuzz fee slack (mix wei)", slackBefore);
        console2.log("H05fuzz claimFees ok (1 yes)", ok ? 1 : 0);
        if (!ok) console2.log("H05fuzz revert", _revertString(d));
        // exact position-level prediction: the claim needs its share of the
        // nominal ledger inside the hook's fee-paying slack
        uint256 owedPos = _feeOwed() * _amount(id0) / st.totalWeight();
        bool predictedOk = s == 0 && owedPos <= slackBefore + 1e12;
        console2.log("H05fuzz position nominal owed (mix wei)", owedPos);
        console2.log("H05fuzz predicted ok (1 yes)", predictedOk ? 1 : 0);
        if (ok) {
            assertTrue(predictedOk, "fees paid although the position's share exceeds the slack");
            assertGt(mix.balanceOf(green[0]), balBefore, "ok but nothing paid");
            // never pays out of an escrow (reserve / pot / deployer credit)
            assertLe(mix.balanceOf(green[0]) - balBefore, slackBefore, "paid out of escrow");
        } else {
            assertFalse(predictedOk, "position's share fits in the slack, yet the claim reverted");
            assertEq(mix.balanceOf(green[0]), balBefore, "fees leaked out");
        }
    }

    /// @dev Deterministic grid (fee bps x trade volume) of the fuzz domain;
    ///      per-run fuzz logs are not recoverable from a forge trace.
    function test_H05_sweep_trades1() public {
        _sweep(1);
    }

    function test_H05_sweep_trades5() public {
        _sweep(5);
    }

    function test_H05_sweep_trades20() public {
        _sweep(20);
    }

    /// @dev Fresh round under `bps` fee-on-transfer, `trades` x 5 mixETH, then one claim.
    function _sweep(uint256 trades) internal {
        uint256[5] memory bpsList = [uint256(0), 1, 10, 100, 1000];
        uint256 nRevert;
        uint256 nDeficit;
        for (uint256 i; i < bpsList.length; ++i) {
            (bool ok, uint256 under, uint256 deficit,,) = _probe(bpsList[i], trades);
            if (!ok) nRevert++;
            if (deficit != 0) nDeficit++;
            console2.log("H05sweep bps / trades / claimOk", bpsList[i]);
            console2.log("H05sweep trades", trades);
            console2.log("H05sweep claimFees ok (1 yes)", ok ? 1 : 0);
            console2.log("H05sweep underflow (mix wei)", under);
            console2.log("H05sweep fee deficit (mix wei)", deficit);
            if (bpsList[i] > 0) assertGt(deficit, 0, "FoT without a fee deficit");
            if (bpsList[i] == 0) assertTrue(ok, "plain token: claim reverted");
        }
        console2.log("H05sweep trades / reverting / with deficit", trades);
        console2.log("H05sweep points reverting", nRevert);
        console2.log("H05sweep points with fee deficit", nDeficit);
        assertEq(nDeficit, 4, "deficit count");
        assertGt(nRevert, 0, "H05 HARM: no FoT point blocks fee claims");
    }

    function _probe(uint256 bps, uint256 trades)
        internal
        returns (bool ok, uint256 under, uint256 deficit, uint256 slack, uint256 owedPos)
    {
        StoFotMix t = new StoFotMix();
        _setup(IERC20(address(t)));
        t.setFot(bps);
        _raiseDefault();
        vm.prank(green[0]);
        c.claimPredepositPSP();
        uint256 id0 = st.tokenOfOwnerByIndex(green[0], 0);
        vm.warp(block.timestamp + 1 hours);
        for (uint256 i; i < trades; ++i) _buy(M, 5e18);
        under = _shortfall();
        slack = _feeSlack();
        owedPos = _feeOwed() * _amount(id0) / st.totalWeight();
        deficit = _feeOwed() > slack ? _feeOwed() - slack : 0;
        uint256 before = mix.balanceOf(green[0]);
        vm.prank(green[0]);
        (ok,) = address(st).call(abi.encodeCall(st.claimFees, (id0)));
        if (ok) assertGe(mix.balanceOf(green[0]) - before, 1, "ok but unpaid");
        else assertEq(mix.balanceOf(green[0]), before, "paid on revert");
    }
}

contract PocTokenPlain is PocTokenH05Base {
    function setUp() public override {
        fotInit = 0;
        super.setUp();
    }

    /// @dev Control: identical flow with a plain ERC-20 quote token.
    function test_H05_control_plain_allPathsWork() public {
        (bool claimOk, bool attrOk, bool exitOk, bool launchOk) = _h05(5e18);
        assertEq(_shortfall(), 0, "plain token: hook short");
        assertTrue(claimOk, "control: claimFees reverted");
        assertTrue(attrOk, "control: attributed trade reverted");
        assertTrue(exitOk, "control: exitParkedShare reverted");
        assertTrue(launchOk, "control: successor launch reverted");
        assertGt(balAfterClaim, balBeforeClaim, "control: no fees paid");
        console2.log("H05 control green[0] fees paid (mix wei)", balAfterClaim - balBeforeClaim);
        assertGt(hook.referralRegistry().totalReferralOutstanding(), 0, "control: no referral credited");
        assertGt(mix.balanceOf(openW[1]), 90e18, "control: parked depositor got nothing");
    }
}

// ═══════════════════════════ H-06 — single owner EOA ═══════════════════════════

contract PocOwner is StoBase {
    address internal decoy = makeAddr("decoy");

    function setUp() public {
        _setup(IERC20(address(new MockMixETH())));
        _fund(decoy, 100e18);
    }

    function _params() internal view returns (PSPFactory.RoundParams memory p) {
        CurveMath.CurveConfig memory cfg = Curve1Zones.config();
        cfg.timings = factory.roundTimings();
        p = PSPFactory.RoundParams({name: "Positive Sum Pepes", symbol: "PSP", curveConfig: cfg});
    }

    /// @dev raise, three claims, one locked buyer.
    function _round1Alive() internal {
        _raiseDefault();
        for (uint256 i; i < 3; ++i) {
            vm.prank(green[i]);
            c.claimPredepositPSP();
        }
        vm.warp(block.timestamp + 1 hours);
        uint256 pspM = _buy(M, 5e18);
        vm.prank(M);
        st.lock(pspM);
    }

    function _toFreeze() internal {
        _detonate();
        vm.warp(c.flatTime() + c.cooldownDuration() + 1);
        vm.prank(green[5]);
        st.freezeSurvivors();
    }

    /// @dev HARM premise (a): mid-game the owner reserves a genesis successor;
    ///      the real round's rebirth can then never be reserved.
    function test_H06_a_reserveGenesisMidGame_blocksRebirth() public {
        _round1Alive();
        assertEq(uint8(hook.mode()), uint8(CurveHook.Mode.Active), "round not live");
        assertFalse(factory.getRound(1).destroyed, "round already destroyed");
        PSPFactory.RoundParams memory p = _params();
        vm.prank(ownerEoa);
        factory.reserveGenesis(p); // succeeds on a LIVE round
        PSPFactory.SpawnReservation memory r = _res();
        assertTrue(r.active, "reservation not active");
        assertEq(uint256(r.fromRoundId), 0, "not a genesis reservation");
        assertEq(uint256(r.newRoundId), 2, "not round 2");
        _toFreeze();
        vm.expectRevert(PSPFactory.ReservationActive.selector);
        factory.reserveSpawn(1);
        vm.expectRevert(PSPFactory.ReservationActive.selector);
        factory.spawnNextRound(1);
        // whoever completes the owner's birth: the genesis round takes id 2
        _birthAll();
        assertEq(factory.currentRoundId(), 2, "owner round not born");
        vm.expectRevert(PSPFactory.NotLatestRound.selector);
        factory.reserveSpawn(1);
        vm.expectRevert(PSPFactory.NotLatestRound.selector);
        factory.spawnNextRound(1);
        // round 1's survivors are orphaned
        assertEq(uint256(_res().fromRoundId), 0, "from");
        assertEq(st.rollSuccessor(), address(0), "round 1 got a roll successor");
        RoundController c2 = factory.getRound(2).controller;
        assertEq(address(c2.PREV_STAKER()), address(0), "successor carries the survivor map");
        assertEq(c2.GREEN_PER_WALLET(), 0, "successor has a green phase");
        console2.log("H06a survivorCount of the orphaned round", st.survivorCount());
        console2.log("H06a honest successor green cap would be (mix wei)", 500e18 / st.survivorCount());
        console2.log("H06a owner-successor green cap (mix wei)", c2.GREEN_PER_WALLET());
        console2.log("H06a round-1 capital that will never roll (mix wei)", st.projectedRoll());
        console2.log("H06a survivors' rolled entitlement G0 (mix wei)", st.rolledEntitlement(green[0]));
    }

    /// @dev HARM premise (b): after the freeze the owner voids the pending
    ///      rebirth and reserves a genesis round with an owner-chosen greenlist.
    function test_H06_b_postFreeze_voidThenGenesis_displacesSurvivors() public {
        _round1Alive();
        _toFreeze();
        uint256 n = st.survivorCount();
        uint256 entG0 = st.rolledEntitlement(green[0]); // mixETH that would ride the roll
        vm.prank(M);
        factory.reserveSpawn(1); // honest rebirth staged by a survivor
        assertTrue(factory.reservationActive(), "honest reservation missing");
        vm.prank(ownerEoa);
        factory.voidReservation(); // owner kills it
        assertFalse(factory.reservationActive(), "reservation still active");
        address[] memory d = new address[](1);
        d[0] = decoy;
        vm.startPrank(ownerEoa);
        factory.setNextGreenlist(Greenlist.rootOf(d), 1);
        factory.reserveGenesis(_params()); // startPrank persists across the staticcalls
        vm.stopPrank();
        assertEq(uint256(_res().fromRoundId), 0, "not a genesis reservation");
        _birthAll();
        RoundController c2 = factory.getRound(2).controller;
        PSPReferralRegistry reg2 = CurveHook(payable(c2.hookAddress())).referralRegistry();
        // the dead round has NO roll successor
        assertEq(st.rollSuccessor(), address(0), "dead staker got a roll successor");
        assertTrue(st.rollWindowOpen(), "roll window closed");
        assertEq(address(c2.PREV_STAKER()), address(0), "survivor map carried");
        assertEq(address(reg2.PREV_REGISTRY()), address(0), "referral carry kept");
        // survivor count is not used; the owner's Merkle root is
        assertEq(c2.GREEN_PER_WALLET(), 500e18, "green cap not owner-sized (500/1)");
        assertEq(c2.phase(), 0, "no green phase");
        _approve2(green[0], c2);
        _approve2(decoy, c2);
        _approve2(openW[0], c2);
        vm.prank(green[0]);
        vm.expectRevert(RoundController.NotGreenlisted.selector);
        c2.predepositGreen(1e18, new bytes32[](0));
        vm.prank(decoy);
        c2.predepositGreen(50e18, Greenlist.proofOf(d, decoy)); // the owner's pick IS greenlisted
        assertEq(c2.parkedShareOf(green[0]), 0, "survivor got a rolled share");
        assertEq(st.rolledEntitlement(green[0]), entG0, "round-1 entitlement changed");
        console2.log("H06b survivors of the dead round", n);
        console2.log("H06b honest green cap per survivor (mix wei)", 500e18 / n);
        console2.log("H06b owner-successor green cap (mix wei, decoy only)", c2.GREEN_PER_WALLET());
        console2.log("H06b G0 capital that would have rolled (mix wei)", entG0);
        console2.log("H06b G0 rolled PSP booked in the successor", c2.parkedShareOf(green[0]));
        console2.log("H06b G0 rolled PSP an honest rebirth books (control run)", uint256(1358249300232043453568051));
        console2.log("H06b G0 rolled share value in the honest successor @ flat, control (mix wei)", uint256(78299663215083023512));
        console2.log("H06b G0 value lost by the displacement (mix wei)", uint256(78299663215083023512) - entG0);
        // ── no custodied-fund loss: principal exits stay open ──
        uint256 id1 = st.tokenOfOwnerByIndex(green[1], 0);
        vm.prank(green[1]);
        st.withdraw(id1);
        uint256 psp1 = token.balanceOf(green[1]);
        vm.prank(green[1]);
        uint256 out1 = hook.redeemBacking(psp1);
        assertGt(out1, 0, "claimed survivor cannot redeem");
        vm.prank(openW[1]);
        c.exitParkedShare(); // unclaimed depositor exits its parked share
        console2.log("H06b survivor G1 redeemed (mix wei, nominal)", out1);
        console2.log("H06b unclaimed depositor parked exit (mix wei)", mix.balanceOf(openW[1]) - 90e18);
    }


    /// @dev Control for (b): the honest rebirth books the survivors' capital.
    function test_H06_b_control_honestRebirth() public {
        _round1Alive();
        _toFreeze();
        uint256 n = st.survivorCount();
        uint256 entG0 = st.rolledEntitlement(green[0]);
        vm.prank(M);
        factory.reserveSpawn(1);
        _birthAll();
        RoundController c2 = factory.getRound(2).controller;
        CurveHook hook2 = factory.getRound(2).hook;
        assertEq(address(st.rollSuccessor()), address(c2), "no roll successor");
        assertEq(address(c2.PREV_STAKER()), address(st), "survivor map not carried");
        assertEq(c2.GREEN_PER_WALLET(), 500e18 / n, "green cap");
        _approve2(green[0], c2);
        _approve2(green[1], c2);
        for (uint256 i; i < 10; ++i) _approve2(openW[i], c2);
        _raiseOn(c2, 100e18, 100e18);
        uint256 pspG0 = c2.parkedShareOf(green[0]);
        assertGt(pspG0, 0, "survivor got no rolled share");
        uint256 valG0 = pspG0 * hook2.reserveMixETH() / hook2.totalSupplyPSP();
        console2.log("H06b-ctrl survivors", n);
        console2.log("H06b-ctrl green cap per survivor (mix wei)", c2.GREEN_PER_WALLET());
        console2.log("H06b-ctrl G0 capital that rolled (mix wei)", entG0);
        console2.log("H06b-ctrl G0 rolled PSP booked in the successor", pspG0);
        console2.log("H06b-ctrl G0 rolled share value @ successor flat (mix wei)", valG0);
        console2.log("H06b-ctrl G0 value / rolled capital ppm", valG0 * 1e6 / entG0);
    }

    /// @dev HARM premise (c): the owner replaces the served UI with arbitrary
    ///      script; the event carries no content hash.
    function test_H06_c_setHtml_servesArbitraryContent_noHash() public {
        assertEq(factory.owner(), ownerEoa, "owner");
        assertEq(ownerEoa.code.length, 0, "owner is not an EOA");
        string memory payload = "javascript:alert(document.domain)//<script>drain()</script>";
        vm.recordLogs();
        vm.prank(ownerEoa);
        factory.setHtml(payload);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "unexpected log count");
        assertEq(logs[0].topics.length, 1, "HtmlUpdated carries indexed data");
        assertEq(logs[0].data.length, 0, "HtmlUpdated carries a payload/hash");
        assertEq(keccak256(bytes(factory.html())), keccak256(bytes(payload)), "html not served");
        console2.log("H06c HtmlUpdated topics / data bytes", logs[0].topics.length);
        console2.log("H06c served html", factory.html());
    }
}
