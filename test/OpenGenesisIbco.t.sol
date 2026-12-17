// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {GreenlistIbcoBase, OPEN_SEC} from "./GreenlistIbco.t.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {SineV3Math} from "../src/SineV3Math.sol";
import {SineV3TestData as SineV3Data} from "./helpers/SineV3TestData.sol";
import {HookDeployer} from "../src/HookDeployer.sol";
import {ControllerDeployer} from "../src/ControllerDeployer.sol";
import {StakerDeployer} from "../src/StakerDeployer.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title OpenGenesisIbco — the initial IBCO has no whitelist (scoopy
///         2026-12-17): ONE open pool capped at 1000 mixETH, open for the
///         factory's genesis window — cap or window, whichever is first.
///         The greenlist exists for survivors only: every rebirth opens
///         green (the previous round's frozen survivors, their roll) and
///         caps its open tranche at 500.
contract OpenGenesisIbcoTest is GreenlistIbcoBase {
    uint256 constant GENESIS_SEC = OPEN_SEC + 600;

    function setUp() public override {
        super.setUp();
        factory.setGenesisOpenWindow(uint64(GENESIS_SEC));
    }

    function test_OpenIbco_OnePoolCappedAt1000_FillsPast500() public {
        PSPFactory.Round memory r = _deployRound(csvEmpty);
        RoundController c = r.controller;
        assertEq(c.GREEN_PER_WALLET(), 0, "no whitelist");
        assertEq(uint256(c.phase()), 1, "open from birth");
        assertEq(c.OPEN_DURATION(), GENESIS_SEC, "the round-1 window, not the rebirth window");

        _openFor(c, 10e18, 60, "open-ibco-"); // 600: past the 500 open-tranche cap
        assertEq(c.totalPredepositMixETH(), 600e18);
        (,,,, bool capReached,, bool launchable,,,,) = c.predepositState();
        assertFalse(capReached);
        assertFalse(launchable);

        _openFor(c, 10e18, 40, "open-ibco-full-"); // exactly 1000
        assertEq(c.totalPredepositMixETH(), 1000e18);
        mixETH.transfer(dave, 1);
        vm.startPrank(dave);
        mixETH.approve(address(c), 1);
        vm.expectRevert(RoundController.CapExceeded.selector);
        c.predeposit(1);
        vm.stopPrank();

        (,,,, capReached,, launchable,,,,) = c.predepositState();
        assertTrue(capReached, "cap first: nothing more can enter");
        assertTrue(launchable);
        vm.prank(rando);
        c.launchPooledBuy();
        assertEq(c.greenPSPSnapshot(), 0, "no green segment");
        assertEq(c.openPSPSnapshot(), c.genesisPSPSnapshot());
    }

    function test_OpenIbco_WindowEndLaunchesPermissionlessly() public {
        PSPFactory.Round memory r = _deployRound(csvEmpty);
        RoundController c = r.controller;
        _open(c, alice, 10e18);

        vm.prank(rando);
        vm.expectRevert(RoundController.PredepositOpen.selector);
        c.launchPooledBuy();
        vm.warp(c.predepositStartTime() + GENESIS_SEC - 1);
        vm.prank(rando);
        vm.expectRevert(RoundController.PredepositOpen.selector);
        c.launchPooledBuy();

        vm.warp(c.predepositStartTime() + GENESIS_SEC);
        vm.prank(rando);
        c.launchPooledBuy();
        assertTrue(c.predepositClosed());
    }

    /// @dev A rebirth beside survivors: green first, the open tranche keeps
    ///      its 500 cap and the rebirth window.
    function test_RebirthBesideSurvivors_KeepsThe500OpenCapAndWindow() public {
        PSPFactory.Round memory r1 = _deployRound(csvEmpty);
        RoundController c1 = r1.controller;
        _open(c1, alice, 10e18);
        vm.warp(c1.predepositStartTime() + GENESIS_SEC);
        vm.prank(rando);
        c1.launchPooledBuy();
        vm.prank(alice);
        c1.claimPredepositPSP(); // a claim takes a greenlist seat
        assertEq(c1.staker().survivorCount(), 1);

        RoundController c2 = _detonate(r1).controller;
        assertGt(c2.GREEN_PER_WALLET(), 0, "the survivors are the greenlist");
        assertEq(c2.OPEN_DURATION(), OPEN_SEC, "rebirths take the rebirth window");
        assertEq(uint256(c2.phase()), 0, "green first");
        vm.warp(c2.predepositStartTime() + c2.GREEN_DURATION());
        _openFor(c2, 10e18, 50, "rebirth-open-");
        assertEq(c2.totalPredepositMixETH() - c2.totalGreenMixETH(), 500e18);

        mixETH.transfer(dave, 1);
        vm.startPrank(dave);
        mixETH.approve(address(c2), 1);
        vm.expectRevert(RoundController.CapExceeded.selector);
        c2.predeposit(1);
        vm.stopPrank();
    }

    /// @dev Nobody survived: the successor has no greenlist, so it is one
    ///      open pool again — but on the rebirth window.
    function test_RootlessRebirth_IsOneOpenPoolCappedAt1000() public {
        PSPFactory.Round memory r1 = _deployRound(csvEmpty);
        RoundController c1 = r1.controller;
        _open(c1, alice, 10e18); // never claimed: no survivor
        vm.warp(c1.predepositStartTime() + GENESIS_SEC);
        vm.prank(rando);
        c1.launchPooledBuy();
        assertEq(c1.staker().survivorCount(), 0);

        RoundController c2 = _detonate(r1).controller;
        assertEq(c2.GREEN_PER_WALLET(), 0);
        assertEq(c2.OPEN_DURATION(), OPEN_SEC, "the genesis window is round 1's only");
        assertEq(uint256(c2.phase()), 1);
        _openFor(c2, 10e18, 60, "rootless-");
        assertEq(c2.totalPredepositMixETH(), 600e18);
    }

    /// @dev The open window follows the factory knobs on the default profile
    ///      too (roundTimings == 0 used to pin it to one day).
    function test_DefaultProfile_FollowsTheFactoryWindows() public {
        PSPFactory bare = new PSPFactory(
            IPoolManager(address(poolManager)),
            IERC20(address(mixETH)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3Data.deploy())),
            0,
            address(this)
        );
        assertEq(bare.openWindowSec(), 1 days);
        assertEq(bare.genesisOpenWindowSec(), 7 days, "seven days by default");
        bare.configureSineV3(75_000_000_000_000);
        bare.setGenesisOpenWindow(uint64(GENESIS_SEC));
        (uint256 id,) = bare.deployRound(PSPFactory.RoundParams({
            name: "Positive Sum Pepes",
            symbol: "PSP",
            curveConfig: CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
        }));
        RoundController c = bare.getRound(id).controller;
        assertEq(c.GREEN_DURATION(), 1 days, "green keeps its default");
        assertEq(c.OPEN_DURATION(), GENESIS_SEC);
    }

    function test_GenesisWindow_KnobIsOwnedAndFloored() public {
        vm.prank(rando);
        vm.expectRevert();
        factory.setGenesisOpenWindow(3600);
        vm.expectRevert(PSPFactory.WindowTooShort.selector);
        factory.setGenesisOpenWindow(59);

        factory.setGenesisOpenWindow(uint64(OPEN_SEC + 60));
        PSPFactory.Round memory r = _deployRound(csvEmpty);
        assertEq(r.controller.OPEN_DURATION(), OPEN_SEC + 60);
        assertEq(factory.openWindowSec(), OPEN_SEC, "the rebirth window is a separate knob");
    }

    /// @dev A csv greenlist on round 1 (no deploy script sets one) keeps the
    ///      two-window shape on the rebirth window.
    function test_CsvGenesis_KeepsTheOpenWindow() public {
        address[] memory csv = _csv3();
        RoundController c = _deployRound(csv).controller;
        assertEq(uint256(c.phase()), 0);
        assertEq(c.OPEN_DURATION(), OPEN_SEC);
    }
}
