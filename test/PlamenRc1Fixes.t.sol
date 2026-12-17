// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {SurvivorGreenlistBase} from "./SurvivorGreenlist.t.sol";
import {PSPToken} from "../src/PSPToken.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPStaker} from "../src/PSPStaker.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";

uint256 constant SG_OPEN_SEC = 180;

/// @title PlamenRc1Fixes — regression pins for the 2026-11-27 Plamen rc1
///         report dispositions: M-01 (genesis cannot displace the roll),
///         L-01 (ghost survivors), L-04 (open window in the context hash),
///         L-08 (depositor counters), L-09 (self-transfer),
///         L-11 (NFT sent to the controller).
contract PlamenRc1FixesTest is SurvivorGreenlistBase {
    function _params() internal pure returns (PSPFactory.RoundParams memory) {
        return PSPFactory.RoundParams({
            name: "Positive Sum Pepes",
            symbol: "PSP",
            curveConfig: CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
        });
    }

    function _birthAll() internal {
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
    }

    /// @dev Two live staked positions (alice, bob) at the moment of death.
    function _deadRoundWithTwoSurvivors() internal returns (PSPFactory.Round memory r) {
        r = _genesis();
        RoundController c = r.controller;
        _genesisClaimer(c, alice, 10e18);
        _genesisClaimer(c, bob, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();
        vm.prank(bob);
        c.claimPredepositPSP();
        _killRound(r);
    }

    // ─────────────── M-01: surviving capital always rolls ───────────────

    function test_M01_GenesisMidGame_Reverts() public {
        _genesis();
        vm.expectRevert(PSPFactory.RoundNotDestroyed.selector);
        factory.reserveGenesis(_params());
        vm.expectRevert(PSPFactory.RoundNotDestroyed.selector);
        factory.deployRound(_params());
        assertEq(factory.currentRoundId(), 1, "live round untouched");
    }

    function test_M01_GenesisBeforeFreeze_Reverts() public {
        _deadRoundWithTwoSurvivors();
        vm.expectRevert(PSPFactory.SurvivorsNotFrozen.selector);
        factory.reserveGenesis(_params());
        vm.expectRevert(PSPFactory.SurvivorsNotFrozen.selector);
        factory.deployRound(_params());
        assertEq(factory.currentRoundId(), 1, "nothing leaked");
        assertFalse(factory.reservationActive());
    }

    function test_M01_GenesisCannotDisplaceFrozenSurvivors() public {
        PSPFactory.Round memory r = _deadRoundWithTwoSurvivors();
        vm.warp(r.controller.cooldownEnd());
        r.controller.staker().freezeSurvivors();
        assertEq(r.controller.staker().survivorCount(), 2);

        vm.expectRevert(PSPFactory.SurvivorsMustRoll.selector);
        factory.reserveGenesis(_params());
        vm.expectRevert(PSPFactory.SurvivorsMustRoll.selector);
        factory.deployRound(_params());
        assertFalse(factory.reservationActive());

        // void + genesis cannot displace a survivor-staged rebirth either
        factory.reserveSpawn(1);
        factory.voidReservation();
        vm.expectRevert(PSPFactory.SurvivorsMustRoll.selector);
        factory.reserveGenesis(_params());
        factory.reserveSpawn(1);
        assertTrue(factory.reservationActive(), "the roll path stays open");
    }

    function test_M01_GenesisAllowed_WhenNobodySurvives() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker s = c.staker();
        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();
        _killRound(r);
        uint256 exitId = s.primaryOf(alice);
        vm.prank(alice);
        s.withdraw(exitId);
        assertEq(s.survivorCount(), 0);

        vm.warp(c.cooldownEnd());
        vm.expectRevert(PSPFactory.SurvivorsNotFrozen.selector);
        factory.reserveGenesis(_params());
        s.freezeSurvivors();
        factory.reserveGenesis(_params());
        _birthAll();
        assertEq(factory.currentRoundId(), 2, "csv genesis births round 2");
        PSPFactory.Round memory r2 = factory.getRound(2);
        assertEq(r2.controller.GREEN_PER_WALLET(), 0, "no csv root: open only");
    }

    function test_M01_HtmlUpdatedCarriesContentHash() public {
        vm.expectEmit(true, false, false, true, address(factory));
        emit PSPFactory.HtmlUpdated(keccak256(bytes("<html>p</html>")));
        factory.setHtml("<html>p</html>");
        assertEq(factory.html(), "<html>p</html>");
    }

    // ─────────────── L-01: no ghost survivors ───────────────

    function test_L01_StakeForRejectsUnmintedAndZeroOwner() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker s = c.staker();
        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        _buy(r, alice, r.hook.ticketPrice() * 2);

        vm.startPrank(alice);
        PSPToken(address(r.token)).approve(address(s), type(uint256).max);
        vm.expectRevert(PSPStaker.NotNftOwner.selector);
        s.stakeFor(address(0), 777, 1);
        vm.expectRevert(PSPStaker.NotNftOwner.selector);
        s.stakeFor(alice, 777, 1);
        vm.expectRevert(PSPStaker.NotNftOwner.selector);
        s.stakeFor(address(0), 0, 1);
        vm.stopPrank();
        assertEq(s.survivorCount(), 0, "no ghost survivor minted");
        assertEq(s.stakedTotalOf(address(0)), 0);

        // the reinvestor path still works on a real, owned pepe
        vm.startPrank(alice);
        s.lockWithPepe(1, 7);
        s.stakeFor(alice, 7, 1);
        vm.stopPrank();
        assertTrue(s.survivor(alice));
        assertEq(s.survivorCount(), 1);
        assertGt(s.stakedTotalOf(alice), 0);
    }

    // ─────────────── L-04: open window rides the context hash ───────────────

    function test_L04_OpenWindowChangeMidFlight_FailsClosed() public {
        factory.reserveGenesis(_params());
        factory.setGenesisOpenWindow(uint64(SG_OPEN_SEC + 60));
        vm.expectRevert(PSPFactory.ReservationStale.selector);
        factory.birthStep();
        assertEq(factory.currentRoundId(), 0, "nothing leaked");

        factory.voidReservation();
        factory.reserveGenesis(_params());
        _birthAll();
        assertEq(factory.currentRoundId(), 1);
        PSPFactory.Round memory r = factory.getRound(1);
        assertEq(r.controller.OPEN_DURATION(), SG_OPEN_SEC + 60, "re-reserve picks up the new genesis window");
        // the rebirth window is a different knob: changing it cannot stale a genesis
        factory.setOpenWindow(uint64(SG_OPEN_SEC + 120));
        assertEq(r.controller.OPEN_DURATION(), SG_OPEN_SEC + 60);
    }

    // ─────────────── L-08: depositor counters ───────────────

    function test_L08_FullWithdrawRestoresDepositorCounters() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        vm.startPrank(alice);
        mixETH.approve(address(c), 10e18);
        c.predeposit(4e18);
        c.predeposit(2e18);
        vm.stopPrank();
        assertEq(c.totalPredepositors(), 1);
        vm.prank(alice);
        c.withdrawPredeposit(6e18);
        assertEq(c.totalPredepositors(), 0);
        assertEq(c.totalPredepositMixETH(), 0);
    }

    function test_L08_GreenWithdrawRestoresGreenCounter() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();
        _killRound(r);

        PSPFactory.Round memory r2 = _rebirth(r);
        RoundController c2 = r2.controller;
        vm.startPrank(alice);
        mixETH.approve(address(c2), 10e18);
        c2.predepositGreen(5e18, new bytes32[](0));
        vm.stopPrank();
        assertEq(c2.greenDepositors(), 1);
        assertEq(c2.totalPredepositors(), 1);

        vm.prank(alice);
        c2.withdrawPredeposit(2e18);
        assertEq(c2.greenDepositors(), 1, "partial green withdrawal keeps the depositor");
        vm.prank(alice);
        c2.withdrawPredeposit(3e18);
        assertEq(c2.greenDepositors(), 0);
        assertEq(c2.totalPredepositors(), 0);
    }

    // ─────────────── L-09 / L-11: NFT transfer guards ───────────────

    function test_L09_SelfTransferKeepsSurvivorFlag() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker s = c.staker();
        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();
        assertTrue(s.survivor(alice));

        uint256 id = s.primaryOf(alice);
        uint256 staked = s.stakedTotalOf(alice);
        vm.prank(alice);
        s.transferFrom(alice, alice, id);
        assertEq(s.ownerOf(id), alice);
        assertEq(s.stakedTotalOf(alice), staked);
        assertTrue(s.survivor(alice), "a self-transfer is not an exit");
        assertEq(s.survivorCount(), 1);

        // a real transfer still moves the position-level flag
        vm.prank(alice);
        s.transferFrom(alice, bob, id);
        assertFalse(s.survivor(alice));
        assertTrue(s.survivor(bob));
        assertEq(s.survivorCount(), 1);
    }

    function test_L11_NftCannotBeSentToTheController() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker s = c.staker();
        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();

        uint256 id = s.primaryOf(alice);
        vm.prank(alice);
        vm.expectRevert(PSPStaker.BadNftTransfer.selector);
        s.transferFrom(alice, address(c), id);
        assertEq(s.ownerOf(id), alice);
        assertTrue(s.survivor(alice));
    }
}
