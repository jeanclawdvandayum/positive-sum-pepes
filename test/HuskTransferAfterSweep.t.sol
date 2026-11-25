// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {SurvivorAutoRoll} from "./SurvivorGreenlist.t.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPStaker} from "../src/PSPStaker.sol";

contract HuskTransferAfterSweep is SurvivorAutoRoll {
    /// @dev alice claims her rolled share in round 2 and then sells the husk.
    ///      The buyer inherits the NFT's fee claims, never a second payout of
    ///      the same redeemed PSP (the successor's claim flag is per wallet).
    function test_PostSweepHuskTransfer_CarriesFeesNotTheRolledClaim() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        PSPStaker staker1 = r1.controller.staker();
        uint256 aliceId = staker1.primaryOf(alice);
        address buyer = makeAddr("husk-buyer");
        _feedFees(r1, 1e18);

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        RoundController c2 = r2.controller;
        PSPStaker staker2 = c2.staker();
        vm.warp(c2.predepositStartTime() + c2.GREEN_DURATION() + 1);
        vm.startPrank(carol);
        mixETH.approve(address(c2), 10e18);
        c2.predeposit(10e18);
        vm.stopPrank();
        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        assertTrue(staker1.rolledSwept());

        uint256 aliceEnt = staker1.rolledEntitlement(alice);
        assertGt(aliceEnt, 0);
        vm.prank(alice);
        c2.claimPredepositPSP();
        uint256 aliceGot = staker2.stakedTotalOf(alice);
        assertGt(aliceGot, 0);
        uint256 greenLeft = c2.greenPSPSnapshot() - aliceGot;

        vm.prank(alice);
        staker1.transferFrom(alice, buyer, aliceId);

        assertEq(staker1.ownerOf(aliceId), buyer);
        assertEq(staker1.rolledEntitlement(buyer), 0, "a husk carries fee claims, not the rolled entitlement");
        assertEq(staker1.rolledEntitlement(alice), aliceEnt, "the entitlement stays with the wallet swept");
        assertEq(staker1.stakedTotalOf(buyer), 0, "no lePSP behind a husk");
        vm.prank(buyer);
        vm.expectRevert(RoundController.ZeroAmount.selector);
        c2.claimPredepositPSP();
        assertEq(c2.greenPSPSnapshot() - staker2.stakedTotalOf(alice), greenLeft, "successor genesis untouched by the flip");

        uint256 buyerFees = staker1.pendingFeesOf(aliceId);
        assertGt(buyerFees, 0, "fees accrued on the position before detonation");
        vm.prank(buyer);
        staker1.claimFeesTo(aliceId, buyer);
        assertEq(mixETH.balanceOf(buyer), buyerFees, "the husk's fee claim follows the NFT");
        vm.prank(buyer);
        vm.expectRevert(PSPStaker.RolledAway.selector);
        staker1.withdraw(aliceId);
    }
}
