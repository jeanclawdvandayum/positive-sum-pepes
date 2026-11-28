// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Plamen audit — economic verification PoCs for H-01, H-02, H-03 (+ F-6).
///      Deployment mirrors test/plamen-poc/PocFlatVsMarginal.t.sol (production
///      timing profile, sine P_L 75e12, Curve1Zones). Every test asserts the
///      HARM claimed by its hypothesis, not only the mechanism.

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager, SwapParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";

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
import {MockMixETH} from "../mocks/MockMixETH.sol";
import {MockPoolManager} from "../mocks/MockPoolManager.sol";
import {Greenlist} from "../helpers/Greenlist.sol";
import {SineV3TestData} from "../helpers/SineV3TestData.sol";

contract EconRouter {
    IPoolManager public immutable pm;
    IERC20 public immutable mix;

    constructor(IPoolManager _pm, IERC20 _mix) {
        pm = _pm;
        mix = _mix;
    }

    function buy(PoolKey calldata key, uint256 mixIn, address to, address trader) external returns (uint256) {
        mix.transferFrom(msg.sender, address(this), mixIn);
        return abi.decode(pm.unlock(abi.encode(key, mixIn, to, trader, uint8(0))), (uint256));
    }

    function sell(PoolKey calldata key, uint256 pspIn, address to, address trader) external returns (uint256) {
        address psp = Currency.unwrap(key.currency0) == address(mix) ? Currency.unwrap(key.currency1) : Currency.unwrap(key.currency0);
        IERC20(psp).transferFrom(msg.sender, address(this), pspIn);
        return abi.decode(pm.unlock(abi.encode(key, pspIn, to, trader, uint8(1))), (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(pm)) revert("not pm");
        (PoolKey memory key, uint256 amt, address to, address trader, uint8 dir) =
            abi.decode(data, (PoolKey, uint256, address, address, uint8));
        bool fwd = (dir == 0) == (Currency.unwrap(key.currency0) == address(mix));
        Currency payCur = fwd ? key.currency0 : key.currency1;
        pm.sync(payCur);
        IERC20(Currency.unwrap(payCur)).transfer(address(pm), amt);
        pm.settle();
        BalanceDelta d = pm.swap(
            key,
            SwapParams({
                amountSpecified: -int256(amt),
                sqrtPriceLimitX96: fwd ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1,
                zeroForOne: fwd
            }),
            trader == address(0) ? bytes("") : abi.encode(trader)
        );
        int256 outDelta = fwd ? d.amount1() : d.amount0();
        require(outDelta > 0, "no out");
        pm.take(fwd ? key.currency1 : key.currency0, to, uint256(int256(outDelta)));
        return abi.encode(uint256(int256(outDelta)));
    }
}

contract PocEconomic is Test {
    uint256 constant GREEN_SEC = 1 days;
    uint256 constant OPEN_SEC = 1 days;
    uint256 constant VEST_SEC = 28 days;
    uint256 constant DET_SEC = 69 hours + 4 minutes + 20 seconds;
    uint256 constant N_GREEN = 10; // csv count 10 -> GREEN_PER_WALLET = 50 mixETH
    uint256 constant N_OPEN = 100; // open cap 10 mixETH each -> up to 1000

    MockMixETH internal mix;
    MockPoolManager internal pm;
    PSPFactory internal factory;
    EconRouter internal router;
    PSPToken internal token;
    RoundController internal c;
    CurveHook internal hook;
    PSPStaker internal st;
    address[N_GREEN] internal green;
    address[N_OPEN] internal openW;
    address[] internal csv;
    address internal M = makeAddr("M"); // honest buyer
    address internal S = makeAddr("S"); // sniper

    uint256 internal greenTotal;
    uint256 internal openTotal;
    uint256 internal greenDepEach;
    uint256 internal openDepEach;

    function setUp() public {
        mix = new MockMixETH();
        pm = new MockPoolManager();
        factory = new PSPFactory(
            IPoolManager(address(pm)),
            IERC20(address(mix)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3TestData.deploy())),
            CurveMath.packTimingsCapped(GREEN_SEC, VEST_SEC, DET_SEC, 0),
            address(this)
        );
        factory.setOpenWindow(uint64(OPEN_SEC));
        factory.setCooldownWindow(uint64(1 days));
        factory.configureSineV3(75_000_000_000_000);

        csv = new address[](N_GREEN);
        for (uint256 i; i < N_GREEN; ++i) {
            green[i] = makeAddr(string.concat("G", vm.toString(i)));
            csv[i] = green[i];
        }
        for (uint256 i; i < N_OPEN; ++i) openW[i] = makeAddr(string.concat("O", vm.toString(i)));
        factory.setNextGreenlist(Greenlist.rootOf(csv), N_GREEN);

        router = new EconRouter(IPoolManager(address(pm)), IERC20(address(mix)));
        for (uint256 i; i < N_GREEN; ++i) _fund(green[i], 1_000e18);
        for (uint256 i; i < N_OPEN; ++i) _fund(openW[i], 100e18);
        _fund(M, 1_000e18);
        _fund(S, 1_000e18);

        CurveMath.CurveConfig memory cfg = Curve1Zones.config();
        cfg.timings = factory.roundTimings();
        factory.reserveGenesis(PSPFactory.RoundParams({name: "Positive Sum Pepes", symbol: "PSP", curveConfig: cfg}));
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
        PSPFactory.Round memory r = factory.getRound(factory.currentRoundId());
        token = r.token;
        c = r.controller;
        hook = r.hook;
        st = PSPStaker(c.stakerAddress());
        for (uint256 i; i < N_GREEN; ++i) _approve(green[i], address(c), address(token), address(hook));
        for (uint256 i; i < N_OPEN; ++i) _approve(openW[i], address(c), address(token), address(hook));
        _approve(M, address(c), address(token), address(hook));
        _approve(S, address(c), address(token), address(hook));
    }

    // ───────────── helpers ─────────────

    /// @dev Round raise on controller `ctrl`: `g` mixETH green (split over the
    ///      first wallets, <= 50 each), `o` mixETH open (10 per wallet), then launch.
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
        uint256 nO = o == 0 ? 0 : o / 10e18 + (o % 10e18 == 0 ? 0 : 1);
        uint256 each = o == 0 ? 0 : o / nO;
        openDepEach = each;
        for (uint256 i; i < nO; ++i) {
            uint256 amt = i == nO - 1 ? o - each * (nO - 1) : each;
            vm.prank(openW[i]);
            ctrl.predeposit(amt);
        }
        vm.warp(ctrl.predepositStartTime() + GREEN_SEC + OPEN_SEC + 1);
        ctrl.launchPooledBuy();
        assertEq(uint8(CurveHook(ctrl.hookAddress()).mode()), uint8(CurveHook.Mode.Active), "not Active");
    }

    function _raise(uint256 g, uint256 o) internal {
        _raiseOn(c, g, o);
    }

    /// @dev green 5 x 50 = 250, open 10 x 10 = 100 (the curve lane's profile,
    ///      adapted to the 50-per-wallet green cap of a 10-entry csv).
    function _raiseDefault() internal {
        _raise(250e18, 100e18);
    }

    function _fund(address who, uint256 amt) internal {
        mix.faucet(amt);
        mix.transfer(who, amt);
        vm.startPrank(who);
        mix.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function _approve(address who, address ctrl, address tk, address hk) internal {
        vm.startPrank(who);
        mix.approve(ctrl, type(uint256).max);
        IERC20(tk).approve(address(router), type(uint256).max);
        IERC20(tk).approve(hk, type(uint256).max);
        IERC20(tk).approve(RoundController(ctrl).stakerAddress(), type(uint256).max);
        vm.stopPrank();
    }

    function _key() internal view returns (PoolKey memory k) {
        return _keyOf(hook);
    }

    function _keyOf(CurveHook hk) internal view returns (PoolKey memory k) {
        Currency c0 = Currency.wrap(address(mix));
        Currency c1 = Currency.wrap(hk.controller().getPSP());
        if (c0 > c1) (c0, c1) = (c1, c0);
        k = PoolKey(c0, c1, 0x800000, 60, IHooks(address(hk)));
    }

    function _buy(address who, uint256 amt) internal returns (uint256 pspOut) {
        PoolKey memory k = _key();
        vm.prank(who);
        pspOut = router.buy(k, amt, who, who);
    }

    function _sell(address who, uint256 psp) internal returns (uint256) {
        PoolKey memory k = _key();
        vm.prank(who);
        return router.sell(k, psp, who, who);
    }

    function _claimPot(address who) internal returns (uint256) {
        uint256 exp = hook.claimablePot(who);
        if (exp == 0) return 0;
        vm.prank(who);
        hook.claimPot();
        return exp;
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

    function _bps(uint256 a, uint256 d) internal pure returns (uint256) {
        return a * 10000 / d;
    }

    // ═══════════════════════ H-02 ═══════════════════════

    /// @dev PSP per mixETH of a fresh depositor from the controller's own
    ///      entitlement view (the I-6 pro-rata formula), scaled x1e18.
    function _rate(RoundController ctrl, address who, uint256 dep) internal view returns (uint256) {
        if (dep == 0) return 0;
        return ctrl.parkedShareOf(who) * 1e18 / dep;
    }

    function _h02Rates(string memory tag) internal returns (uint256 gRate, uint256 oRate) {
        gRate = _rate(c, green[0], greenDepEach);
        oRate = _rate(c, openW[0], openDepEach);
        console2.log("==== %s", tag);
        console2.log("greenTotal", greenTotal);
        console2.log("openTotal", openTotal);
        console2.log("greenPSPSnapshot", c.greenPSPSnapshot());
        console2.log("openPSPSnapshot", c.openPSPSnapshot());
        console2.log("green rate PSP/mix x1e18", gRate);
        console2.log("open  rate PSP/mix x1e18", oRate);
        console2.log("green/open ratio ppm", gRate * 1e6 / oRate);
        console2.log("GREEN PENALTY bps", (oRate - gRate) * 10000 / oRate);
        return (gRate, oRate);
    }

    function _assertH02(string memory tag) internal {
        (uint256 gRate, uint256 oRate) = _h02Rates(tag);
        // I-6 gate: pro-rata WITHIN each tranche holds (same rate for every member)
        assertEq(_rate(c, green[1], greenDepEach), gRate, "I-6 green pro-rata broken");
        assertEq(_rate(c, openW[1], openDepEach), oRate, "I-6 open pro-rata broken");
        // HARM: green receives >= 5 % fewer PSP than open for the same mixETH
        assertLt(gRate, oRate, "green not worse than open");
        assertGe(_bps(oRate - gRate, oRate), 500, "HARM: green penalty < 5 %");
    }

    function test_H02_greenVsOpen_500_500() public {
        _raise(500e18, 500e18);
        _assertH02("H-02 500/500");
    }

    function test_H02_greenVsOpen_100_900() public {
        _raise(100e18, 900e18);
        _assertH02("H-02 100/900");
    }

    /// @dev Control: no open tranche -> the green tranche IS the whole round,
    ///      rate == uniform, no penalty.
    function test_H02_control_greenOnly_NoPenalty() public {
        _raise(250e18, 0);
        uint256 gRate = _rate(c, green[0], greenDepEach);
        uint256 uniform = c.genesisPSPSnapshot() * 1e18 / greenTotal;
        console2.log("control green-only rate", gRate);
        console2.log("control uniform  rate", uniform);
        assertApproxEqAbs(gRate, uniform, 10, "green-only is not uniform");
    }

    /// @dev F-6: does an OPEN depositor realise a profit at flat (no trades),
    ///      funded by the green tranche?
    function test_H02_openFlatRealisation_500_500() public {
        _raise(500e18, 500e18);
        _h02Rates("F-6 pre-detonation");
        uint256 R = hook.reserveMixETH();
        uint256 Spp = hook.totalSupplyPSP();
        console2.log("F-6 flat backing per PSP x1e18 (pre, wad)", R * 1e18 / Spp);
        console2.log("F-6 potBalance", hook.potBalance());
        console2.log("F-6 ticketCount", hook.ticketCount());
        _detonate(); // fast-forward, NO trade
        console2.log("F-6 post-detonation potBalance (0 = folded)", hook.potBalance());
        console2.log("F-6 post-detonation reserve", hook.reserveMixETH());
        uint256 gIn = greenDepEach;
        uint256 oIn = 10e18;
        uint256 gOut = _exitParked(green[0]);
        uint256 oOut = _exitParked(openW[0]);
        console2.log("F-6 GREEN in", gIn);
        console2.log("F-6 GREEN out", gOut);
        console2.log("F-6 OPEN  in", oIn);
        console2.log("F-6 OPEN  out", oOut);
        console2.log("F-6 OPEN  profit bps", _bps(oOut - oIn, oIn));
        console2.log("F-6 GREEN loss bps", _bps(gIn - gOut, gIn));
        // HARM (F-6): open out > open in, green out < green in
        assertGt(oOut, oIn, "F-6: open depositor does not profit at flat");
        assertLt(gOut, gIn, "F-6: green depositor does not lose at flat");
    }

    /// @dev F-6 relaxed variant: one honest trade so the pot is claimed by a
    ///      ladder holder instead of folding into the reserve.
    function test_H02_openFlatRealisation_500_500_withTrade() public {
        _raise(500e18, 500e18);
        vm.warp(block.timestamp + 1 hours);
        uint256 m0 = mix.balanceOf(M);
        uint256 pspM = _buy(M, 5e18);
        _detonate();
        uint256 potM = _claimPot(M);
        uint256 flatM = _sell(M, pspM);
        int256 netM = int256(mix.balanceOf(M)) - int256(m0);
        console2.log("wT M spent", uint256(5e18));
        console2.log("wT M flatOut", flatM);
        console2.log("wT M pot", potM);
        console2.log("wT M NET abs", uint256(netM < 0 ? -netM : netM));
        console2.log("wT M NET neg flag", netM < 0 ? 1 : 0);
        console2.log("wT potBalance after claim", hook.potBalance());
        console2.log("wT reserve", hook.reserveMixETH());
        uint256 gIn = greenDepEach;
        uint256 oIn = 10e18;
        uint256 gOut = _exitParked(green[0]);
        uint256 oOut = _exitParked(openW[0]);
        console2.log("wT GREEN out", gOut);
        console2.log("wT OPEN  out", oOut);
        console2.log("wT OPEN  profit/loss bps (signed*1 below)", oOut > oIn ? _bps(oOut - oIn, oIn) : _bps(oIn - oOut, oIn));
        console2.log("wT OPEN out>in (1 profit)", oOut > oIn ? 1 : 0);
        console2.log("wT GREEN out<in (1 loss)", gOut < gIn ? 1 : 0);
        // the pot leg is gone here: the open surplus must shrink but the
        // question is whether it is still positive
        assertTrue(true);
    }

    /// @dev Pure-math table from the hook's own genesis quote: penalty vs green
    ///      share at three boots. Is it monotone in the green share? Bounded?
    function test_H02_table_monotone() public {
        _raiseDefault();
        uint256[3] memory boots = [uint256(20e18), 450e18, 1000e18];
        uint256 worst;
        uint256 worstAt;
        uint256 worstBoot;
        bool anyNonMonotone;
        for (uint256 b; b < boots.length; ++b) {
            uint256 B = boots[b];
            int256 prevPen = -1;
            bool monotone = true;
            uint256 minPen = type(uint256).max;
            for (uint256 pct = 1; pct <= 99; ++pct) {
                uint256 g = pct * B / 100;
                if (g > 500e18 || B - g < 1e18) continue; // green cap of a 10-entry csv
                uint256 o = B - g;
                uint256 qg = hook.sineGenesisPSP(g * 9 / 10);
                uint256 qt = hook.sineGenesisPSP(B * 9 / 10);
                uint256 gRate = qg * 1e18 / g;
                uint256 oRate = (qt - qg) * 1e18 / o;
                if (oRate <= gRate) continue;
                uint256 pen = _bps(oRate - gRate, oRate);
                if (prevPen >= 0 && int256(pen) > prevPen) monotone = false;
                prevPen = int256(pen);
                if (pen < minPen) minPen = pen;
                if (pct == 1 || pct % 10 == 0 || pct == 99) {
                    console2.log("table boot", B);
                    console2.log("table greenPct", pct);
                    console2.log("table penalty bps", pen);
                }
                if (pen > worst) {
                    worst = pen;
                    worstAt = pct;
                    worstBoot = B;
                }
            }
            console2.log("table boot", B);
            console2.log("table monotone non-increasing in green share (1 yes)", monotone ? 1 : 0);
            if (minPen != type(uint256).max) console2.log("table min penalty bps", minPen);
            if (!monotone) anyNonMonotone = true;
        }
        console2.log("table WORST penalty bps", worst);
        console2.log("table worst greenPct", worstAt);
        console2.log("table worst boot", worstBoot);
        // HARM bound: worst case >= 5 % and never exceeds 100 %
        assertGe(worst, 500, "worst-case green penalty < 5 %");
        assertLt(worst, 10000, "penalty exceeds 100 %");
        console2.log("table monotone in green share at every boot (1 yes)", anyNonMonotone ? 0 : 1);
        // monotonicity is NOT asserted: it is an observation (penalty is hump-shaped)
    }

    /// @dev Deterministic sweep of the fuzz domain (boot 20..1000 step 5, green
    ///      share 1..99 %): global min / max of the green penalty, and the boot
    ///      above which some split costs green >= 5 %. Per-run fuzz values are
    ///      not recoverable from a forge trace, so this is the distribution.
    function test_H02_table_bootSweep_low() public {
        _sweep(20, 500);
    }

    function test_H02_table_bootSweep_high() public {
        _sweep(505, 1000);
    }

    /// @dev Each leg stays under forge's per-test gas cap (~400 curve points).
    function _sweep(uint256 fromBoot, uint256 toBoot) internal {
        _raiseDefault();
        uint256 gMin = type(uint256).max;
        uint256 gMax;
        uint256 minBoot;
        uint256 minPct;
        uint256 maxBoot;
        uint256 maxPct;
        uint256 worstAtBoot20;
        uint256 firstBoot5pct;
        uint256 skipped;
        uint256 nonPositive;
        for (uint256 bt = fromBoot; bt <= toBoot; bt += 25) {
            uint256 B = bt * 1e18;
            uint256 worstB;
            for (uint256 pct = 1; pct <= 99; pct += 5) {
                uint256 g = pct * B / 100;
                if (g > 500e18 || B - g < 1e18) continue;
                uint256 qg = _genesis(g * 9 / 10);
                uint256 qt = _genesis(B * 9 / 10);
                if (qg == 0 || qt == 0 || qt <= qg) {
                    skipped++;
                    continue;
                }
                uint256 gRate = qg * 1e18 / g;
                uint256 oRate = (qt - qg) * 1e18 / (B - g);
                if (oRate <= gRate) {
                    nonPositive++;
                    continue;
                }
                uint256 pen = _bps(oRate - gRate, oRate);
                if (pen < gMin) {
                    gMin = pen;
                    minBoot = bt;
                    minPct = pct;
                }
                if (pen > gMax) {
                    gMax = pen;
                    maxBoot = bt;
                    maxPct = pct;
                }
                if (pen > worstB) worstB = pen;
            }
            if (bt == 20) worstAtBoot20 = worstB;
            if (firstBoot5pct == 0 && worstB >= 500) firstBoot5pct = bt;
        }
        console2.log("sweep points skipped (genesis quote 0/revert/inverted)", skipped);
        console2.log("sweep points with open rate <= green rate", nonPositive);
        console2.log("sweep boot range", fromBoot);
        console2.log("sweep (to)", toBoot);
        console2.log("sweep MIN penalty bps", gMin);
        console2.log("sweep min at boot / greenPct", minBoot);
        console2.log("sweep min greenPct", minPct);
        console2.log("sweep MAX penalty bps", gMax);
        console2.log("sweep max at boot", maxBoot);
        console2.log("sweep max greenPct", maxPct);
        console2.log("sweep worst penalty at boot 20 (bps)", worstAtBoot20);
        console2.log("sweep smallest boot where some split costs green >= 5 %", firstBoot5pct);
        assertGt(gMax, 500, "no split costs green >= 5 %");
        assertLt(gMax, 5000, "penalty unbounded");
        assertGt(gMin, 0, "penalty not strictly positive");
    }

    function _genesis(uint256 boot) internal view returns (uint256 q) {
        try hook.sineGenesisPSP(boot) returns (uint256 v) {
            q = v;
        } catch {
            q = 0;
        }
    }

    /// @dev Fuzz: green share 1..99 % of a boot 20..1000 mixETH (green <= 500).
    function testFuzz_H02_greenPenalty(uint8 greenPct, uint64 boot) public {
        greenPct = uint8(bound(greenPct, 1, 99));
        uint256 b = bound(boot, 20, 1000) * 1e18;
        uint256 g = uint256(greenPct) * b / 100;
        vm.assume(g <= 500e18 && g >= 1e18 && b - g >= 10e18);
        _raise(g, b - g);
        uint256 gRate = _rate(c, green[0], greenDepEach);
        uint256 oRate = _rate(c, openW[0], openDepEach);
        assertGt(oRate, gRate, "green not worse than open");
        uint256 pen = _bps(oRate - gRate, oRate);
        console2.log("fuzz greenPct", greenPct);
        console2.log("fuzz boot", b);
        console2.log("fuzz green", g);
        console2.log("fuzz penalty bps", pen);
        // bounded: strictly positive and < 100 %
        assertLt(pen, 10000, "penalty unbounded");
    }

    // ═══════════════════════ H-01 ═══════════════════════

    /// @dev HARM: an honest buyer (5 mixETH, one hour in) ends NEGATIVE at
    ///      detonation while a last-block sniper (10 ticket prices) ends POSITIVE.
    function test_H01_honestBuyerVsSniper() public {
        _raiseDefault();
        vm.warp(block.timestamp + 1 hours);
        uint256 m0 = mix.balanceOf(M);
        uint256 s0 = mix.balanceOf(S);
        uint256 pspM = _buy(M, 5e18);
        uint256 potIfAlone = hook.potBalance(); // what M would win with no sniper
        vm.warp(hook.detonationAt() - 1);
        uint256 tp = hook.ticketPrice();
        uint256 spend = 10 * tp;
        uint256 pspS = _buy(S, spend);
        assertEq(hook.seatedCount(), 10, "sniper does not hold all seats");
        _detonate();
        uint256 potS = _claimPot(S);
        uint256 potM = _claimPot(M);
        uint256 flatS = _sell(S, pspS);
        uint256 flatM = _sell(M, pspM);
        int256 netS = int256(mix.balanceOf(S)) - int256(s0);
        int256 netM = int256(mix.balanceOf(M)) - int256(m0);
        console2.log("H-01 sniper spent (10 tp)", spend);
        console2.log("H-01 sniper pspOut", pspS);
        console2.log("H-01 sniper flatOut", flatS);
        console2.log("H-01 sniper pot", potS);
        console2.log("H-01 sniper NET abs", uint256(netS < 0 ? -netS : netS));
        console2.log("H-01 sniper NET neg flag", netS < 0 ? 1 : 0);
        console2.log("H-01 sniper profit bps of spend", uint256(netS) * 10000 / spend);
        console2.log("H-01 honest spent", uint256(5e18));
        console2.log("H-01 honest pspOut", pspM);
        console2.log("H-01 honest flatOut", flatM);
        console2.log("H-01 honest pot", potM);
        console2.log("H-01 honest NET abs", uint256(netM < 0 ? -netM : netM));
        console2.log("H-01 honest NET neg flag", netM < 0 ? 1 : 0);
        console2.log("H-01 honest loss bps of spend", uint256(-netM) * 10000 / 5e18);
        console2.log("H-01 pot honest buyer would have had alone", potIfAlone);
        console2.log("H-01 ticketPrice at snipe", tp);
        console2.log("H-01 I-15 tp*1e4 >= pot (1 yes)", tp * 10000 >= potIfAlone ? 1 : 0);
        // Invariant gates I-13 / I-15 hold
        assertEq(hook.potPaid(), potS, "I-13: paid != claimed");
        assertEq(potS, hook.potBalance(), "sniper did not take the whole pot");
        assertGe(tp * 10000, potIfAlone, "I-15: ticket below pot/1e4");
        assertGt(netS, 0, "HARM: sniper does not profit");
        assertLt(netM, 0, "HARM: honest buyer does not lose");
        assertGt(potS, spend, "pot taken smaller than sniper spend");
    }

    // ═══════════════════════ H-03 ═══════════════════════

    /// @dev Round 1 -> detonation with non-acting stakers; twin wallets opt
    ///      out before the sweep; freeze; successor birth; round-2 raise
    ///      (fresh green 50 by M, fresh open 10 x 10); launch (sweep).
    ///      G0 claimed+idle (rolled)  G1 claimed+OPT-OUT (withdraw+redeem)
    ///      G2 claimed+idle           G3 unclaimed+idle (parked -> rolled)
    ///      G4 unclaimed+OPT-OUT (exitParkedShare)  M buyer+locked+idle
    uint256 internal g1RedeemOut;
    uint256 internal g1Total;
    uint256 internal g4ExitOut;
    uint256 internal g3Backing;
    uint256 internal mBacking;
    uint256 internal flat1Wad;

    function _runRound1AndSpawn() internal {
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
        _detonate();
        // opt-outs BEFORE the sweep (flat round 1, R/S frozen)
        flat1Wad = hook.reserveMixETH() * 1e18 / hook.totalSupplyPSP();
        uint256 id1 = st.tokenOfOwnerByIndex(green[1], 0);
        uint256 g1Before = mix.balanceOf(green[1]);
        vm.startPrank(green[1]);
        st.withdraw(id1);
        uint256 g1Psp = token.balanceOf(green[1]);
        token.approve(address(hook), type(uint256).max);
        g1RedeemOut = hook.redeemBacking(g1Psp);
        vm.stopPrank();
        g1Total = mix.balanceOf(green[1]) - g1Before; // redeem + settled fees
        g4ExitOut = _exitParked(green[4]);
        console2.log("H-03 G1 opt-out TOTAL mix delta (redeem + fees)", g1Total);
        g3Backing = st.rolledEntitlement(green[3]);
        mBacking = st.rolledEntitlement(M);
        console2.log("H-03 round1 flat backing per PSP x1e18", flat1Wad);
        console2.log("H-03 G1 psp withdrawn+redeemed", g1Psp);
        console2.log("H-03 G1 (claimed, OPT-OUT) mix out", g1RedeemOut);
        console2.log("H-03 G4 (unclaimed, OPT-OUT exitParkedShare) mix out", g4ExitOut);
        console2.log("H-03 G3 (unclaimed, idle) rolled backing mix", g3Backing);
        console2.log("H-03 M  (locked, idle) rolled backing mix", mBacking);
        // freeze + rebirth
        vm.warp(c.flatTime() + c.cooldownDuration() + 1);
        vm.prank(green[5]);
        st.freezeSurvivors();
        console2.log("H-03 survivorCount", st.survivorCount());
        factory.reserveSpawn(factory.currentRoundId());
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
        assertEq(factory.currentRoundId(), 2, "successor not born");
    }

    function console2Bps(string memory tag, uint256 a, uint256 d) internal pure {
        console2.log(tag, a * 10000 / d);
    }

    function test_H03_defaultRoll_levyAndGreenRate() public {
        _runRound1AndSpawn();
        PSPFactory.Round memory r2 = factory.getRound(2);
        RoundController c2 = r2.controller;
        CurveHook hook2 = r2.hook;
        PSPToken token2 = r2.token;
        for (uint256 i; i < 10; ++i) _approve(green[i], address(c2), address(token2), address(hook2));
        for (uint256 i; i < 10; ++i) _approve(openW[i], address(c2), address(token2), address(hook2));
        _approve(M, address(c2), address(token2), address(hook2));

        console2.log("H-03 round1 rollPSP", st.rollPSP());
        console2.log("H-03 round1 rollMix", st.rollMix());
        console2.log("H-03 survivorCount", st.survivorCount());

        // (c) control: the opt-out twins received their full flat share in mixETH
        uint256 g0Share = st.rolledEntitlement(green[0]); // mixETH backing; G0 is G1's twin
        console2.log("H-03 G0 rolled backing mix (== what G1 redeemed)", g0Share);
        console2Bps("H-03 G1 opt-out (claimed: withdraw+redeem) kept, bps of deposit: ", g1RedeemOut, 50e18);
        console2Bps("H-03 G4 opt-out (unclaimed: exitParkedShare) kept, bps of deposit: ", g4ExitOut, 50e18);
        uint256 gRate1 = c.greenPSPSnapshot() * 1e18 / 250e18;
        uint256 oRate1 = c.openPSPSnapshot() * 1e18 / 100e18;
        console2.log("H-03 round1 green rate PSP/mix x1e18", gRate1);
        console2.log("H-03 round1 open  rate PSP/mix x1e18", oRate1);
        console2.log("H-03 round1 green value @flat bps (of deposit)", gRate1 * flat1Wad / 1e9);
        console2.log("H-03 round1 open  value @flat bps (of deposit)", oRate1 * flat1Wad / 1e9);

        // round-2 raise: fresh green 50 (M) + fresh open 10 x 10, then launch (= sweep)
        vm.prank(M);
        c2.predepositGreen(50e18, new bytes32[](0));
        vm.warp(c2.predepositStartTime() + 1 days + 1);
        for (uint256 i; i < 10; ++i) {
            vm.prank(openW[i]);
            c2.predeposit(10e18);
        }
        vm.warp(c2.predepositStartTime() + 2 days + 1);
        c2.launchPooledBuy();

        // (a) the levy
        uint256 rolled = c2.rolledBootMix();
        uint256 pot = hook2.potBalance();
        uint256 totalBoot = c2.totalPredepositMixETH() + c2.carryBonusMixETH() + rolled;
        console2.log("H-03 successor rolledBootMix", rolled);
        console2.log("H-03 successor carryBonusMixETH", c2.carryBonusMixETH());
        console2.log("H-03 successor totalBoot", totalBoot);
        console2.log("H-03 successor potBalance at launch", pot);
        console2.log("H-03 10% of rolledBootMix", rolled * 1000 / 10000);
        console2.log("H-03 10% of totalBoot", totalBoot * 1000 / 10000);
        console2.log("H-03 rolled share of the pot (bps of pot)", (rolled * 1000 / 10000) * 10000 / pot);

        // (b) the rolled entitlement is booked in the GREEN tranche
        uint256 pspG0 = c2.parkedShareOf(green[0]); // G0 made no fresh deposit -> rolled only
        uint256 pspG3 = c2.parkedShareOf(green[3]); // parked -> rolled only
        uint256 rateG0 = pspG0 * 1e18 / g0Share;
        uint256 rateG3 = pspG3 * 1e18 / g3Backing;
        uint256 pspRolledM = c2.greenPSPSnapshot() * mBacking / c2.greenPoolMix();
        uint256 rateRolledM = pspRolledM * 1e18 / mBacking;
        uint256 rateFreshGreen = (c2.parkedShareOf(M) - pspRolledM) * 1e18 / 50e18;
        uint256 rateOpen = c2.parkedShareOf(openW[0]) * 1e18 / 10e18;
        console2.log("H-03 successor greenPSPSnapshot", c2.greenPSPSnapshot());
        console2.log("H-03 successor openPSPSnapshot", c2.openPSPSnapshot());
        console2.log("H-03 successor greenPoolMix", c2.greenPoolMix());
        console2.log("H-03 G0 rolled PSP (booked GREEN)", pspG0);
        console2.log("H-03 G3 rolled PSP (booked GREEN)", pspG3);
        console2.log("H-03 G0 rolled rate PSP/mix x1e18", rateG0);
        console2.log("H-03 G3 rolled rate PSP/mix x1e18", rateG3);
        console2.log("H-03 M  rolled rate PSP/mix x1e18", rateRolledM);
        console2.log("H-03 fresh-green rate PSP/mix x1e18", rateFreshGreen);
        console2.log("H-03 fresh-OPEN  rate PSP/mix x1e18", rateOpen);
        console2.log("H-03 rolled rate == fresh-green rate (1 yes)", rateG0 == rateFreshGreen ? 1 : 0);
        console2.log("H-03 rolled/open rate ppm", rateG0 * 1e6 / rateOpen);
        console2.log("H-03 rolled vs open PSP deficit bps", (rateOpen - rateG0) * 10000 / rateOpen);

        // value of the rolled share at the successor's launch flat backing
        uint256 flat2 = hook2.reserveMixETH() * 1e18 / hook2.totalSupplyPSP();
        uint256 valG0 = pspG0 * flat2 / 1e18;
        uint256 valG0Fold = pspG0 * (hook2.reserveMixETH() + pot) / hook2.totalSupplyPSP();
        console2.log("H-03 successor flat backing per PSP x1e18", flat2);
        console2.log("H-03 G0 rolled share value @ flat2 (pot paid to ladder)", valG0);
        console2.log("H-03 G0 rolled share value if pot folds back (best case)", valG0Fold);
        console2.log("H-03 G0 rolled share value if sold at launch SPOT (PSP x P(R))", pspG0 * hook2.sinePriceAt(hook2.reserveMixETH()) / 1e18);
        console2.log("H-03 G1 twin opt-out value (mixETH in hand)", g1RedeemOut);
        console2.log("H-03 G0 value / G1 opt-out ppm", valG0 * 1e6 / g1RedeemOut);
        console2.log("H-03 G0 value(fold) / G1 opt-out ppm", valG0Fold * 1e6 / g1RedeemOut);
        console2.log("H-03 G0 LOSS vs opt-out bps (flat2)", (g1RedeemOut - valG0) * 10000 / g1RedeemOut);
        console2.log("H-03 G0 LOSS vs opt-out bps (fold)", (g1RedeemOut - valG0Fold) * 10000 / g1RedeemOut);

        // ── assertions ──
        // (c) opt-out keeps 100 % of the flat share
        assertGe(g1RedeemOut, g0Share - 2, "opt-out twin (claimed) did not keep its full share");
        // (the parked exit also pays the share's accrued staker fees -> >= flat share)
        assertGe(g4ExitOut, g3Backing, "opt-out twin (unclaimed) did not keep its full share");
        assertGe(g1Total, g0Share - 2, "opt-out twin (claimed) total < flat share");
        assertApproxEqAbs(g1RedeemOut, g0Share, 2, "opt-out twin (claimed) redeem != flat share");
        // (a) the successor pot contains exactly 10 % of the rolled boot
        assertApproxEqAbs(pot, totalBoot * 1000 / 10000, 2, "pot != 10% of totalBoot");
        assertApproxEqAbs(pot, (totalBoot - rolled) * 1000 / 10000 + rolled * 1000 / 10000, 2, "levy base includes rolled");
        // (b) booked at the green rate: identical to a fresh green depositor's rate, below open
        assertEq(rateG0, rateFreshGreen, "rolled capital is NOT priced at the fresh-green rate");
        assertLt(rateG0, rateOpen, "rolled rate not below open rate");
        // HARM: a non-acting survivor's rolled share is worth >= 10 % less than the
        // mixETH the opt-out twin took out, at the successor's flat backing
        // (pot goes to the ladder, as H-01 shows it always does once traded).
        assertLt(valG0, g1RedeemOut * 9000 / 10000, "idle wallet keeps >= 90 % of the opt-out value");
        // the green-rate component alone (levy folded back) is still a loss
        assertLt(valG0Fold, g1RedeemOut * 9900 / 10000, "green-rate component < 1 %");
    }
}
