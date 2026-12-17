// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SineV3Math} from "../../src/SineV3Math.sol";
import {SineV3TestData as SineV3Data} from "../helpers/SineV3TestData.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";

import {PSPToken} from "../../src/PSPToken.sol";
import {RoundController} from "../../src/RoundController.sol";
import {CurveHook} from "../../src/CurveHook.sol";
import {PSPFactory} from "../../src/PSPFactory.sol";
import {PSPStaker} from "../../src/PSPStaker.sol";
import {HookDeployer} from "../../src/HookDeployer.sol";
import {ControllerDeployer} from "../../src/ControllerDeployer.sol";
import {StakerDeployer} from "../../src/StakerDeployer.sol";
import {CurveMath} from "../../src/libraries/CurveMath.sol";

import {MockMixETH} from "../mocks/MockMixETH.sol";
import {MockPoolManager} from "../mocks/MockPoolManager.sol";

/// @title PlaytestFixes2 — scoopy's 2026-08-29 testnet-demo feedback wave
/// @notice Covers the per-wallet predeposit cap (#7) and the factory's
///         UI round views + rebirth loop (#6): currentRound, pspRoundToken,
///         roundPool, roundInfo — including round 2 = PSP2 after a bomb.
contract PlaytestFixes2 is Test {
    MockPoolManager poolManager;
    MockMixETH mixETH;
    PSPFactory factory;
    PSPStaker stakerV;
    RoundController controller;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    PSPToken psp1;

    function setUp() public {
        mixETH = new MockMixETH();
        mixETH.depositETH{value: 100_000e18}();
        poolManager = new MockPoolManager();
        factory = new PSPFactory(
            IPoolManager(address(poolManager)),
            IERC20(address(mixETH)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3Data.deploy())),
            0,
            address(this) // deployerCutTo (CLOCK-REDESIGN §3)
        );

        PSPFactory.RoundParams memory params;
        params.name = "Positive Sum Pepes";
        params.symbol = "PSP";
        params.curveConfig = CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18);
        factory.deployRound(params);

        (PSPToken tok1, RoundController ctl1,,,,) = factory.rounds(1);
        controller = ctl1;
        stakerV = controller.staker();
        psp1 = tok1;

        mixETH.transfer(alice, 20_000e18);
        mixETH.transfer(bob, 20_000e18);
    }

    /// @dev A second factory carrying the TESTNET packed profile incl. the
    ///      per-wallet cap (10 whole mixETH) — the cap is factory-packed, so
    ///      capped rounds need their own factory.
    function _cappedController() internal returns (RoundController c) {
        PSPFactory f = new PSPFactory(
            IPoolManager(address(poolManager)),
            IERC20(address(mixETH)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3Data.deploy())),
            CurveMath.packTimingsCapped(2 hours, 1 hours, 2 hours, 10),
            address(this) // deployerCutTo (CLOCK-REDESIGN §3)
        );
        PSPFactory.RoundParams memory params;
        params.name = "Capped";
        params.symbol = "CAP";
        params.curveConfig = CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18);
        f.deployRound(params);
        (, c,,,,) = f.rounds(1);
        assertEq(c.PREDEPOSIT_CAP_PER_WALLET(), 10e18, "cap packed");
    }

    // ─────────────── #7: per-wallet predeposit cap ───────────────

    function test_PerWalletPredepositCap() public {
        RoundController c = _cappedController();
        vm.startPrank(alice);
        mixETH.approve(address(c), type(uint256).max);

        // rules v3: the OPEN phase caps every wallet at 10 mixETH —
        // depositing exactly 10 works
        c.predeposit(10e18);
        (uint256 aliceDep,,) = c.predeposits(alice);
        assertEq(aliceDep, 10e18);

        // any further top-up reverts (10 + ε > 10)
        vm.expectRevert(RoundController.WalletCapExceeded.selector);
        c.predeposit(1);
        vm.stopPrank();

        // a fresh wallet still has its own 10
        vm.startPrank(bob);
        mixETH.approve(address(c), type(uint256).max);
        c.predeposit(10e18);
        (uint256 bobDep,,) = c.predeposits(bob);
        assertEq(bobDep, 10e18);

        // overshooting in ONE tx reverts too
        vm.expectRevert(RoundController.WalletCapExceeded.selector);
        c.predeposit(10e18 + 1);
        vm.stopPrank();
    }

    function testDustCompletesBeneficiaryWalletCapWithoutExceedingIt() public {
        RoundController c = _cappedController();
        vm.startPrank(alice);
        mixETH.approve(address(c), type(uint256).max);
        c.predepositFor(bob, 10e18 - 1);
        c.predepositFor(bob, 1);
        (uint256 credited,,) = c.predeposits(bob);
        assertEq(credited, 10e18);
        vm.expectRevert(RoundController.WalletCapExceeded.selector);
        c.predepositFor(bob, 1);
        vm.stopPrank();
    }

    function test_PerWalletCapIsPerBeneficiary() public {
        RoundController c = _cappedController();
        // predepositFor credits the BENEFICIARY — the cap guards bob, even
        // when alice is the one sending funds
        vm.startPrank(alice);
        mixETH.approve(address(c), type(uint256).max);
        c.predepositFor(bob, 6e18);
        vm.expectRevert(RoundController.WalletCapExceeded.selector);
        c.predepositFor(bob, 5e18); // 6 + 5 > 10
        vm.stopPrank();
    }

    function test_DefaultProfileHasTheTenMixOpenCap() public {
        // rules v3: the default (timings == 0) profile keeps the packed
        // wallet slot off but the OPEN phase caps wallets at 10 mixETH —
        // the pooled 1000 cap needs a crowd, not one whale
        assertEq(controller.PREDEPOSIT_CAP_PER_WALLET(), 0);
        assertEq(controller.OPEN_PER_WALLET(), 10e18);
        vm.startPrank(alice);
        mixETH.approve(address(controller), type(uint256).max);
        controller.predeposit(10e18);
        vm.expectRevert(RoundController.WalletCapExceeded.selector);
        controller.predeposit(1);
        vm.stopPrank();
        (uint256 credited,,) = controller.predeposits(alice);
        assertEq(credited, 10e18);
    }

    // ─────────────── #6: factory UI views + rebirth ───────────────

    function test_FactoryViews_Round1() public {
        assertEq(factory.currentRound(), 1, "currentRound = 1");

        (PSPToken tokR1, RoundController ctlR1, CurveHook hookR1,,, ) = factory.rounds(1);
        address tok = factory.pspRoundToken(1);
        assertTrue(tok != address(0));
        assertEq(tok, address(tokR1));

        (address c0, address c1, uint24 fee, int24 spacing, address hook) = factory.roundPool(1);
        assertEq(fee, 0x800000, "dynamic-fee flag");
        assertEq(spacing, factory.tickSpacing());
        assertEq(hook, address(hookR1));
        if (address(mixETH) < tok) {
            assertEq(c0, address(mixETH));
            assertEq(c1, tok);
        } else {
            assertEq(c0, tok);
            assertEq(c1, address(mixETH));
        }

        // split reads keep the via-ir frame shallow
        (address token, address ctl, address hk, address stk, address registry,,,,,,) = factory.roundInfo(1);
        (,,,,, string memory name, string memory symbol, bool destroyed, uint256 green, uint256 open, uint256 vest) =
            factory.roundInfo(1);
        assertEq(token, tok);
        assertEq(ctl, address(ctlR1));
        assertEq(hk, hook);
        assertEq(stk, address(stakerV));
        assertTrue(registry != address(0));
        assertEq(name, "Positive Sum Pepes");
        assertEq(symbol, "PSP");
        assertFalse(destroyed);
        // mainnet-default timings (factory constructed with _timings == 0):
        // 1-day green, the initial IBCO's 7-day open window (the factory's
        // genesis knob), plus the vest horizon.
        assertEq(green, 1 days);
        assertEq(open, 7 days); // the initial IBCO: one open pool, seven-day window
        assertEq(vest, 28 days);
    }

    function test_FactoryViews_UnknownRoundReverts() public {
        vm.expectRevert(PSPFactory.RoundNotFound.selector);
        factory.pspRoundToken(99);
        vm.expectRevert(PSPFactory.RoundNotFound.selector);
        factory.roundPool(99);
        vm.expectRevert(PSPFactory.RoundNotFound.selector);
        factory.roundInfo(99);
    }

    /// @dev The full rebirth loop, exercising the views at every hop:
    ///      predeposit → launch → clock strikes zero → detonate → round 2
    ///      exists as "Positive Sum Pepes 2"/"PSP2" with the carry seeded
    ///      and its own fresh token, starting from ITS predeposit phase.
    function test_Rebirth_Round2IsPSP2_FromPredeposit() public {
        // ── round 1 lifecycle (rules v3: the uncapped-profile open wallet
        // cap is 10 — the boot amount is immaterial to this test) ──
        vm.startPrank(alice);
        mixETH.approve(address(controller), 10e18);
        controller.predeposit(10e18);
        vm.stopPrank();
        vm.prank(address(factory)); // owner may launch before the window closes
        controller.launchPooledBuy();

        vm.prank(alice);
        controller.claimPredepositPSP();


        address psp1Addr = address(psp1);
        (,, CurveHook hook1,,,) = factory.rounds(1);

        // ── the clock armed at launch strikes zero — detonate (permissionless,
        //    one tx: flat + locks open + round marked destroyed) ──
        vm.warp(hook1.detonationAt() + 1);
        vm.prank(bob);
        controller.detonate(); // → Flat + round 1 marked destroyed

        // rules v4: the successor is born by the permissionless chain —
        // cooldown end → freeze survivors → reserve → composed birth
        vm.warp(controller.cooldownEnd());
        stakerV.freezeSurvivors();
        factory.reserveSpawn(1);
        factory.birthRound();

        // flat: buys dead, sells open (exit at average backing)
        vm.expectRevert(CurveHook.BuyingDisabled.selector);
        hook1.getBuyOutput(1e18);

        assertEq(factory.currentRound(), 2, "round 2 is current");

        // round 2's token is a NEW ERC20 ("PSP2"), not round 1's
        address psp2 = factory.pspRoundToken(2);
        assertTrue(psp2 != address(0));
        assertTrue(psp2 != psp1Addr, "round 2 must have its own token");
        assertEq(PSPToken(psp2).name(), "Positive Sum Pepes 2");
        assertEq(PSPToken(psp2).symbol(), "PSP2");

        // round 2 starts from ITS predeposit phase: mode 0, window open
        (, RoundController c2, CurveHook hook2,,,) = factory.rounds(2);
        assertEq(uint8(hook2.mode()), uint8(CurveHook.Mode.Predeposit));
        assertFalse(c2.predepositClosed());

        // 2026-08-30 indefinite redemption: round 2 starts EMPTY — death
        // no longer endows the sequel; round 1's backing waits in its dead
        // hook for holders to redeem whenever they return
        assertEq(c2.totalPredepositMixETH(), 0, "no carry - round 2 boots from its own raise");

        // roundInfo(2) exposes everything the UI needs
        (,,,,, string memory n2, string memory s2, bool destroyed2,,,) = factory.roundInfo(2);
        assertEq(n2, "Positive Sum Pepes 2");
        assertEq(s2, "PSP2");
        assertFalse(destroyed2);

        // ...and round 1 is flagged destroyed in the same view
        (,,,,,,, bool destroyed1,,,) = factory.roundInfo(1);
        assertTrue(destroyed1);

        // rules v3: round 2 opens with a GREEN window for round-1 survivor
        // stakers — nobody staked, so round 2 is rootless (open-phase
        // whole-way); bob predeposits in the open phase (per-wallet cap fresh)
        skip(c2.GREEN_PER_WALLET() == 0 ? 1 : c2.GREEN_DURATION() + 1);
        vm.startPrank(bob);
        mixETH.approve(address(c2), type(uint256).max);
        c2.predeposit(10e18);
        vm.stopPrank();
    }
}
