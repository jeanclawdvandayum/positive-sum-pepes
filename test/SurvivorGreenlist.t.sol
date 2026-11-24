// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SineV3Math} from "../src/SineV3Math.sol";
import {SineV3TestData as SineV3Data} from "./helpers/SineV3TestData.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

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

/// @title SurvivorAutoRoll — rules v4 auto-roll + the IBCO change-of-mind window
contract SurvivorAutoRoll is SurvivorGreenlistBase {
    /// @dev Round 1 with alice and bob in claimed, staked positions.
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

    /// @dev The full auto-roll chain: positions rolled post-freeze ride the
    ///      successor's green tranche; exact pro-rata; survived ledger counts
    ///      the return on claim.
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

        // a keeper rolls BOTH positions (permissionless)
        vm.prank(rando);
        staker1.rollPositions(_ids2(aliceId, bobId));
        uint256 aliceRoll = staker1.rolledMix(alice);
        uint256 bobRoll = staker1.rolledMix(bob);
        assertGt(aliceRoll, 0);
        assertEq(staker1.rolledMixTotal(), aliceRoll + bobRoll);
        // NFT husks survive unstaked
        assertEq(staker1.ownerOf(aliceId), alice);
        (uint256 aliceAmt,,,,) = staker1.positions(aliceId);
        assertEq(aliceAmt, 0);
        assertEq(staker1.rollSuccessor(), address(c2), "birth designated the sweeper");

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
        assertEq(staker1.rolledMixTotal(), aliceRoll + bobRoll, "rolled escrow totals");

        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        assertEq(c2.rolledBootMix(), aliceRoll + bobRoll, "swept exactly the escrow");
        assertEq(c2.greenPoolMix(), 20e18 + aliceRoll + bobRoll, "green denom = fresh + rolled");

        // rolled wallets claim like any depositor; shares are exact
        vm.prank(alice);
        c2.claimPredepositPSP();
        uint256 aliceShare = c2.greenPSPSnapshot() * aliceRoll / c2.greenPoolMix();
        assertEq(staker2.stakedTotalOf(alice), aliceShare, "alice: rolled-only green slice");
        assertEq(factory.survivedRounds(alice), 1, "rolled claim counts the return");

        vm.prank(bob);
        c2.claimPredepositPSP();
        uint256 bobShare = c2.greenPSPSnapshot() * 20e18 / c2.greenPoolMix()
            + c2.greenPSPSnapshot() * bobRoll / c2.greenPoolMix();
        assertEq(staker2.stakedTotalOf(bob), bobShare, "bob: fresh green + rolled in one NFT");
        assertEq(factory.survivedRounds(bob), 1, "bumped once for the round despite both paths");

        // the whole green segment is claimable — no orphaned PSP (dust-tolerant:
        // two floors can sum one wei under the snapshot)
        assertApproxEqAbs(staker2.stakedTotalOf(alice) + staker2.stakedTotalOf(bob), c2.greenPSPSnapshot(), 2);
    }

    /// @dev Parked IBCO shares roll too — permissionlessly for anyone's
    ///      beneficiary, or by the wallet's own post-freeze claim.
    function test_ParkedGenesisShare_Rolls_PostFreeze() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        _genesisClaimer(c1, alice, 10e18); // claims → survivor
        _genesisClaimer(c1, bob, 9e18); // parks → claims later
        _genesisClaimer(c1, dave, 8e18); // parks → self-claims post-freeze
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1); // freeze inside _rebirth
        assertEq(c1.staker().survivorCount(), 1, "parked shares never flagged wallets");
        RoundController c2 = r2.controller;

        // keeper rolls bob's parked share; dave self-claims and routes to roll
        vm.prank(rando);
        c1.rollGenesisShare(bob);
        assertGt(c1.staker().rolledMix(bob), 0, "bob's share escrowed");
        vm.prank(dave);
        c1.claimPredepositPSP();
        assertGt(c1.staker().rolledMix(dave), 0, "post-freeze self-claim rolled");
        assertEq(c1.staker().primaryOf(dave), 0, "no NFT minted on the roll path");

        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        vm.prank(bob);
        c2.claimPredepositPSP();
        vm.prank(dave);
        c2.claimPredepositPSP();
        assertGt(c2.staker().stakedTotalOf(bob), 0);
        assertGt(c2.staker().stakedTotalOf(dave), 0);
        // parked rollers get capital but NOT the greenlist (bob never flagged)
        assertFalse(c1.staker().survivor(bob));
    }

    /// @dev The roll pays the OWNER's escrow — a stranger rolling your
    ///      position can never touch the value.
    function test_RollPaysOwner_NeverCaller() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        PSPStaker staker1 = r1.controller.staker();
        uint256 aliceId = staker1.primaryOf(alice);
        uint256 randoMixBefore = mixETH.balanceOf(rando);

        _killRound(r1);
        _rebirth(r1);
        vm.prank(rando);
        staker1.rollPositions(_ids(aliceId));
        assertEq(staker1.rolledMix(rando), 0, "caller escrows nothing");
        assertGt(staker1.rolledMix(alice), 0, "owner escrows everything");
        assertEq(mixETH.balanceOf(rando), randoMixBefore, "no leak to the caller");
    }

    /// @dev Rolled capital can bail before the successor launches.
    function test_Unroll_Refunds_BeforeLaunch() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        PSPStaker staker1 = r1.controller.staker();
        uint256 aliceId = staker1.primaryOf(alice);

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        vm.prank(rando);
        staker1.rollPositions(_ids(aliceId));
        uint256 escrow = staker1.rolledMix(alice);
        uint256 mixBefore = mixETH.balanceOf(alice);
        vm.warp(r2.controller.predepositStartTime() + SG_GREEN_SEC + 1);
        vm.startPrank(carol);
        mixETH.approve(address(r2.controller), 5e18);
        r2.controller.predeposit(5e18);
        vm.stopPrank();

        vm.prank(alice);
        staker1.unroll();
        assertEq(mixETH.balanceOf(alice), mixBefore + escrow, "full escrow back");
        assertEq(staker1.rolledMix(alice), 0);
        assertEq(staker1.rolledMixTotal(), 0);

        vm.warp(_windowOver(r2.controller));
        vm.prank(rando);
        r2.controller.launchPooledBuy();
        assertEq(r2.controller.rolledBootMix(), 0, "nothing swept");
        vm.prank(alice);
        vm.expectRevert(RoundController.ZeroAmount.selector);
        r2.controller.claimPredepositPSP();
    }

    /// @dev The IBCO change-of-mind window: every depositor, green or open,
    ///      withdraws in full before launch; caps key off current balances;
    ///      the launch tx is the hard cutoff.
    function test_WithdrawPredeposit_WindowAndCaps() public {
        PSPFactory.Round memory r1 = _genesisWithPositions();
        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        RoundController c2 = r2.controller;

        // green withdrawal: cap breathing room
        vm.startPrank(alice);
        mixETH.approve(address(c2), type(uint256).max);
        c2.predepositGreen(250e18, new bytes32[](0));
        vm.expectRevert(RoundController.GreenCapExceeded.selector);
        c2.predepositGreen(1, new bytes32[](0));
        uint256 mixBefore = mixETH.balanceOf(alice);
        c2.withdrawPredeposit(100e18);
        assertEq(mixETH.balanceOf(alice), mixBefore + 100e18, "green withdraw refunds");
        c2.predepositGreen(100e18, new bytes32[](0)); // re-entry to exactly the cap
        vm.expectRevert(RoundController.GreenCapExceeded.selector);
        c2.predepositGreen(1, new bytes32[](0));
        vm.stopPrank();

        // bob greens during phase 0 for the mixed-withdrawal check below
        vm.startPrank(bob);
        mixETH.approve(address(c2), type(uint256).max);
        c2.predepositGreen(4e18, new bytes32[](0));
        vm.stopPrank();

        // open withdrawal + full-zero accounting
        vm.warp(c2.predepositStartTime() + SG_GREEN_SEC + 1);
        vm.startPrank(carol);
        mixETH.approve(address(c2), 10e18);
        c2.predeposit(10e18);
        c2.withdrawPredeposit(4e18);
        (uint256 carolMix,,) = c2.predeposits(carol);
        assertEq(carolMix, 6e18);
        c2.withdrawPredeposit(6e18);
        assertGt(c2.totalPredepositMixETH(), 0, "round still funded");
        vm.expectRevert(RoundController.ExceedsDeposit.selector);
        c2.withdrawPredeposit(1);
        vm.stopPrank();
        assertEq(c2.totalPredepositMixETH(), 254e18, "totals net of withdrawals");

        // mixed wallet: green burned first — bob topped up 5e18 open above,
        // now withdraws 6e18 (4 green + 2 open)
        vm.startPrank(bob);
        c2.predeposit(5e18);
        c2.withdrawPredeposit(6e18);
        vm.stopPrank();
        (uint256 mix, uint256 green,) = c2.predeposits(bob);
        assertEq(mix, 3e18);
        assertEq(green, 0, "green leg drained first");

        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        vm.prank(alice);
        vm.expectRevert(RoundController.PredepositClosed.selector);
        c2.withdrawPredeposit(1);
    }

    /// @dev After the successor launches, the roll train has left: no new
    ///      rolls, no unrolls — but the graveyard keeps its promises
    ///      (indefinite withdrawal) and swept wallets claim on the successor.
    function test_RollTrainLeft_PostSweep() public {
        PSPFactory.Round memory r1 = _genesis();
        RoundController c1 = r1.controller;
        _genesisClaimer(c1, alice, 10e18);
        _genesisClaimer(c1, carol, 10e18);
        vm.warp(c1.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(c1);
        vm.prank(alice);
        c1.claimPredepositPSP();
        vm.prank(carol);
        c1.claimPredepositPSP();

        _killRound(r1);
        PSPFactory.Round memory r2 = _rebirth(r1);
        PSPStaker staker1 = c1.staker();
        uint256 aliceId = staker1.primaryOf(alice);
        uint256 carolId = staker1.primaryOf(carol);

        // alice rolls; carol sleeps on it
        vm.prank(rando);
        staker1.rollPositions(_ids(aliceId));

        vm.warp(_windowOver(r2.controller));
        vm.prank(rando);
        r2.controller.launchPooledBuy(); // sweep flips rolledSwept

        vm.prank(rando);
        vm.expectRevert(PSPStaker.RollWindowClosed.selector);
        staker1.rollPositions(_ids(carolId));
        vm.prank(alice);
        vm.expectRevert(PSPStaker.RollWindowClosed.selector);
        staker1.unroll();

        // carol missed the train: her position is still a normal graveyard
        // position — withdrawal (and redemption) stay open forever
        vm.prank(carol);
        staker1.withdraw(carolId);
        assertGt(PSPToken(address(r1.token)).balanceOf(carol), 0);

        // alice's swept escrow claims on the successor
        vm.prank(alice);
        r2.controller.claimPredepositPSP();
        assertGt(r2.controller.staker().stakedTotalOf(alice), 0);
    }

    /// @dev Round 1 (no previous staker) reports zero rolled boot and its
    ///      launch never touches the roll machinery.
    function test_GenesisRound_NoRollMachinery() public {
        PSPFactory.Round memory r1 = _genesis();
        assertEq(address(r1.controller.PREV_STAKER()), address(0), "genesis has no prev staker");
        _genesisClaimer(r1.controller, alice, 10e18);
        vm.warp(r1.controller.predepositStartTime() + SG_OPEN_SEC);
        _launchOwner(r1.controller);
        assertEq(r1.controller.rolledBootMix(), 0);
        vm.prank(alice);
        r1.controller.claimPredepositPSP();
        assertGt(r1.controller.staker().stakedTotalOf(alice), 0);
    }
}

contract SurvivorAutoRollThrough is SurvivorGreenlistBase {
    /// @dev An entitlement rolled 1→2 but never claimed on round 2 rides the
    ///      2→3 roll instead of stranding in round 2's genesis lock once its
    ///      claim path freezes away. The wallet keeps compounding capital but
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

        vm.prank(rando);
        staker1.rollPositions(_ids(staker1.primaryOf(alice)));
        uint256 x = staker1.rolledMix(alice);

        // round 2 runs on rolled boot alone; alice never deposits, never claims
        vm.warp(_windowOver(c2));
        vm.prank(rando);
        c2.launchPooledBuy();
        assertEq(c2.rolledBootMix(), x);

        _killRound(r2);
        PSPFactory.Round memory r3 = _rebirth(r2);
        RoundController c3 = r3.controller;
        PSPStaker staker2 = c2.staker();
        assertFalse(staker2.survivor(alice), "no round-2 NFT: not greenlisted for round 3");

        // the roll-THROUGH: her unclaimed round-2 entitlement rolls to round 3
        vm.prank(rando);
        c2.rollGenesisShare(alice);
        uint256 y = staker2.rolledMix(alice);
        assertGt(y, 0, "entitlement rolled through, not stranded");
        assertTrue(c2.rolledClaimed(alice), "entitlement consumed exactly once");

        vm.warp(_windowOver(c3));
        vm.prank(rando);
        c3.launchPooledBuy();
        assertEq(c3.rolledBootMix(), y, "round 3 swept the roll-through");
        vm.prank(alice);
        c3.claimPredepositPSP();
        assertGt(c3.staker().stakedTotalOf(alice), 0, "compounded into a round-3 position");
        assertEq(factory.survivedRounds(alice), 1, "first bump lands on the round-3 claim");
    }
}
