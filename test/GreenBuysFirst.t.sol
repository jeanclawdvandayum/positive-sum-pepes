// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {GreenlistIbcoBase} from "./GreenlistIbco.t.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @title GreenBuysFirst — Plamen rc1 H-01 as ruled by scoopy (2026-11-27):
///         the green tranche is however big the greenlist + roll make it and
///         buys FIRST — the cheapest segment of the round's own curve; the
///         open tranche takes the segment above it and never exceeds 500.
contract GreenBuysFirstTest is GreenlistIbcoBase {
    function _csv1() internal returns (address[] memory csv) {
        csv = new address[](1);
        csv[0] = alice;
    }

    /// @dev The controller's own boot arithmetic (no carry in this harness).
    function _boots(RoundController c) internal view returns (uint256 curveBoot, uint256 greenCurveBoot) {
        uint256 totalBoot = c.totalPredepositMixETH() + c.rolledBootMix();
        uint256 greenBootRaw = c.greenPoolMix();
        curveBoot = totalBoot - Math.mulDiv(totalBoot, 1000, 10000);
        greenCurveBoot = greenBootRaw - Math.mulDiv(greenBootRaw, 1000, 10000);
    }

    /// @dev PSP per mixETH deposited, cross-multiplied: green PSP / green
    ///      boot > open PSP / open boot. No carry in this harness.
    function _assertGreenCheaper(RoundController c) internal {
        uint256 greenBoot = c.greenPoolMix();
        uint256 openBoot = c.totalPredepositMixETH() - c.totalGreenMixETH();
        uint256 green = c.greenPSPSnapshot();
        uint256 open = c.openPSPSnapshot();
        assertEq(green + open, c.genesisPSPSnapshot(), "segments tile the wave");
        assertGt(green * openBoot, open * greenBoot, "green cheaper per mixETH than open");
        emit log_named_decimal_uint("green PSP per mixETH", green * 1e18 / greenBoot, 18);
        emit log_named_decimal_uint("open PSP per mixETH", open * 1e18 / openBoot, 18);
    }

    /// @dev The csv genesis 500/500 split: green = the wave's prefix
    ///      Q(0.9*500) on the full 900 boot's curve, open = the rest.
    function test_H01_500_500_GreenIsTheCheapestSegment() public {
        address[] memory csv = _csv1();
        PSPFactory.Round memory r = _deployRound(csv);
        RoundController c = r.controller;
        _green(c, csv, alice, 500e18);
        vm.warp(c.predepositStartTime() + c.GREEN_DURATION());
        _openFor(c, 10e18, 50, "h01-");
        assertEq(c.totalPredepositMixETH(), 1000e18, "500 / 500");
        vm.prank(rando);
        c.launchPooledBuy();

        (uint256 curveBoot, uint256 greenCurveBoot) = _boots(c);
        assertEq(curveBoot, 900e18);
        assertEq(greenCurveBoot, 450e18);
        uint256 total = r.hook.sineGenesisPSP(curveBoot);
        uint256 green = r.hook.sineGenesisPrefixPSP(curveBoot, greenCurveBoot);
        assertEq(c.genesisPSPSnapshot(), total);
        assertEq(c.greenPSPSnapshot(), green, "green = the prefix of the full wave");
        assertEq(c.openPSPSnapshot(), total - green, "open = the segment above it");
        assertEq(r.hook.sineGenesisPrefixPSP(curveBoot, curveBoot), total, "prefix at the full boot = the wave");
        _assertGreenCheaper(c);
    }

    /// @dev A small green tranche (100) does NOT hand its unused capacity to
    ///      the open tranche: open fills 500 and the 51st wallet reverts
    ///      while the pooled total is only 600. Open-full alone makes the
    ///      launch permissionless (nothing else can enter).
    function test_H01_SmallGreen_OpenStillCappedAt500() public {
        address[] memory csv = _csv3();
        PSPFactory.Round memory r = _deployRound(csv);
        RoundController c = r.controller;
        _green(c, csv, alice, 100e18);
        vm.warp(c.predepositStartTime() + c.GREEN_DURATION());
        _openFor(c, 10e18, 50, "h01-small-");
        assertEq(c.totalPredepositMixETH(), 600e18);

        vm.startPrank(dave);
        mixETH.approve(address(c), 1);
        vm.expectRevert(RoundController.CapExceeded.selector);
        c.predeposit(1);
        vm.stopPrank();

        (,,,, bool capReached,, bool launchable,,,,) = c.predepositState();
        assertTrue(capReached, "open pool full = nothing more can enter");
        assertTrue(launchable);
        vm.prank(rando);
        c.launchPooledBuy();

        (uint256 curveBoot, uint256 greenCurveBoot) = _boots(c);
        assertEq(curveBoot, 540e18);
        assertEq(greenCurveBoot, 90e18);
        uint256 total = r.hook.sineGenesisPSP(curveBoot);
        uint256 green = r.hook.sineGenesisPrefixPSP(curveBoot, greenCurveBoot);
        assertEq(c.greenPSPSnapshot(), green);
        assertEq(c.openPSPSnapshot(), total - green);
        _assertGreenCheaper(c);
    }

    /// @dev After round one the green tranche is however big the roll makes
    ///      it: ~630 mixETH of rolled survivor capital clears the 500 csv
    ///      budget, still takes the prefix, and open is capped at 500.
    function test_H01_RolledCapitalAbove500_TakesThePrefix() public {
        address[] memory csv = _csv1();
        PSPFactory.Round memory r1 = _deployRound(csv);
        RoundController c1 = r1.controller;
        _green(c1, csv, alice, 500e18);
        vm.warp(c1.predepositStartTime() + c1.GREEN_DURATION());
        _openFor(c1, 10e18, 20, "h01-roll-");
        vm.warp(c1.predepositStartTime() + c1.GREEN_DURATION() + c1.OPEN_DURATION());
        vm.prank(rando);
        c1.launchPooledBuy();
        vm.prank(alice);
        c1.claimPredepositPSP();
        for (uint256 i; i < 20; ++i) {
            vm.prank(makeAddr(string.concat("h01-roll-", vm.toString(i))));
            c1.claimPredepositPSP();
        }
        assertEq(c1.staker().survivorCount(), 21);

        PSPFactory.Round memory r2 = _detonate(r1);
        RoundController c2 = r2.controller;
        assertGt(c2.greenPoolProjected(), 500e18, "the projected roll clears the csv budget");
        assertEq(c2.GREEN_PER_WALLET(), uint256(500e18) / 21, "fresh green seats: 500 / survivors");

        _greenRootless(c2, alice, uint256(500e18) / 21);
        vm.warp(c2.predepositStartTime() + c2.GREEN_DURATION());
        _openFor(c2, 10e18, 50, "h01-roll2-");
        vm.startPrank(dave);
        mixETH.approve(address(c2), 1);
        vm.expectRevert(RoundController.CapExceeded.selector);
        c2.predeposit(1);
        vm.stopPrank();
        vm.prank(rando);
        c2.launchPooledBuy();

        (uint256 curveBoot, uint256 greenCurveBoot) = _boots(c2);
        assertGt(c2.rolledBootMix(), 500e18, "the roll swept at launch clears the csv budget");
        assertGt(c2.greenPoolMix(), 500e18, "green tranche above the csv budget");
        assertEq(c2.greenPSPSnapshot(), r2.hook.sineGenesisPrefixPSP(curveBoot, greenCurveBoot));
        _assertGreenCheaper(c2);
    }
}
