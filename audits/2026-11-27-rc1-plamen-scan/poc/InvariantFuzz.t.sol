// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title InvariantFuzz — Plamen invariant campaign (Thorough mode)
/// @notice Handler-based stateful fuzz over a full round set deployed on a
///         real Uniswap v4 PoolManager: CurveHook (via zaps and raw
///         poolManager.unlock/swap), RoundController, PSPStaker,
///         PSPReferralRegistry, PSPFactory (rebirth chain).
///         Timings are compressed (10-minute windows, 60 s vest, 1-hour
///         detonation window, 1-hour cooldown) so a 25-call run can cross the
///         whole lifecycle: predeposit → launch → claim → stake → buy →
///         detonate → flat exit → freeze → rebirth → sweep.

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {IPoolManager, SwapParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";

import {PSPFactory} from "../../src/PSPFactory.sol";
import {HookDeployer} from "../../src/HookDeployer.sol";
import {ControllerDeployer} from "../../src/ControllerDeployer.sol";
import {StakerDeployer} from "../../src/StakerDeployer.sol";
import {RoundController} from "../../src/RoundController.sol";
import {PSPStaker} from "../../src/PSPStaker.sol";
import {PSPToken} from "../../src/PSPToken.sol";
import {CurveHook} from "../../src/CurveHook.sol";
import {PSPReferralRegistry} from "../../src/PSPReferralRegistry.sol";
import {CurveMath} from "../../src/libraries/CurveMath.sol";
import {SineV3Math} from "../../src/SineV3Math.sol";
import {PSPZapIn} from "../../src/PSPZapIn.sol";
import {PSPZapOut} from "../../src/PSPZapOut.sol";
import {IMixETH} from "../../src/interfaces/IMixETH.sol";

import {Greenlist} from "../helpers/Greenlist.sol";
import {SineV3TestData} from "../helpers/SineV3TestData.sol";
import {MockMixETH} from "../mocks/MockMixETH.sol";

// ═══════════════════════════════════════════════════════════════════════
//  Handler
// ═══════════════════════════════════════════════════════════════════════
contract PlamenHandler is Test {
    // ───────── deployed protocol ─────────
    IPoolManager poolManager;
    MockMixETH public mixETH;
    PSPFactory factory;
    PSPZapIn public zapIn;
    PSPZapOut public zapOut;
    Swapper swapperC;
    SineV3Math table;

    // ───────── current round ─────────
    RoundController public controller;
    PSPToken public psp;
    CurveHook public hook;
    PSPStaker public staker;
    PSPReferralRegistry public registry;
    PoolKey key;

    address[5] actors;
    bytes32[][] proofs;

    // ───────── ghost vars ─────────
    uint256 public ghostCallCount;
    uint256 public ghostBuys;
    uint256 public ghostSells;
    mapping(uint256 => uint256) public ghostGenesisLockByRound; // roundId => staker.totalLocked() right after launch
    mapping(uint256 => bool) public ghostLaunched; // roundId => launch handler succeeded
    mapping(address => uint256) public ghostMixOut; // actor => mixETH received from sells/redemptions

    // ═══════════════════════════════════════════════════════════════
    //  Deployment (mirrors test/RealV4Lifecycle.t.sol setUp, compressed timings)
    // ═══════════════════════════════════════════════════════════════
    function deploy() public {
        vm.warp(1000 * 7 days);
        poolManager = IPoolManager(address(new PoolManager(address(this))));
        mixETH = new MockMixETH();
        vm.deal(address(this), 2_000_000e18);
        mixETH.depositETH{value: 2_000_000e18}();

        table = new SineV3Math(SineV3TestData.deploy());
        factory = new PSPFactory(
            poolManager,
            IERC20(address(mixETH)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(table),
            // green window, vest (6 × 10 s epochs), detonation window, legacy wallet cap
            CurveMath.packTimingsCapped(10 minutes, 60 seconds, 1 hours, 0),
            address(this) // deployerCutTo
        );
        factory.setCooldownWindow(1 hours);
        zapIn = new PSPZapIn(IMixETH(address(mixETH)), poolManager);
        zapOut = new PSPZapOut(IMixETH(address(mixETH)), poolManager);
        swapperC = new Swapper(poolManager, IERC20(address(mixETH)));
        factory.configureSineV3(75_000_000_000_000);

        // Actors 0 and 1 are on the round-1 csv greenlist.
        for (uint256 i; i < 5; ++i) {
            actors[i] = makeAddr(string.concat("psp-actor-", vm.toString(i)));
            vm.deal(actors[i], 1000 ether);
            mixETH.transfer(actors[i], 600e18);
            vm.startPrank(actors[i]);
            mixETH.approve(address(zapIn), type(uint256).max);
            mixETH.approve(address(zapOut), type(uint256).max);
            mixETH.approve(address(swapperC), type(uint256).max);
            vm.stopPrank();
        }
        address[] memory csvAddrs = new address[](2);
        csvAddrs[0] = actors[0];
        csvAddrs[1] = actors[1];
        proofs = new bytes32[][](2);
        for (uint256 i; i < 2; ++i) proofs[i] = Greenlist.proofOf(csvAddrs, actors[i]);
        factory.setNextGreenlist(Greenlist.rootOf(csvAddrs), 2);

        PSPFactory.RoundParams memory params = PSPFactory.RoundParams({
            name: "Positive Sum Pepes",
            symbol: "PSP",
            curveConfig: CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
        });
        (uint256 roundId,) = factory.deployRound(params);
        _bind(factory.getRound(roundId));
    }

    function _bind(PSPFactory.Round memory round) internal {
        controller = round.controller;
        psp = round.token;
        hook = round.hook;
        staker = PSPStaker(controller.stakerAddress());
        registry = PSPReferralRegistry(hook.referralRegistry());
        Currency c0 = Currency.wrap(address(mixETH));
        Currency c1 = Currency.wrap(address(psp));
        if (c0 > c1) (c0, c1) = (c1, c0);
        key = PoolKey({currency0: c0, currency1: c1, fee: 0x800000, tickSpacing: 60, hooks: hook});
        // Approvals for the new round's contracts (token, staker, hook, registry).
        for (uint256 i; i < 5; ++i) {
            vm.startPrank(actors[i]);
            psp.approve(address(staker), type(uint256).max);
            psp.approve(address(hook), type(uint256).max);
            psp.approve(address(zapOut), type(uint256).max);
            psp.approve(address(swapperC), type(uint256).max);
            mixETH.approve(address(controller), type(uint256).max);
            mixETH.approve(address(registry), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _actor(uint256 i) internal view returns (address) {
        return actors[i % 5];
    }

    /// @dev mixETH size: 1 wei … 25 mixETH (log-ish buckets).
    function _mixAmt(uint256 seed) internal pure returns (uint256) {
        uint256 r = seed % 100;
        if (r < 25) return bound(seed, 1, 1e14); // dust … 0.0001
        if (r < 60) return bound(seed, 1e14, 1e18); // 0.0001 … 1
        return bound(seed, 1e18, 25e18); // 1 … 25
    }

    /// @dev Sell size: 20% full balance, 30% dust (≤1000 wei), 50% 1…60% of balance.
    function _pspAmt(uint256 seed, uint256 bal) internal pure returns (uint256) {
        if (bal == 0) return 1;
        uint256 r = seed % 10;
        if (r < 2) return bal;
        if (r < 5) return bound(seed, 1, bal < 1000 ? bal : 1000);
        return bound(seed, 1, bal * 6 / 10 + 1);
    }

    function _ownedId(address who, uint256 seed) internal view returns (uint256) {
        uint256 n = staker.balanceOf(who);
        if (n == 0) return 0;
        return staker.tokenOfOwnerByIndex(who, seed % n);
    }

    function _launchSucceeded(uint256 rid) internal {
        ghostLaunched[rid] = true;
        ghostGenesisLockByRound[rid] = staker.totalLocked();
    }

    // ═══════════════════════════════════════════════════════════════
    //  Time handlers
    // ═══════════════════════════════════════════════════════════════
    function warp(uint256 seed) public {
        ghostCallCount++;
        uint256 dt = bound(seed, 1, 7 days);
        // Keep the round alive ~70% of the time so active-trading state dominates.
        uint256 det = hook.detonationAt();
        if (hook.mode() == CurveHook.Mode.Active && det != 0 && block.timestamp + dt > det && seed % 10 < 7) {
            uint256 left = det > block.timestamp ? det - block.timestamp : 0;
            dt = left / 2;
        }
        vm.warp(block.timestamp + dt);
    }

    function warpToNextPhase(uint256 seed) public {
        ghostCallCount++;
        uint8 m = uint8(uint256(hook.mode()));
        if (m == 0) {
            uint256 start = controller.predepositStartTime();
            vm.warp(
                seed % 2 == 0
                    ? start + controller.GREEN_DURATION() + 1
                    : start + controller.GREEN_DURATION() + controller.OPEN_DURATION() + 1
            );
        } else if (m == 1) {
            vm.warp(hook.detonationAt() + 1);
        } else {
            vm.warp(controller.flatTime() + controller.cooldownDuration() + 1);
        }
    }

    // ═══════════════════════════════════════════════════════════════
    //  Predeposit handlers (RoundController)
    // ═══════════════════════════════════════════════════════════════
    function predeposit(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 amt = _mixAmt(amtSeed);
        vm.prank(a);
        try controller.predeposit(amt) {} catch {}
    }

    function predepositGreen(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        uint256 i = actorSeed % 5;
        if (i >= 2) return; // not on the csv
        address a = actors[i];
        uint256 amt = _mixAmt(amtSeed);
        vm.prank(a);
        try controller.predepositGreen(amt, proofs[i]) {} catch {}
    }

    function predepositFor(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        address b = _actor(actorSeed + 1);
        uint256 amt = _mixAmt(amtSeed);
        vm.prank(a);
        try controller.predepositFor(b, amt) {} catch {}
    }

    function withdrawPredeposit(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        (uint256 bal,,) = controller.predeposits(a);
        if (bal == 0) return;
        uint256 amt = bound(amtSeed, 1, bal);
        vm.prank(a);
        try controller.withdrawPredeposit(amt) {} catch {}
    }

    function launch() public {
        ghostCallCount++;
        uint256 rid = controller.factoryRoundId();
        vm.prank(_actor(0));
        try controller.launchPooledBuy() {
            _launchSucceeded(rid);
        } catch {}
    }

    function claimPredepositPSP(uint256 actorSeed, uint256 pepeSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        vm.startPrank(a);
        if (pepeSeed % 4 == 0) {
            try controller.claimPredepositPSPWithPepe(bound(pepeSeed, 1, 5000)) {} catch {}
        } else {
            try controller.claimPredepositPSP() {} catch {}
        }
        vm.stopPrank();
    }

    function exitParkedShare(uint256 actorSeed) public {
        ghostCallCount++;
        vm.prank(_actor(actorSeed));
        try controller.exitParkedShare() {} catch {}
    }

    function detonate(uint256 actorSeed) public {
        ghostCallCount++;
        vm.prank(_actor(actorSeed));
        try controller.detonate{gas: 5_000_000}() {} catch {}
    }

    // ═══════════════════════════════════════════════════════════════
    //  Curve handlers (zaps + raw pool swap)
    // ═══════════════════════════════════════════════════════════════
    function buyWithMix(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 tp = hook.MIN_BUY_INPUT();
        uint256 bal = mixETH.balanceOf(a);
        if (bal < tp) return;
        uint256 amt = bound(amtSeed, tp, bal > 100e18 ? 100e18 : bal);
        vm.prank(a);
        try zapIn.buyWithMix(key, amt, 1, 0) {
            ghostBuys++;
        } catch {}
    }

    function buyWithETH(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 tp = hook.MIN_BUY_INPUT();
        uint256 amt = bound(amtSeed, tp, 20e18);
        if (a.balance < amt) return;
        vm.prank(a);
        try zapIn.zapInBuy{value: amt}(key, 1, 0) {
            ghostBuys++; // 1:1 mock wrap
        } catch {}
    }

    function sellToMix(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal == 0) return;
        uint256 amt = _pspAmt(amtSeed, bal);
        if (amt > bal) amt = bal;
        uint256 before = mixETH.balanceOf(a);
        vm.prank(a);
        try zapOut.sellToMix(key, amt, 1, 0) {
            ghostMixOut[a] += mixETH.balanceOf(a) - before;
            ghostSells++;
        } catch {}
    }

    function zapOutEth(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal == 0) return;
        uint256 amt = _pspAmt(amtSeed, bal);
        if (amt > bal) amt = bal;
        uint256 ethBefore = a.balance;
        vm.prank(a);
        try zapOut.zapOut(key, amt, 1, 0) {
            ghostMixOut[a] += a.balance - ethBefore; // 1:1 mock redeem
            ghostSells++;
        } catch {}
    }

    /// @dev Raw pool swap with EMPTY hookData (unattributed trader, no router).
    function swapRaw(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        if (hook.mode() != CurveHook.Mode.Active) return;
        address a = _actor(actorSeed);
        if (seed % 2 == 0) {
            uint256 tp = hook.MIN_BUY_INPUT();
            uint256 bal = mixETH.balanceOf(a);
            if (bal < tp) return;
            uint256 amt = bound(seed, tp, bal > 5e18 ? 5e18 : bal);
            vm.prank(a);
            try swapperC.buy(key, amt, a) {
                ghostBuys++;
            } catch {}
        } else {
            uint256 bal = psp.balanceOf(a);
            if (bal == 0) return;
            uint256 amt = _pspAmt(seed, bal);
            if (amt > bal) amt = bal;
            uint256 before = mixETH.balanceOf(a);
            vm.prank(a);
            try swapperC.sell(key, amt, a) {
                ghostMixOut[a] += mixETH.balanceOf(a) - before;
                ghostSells++;
            } catch {}
        }
    }

    /// @dev Raw buy with forged 32-byte hookData naming another actor as the
    ///      trader (I-21: hookData must never create attribution).
    function swapRawForgedHookData(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        if (hook.mode() != CurveHook.Mode.Active) return;
        address a = _actor(actorSeed);
        address victim = _actor(actorSeed + 3);
        if (registry.attributed(victim)) return; // only test the un-attributed case
        uint256 tp = hook.MIN_BUY_INPUT();
        uint256 bal = mixETH.balanceOf(a);
        if (bal < tp) return;
        uint256 amt = bound(seed, tp, bal > 5e18 ? 5e18 : bal);
        swapperC.setHookData(abi.encode(victim));
        vm.prank(a);
        try swapperC.buy(key, amt, a) {} catch {}
        swapperC.setHookData("");
        assertFalse(registry.attributed(victim), "I-21: forged hookData created attribution");
    }

    function redeemBacking(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        if (hook.mode() < CurveHook.Mode.Flat) return;
        address a = _actor(actorSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal == 0) return;
        uint256 amt = _pspAmt(amtSeed, bal);
        if (amt > bal) amt = bal;
        vm.startPrank(a);
        try hook.redeemBacking(amt) returns (uint256 out) {
            ghostMixOut[a] += out;
            ghostSells++;
        } catch {}
        vm.stopPrank();
    }

    function claimPot(uint256 actorSeed) public {
        ghostCallCount++;
        vm.prank(_actor(actorSeed));
        try hook.claimPot() {} catch {}
    }

    function claimPotFor(uint256 actorSeed) public {
        ghostCallCount++;
        vm.prank(_actor(actorSeed));
        try hook.claimPotFor(_actor(actorSeed + 1)) {} catch {}
    }

    function claimDeployerCredit() public {
        ghostCallCount++;
        try hook.claimDeployerCredit() {} catch {}
    }

    // ═══════════════════════════════════════════════════════════════
    //  Staker handlers
    // ═══════════════════════════════════════════════════════════════
    function lock(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal == 0) return;
        uint256 amt = bound(amtSeed, 1, bal);
        vm.prank(a);
        try staker.lock(amt) {} catch {}
    }

    /// @dev SR-2 probe: a 1-wei stake mints a survivor.
    function lockDust(uint256 actorSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        if (psp.balanceOf(a) == 0) return;
        vm.prank(a);
        try staker.lock(1) {} catch {}
    }

    function lockWithPepe(uint256 actorSeed, uint256 amtSeed, uint256 pepeSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal == 0) return;
        uint256 amt = bound(amtSeed, 1, bal);
        vm.prank(a);
        try staker.lockWithPepe(amt, bound(pepeSeed, 1, 5000)) {} catch {}
    }

    /// @dev stakeFor probe: 25% of calls target (address(0), tokenId 0) — the
    ///      genesis virtual position (SR-1).
    function stakeFor(uint256 actorSeed, uint256 idSeed, uint256 amtSeed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal == 0) return;
        uint256 amt = bound(amtSeed, 1, bal);
        address user;
        uint256 id;
        if (idSeed % 4 == 0) {
            user = address(0);
            id = 0;
        } else {
            user = _actor(actorSeed + 1);
            id = _ownedId(user, idSeed);
            if (id == 0) return;
        }
        vm.prank(a);
        try staker.stakeFor(user, id, amt) {} catch {}
    }

    function requestWithdraw(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 id = _ownedId(a, seed);
        if (id == 0) return;
        vm.prank(a);
        try staker.requestWithdraw(id) {} catch {}
    }

    function cancelWithdraw(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 id = _ownedId(a, seed);
        if (id == 0) return;
        vm.prank(a);
        try staker.cancelWithdraw(id) {} catch {}
    }

    function withdraw(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 id = _ownedId(a, seed);
        if (id == 0) return;
        vm.prank(a);
        try staker.withdraw(id) {} catch {}
    }

    function withdrawFor(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address op = _actor(actorSeed);
        address owner = _actor(actorSeed + 1);
        uint256 id = _ownedId(owner, seed);
        if (id == 0 || op == owner) return;
        vm.prank(owner);
        staker.setApprovalForAll(op, true);
        vm.prank(op);
        try staker.withdrawFor(id) {} catch {}
    }

    function claimFees(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        uint256 id = _ownedId(a, seed);
        if (id == 0) return;
        vm.prank(a);
        try staker.claimFees(id) {} catch {}
    }

    function transferNft(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        address b = _actor(actorSeed + 2);
        uint256 id = _ownedId(a, seed);
        if (id == 0 || a == b) return;
        vm.prank(a);
        try staker.transferFrom(a, b, id) {} catch {}
    }

    function freezeSurvivors(uint256 actorSeed) public {
        ghostCallCount++;
        vm.prank(_actor(actorSeed));
        try staker.freezeSurvivors() {} catch {}
    }

    // ═══════════════════════════════════════════════════════════════
    //  Referral handlers
    // ═══════════════════════════════════════════════════════════════
    function recordReferral(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        address ref = _actor(actorSeed + 1);
        if (a == ref) return;
        uint256 id = _ownedId(ref, seed);
        if (id == 0) return;
        vm.prank(a);
        try registry.record(id) {} catch {}
    }

    function buyWithReferral(uint256 actorSeed, uint256 seed) public {
        ghostCallCount++;
        address a = _actor(actorSeed);
        address ref = _actor(actorSeed + 1);
        if (a == ref) return;
        uint256 id = _ownedId(ref, seed);
        if (id == 0) return;
        uint256 tp = hook.MIN_BUY_INPUT();
        uint256 bal = mixETH.balanceOf(a);
        if (bal < tp) return;
        uint256 amt = bound(seed, tp, bal > 5e18 ? 5e18 : bal);
        vm.prank(a);
        try registry.buyWithMix(key, amt, 1, 0, id) {
            ghostBuys++;
        } catch {}
    }

    function claimReferral(uint256 actorSeed) public {
        ghostCallCount++;
        vm.prank(_actor(actorSeed));
        try registry.claimReferralRewards() {} catch {}
    }

    // ═══════════════════════════════════════════════════════════════
    //  Factory / rebirth handler
    // ═══════════════════════════════════════════════════════════════
    /// @dev freeze → reserveSpawn → 3× birthStep → bind the successor.
    function rebirth() public {
        ghostCallCount++;
        if (hook.mode() != CurveHook.Mode.Flat) return;
        RoundController cur = controller;
        if (block.timestamp < cur.flatTime() + cur.cooldownDuration()) return;
        try staker.freezeSurvivors() {} catch {}
        try factory.reserveSpawn(factory.currentRoundId()) {} catch {}
        for (uint256 i; i < 3; ++i) {
            try factory.birthStep{gas: 20_000_000}() {} catch {}
        }
        uint256 id = factory.currentRoundId();
        if (id != cur.factoryRoundId()) _bind(factory.getRound(id));
    }

    // ═══════════════════════════════════════════════════════════════
    //  Sequence handlers
    // ═══════════════════════════════════════════════════════════════
    /// @dev One call: warp to open → launch → claim → buy → stake → warp to zero → detonate.
    function fullLifecycle(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        if (hook.mode() != CurveHook.Mode.Predeposit) return;
        address a = _actor(actorSeed);
        warpToNextPhase(1);
        uint256 rid = controller.factoryRoundId();
        vm.prank(_actor(actorSeed + 1));
        try controller.launchPooledBuy() {
            _launchSucceeded(rid);
        } catch {
            return;
        }
        claimPredepositPSP(actorSeed, 1);
        buyWithMix(actorSeed, amtSeed);
        uint256 bal = psp.balanceOf(a);
        if (bal != 0) {
            vm.prank(a);
            try staker.lock(bal / 2 + 1) {} catch {}
        }
        vm.warp(hook.detonationAt() + 1);
        vm.prank(a);
        try controller.detonate{gas: 5_000_000}() {} catch {}
    }

    /// @dev One call: predeposit → withdraw part → (if active) buy → stake.
    function partialLifecycle(uint256 actorSeed, uint256 amtSeed) public {
        ghostCallCount++;
        predeposit(actorSeed, amtSeed);
        withdrawPredeposit(actorSeed, amtSeed >> 7);
        if (hook.mode() == CurveHook.Mode.Active) {
            buyWithMix(actorSeed, amtSeed >> 3);
            lock(actorSeed, amtSeed >> 5);
        }
    }

    // ═══════════════════════════════════════════════════════════════
    //  Views for invariants
    // ═══════════════════════════════════════════════════════════════
    function actor(uint256 i) external view returns (address) {
        return actors[i % 5];
    }

    /// @return sum Σ positions[0..nextTokenId).amount (includes virtual position 0)
    /// @return sumByOwner Σ actors' stakedTotalOf
    /// @return survivors number of actors flagged survivor
    function stakerSums()
        external
        view
        returns (uint256 sum, uint256 sumByOwner, uint256 survivors, uint256 stakedActors)
    {
        uint256 n = staker.nextTokenId();
        for (uint256 id; id < n; ++id) {
            (uint256 amt,,,,) = staker.positions(id);
            sum += amt;
        }
        for (uint256 i; i < 5; ++i) {
            uint256 s = staker.stakedTotalOf(actors[i]);
            sumByOwner += s;
            if (s != 0) stakedActors++;
            if (staker.survivor(actors[i])) survivors++;
        }
    }

    /// @return sum Σ actors' predeposit mixETH, sumGreen Σ actors' green, parked Σ actors' parkedShareOf
    function depositSums() external view returns (uint256 sum, uint256 sumGreen, uint256 parked) {
        for (uint256 i; i < 5; ++i) {
            (uint256 amt, uint256 green,) = controller.predeposits(actors[i]);
            sum += amt;
            sumGreen += green;
            parked += controller.parkedShareOf(actors[i]);
        }
    }

    function referralOutstandingActors() external view returns (uint256 sum) {
        for (uint256 i; i < 5; ++i) sum += registry.claimableReferral(actors[i]);
    }

    function _ladderBps(uint256 age) internal pure returns (uint256) {
        if (age == 0) return 2500;
        if (age == 1) return 1800;
        if (age == 2) return 1400;
        if (age == 3) return 1000;
        if (age == 4) return 800;
        if (age == 5) return 700;
        if (age == 6) return 600;
        if (age == 7) return 500;
        if (age == 8) return 400;
        return 300;
    }

    /// @dev Σ over ALL seats of floor(pot·bps/denom) — the whole ladder distribution.
    function ladderTotal() external view returns (uint256 total) {
        uint256 n = hook.seatedCount();
        uint256 denom;
        for (uint256 a; a < n; ++a) denom += _ladderBps(a);
        for (uint256 i; i < n; ++i) total += hook.potBalance() * _ladderBps(i) / denom;
    }

    function sineSupplyAtReserve() external view returns (uint256) {
        (, uint256 pL,,,,,) = hook.sineV3Info();
        (uint256 boot, uint256 lam,,) = hook.sineV3();
        return table.supplyWad(hook.reserveMixETH(), boot, lam, pL);
    }
}

/// @dev Minimal unlock-caller for raw PoolManager swaps through the hook
///      (modeled on test/wave2/auditorC/CBase.sol TicketSwapper).
contract Swapper {
    IPoolManager public immutable pm;
    IERC20 public immutable mix;
    bytes public hookData;

    constructor(IPoolManager _pm, IERC20 _mix) {
        pm = _pm;
        mix = _mix;
    }

    function setHookData(bytes memory d) external {
        hookData = d;
    }

    /// @notice Caller must have approved mixETH to this contract.
    function buy(PoolKey calldata key, uint256 mixIn, address to) external returns (uint256) {
        mix.transferFrom(msg.sender, address(this), mixIn);
        return abi.decode(pm.unlock(abi.encode(key, mixIn, to, true)), (uint256));
    }

    /// @notice Caller must have approved PSP to this contract.
    function sell(PoolKey calldata key, uint256 pspIn, address to) external returns (uint256) {
        IERC20(Currency.unwrap(Currency.unwrap(key.currency0) == address(mix) ? key.currency1 : key.currency0))
            .transferFrom(msg.sender, address(this), pspIn);
        return abi.decode(pm.unlock(abi.encode(key, pspIn, to, false)), (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm), "not pm");
        (PoolKey memory key, uint256 amtIn, address to, bool isBuy) = abi.decode(data, (PoolKey, uint256, address, bool));
        bool mixIsZero = Currency.unwrap(key.currency0) == address(mix);
        Currency mixCur = mixIsZero ? key.currency0 : key.currency1;
        Currency pspCur = mixIsZero ? key.currency1 : key.currency0;

        if (isBuy) {
            pm.sync(mixCur);
            mix.transfer(address(pm), amtIn);
            pm.settle();
        } else {
            pm.sync(pspCur);
            IERC20(Currency.unwrap(pspCur)).transfer(address(pm), amtIn);
            pm.settle();
        }
        BalanceDelta d = pm.swap(
            key,
            SwapParams({
                amountSpecified: isBuy ? -int256(amtIn) : int256(amtIn),
                sqrtPriceLimitX96: mixIsZero ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1,
                zeroForOne: mixIsZero
            }),
            hookData
        );
        int256 outDelta = isBuy ? (mixIsZero ? d.amount1() : d.amount0()) : (mixIsZero ? d.amount0() : d.amount1());
        require(outDelta > 0, "no out");
        uint256 out = uint256(int256(outDelta));
        pm.take(isBuy ? pspCur : mixCur, to, out);
        return abi.encode(out);
    }
}

// ═══════════════════════════════════════════════════════════════════════
//  Invariant contract
// ═══════════════════════════════════════════════════════════════════════
contract InvariantFuzz is Test {
    PlamenHandler internal h;

    // Cross-call tracking (reset whenever the bound round changes)
    uint256 internal lastRound;
    uint256 internal lastCredit; // I-11 monotone creditPerWeight
    uint256 internal lastMode; // I-24 monotone mode
    bool internal flatSeen;
    uint256 internal potAtDeath; // I-13 frozen pot
    uint256 internal reserveAtDeath; // I-4 R/S floor
    uint256 internal supplyAtDeath;

    function setUp() public {
        h = new PlamenHandler();
        h.deploy();

        targetContract(address(h));
        bytes4[] memory sel = new bytes4[](41);
        uint256 i;
        sel[i++] = h.warp.selector;
        sel[i++] = h.warpToNextPhase.selector;
        sel[i++] = h.predeposit.selector;
        sel[i++] = h.predepositGreen.selector;
        sel[i++] = h.predepositFor.selector;
        sel[i++] = h.withdrawPredeposit.selector;
        sel[i++] = h.launch.selector;
        sel[i++] = h.claimPredepositPSP.selector;
        sel[i++] = h.exitParkedShare.selector;
        sel[i++] = h.detonate.selector;
        sel[i++] = h.buyWithMix.selector;
        sel[i++] = h.buyWithETH.selector;
        sel[i++] = h.sellToMix.selector;
        sel[i++] = h.zapOutEth.selector;
        sel[i++] = h.swapRaw.selector;
        sel[i++] = h.swapRawForgedHookData.selector;
        sel[i++] = h.redeemBacking.selector;
        sel[i++] = h.claimPot.selector;
        sel[i++] = h.claimPotFor.selector;
        sel[i++] = h.claimDeployerCredit.selector;
        sel[i++] = h.lock.selector;
        sel[i++] = h.lockDust.selector;
        sel[i++] = h.lockWithPepe.selector;
        sel[i++] = h.stakeFor.selector;
        sel[i++] = h.requestWithdraw.selector;
        sel[i++] = h.cancelWithdraw.selector;
        sel[i++] = h.withdraw.selector;
        sel[i++] = h.withdrawFor.selector;
        sel[i++] = h.claimFees.selector;
        sel[i++] = h.transferNft.selector;
        sel[i++] = h.freezeSurvivors.selector;
        sel[i++] = h.recordReferral.selector;
        sel[i++] = h.buyWithReferral.selector;
        sel[i++] = h.claimReferral.selector;
        sel[i++] = h.rebirth.selector;
        sel[i++] = h.fullLifecycle.selector;
        sel[i++] = h.partialLifecycle.selector;
        bytes4[] memory s2 = new bytes4[](i);
        for (uint256 j; j < i; ++j) s2[j] = sel[j];
        targetSelector(FuzzSelector({addr: address(h), selectors: s2}));
    }

    function _hook() internal view returns (CurveHook) {
        return h.hook();
    }

    function _staker() internal view returns (PSPStaker) {
        return h.staker();
    }

    function _ctl() internal view returns (RoundController) {
        return h.controller();
    }

    function _round() internal view returns (uint256) {
        return _ctl().factoryRoundId();
    }

    /// @dev Track I-11 (credit monotone) and I-24 (mode monotone) across calls.
    function _tick() internal {
        uint256 rid = _round();
        if (rid != lastRound) {
            lastRound = rid;
            lastCredit = 0;
            lastMode = 0;
            flatSeen = false;
        }
        uint256 credit = _staker().creditPerWeight();
        assertGe(credit, lastCredit, "I-11: creditPerWeight decreased");
        lastCredit = credit;

        uint256 m = uint256(_hook().mode());
        assertGe(m, lastMode, "I-24: mode regressed");
        lastMode = m;

        if (m >= 2 && !flatSeen) {
            flatSeen = true;
            CurveHook hk = _hook();
            potAtDeath = hk.potBalance();
            reserveAtDeath = hk.reserveMixETH();
            supplyAtDeath = hk.totalSupplyPSP();
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    //  ECONOMIC
    // ─────────────────────────────────────────────────────────────────────────

    /// INV-1 (I-1): hook mixETH balance fully covers its ledgers.
    function invariant_I1_hookBalanceCoversLedgers() public view {
        CurveHook hk = _hook();
        uint256 bal = h.mixETH().balanceOf(address(hk));
        uint256 owed =
            hk.reserveMixETH() + (hk.potBalance() - hk.potPaid()) + (hk.deployerCredit() - hk.deployerCreditPaid());
        assertGe(bal, owed, "I-1: hook balance < ledger sum (sendFees underflow)");
    }

    /// INV-2 (I-1 strict): balance == ledgers + everything the staker still owes.
    function invariant_I12_hookCoversStakerLiabilities() public view {
        CurveHook hk = _hook();
        PSPStaker st = _staker();
        if (!hk.poolInitialized()) return;
        uint256 available = h.mixETH().balanceOf(address(hk)) - hk.reserveMixETH()
            - (hk.potBalance() - hk.potPaid()) - (hk.deployerCredit() - hk.deployerCreditPaid());
        uint256 owed = st.totalFeesReceived() - st.totalFeesPaid();
        assertGe(available, owed, "I-12: hook available fees < staker unpaid credit");
    }

    /// INV-3 (I-3): totalSupplyPSP == Q(reserveMixETH) while Active.
    function invariant_I3_supplyEqualsCurveOfReserve() public view {
        CurveHook hk = _hook();
        if (!hk.sineActive() || hk.mode() != CurveHook.Mode.Active) return;
        assertEq(hk.totalSupplyPSP(), h.sineSupplyAtReserve(), "I-3: totalSupplyPSP != Q(reserve)");
    }

    /// INV-4 (I-3/I-23): PSP ERC-20 supply mirrors the hook's curve supply.
    function invariant_I3b_pspSupplyMirrorsHook() public view {
        CurveHook hk = _hook();
        if (!hk.poolInitialized()) return;
        assertEq(h.psp().totalSupply(), hk.totalSupplyPSP(), "I-3b: PSP.totalSupply != hook.totalSupplyPSP");
    }

    /// INV-5 (I-4): flat backing per PSP never drops after death (R1·S ≥ R·S1).
    function invariant_I4_flatBackingPerPspPreserved() public {
        _tick();
        if (!flatSeen) return;
        CurveHook hk = _hook();
        uint256 r = hk.reserveMixETH();
        uint256 s = hk.totalSupplyPSP();
        if (s == 0) return;
        assertGe(r * supplyAtDeath, reserveAtDeath * s, "I-4: flat backing per PSP diluted");
    }

    /// INV-6 (I-13): potPaid ≤ potBalance.
    function invariant_I13_potPaidBounded() public view {
        CurveHook hk = _hook();
        assertLe(hk.potPaid(), hk.potBalance(), "I-13: potPaid > potBalance");
    }

    /// INV-7 (I-13): pot frozen at detonation.
    function invariant_I13b_potFrozenAfterDeath() public view {
        if (!flatSeen) return;
        assertEq(_hook().potBalance(), potAtDeath, "I-13: potBalance mutated after detonation");
    }

    /// INV-8 (I-13): the whole ladder distribution fits inside the pot.
    function invariant_I13c_ladderSumsWithinPot() public view {
        assertLe(h.ladderTotal(), _hook().potBalance(), "I-13: sum ladder claims > pot");
    }

    /// INV-9 (I-15): ticketPrice == ceil(pot/1e4), min 1 wei.
    function invariant_I15_ticketPrice() public view {
        CurveHook hk = _hook();
        if (!hk.poolInitialized()) return;
        uint256 q = hk.potBalance() / 10_000;
        if (hk.potBalance() % 10_000 != 0) ++q;
        if (q == 0) q = 1;
        assertEq(hk.ticketPrice(), q, "I-15: ticketPrice != ceil(pot/1e4)");
    }

    /// INV-10 (I-14): detonationAt ≤ now + detWindow while Active.
    function invariant_I14_clockBounded() public view {
        CurveHook hk = _hook();
        if (hk.mode() != CurveHook.Mode.Active) return;
        assertLe(hk.detonationAt(), block.timestamp + hk.detWindow(), "I-14: detonationAt > now + detWindow");
    }

    /// INV-11 (I-14): no seat carries a timestamp ≥ detonationAt (no trade past zero).
    function invariant_I14b_noSeatAfterZero() public view {
        CurveHook hk = _hook();
        uint256 n = hk.seatedCount();
        if (n == 0) return;
        uint256 det = hk.detonationAt();
        for (uint256 i; i < n; ++i) {
            (,,, uint256 ts) = hk.board(i);
            assertLt(ts, det, "I-14: seat seated at/after detonation");
        }
    }

    /// INV-12 (I-11): creditPerWeight monotone non-decreasing (tracked in _tick).
    function invariant_I11_creditMonotone() public {
        _tick();
    }

    /// INV-13 (I-11/I-12): pending ≤ received and paid ≤ received.
    function invariant_I11b_feeAccumulatorsBounded() public view {
        PSPStaker st = _staker();
        assertLe(st.pendingFeesMixETH(), st.totalFeesReceived(), "I-11: pending > sum received");
        assertLe(st.totalFeesPaid(), st.totalFeesReceived(), "I-12: paid > received");
    }

    /// INV-14 (I-20): referral registry fully backed.
    function invariant_I20_referralRegistryBacked() public view {
        PSPReferralRegistry reg = h.registry();
        assertGe(
            h.mixETH().balanceOf(address(reg)),
            reg.totalReferralOutstanding(),
            "I-20: registry mixETH < outstanding referral credit"
        );
        assertEq(h.referralOutstandingActors() <= reg.totalReferralOutstanding(), true, "I-20: actor credits > total");
    }

    /// INV-15 (I-21): attribution write-once — an attributed trader never changes its referrer NFT.
    mapping(address => uint256) internal lastRefNft;

    function invariant_I21_attributionImmutable() public {
        address reg = address(h.registry());
        for (uint256 i; i < 5; ++i) {
            address a = h.actor(i);
            uint256 id = PSPReferralRegistry(reg).traderRefNftOf(a);
            if (id != 0 && lastRefNft[a] != 0) {
                assertEq(id, lastRefNft[a], "I-21: trader referrer NFT changed");
            }
            lastRefNft[a] = id;
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    //  STRUCTURAL
    // ─────────────────────────────────────────────────────────────────────────

    /// INV-16 (I-9): Σ positions.amount == totalLocked.
    function invariant_I9_positionLedgerEqualsTotalLocked() public view {
        (uint256 sum,,,) = h.stakerSums();
        assertEq(sum, _staker().totalLocked(), "I-9: sum positions.amount != totalLocked");
    }

    /// INV-17 (I-9): Σ_owner _stakedByOwner == totalLocked (actors are the only stakers).
    function invariant_I9b_ownerLedgerEqualsTotalLocked() public view {
        PSPStaker st = _staker();
        if (st.rolledSwept()) return; // roll bookkeeping closes positions lazily
        (, uint256 sumByOwner,,) = h.stakerSums();
        uint256 zeroStake = st.stakedTotalOf(address(0)); // SR-1 probe side effect
        assertEq(sumByOwner + zeroStake, st.totalLocked(), "I-9: sum _stakedByOwner != totalLocked");
    }

    /// INV-18 (I-9): staker custodies enough PSP for totalLocked.
    function invariant_I9c_stakerHoldsPspCover() public view {
        PSPStaker st = _staker();
        assertGe(h.psp().balanceOf(address(st)), st.totalLocked(), "I-9: staker PSP < totalLocked");
    }

    /// INV-19 (I-10): totalWeight ≤ totalLocked.
    function invariant_I10_weightBounded() public view {
        PSPStaker st = _staker();
        assertLe(st.totalWeight(), st.totalLocked(), "I-10: totalWeight > totalLocked");
    }

    /// INV-20 (I-16): survivorCount == Σ survivor[actor] + survivor[address(0)].
    function invariant_I16_survivorCountMatchesMap() public view {
        PSPStaker st = _staker();
        (,, uint256 survivors,) = h.stakerSums();
        uint256 zero = st.survivor(address(0)) ? 1 : 0;
        assertEq(survivors + zero, st.survivorCount(), "I-16: survivorCount != sum survivor[]");
    }

    /// INV-21 (I-16 pre-freeze): survivor[w] ⇔ stakedTotalOf[w] > 0.
    function invariant_I16b_survivorIffStaked() public view {
        PSPStaker st = _staker();
        if (st.survivorsFrozen()) return;
        for (uint256 i; i < 5; ++i) {
            address a = h.actor(i);
            assertEq(st.survivor(a), st.stakedTotalOf(a) != 0, "I-16/TF-1: survivor flag != (staked > 0)");
        }
    }

    /// INV-22 (I-24): mode monotone (tracked in _tick).
    function invariant_I24_modeMonotone() public {
        _tick();
    }

    /// INV-23 (I-5): genesis lock covers the claimable supply at launch.
    function invariant_I5_genesisLockAtLaunch() public view {
        uint256 rid = _round();
        if (!h.ghostLaunched(rid)) return;
        assertEq(h.ghostGenesisLockByRound(rid), _ctl().totalInitialPSP(), "I-5: genesis lock != totalInitialPSP");
    }

    /// INV-24 (I-6): greenPSPSnapshot + openPSPSnapshot == totalInitialPSP.
    function invariant_I6_trancheSnapshotsSum() public view {
        RoundController c = _ctl();
        if (!c.predepositClosed()) return;
        assertEq(c.greenPSPSnapshot() + c.openPSPSnapshot(), c.totalInitialPSP(), "I-6: tranche sum != initial");
    }

    /// INV-25 (I-6): Σ parked shares ≤ totalInitialPSP.
    function invariant_I6b_parkedSharesWithinSnapshot() public view {
        RoundController c = _ctl();
        if (!c.predepositClosed()) return;
        (,, uint256 parked) = h.depositSums();
        assertLe(parked, c.totalInitialPSP(), "I-6: sum parked shares > initial PSP");
    }

    /// INV-26 (I-25): sineV3.q0 == totalInitialPSP (curve materialization).
    function invariant_I25_curveMaterialization() public view {
        RoundController c = _ctl();
        CurveHook hk = _hook();
        if (!hk.poolInitialized()) return;
        (,,, uint256 q0) = hk.sineV3();
        assertEq(q0, c.totalInitialPSP(), "I-25: q0 != totalInitialPSP");
    }

    // ─────────────────────────────────────────────────────────────────────────
    //  LIFECYCLE
    // ─────────────────────────────────────────────────────────────────────────

    /// INV-27 (I-7): controller holds mixETH for every open deposit (refunds honoured).
    function invariant_I7b_controllerFundedForRefunds() public view {
        RoundController c = _ctl();
        if (c.predepositClosed()) return;
        assertGe(h.mixETH().balanceOf(address(c)), c.totalPredepositMixETH(), "I-7: controller mixETH < deposits");
    }

    /// INV-28 (I-7): total never exceeds PREDEPOSIT_CAP; green ≤ GREEN_PER_WALLET.
    function invariant_I7_capsHold() public view {
        RoundController c = _ctl();
        assertLe(c.totalPredepositMixETH(), c.PREDEPOSIT_CAP(), "I-7: PREDEPOSIT_CAP exceeded");
        for (uint256 i; i < 5; ++i) {
            address a = h.actor(i);
            (uint256 amt, uint256 green,) = c.predeposits(a);
            assertLe(green, amt, "I-7: green leg exceeds deposit");
            if (c.GREEN_PER_WALLET() != 0) {
                assertLe(green, c.GREEN_PER_WALLET(), "I-7: GREEN_PER_WALLET exceeded");
            }
        }
    }

    /// INV-29 (I-18): roll entitlements after the sweep never exceed rollMix.
    function invariant_I18_rollEntitlementsWithinRollMix() public view {
        PSPStaker st = _staker();
        if (!st.rolledSwept()) return;
        uint256 total;
        for (uint256 i; i < 5; ++i) total += st.rolledEntitlement(h.actor(i));
        assertLe(total, st.rollMix(), "I-18: sum rolledEntitlement > rollMix");
    }

    /// INV-30 (lifecycle): zaps never hold residual PSP/mixETH/ETH.
    function invariant_LC_zapsHoldNoResidual() public view {
        assertEq(h.psp().balanceOf(address(h.zapIn())), 0, "LC: zapIn holds PSP");
        assertEq(h.psp().balanceOf(address(h.zapOut())), 0, "LC: zapOut holds PSP");
        assertEq(h.mixETH().balanceOf(address(h.zapOut())), 0, "LC: zapOut holds mixETH");
        assertEq(address(h.zapOut()).balance, 0, "LC: zapOut holds ETH");
    }

    // ─────────────────────────────────────────────────────────────────────────
    //  FINDING-DERIVED  (expected to FAIL when the mapped finding is exercised)
    // ─────────────────────────────────────────────────────────────────────────

    /// INV-31 [SR-2/TF-2]: every survivor holds ≥ 1 PSP staked.
    function invariant_F_SR2_noSurvivorForDustStake() public view {
        PSPStaker st = _staker();
        for (uint256 i; i < 5; ++i) {
            address a = h.actor(i);
            if (st.survivor(a)) {
                assertGe(st.stakedTotalOf(a), 1e18, "SR-2: survivor with < 1 PSP staked (greenlist dilution)");
            }
        }
    }

    /// INV-32 [SR-1]: address(0) never holds stake / survivor status.
    function invariant_F_SR1_noZeroAddressStake() public view {
        PSPStaker st = _staker();
        assertEq(st.stakedTotalOf(address(0)), 0, "SR-1: address(0) holds staked principal");
        assertFalse(st.survivor(address(0)), "SR-1: address(0) is a survivor");
    }

    /// INV-33 [TF-1]: a self-transfer must not clear survivor status while stake remains
    /// (covered by INV-21 whenever a self-transfer happens; explicit for reporting).
    function invariant_F_TF1_selfTransferKeepsSurvivor() public view {
        PSPStaker st = _staker();
        if (st.survivorsFrozen()) return;
        for (uint256 i; i < 5; ++i) {
            address a = h.actor(i);
            assertEq(st.survivor(a), st.stakedTotalOf(a) != 0, "TF-1: survivor flag != (staked > 0)");
        }
    }

    /// INV-34 [I-9 after sweep]: totalLocked drops to 0 once the roll is swept.
    function invariant_I18b_sweepEmptiesLedger() public view {
        PSPStaker st = _staker();
        if (!st.rolledSwept()) return;
        (uint256 sum,,,) = h.stakerSums();
        assertEq(sum, 0, "I-18: positions still hold principal after the roll sweep");
        assertEq(st.totalLocked(), 0, "I-18: totalLocked != 0 after the roll sweep");
    }
}