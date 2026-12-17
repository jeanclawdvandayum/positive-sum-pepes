// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SineV3Math} from "../src/SineV3Math.sol";
import {SineV3TestData as SineV3Data} from "./helpers/SineV3TestData.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";

import {PSPToken} from "../src/PSPToken.sol";
import {RoundController} from "../src/RoundController.sol";
import {CurveHook} from "../src/CurveHook.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {PSPStaker} from "../src/PSPStaker.sol";
import {PSPReferralRegistry} from "../src/PSPReferralRegistry.sol";
import {HookDeployer} from "../src/HookDeployer.sol";
import {ControllerDeployer} from "../src/ControllerDeployer.sol";
import {StakerDeployer} from "../src/StakerDeployer.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";
import {CSwapper} from "./wave2/auditorC/CBase.sol";

import {MockMixETH} from "./mocks/MockMixETH.sol";
import {MockPoolManager} from "./mocks/MockPoolManager.sol";

uint256 constant SG_GREEN_SEC = 120;
uint256 constant SG_OPEN_SEC = 180;
uint256 constant SG_VEST_SEC = 3600;
uint256 constant SG_COOLDOWN_SEC = 300;

/// @title SurvivorGreenlistBase — rules v4 harness with a REAL cooldown
abstract contract SurvivorGreenlistBase is Test {
    MockPoolManager poolManager;
    MockMixETH mixETH;
    PSPFactory factory;
    CSwapper swapper;

    address alice = makeAddr("sg-alice");
    address bob = makeAddr("sg-bob");
    address carol = makeAddr("sg-carol");
    address dave = makeAddr("sg-dave");
    address rando = makeAddr("sg-rando");

    function setUp() public virtual {
        mixETH = new MockMixETH();
        mixETH.depositETH{value: 500_000e18}();
        poolManager = new MockPoolManager();
        factory = new PSPFactory(
            IPoolManager(address(poolManager)),
            IERC20(address(mixETH)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3Data.deploy())),
            CurveMath.packTimings(SG_GREEN_SEC, SG_VEST_SEC),
            address(this)
        );
        factory.setOpenWindow(uint64(SG_OPEN_SEC));
        factory.setGenesisOpenWindow(uint64(SG_OPEN_SEC));
        factory.setCooldownWindow(uint64(SG_COOLDOWN_SEC));
        factory.configureSineV3(75_000_000_000_000);
        swapper = new CSwapper(IPoolManager(address(poolManager)), IERC20(address(mixETH)));
        address[5] memory wallets = [alice, bob, carol, dave, rando];
        for (uint256 i; i < wallets.length; ++i) {
            mixETH.transfer(wallets[i], 1000e18);
        }
    }

    function _genesis() internal returns (PSPFactory.Round memory r) {
        (uint256 id,) = factory.deployRound(PSPFactory.RoundParams({
            name: "Positive Sum Pepes",
            symbol: "PSP",
            curveConfig: CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
        }));
        r = factory.getRound(id);
    }

    function _launchOwner(RoundController c) internal {
        vm.prank(address(factory));
        c.launchPooledBuy();
    }

    function _killRound(PSPFactory.Round memory r) internal {
        vm.warp(r.hook.detonationAt() + 1);
        r.controller.detonate();
    }

    function _rebirth(PSPFactory.Round memory r) internal returns (PSPFactory.Round memory next) {
        vm.warp(r.controller.cooldownEnd());
        r.controller.staker().freezeSurvivors();
        factory.reserveSpawn(factory.currentRoundId());
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
        next = factory.getRound(factory.currentRoundId());
    }

    function _windowOver(RoundController c) internal view returns (uint256) {
        return c.predepositStartTime() + SG_GREEN_SEC + SG_OPEN_SEC;
    }

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }

    function _ids2(uint256 a, uint256 b) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = a;
        ids[1] = b;
    }

    function _key(PSPFactory.Round memory r) internal view returns (PoolKey memory k) {
        Currency c0 = Currency.wrap(address(mixETH));
        Currency c1 = Currency.wrap(address(r.token));
        if (c0 > c1) (c0, c1) = (c1, c0);
        k = PoolKey(c0, c1, 0x800000, 60, IHooks(address(r.hook)));
    }

    function _buy(PSPFactory.Round memory r, address who, uint256 amt) internal {
        vm.startPrank(who);
        mixETH.approve(address(swapper), amt);
        swapper.buy(_key(r), amt, who);
        vm.stopPrank();
    }

    /// @dev Open-deposit, owner-launch, and claim — leaves `who` holding one
    ///      live staked position funded by `amt` mixETH of IBCO share.
    function _genesisClaimer(RoundController c, address who, uint256 amt) internal {
        vm.startPrank(who);
        mixETH.approve(address(c), amt);
        c.predeposit(amt);
        vm.stopPrank();
    }
}

/// @title SurvivorFreeze — the cooldown clock, freeze gates, flag mechanics
contract SurvivorFreeze is SurvivorGreenlistBase {
    function test_CooldownViews_AndFactoryKnob() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        assertEq(c.COOLDOWN_DURATION(), SG_COOLDOWN_SEC, "verbatim factory cooldown");
        assertEq(c.cooldownEnd(), 0, "no cooldown before detonation");
        assertEq(factory.cooldownWindowSec(), SG_COOLDOWN_SEC);

        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        _killRound(r);
        assertEq(c.cooldownEnd(), c.flatTime() + SG_COOLDOWN_SEC);
    }

    function test_FactoryCooldownKnobValidation() public {
        factory.setCooldownWindow(0); // 0 = legal (instant freeze)
        assertEq(factory.cooldownWindowSec(), 0);
        factory.setCooldownWindow(60);
        assertEq(factory.cooldownWindowSec(), 60);
        vm.expectRevert(PSPFactory.WindowTooShort.selector);
        factory.setCooldownWindow(59);
    }

    function test_FreezeRejected_BeforeFlat_AndMidCooldown() public {
        PSPFactory.Round memory r = _genesis();
        PSPStaker staker = r.controller.staker();

        // pre-launch: no flat time yet
        vm.expectRevert(PSPStaker.CooldownLive.selector);
        staker.freezeSurvivors();

        _genesisClaimer(r.controller, alice, 10e18);
        vm.warp(r.controller.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(r.controller);
        _killRound(r);
        // mid-cooldown: one second short
        vm.warp(r.controller.cooldownEnd() - 1);
        vm.expectRevert(PSPStaker.CooldownLive.selector);
        staker.freezeSurvivors();

        // at cooldown end: freezes, emits, idempotent
        vm.warp(r.controller.cooldownEnd());
        vm.expectEmit(true, true, true, true, address(staker));
        emit PSPStaker.SurvivorsFrozen(0);
        staker.freezeSurvivors();
        assertTrue(staker.survivorsFrozen());
        staker.freezeSurvivors(); // idempotent second call
        assertEq(staker.survivorCount(), 0, "empty round freezes at zero");
    }

    function test_RebirthGatedOnFreeze() public {
        PSPFactory.Round memory r = _genesis();
        _genesisClaimer(r.controller, alice, 10e18);
        vm.warp(r.controller.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(r.controller);
        _killRound(r);

        uint256 rid = factory.currentRoundId();
        vm.expectRevert(PSPFactory.SurvivorsNotFrozen.selector);
        factory.reserveSpawn(rid);
        vm.expectRevert(PSPFactory.SurvivorsNotFrozen.selector);
        factory.spawnNextRound(rid);

        vm.warp(r.controller.cooldownEnd());
        r.controller.staker().freezeSurvivors();
        factory.reserveSpawn(rid);
        assertTrue(factory.reservationActive());
    }

    function test_FlagTransitions_StakeWithdrawTransfer() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker staker = c.staker();

        // open deposit → launch → claim: staked position flags the wallet
        _genesisClaimer(c, alice, 10e18);
        _genesisClaimer(c, bob, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);

        assertFalse(staker.survivor(alice), "claim not yet made");
        vm.prank(alice);
        c.claimPredepositPSP();
        assertTrue(staker.survivor(alice), "claimed position is live");
        assertEq(staker.survivorCount(), 1);

        // a second wallet's claim moves the count; the same wallet's
        // duplicate claim reverts (one claim per depositor)
        vm.prank(bob);
        c.claimPredepositPSP();
        assertTrue(staker.survivor(bob));
        assertEq(staker.survivorCount(), 2);
        vm.prank(alice);
        vm.expectRevert(RoundController.PredepositClosed.selector);
        c.claimPredepositPSP();
        assertEq(staker.survivorCount(), 2, "no phantom survivors");
    }

    function test_PartialWithdrawKeepsFlag_FullWithdrawClears() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker staker = c.staker();

        _genesisClaimer(c, alice, 10e18);
        _genesisClaimer(c, bob, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();

        // top up a second pepe, then withdraw ONE of two positions
        PSPToken tok = PSPToken(address(r.token));
        _buy(r, alice, r.hook.ticketPrice() * 2);
        vm.startPrank(alice);
        tok.approve(address(staker), type(uint256).max);
        staker.lock(tok.balanceOf(alice));
        uint256 id1 = staker.primaryOf(alice);
        staker.requestWithdraw(id1);
        skip(c.VEST_DURATION() + 1);
        staker.withdraw(id1); // position 1 drained; position 2 still live
        vm.stopPrank();
        assertTrue(staker.survivor(alice), "one live position left");

        _killRound(r); // cooldown begins; flat opens all locks
        uint256 id2 = staker.livePrimaryOf(alice);
        vm.prank(alice);
        staker.withdraw(id2); // full exit during cooldown
        assertFalse(staker.survivor(alice), "cooldown exit clears");
        assertEq(staker.survivorCount(), 0);
    }

    function test_TransferMovesFlag_PositionLevelSurvival() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker staker = c.staker();

        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();

        // alice sells her live position to bob DURING the cooldown
        _killRound(r);
        uint256 id = staker.primaryOf(alice);
        vm.prank(alice);
        staker.transferFrom(alice, bob, id);
        assertFalse(staker.survivor(alice), "seller exits with the sale");
        assertTrue(staker.survivor(bob), "buyer inherits position-level status");

        // bob holds through cooldown end → freeze keeps him, alice out
        vm.warp(c.cooldownEnd());
        staker.freezeSurvivors();
        vm.warp(c.cooldownEnd() + 1);
        uint256 bobId = staker.primaryOf(bob);
        vm.prank(bob);
        staker.withdraw(bobId); // post-freeze exit
        assertTrue(staker.survivor(bob), "post-freeze withdrawal keeps membership");
    }

    function test_PostFlatStakeIsDead_NoSurvivorFarming() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker staker = c.staker();
        PSPToken tok = PSPToken(address(r.token));

        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();

        // carol buys a curve bag pre-flat and holds it loose
        _buy(r, carol, r.hook.ticketPrice() * 3);
        assertFalse(staker.survivor(carol));

        // detonate; carol tries to become a survivor mid-cooldown by
        // staking OTC-held PSP — the stake paths are dead post-flat
        _killRound(r);
        vm.prank(alice);
        tok.transfer(carol, tok.balanceOf(alice)); // carol now holds PSP
        vm.startPrank(carol);
        tok.approve(address(staker), type(uint256).max);
        uint256 carolBag = tok.balanceOf(carol);
        vm.expectRevert(PSPStaker.RoundDead.selector);
        staker.lock(carolBag);
        vm.stopPrank();
        assertFalse(staker.survivor(carol), "no farming survivor status in the graveyard");
    }

    function test_ZeroSurvivors_OpenOnlySuccessor() public {
        PSPFactory.Round memory r = _genesis();
        RoundController c = r.controller;
        PSPStaker staker = c.staker();
        _genesisClaimer(c, alice, 10e18);
        vm.warp(c.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c);
        vm.prank(alice);
        c.claimPredepositPSP();

        _killRound(r);
        // alice exits fully during the cooldown — zero survivors remain
        uint256 exitId = staker.primaryOf(alice);
        vm.prank(alice);
        staker.withdraw(exitId);
        assertEq(staker.survivorCount(), 0);

        PSPFactory.Round memory r2 = _rebirth(r);
        assertEq(r2.controller.GREEN_PER_WALLET(), 0, "no survivors: green disabled");
        assertEq(uint256(r2.controller.phase()), 1, "open from birth");
        // and the survived ledger stays empty for everyone
        assertEq(factory.survivedRounds(alice), 0);
    }
}

/// @title SurvivorReferralCarry — cross-round default attribution (rules v4)
contract SurvivorReferralCarry is SurvivorGreenlistBase {
    function test_CarriedEdge_ResolvesToReferrersNewLivePosition() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        PSPStaker staker1 = c1.staker();
        PSPReferralRegistry reg1 = PSPReferralRegistry(factory.referralRegistryOf(1));

        // alice is a staked referrer (≥ 1000 PSP); bob attributes to her
        _genesisClaimer(c1, alice, 9e18);
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();
        uint256 aliceNft1 = staker1.primaryOf(alice);

        vm.prank(bob);
        reg1.record(aliceNft1);
        assertEq(reg1.traderRefNftOf(bob), aliceNft1);

        // round 1 dies; alice survives; round 2 is born
        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        PSPReferralRegistry reg2 = PSPReferralRegistry(factory.referralRegistryOf(2));
        assertEq(address(reg2.PREV_REGISTRY()), address(reg1), "carry wiring");

        // bob has NO round-2 entry; before alice is back the carry lapses
        (uint256[5] memory nfts, uint256 depth) = reg2.chainOf(bob);
        assertEq(depth, 0, "referrer not yet back: no carried edge");

        // alice + carol green-deposit during the window; the launch then
        // serves both claims (deposits are impossible post-launch)
        vm.startPrank(alice);
        mixETH.approve(address(r2.controller), 10e18);
        r2.controller.predepositGreen(10e18, new bytes32[](0));
        vm.stopPrank();
        vm.warp(r2.controller.predepositStartTime() + SG_GREEN_SEC + 1);
        vm.startPrank(carol);
        mixETH.approve(address(r2.controller), 10e18);
        r2.controller.predeposit(10e18); // carol is no survivor: open phase
        vm.stopPrank();
        vm.warp(r2.controller.predepositStartTime() + SG_GREEN_SEC + SG_OPEN_SEC);
        vm.prank(rando);
        r2.controller.launchPooledBuy();
        vm.prank(alice);
        r2.controller.claimPredepositPSP();
        vm.prank(carol);
        r2.controller.claimPredepositPSP();
        uint256 aliceNft2 = PSPStaker(r2.controller.staker()).primaryOf(alice);
        uint256 carolNft2 = PSPStaker(r2.controller.staker()).primaryOf(carol);

        // alice claimed: her live round-2 position receives bob's carried
        // edge by default
        (nfts, depth) = reg2.chainOf(bob);
        assertEq(depth, 1, "carried edge resolves tier-1");
        assertEq(nfts[0], aliceNft2, "resolved to the referrer's live round-2 NFT");

        // a fresh record overrides the carry
        vm.prank(bob);
        reg2.record(carolNft2);
        (nfts, depth) = reg2.chainOf(bob);
        assertEq(nfts[0], carolNft2, "fresh record wins over carry");
        assertEq(reg2.traderRefNftOf(bob), carolNft2);
    }

    function test_CarryNeedsStake_ReferrerBelowMinimumLapses() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        PSPStaker staker1 = c1.staker();
        PSPReferralRegistry reg1 = PSPReferralRegistry(factory.referralRegistryOf(1));

        _genesisClaimer(c1, alice, 9e18);
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();
        uint256 aliceNft1 = staker1.primaryOf(alice);
        vm.prank(bob);
        reg1.record(aliceNft1);

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        PSPReferralRegistry reg2 = PSPReferralRegistry(factory.referralRegistryOf(2));

        // alice green-deposits but NEVER claims: no live position, no carry
        vm.startPrank(alice);
        mixETH.approve(address(r2.controller), 10e18);
        r2.controller.predepositGreen(10e18, new bytes32[](0));
        vm.stopPrank();
        (, uint256 depth) = reg2.chainOf(bob);
        assertEq(depth, 0, "unclaimed share is not a live position: carry lapses");
    }

    /// @dev Green-deposit, wait out the window, launch, claim — the minimum
    ///      viable round-2 referrer setup. Returns the claimed pepe id.
    function _backAndStake(PSPFactory.Round memory r, address who) internal returns (uint256) {
        vm.startPrank(who);
        mixETH.approve(address(r.controller), 10e18);
        r.controller.predepositGreen(10e18, new bytes32[](0));
        vm.stopPrank();
        vm.warp(r.controller.predepositStartTime() + SG_GREEN_SEC + SG_OPEN_SEC);
        vm.prank(rando);
        r.controller.launchPooledBuy();
        vm.prank(who);
        r.controller.claimPredepositPSP();
        return PSPStaker(r.controller.staker()).primaryOf(who);
    }
}
/// @title SurvivorAutoRoll — rules v4 opt-out auto-roll: idle capital rides the next
///         round by default; the exit window and its closures
contract SurvivorAutoRoll is SurvivorGreenlistBase {
    function _genesisWithPositions() internal returns (PSPFactory.Round memory r) {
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
    }

    /// @dev Feeds `amt` of real mixETH into the fee accumulator the way the
    ///      hook does (hook → controller → staker) so fee legs can be pinned
    ///      without a swap.
    function _feedFees(PSPFactory.Round memory r, uint256 amt) internal {
        mixETH.transfer(address(r.hook), amt);
        vm.prank(address(r.hook));
        r.controller.addFees(amt);
    }

    /// @dev The opt-out default: nobody sends a roll transaction. The
    ///      successor's launch redeems the whole locked PSP and every wallet's
    ///      share is derived lazily — exact pro-rata, dust-tolerant; the
    ///      survived ledger counts the return on claim.
    function test_AutoRoll_RidesGreenTranche_ExactShares() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        PSPStaker staker1 = r1.controller.staker();
        uint256 aliceId = staker1.primaryOf(alice);
        uint256 bobId = staker1.primaryOf(bob);

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        RoundController c2 = r2.controller;
        PSPStaker staker2 = c2.staker();
        assertEq(c2.GREEN_PER_WALLET(), 250e18, "N=2 survivors");
        assertEq(staker1.rollSuccessor(), address(c2), "birth designated the sweeper");
        assertTrue(staker1.rollWindowOpen(), "exit window open after the freeze");

        // nobody rolls: positions stay whole, the projection is per-wallet
        assertEq(staker1.ownerOf(aliceId), alice);
        (uint256 aliceAmt,,,,) = staker1.positions(aliceId);
        assertGt(aliceAmt, 0);
        uint256 rollPsp = staker1.totalLocked();
        uint256 projected = staker1.projectedRoll();
        assertEq(projected, Math.mulDiv(rollPsp, r1.hook.reserveMixETH(), r1.hook.totalSupplyPSP()));
        uint256 aliceProj = staker1.rolledEntitlement(alice);
        uint256 bobProj = staker1.rolledEntitlement(bob);
        assertEq(aliceProj, Math.mulDiv(staker1.stakedTotalOf(alice), projected, rollPsp), "principal pro-rata");
        assertEq(bobProj, Math.mulDiv(staker1.stakedTotalOf(bob), projected, rollPsp));
        assertEq(staker1.rolledEntitlement(rando), 0);

        // bob adds a fresh green deposit alongside his roll; carol enters open
        vm.startPrank(bob);
        mixETH.approve(address(c2), 20e18);
        c2.predepositGreen(20e18, new bytes32[](0));
        vm.stopPrank();
        vm.warp(c2.predepositStartTime() + SG_GREEN_SEC + 1);
        vm.startPrank(carol);
        mixETH.approve(address(c2), 10e18);
        c2.predeposit(10e18);
        vm.stopPrank();

        // the displayed IBCO total already counts the idle capital
        assertEq(c2.projectedBoot(), c2.totalPredepositMixETH() + c2.carryBonusMixETH() + projected);
        assertEq(c2.greenPoolProjected(), c2.totalGreenMixETH() + projected);

        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy(); // the sweep IS the roll

        // the sweep redeemed everything — exact pins
        assertTrue(staker1.rolledSwept());
        assertFalse(staker1.rollWindowOpen(), "launch closed the exit window");
        assertEq(staker1.rollPSP(), rollPsp, "swept == totalLocked");
        assertEq(staker1.rollMix(), projected, "projection == sweep: same R/S, same floor");
        assertEq(PSPToken(address(r1.token)).balanceOf(address(staker1)), 0, "no PSP left behind");
        assertEq(c2.rolledBootMix(), staker1.rollMix(), "no fees: swept exactly the redemption");
        assertEq(c2.greenPoolMix(), 20e18 + staker1.rollMix(), "green denom = fresh + rolled");
        assertEq(
            c2.projectedBoot(),
            c2.totalPredepositMixETH() + c2.carryBonusMixETH() + c2.rolledBootMix(),
            "projection collapses to the real boot"
        );
        assertEq(c2.greenPoolProjected(), c2.greenPoolMix());

        // per-wallet entitlements froze at the projection; whole roll accounted
        assertEq(staker1.rolledEntitlement(alice), aliceProj);
        assertEq(staker1.rolledEntitlement(bob), bobProj);
        assertApproxEqAbs(aliceProj + bobProj, staker1.rollMix(), 3, "dust: position-0 floor remainder");

        // rolled wallets claim like any depositor; shares are exact
        vm.prank(alice);
        c2.claimPredepositPSP();
        uint256 aliceShare = Math.mulDiv(c2.greenPSPSnapshot(), aliceProj, c2.greenPoolMix());
        assertEq(staker2.stakedTotalOf(alice), aliceShare, "alice: rolled-only green slice");
        assertEq(factory.survivedRounds(alice), 1, "rolled claim counts the return");
        assertTrue(c2.rolledClaimed(alice));

        vm.prank(bob);
        c2.claimPredepositPSP();
        uint256 bobShare = Math.mulDiv(c2.greenPSPSnapshot(), 20e18, c2.greenPoolMix())
            + Math.mulDiv(c2.greenPSPSnapshot(), bobProj, c2.greenPoolMix());
        assertEq(staker2.stakedTotalOf(bob), bobShare, "bob: fresh green + rolled in one NFT");
        assertEq(factory.survivedRounds(bob), 1, "bumped once for the round despite both paths");

        // the whole green segment is claimable — no orphaned PSP (dust-tolerant)
        // (the entitlement floors, ≤ 1 wei of mixETH per rider, rescale
        // through the tranche: PSP snapshot × floor / green pool, plus one
        // truncation unit per claimed term)
        uint256 floors = staker1.rollMix() - aliceProj - bobProj;
        assertLe(
            c2.greenPSPSnapshot() - staker2.stakedTotalOf(alice) - staker2.stakedTotalOf(bob),
            Math.mulDiv(c2.greenPSPSnapshot(), floors, c2.greenPoolMix()) + 3
        );
    }

    /// @dev A position mid-decay at detonation rides the roll whole: the
    ///      entitlement is principal-based, not weight-based.
    function test_DecayingPosition_RidesTheRoll() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        PSPStaker staker1 = r1.controller.staker();
        uint256 aliceId = staker1.primaryOf(alice);
        vm.prank(alice);
        staker1.requestWithdraw(aliceId);
        assertTrue(staker1.isWithdrawing(aliceId));

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        vm.warp(_windowOver(r2.controller));
        vm.prank(rando);
        r2.controller.launchPooledBuy();
        assertEq(
            staker1.rolledEntitlement(alice),
            Math.mulDiv(staker1.stakedTotalOf(alice), staker1.rollMix(), staker1.rollPSP())
        );
        vm.prank(alice);
        r2.controller.claimPredepositPSP();
        assertGt(r2.controller.staker().stakedTotalOf(alice), 0);
    }

    /// @dev Parked IBCO shares ride the roll by default; the only exit is the
    ///      owner's exitParkedShare() — open from detonation to the
    ///      successor's launch — paying mixETH (principal fee-free + accrued
    ///      fees). Position 0's fees ride the roll and compound the boot.
    function test_ParkedGenesisShare_RollsByDefault_ExitPaysOwner() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        PSPStaker staker1 = c1.staker();
        _genesisClaimer(c1, alice, 10e18); // claims → survivor
        _genesisClaimer(c1, bob, 9e18); // parks → rolls by default
        _genesisClaimer(c1, carol, 7e18); // parks → exits after the freeze
        _genesisClaimer(c1, dave, 8e18); // parks → exits before the freeze
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();
        _feedFees(r1, 3e18);

        _killRound(r1);
        assertEq(c1.parkedShareOf(alice), 0, "a claimed share is not parked");
        assertGt(c1.parkedShareOf(bob), 0);
        assertGt(c1.parkedShareOf(carol), 0);
        assertGt(c1.parkedShareOf(dave), 0);
        assertGt(staker1.rolledEntitlement(bob), 0, "a parked share projects into the roll");
        assertEq(
            staker1.rolledEntitlement(bob),
            Math.mulDiv(c1.parkedShareOf(bob), staker1.projectedRoll(), staker1.totalLocked())
        );

        // the exit door opens at detonation: dave leaves before the freeze
        uint256 daveMix = mixETH.balanceOf(dave);
        uint256 daveShare = c1.parkedShareOf(dave);
        vm.expectEmit(true, true, false, false, address(staker1));
        emit PSPStaker.ParkedExited(dave, daveShare, 0);
        vm.prank(dave);
        c1.exitParkedShare();
        assertGt(mixETH.balanceOf(dave), daveMix, "principal + fees out in mixETH");
        assertEq(c1.parkedShareOf(dave), 0);
        assertEq(staker1.rolledEntitlement(dave), 0, "exited capital leaves the roll");

        PSPFactory.Round memory r2 = _rebirth(r1); // freeze inside _rebirth
        assertEq(staker1.survivorCount(), 1, "parked shares never flagged wallets");
        RoundController c2 = r2.controller;

        // post-freeze the old claim path is gone: roll by default, exit explicitly
        vm.prank(bob);
        vm.expectRevert(RoundController.RolledByDefault.selector);
        c1.claimPredepositPSP();
        assertEq(staker1.primaryOf(bob), 0, "no NFT minted for a parked share");

        // carol exits after the freeze; nobody can do it for her
        vm.prank(rando);
        vm.expectRevert(RoundController.ZeroShare.selector);
        c1.exitParkedShare();
        vm.prank(rando);
        uint256 carolShare = c1.parkedShareOf(carol);
        vm.expectRevert(PSPStaker.NotController.selector);
        staker1.exitParkedPSP(carol, carolShare);
        uint256 carolMix = mixETH.balanceOf(carol);
        vm.prank(carol);
        c1.exitParkedShare();
        assertGt(mixETH.balanceOf(carol), carolMix);
        assertEq(c1.parkedShareOf(carol), 0);
        vm.prank(carol);
        vm.expectRevert(RoundController.ZeroShare.selector);
        c1.exitParkedShare();

        // position 0's live accrued fees + the orphaned dust ride the sweep
        uint256 genesisFees = staker1.pendingFeesOf(0) + staker1.pendingFeesMixETH();
        assertGt(genesisFees, 0, "fees accrued on the locked positions");
        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        assertEq(c2.rolledBootMix(), staker1.rollMix() + genesisFees, "redemption + genesis fees");
        assertEq(staker1.accruedFees(0), 0);
        assertEq(staker1.pendingFeesMixETH(), 0);

        // the default riders claim on the successor; the exiter has nothing there
        vm.prank(bob);
        c2.claimPredepositPSP();
        assertGt(c2.staker().stakedTotalOf(bob), 0);
        // bob predeposited the OPEN tranche of round 1; his idle share lands
        // in round 2's GREEN tranche — one destination for every survivor
        // (ruled 2026-11-25), exact pro-rata against the green pool
        assertEq(
            c2.staker().stakedTotalOf(bob),
            Math.mulDiv(c2.greenPSPSnapshot(), staker1.rolledEntitlement(bob), c2.greenPoolMix()),
            "an open-tranche share rides into the successor's green tranche"
        );
        assertGt(c2.greenPoolMix(), c2.totalGreenMixETH(), "the rolled boot is inside the green pool");
        vm.prank(dave);
        vm.expectRevert(RoundController.ZeroAmount.selector);
        c2.claimPredepositPSP();
        // parked rollers get capital but NOT the greenlist (bob never flagged)
        assertFalse(staker1.survivor(bob));
    }

    /// @dev A position can still leave before the successor launches:
    ///      withdraw pays PSP (flat = instant), the PSP sells fee-free on
    ///      the curve, and what left is not rolled. Greenlist membership is
    ///      untouched after the freeze.
    function test_WithdrawBeforeLaunch_LeavesTheRoll() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        PSPStaker staker1 = r1.controller.staker();
        uint256 aliceId = staker1.primaryOf(alice);
        uint256 bobRoll;

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        RoundController c2 = r2.controller;

        uint256 aliceStake = staker1.stakedTotalOf(alice);
        vm.prank(alice);
        staker1.withdraw(aliceId);
        assertEq(staker1.stakedTotalOf(alice), 0);
        assertEq(PSPToken(address(r1.token)).balanceOf(alice), aliceStake);
        assertEq(staker1.rolledEntitlement(alice), 0, "withdrawn capital is not rolled");
        assertTrue(staker1.survivor(alice), "post-freeze exit keeps the greenlist");
        assertEq(staker1.survivorCount(), 2);

        vm.prank(alice);
        PSPToken(address(r1.token)).approve(address(r1.hook), aliceStake);
        uint256 mixBefore = mixETH.balanceOf(alice);
        vm.prank(alice);
        r1.hook.redeemBacking(aliceStake);
        assertGt(mixETH.balanceOf(alice), mixBefore, "fee-free flat sell");

        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();

        // only bob's position rode the roll: he is (up to position-0 dust) the denominator
        assertApproxEqAbs(staker1.rollPSP(), staker1.stakedTotalOf(bob), 3);
        bobRoll = staker1.rolledEntitlement(bob);
        assertApproxEqAbs(bobRoll, staker1.rollMix(), 3, "sole roller gets the whole redemption");
        assertEq(c2.rolledBootMix(), staker1.rollMix() + 0);
        vm.prank(alice);
        vm.expectRevert(RoundController.ZeroAmount.selector);
        c2.claimPredepositPSP();
    }

    /// @dev After the successor launches the roll train has left: withdraw,
    ///      withdrawFor and exitParkedShare all close; NFT husks keep their
    ///      fees claimable, their entitlement stays with the wallet that held
    ///      the stake at the sweep, and swept wallets claim on the successor.
    function test_RollTrainLeft_PostSweep() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        PSPStaker staker1 = c1.staker();
        _genesisClaimer(c1, alice, 10e18);
        _genesisClaimer(c1, carol, 10e18);
        _genesisClaimer(c1, dave, 10e18); // parks
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();
        vm.prank(carol);
        c1.claimPredepositPSP();
        _feedFees(r1, 2e18);

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        RoundController c2 = r2.controller;
        uint256 aliceId = staker1.primaryOf(alice);
        uint256 carolId = staker1.primaryOf(carol);

        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy(); // the sweep
        assertTrue(staker1.rolledSwept());
        assertFalse(staker1.rollWindowOpen());

        // every exit is closed
        vm.prank(carol);
        vm.expectRevert(PSPStaker.RolledAway.selector);
        staker1.withdraw(carolId);
        vm.prank(alice);
        vm.expectRevert(PSPStaker.RolledAway.selector);
        staker1.withdrawFor(aliceId);
        vm.prank(dave);
        vm.expectRevert(RoundController.RollWindowClosed.selector);
        c1.exitParkedShare();
        vm.prank(dave);
        vm.expectRevert(RoundController.RolledByDefault.selector);
        c1.claimPredepositPSP();
        vm.prank(rando);
        vm.expectRevert(PSPStaker.NotRollSuccessor.selector);
        staker1.sweepRolledMix();
        vm.prank(address(c2));
        vm.expectRevert(PSPStaker.RollWindowClosed.selector);
        staker1.sweepRolledMix();

        // the entitlement stays with the wallet that held the stake at the
        // sweep: a post-sweep husk transfer carries fees only (A-F1 fix —
        // otherwise a seller who claimed could hand the same capital to a buyer)
        uint256 carolEnt = staker1.rolledEntitlement(carol);
        assertGt(carolEnt, 0);
        vm.prank(carol);
        staker1.transferFrom(carol, rando, carolId);
        assertEq(staker1.rolledEntitlement(rando), 0, "husk buyer inherits no rolled claim");
        assertEq(staker1.rolledEntitlement(carol), carolEnt, "the credit stays with the staker");

        // husks keep their fees
        uint256 aliceMix = mixETH.balanceOf(alice);
        vm.prank(alice);
        staker1.claimFees(aliceId);
        assertGt(mixETH.balanceOf(alice), aliceMix, "NFT fees still claimable after the sweep");

        // swept wallets claim on the successor; the husk buyer does not
        vm.prank(alice);
        c2.claimPredepositPSP();
        assertGt(c2.staker().stakedTotalOf(alice), 0);
        vm.prank(rando);
        vm.expectRevert(RoundController.ZeroAmount.selector);
        c2.claimPredepositPSP();
        vm.prank(carol);
        c2.claimPredepositPSP();
        assertGt(c2.staker().stakedTotalOf(carol), 0, "the staker keeps the rolled claim");
    }

    /// @dev Round 1 (no previous staker) reports zero roll and its launch
    ///      never touches the roll machinery; the projections reduce to the
    ///      plain boot.
    function test_GenesisRound_NoRollMachinery() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        assertEq(address(c1.PREV_STAKER()), address(0), "genesis has no prev staker");
        _genesisClaimer(c1, alice, 10e18);
        assertEq(c1.projectedBoot(), c1.totalPredepositMixETH() + c1.carryBonusMixETH());
        assertEq(c1.greenPoolProjected(), c1.greenPoolMix());
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        assertEq(c1.rolledBootMix(), 0);
        assertEq(c1.projectedBoot(), c1.totalPredepositMixETH() + c1.carryBonusMixETH());
        vm.prank(alice);
        c1.claimPredepositPSP();
        assertGt(c1.staker().stakedTotalOf(alice), 0);
    }
}

contract SurvivorAutoRollThrough is SurvivorGreenlistBase {
    /// @dev Capital rolled 1→2 but never claimed on round 2 rides the 2→3
    ///      roll by default instead of stranding in round 2's genesis lock.
    ///      Doing nothing consumes no flag; the round-3 claim consumes the
    ///      entitlement exactly once. The wallet keeps compounding capital but
    ///      (never having held a round-2 NFT) is not on round 3's greenlist.
    function test_RollThrough_UnclaimedEntitlement_Compounds() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        _genesisClaimer(c1, alice, 10e18);
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();
        PSPStaker staker1 = c1.staker();

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        RoundController c2 = r2.controller;

        // round 2 runs on rolled boot alone; alice never deposits, never claims
        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        assertEq(c2.rolledBootMix(), staker1.rollMix());
        assertGt(c2.parkedShareOf(alice), 0, "her round-2 entitlement parks in the genesis lock");
        assertFalse(c2.rolledClaimed(alice), "doing nothing consumes nothing");

        _killRound(r2);
        PSPFactory.Round memory r3 = _rebirth(r2);
        RoundController c3 = r3.controller;
        PSPStaker staker2 = c2.staker();
        assertFalse(staker2.survivor(alice), "no round-2 NFT: not greenlisted for round 3");
        assertGt(staker2.rolledEntitlement(alice), 0, "the roll-through projects from the parked share");

        // the roll-THROUGH: her unclaimed round-2 entitlement rides the 2→3 sweep
        vm.warp(_windowOver(c3));
        vm.prank(rando);
        c3.launchPooledBuy();
        assertTrue(staker2.rolledSwept());
        uint256 y = staker2.rolledEntitlement(alice);
        assertGt(y, 0, "entitlement rolled through, not stranded");
        assertApproxEqAbs(y, staker2.rollMix(), 3, "sole rider: the whole redemption");
        assertEq(c3.rolledBootMix(), staker2.rollMix(), "round 3 swept the roll-through");

        vm.prank(alice);
        c3.claimPredepositPSP();
        assertGt(c3.staker().stakedTotalOf(alice), 0, "compounded into a round-3 position");
        assertEq(factory.survivedRounds(alice), 1, "first bump lands on the round-3 claim");
        assertTrue(c3.rolledClaimed(alice), "entitlement consumed exactly once");
        vm.prank(alice);
        vm.expectRevert(RoundController.PredepositClosed.selector); // claimed, nothing rolled
        c3.claimPredepositPSP();
    }
}
