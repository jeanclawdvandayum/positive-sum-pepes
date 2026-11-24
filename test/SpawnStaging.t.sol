// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {console2} from "forge-std/console2.sol";
import {CBase} from "./wave2/auditorC/CBase.sol";

import {HookDeployer} from "../src/HookDeployer.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPStaker} from "../src/PSPStaker.sol";
import {CurveHook} from "../src/CurveHook.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";
import {IRoundController} from "../src/interfaces/IRoundController.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title SpawnStaging — the two-stage permissionless rebirth (2026-08-30)
/// @notice finalizeCarpet now RESERVES (bounded flag-mine, deposit-free);
///         birthRound (anyone) executes deterministically. These tests pin:
///         prediction exactness, idempotent birth under front-running, the
///         guard set, carry continuity, and the gas canaries that motivated
///         the whole design: reserve bounded, birth variance-free.
contract SpawnStaging is CBase {
    // ── generic round lifecycle (CBase's helpers are round-1-fixed) ──

    function _launch(RoundController c) internal {
        _launch(c, 200e18);
    }

    /// @dev `amt` per depositor: reborn rounds open with the carry already
    ///      counted against PREDEPOSIT_CAP (500 mix), so later rounds use
    ///      smaller amounts to fit the remaining headroom.
    function _launch(RoundController c, uint256 amt) internal {
        // same live-clock conversion as CBase._launchRound1 (2026-09-01):
        // anchor in a fresh epoch BEFORE predepositing; the staging battery
        // never trades post-launch (it drives the SPLIT factory primitives),
        // so this is belt-and-suspenders timeline hygiene.
        // rules v3: warp back inside the round's window to deposit (the
        // 7-day epoch anchor then applies to launch + claims as before).
        // Genesis rounds (no greenlist members) are open-phase whole-way;
        // reborn rounds open with a GREEN window that alice+bob (previous
        // round holders, rootless) ride at 500/N each.
        vm.warp(c.predepositStartTime() + 1);
        vm.startPrank(alice);
        mixETH.approve(address(c), amt);
        if (c.GREEN_PER_WALLET() == 0) c.predeposit(amt);
        else c.predepositGreen(amt, _greenProof(alice));
        vm.stopPrank();

        vm.startPrank(bob);
        mixETH.approve(address(c), amt);
        if (c.GREEN_PER_WALLET() == 0) c.predeposit(amt);
        else c.predepositGreen(amt, _greenProof(bob));
        vm.stopPrank();

        vm.prank(address(factory));
        c.launchPooledBuy();

        vm.prank(alice);
        c.claimPredepositPSP();
        vm.prank(bob);
        c.claimPredepositPSP();
        // no terminal warp — the clock stays armed at launch + 72h
    }

    function _kill(RoundController c) internal {
        _kill(c, 200e18);
    }

    /// @dev `amt` per depositor — reborn rounds ride a carry counted against
    ///      PREDEPOSIT_CAP, so later rounds need smaller boots.
    function _kill(RoundController c, uint256 amt) internal {
        _launch(c, amt);
        // CLOCK-REDESIGN (2026-09-01): death is the clock — warp past zero.
        // The hook is halted (TradingHalted both directions) but the STAGING
        // battery deliberately drives the SPLIT factory primitives
        // (controller markDestroyed → permissionless reserveSpawn →
        // permissionless birthRound) instead of detonate()'s composed
        // one-tx birth, so the reservation stays observable between stages.
        vm.warp(CurveHook(payable(address(c.hook()))).detonationAt() + 1);
        // rules v4: detonate IS the split-compatible death now (no composed
        // birth — that died with v4); it sets flatTime + marks destroyed.
        // Then the cooldown chain: freeze at cooldown end, or every
        // reserveSpawn reverts SurvivorsNotFrozen.
        c.detonate();
        vm.warp(c.cooldownEnd());
        PSPStaker(c.stakerAddress()).freezeSurvivors();
    }

    function _reservation() internal view returns (PSPFactory.SpawnReservation memory r) {
        // two partial reads keep the via-ir frame under the stack limit
        // (the full 15-field destructure is 1 slot too deep)
        (r.fromRoundId, r.newRoundId, r.tokenSalt, r.controllerSalt, r.hookSalt, r.token, r.controller, r.hook,,,,,,,) =
            factory.reservation();
        (,,,,,,,, r.contextHash, r.greenRoot, r.greenCount, r.active, r.name, r.symbol, r.phase) =
            factory.reservation();
    }

    // ─────────────── lifecycle ───────────────

    /// Death reserves; the successor does not exist yet; anyone births it;
    /// every address matches the reservation bit-for-bit.
    function test_staged_rebirth_e2e() public {
        _kill(controller1);
        factory.reserveSpawn(1);

        PSPFactory.SpawnReservation memory r = _reservation();
        assertTrue(r.active, "reservation live");
        assertEq(uint256(r.newRoundId), 2, "newRoundId");
        assertEq(uint256(r.fromRoundId), 1, "fromRoundId");
        assertEq(factory.currentRoundId(), 1, "round 2 not yet born");
        assertEq(address(factory.getRound(2).token), address(0), "round 2 empty pre-birth");

        vm.prank(rando); // permissionless birth
        factory.birthRound();

        PSPFactory.Round memory r2 = factory.getRound(2);
        assertEq(address(r2.token), r.token, "token == prediction");
        assertEq(address(r2.controller), r.controller, "controller == prediction");
        assertEq(address(r2.hook), r.hook, "hook == prediction");
        assertEq(factory.currentRoundId(), 2, "currentRoundId advanced");
        assertFalse(_reservation().active, "reservation consumed");
        assertEq(r2.name, "Positive Sum Pepes 2");
        assertEq(r2.symbol, "PSP2");
    }

    /// Under indefinite redemption (2026-08-30) death no longer drains — the
    /// ONLY carry is mixETH actually held by the factory (donations). A
    /// donated carry reaches round 2's predeposit at birth; the dying hook's
    /// reserve stays put, waiting for its holders.
    function test_carry_flows_through_birth() public {
        uint256 donated = 7e18;
        mixETH.transfer(address(factory), donated);

        _kill(controller1);
        factory.reserveSpawn(1);

        uint256 carry = mixETH.balanceOf(address(factory));
        assertEq(carry, donated, "factory-held donation is the carry");

        vm.expectEmit(true, true, true, true, address(factory));
        emit PSPFactory.ETHCarried(1, 2, carry);
        vm.prank(rando);
        factory.birthRound();

        assertEq(mixETH.balanceOf(address(factory)), 0, "carry fully seeded");
        assertGt(mixETH.balanceOf(address(hook1)), 0, "dying hook keeps its backing");
    }

    /// staker + registry predictions (derived from the predicted controller)
    /// match what actually deployed — the full address set was computable
    /// at reserve time.
    function test_predictions_exact() public {
        _kill(controller1);
        factory.reserveSpawn(1);
        vm.prank(rando);
        factory.birthRound();

        PSPFactory.Round memory r2 = factory.getRound(2);
        bytes32 stakerSalt = keccak256(abi.encode(address(r2.controller), "psp-staker"));
        address stakerPred = factory.stakerDeployer()
            .predictStaker(
                stakerSalt, IERC20(address(r2.token)), IRoundController(address(r2.controller)), factory.descriptor()
            );
        assertEq(r2.controller.stakerAddress(), stakerPred, "staker prediction");

        bytes32 registrySalt = keccak256(abi.encode(address(r2.controller), "psp-registry"));
        address regPred = factory.controllerDeployer().predictRegistry(
            registrySalt, r2.controller.stakerAddress(), factory.REFERRAL_MIN_STAKE(), factory.referralRegistryOf(1)
        );
        assertEq(factory.referralRegistryOf(2), regPred, "registry prediction");
    }

    /// Front-running the birth with an identical pre-deploy is harmless:
    /// create2 address binding means the occupant IS the canonical token,
    /// and birth wires it instead of reverting.
    function test_birth_idempotent_when_front_run() public {
        _kill(controller1);
        factory.reserveSpawn(1);
        PSPFactory.SpawnReservation memory r = _reservation();

        // attacker pre-deploys the token at the committed salt with the
        // IDENTICAL args (only those hit the predicted address)
        vm.prank(attacker);
        factory.tokenDeployer().deployTokenAt(r.tokenSalt, "Positive Sum Pepes 2", "PSP2", address(factory));

        vm.prank(rando);
        factory.birthRound(); // must complete, not revert

        assertEq(address(factory.getRound(2).token), r.token, "same token wired");
    }

    // ─────────────── guards ───────────────

    function test_guards() public {
        // reserve on a live round
        vm.expectRevert(PSPFactory.RoundNotDestroyed.selector);
        factory.reserveSpawn(1);

        // birth with nothing reserved
        vm.expectRevert(PSPFactory.NoReservation.selector);
        factory.birthRound();

        // reserve → double reserve fenced
        _kill(controller1);
        factory.reserveSpawn(1);
        vm.expectRevert(PSPFactory.ReservationActive.selector);
        factory.reserveSpawn(1);

        // consumed reservation → birth fenced
        vm.prank(rando);
        factory.birthRound();
        vm.expectRevert(PSPFactory.NoReservation.selector);
        factory.birthRound();

        // round 2 is live now — reserve from it fenced
        vm.expectRevert(PSPFactory.RoundNotDestroyed.selector);
        factory.reserveSpawn(2);
    }

    /// Mid-flight context change (descriptor) fails CLOSED at birth;
    /// owner voids and re-reserves under the new context.
    function test_stale_context_fenced() public {
        _kill(controller1);
        factory.reserveSpawn(1);

        factory.setDescriptor(address(0xBEEF)); // owner, mid-flight

        vm.expectRevert(PSPFactory.ReservationStale.selector);
        vm.prank(rando);
        factory.birthRound();

        factory.voidReservation(); // owner escape hatch
        vm.expectRevert(PSPFactory.NoReservation.selector);
        vm.prank(rando);
        factory.birthRound();

        factory.reserveSpawn(1); // re-reserve under new descriptor
        vm.prank(rando);
        factory.birthRound(); // succeeds
        assertEq(factory.currentRoundId(), 2);
    }

    /// The composed one-tx rebirth still works for direct callers.
    function test_spawnNextRound_composed_compat() public {
        _kill(controller1); // markDestroyed included (the split stage 0)

        vm.prank(rando);
        (uint256 id, address h) = factory.spawnNextRound(1);
        assertEq(id, 2, "round id");
        assertTrue(h != address(0), "hook addr");
        assertEq(address(factory.getRound(2).hook), h);
        assertFalse(_reservation().active, "consumed");
    }

    // ─────────────── gas canaries (the point of the redesign) ───────────────

    /// reserveSpawn worst case is bounded by HOOK_SCAN_CAP; birthRound is
    /// variance-free across rounds (no mining, all create2 from committed
    /// salts).
    function test_gas_reserve_bounded_birth_flat() public {
        _kill(controller1); // launch + clock zero + markDestroyed

        // The ~0.03% tail: a draw with no flag match inside HOOK_SCAN_CAP
        // reverts cheap (no deposits exist). Production semantics = retry
        // next block with fresh entropy; mirror them here.
        uint256 gReserve;
        {
            uint256 attempts;
            while (true) {
                attempts++;
                uint256 t0 = gasleft();
                try factory.reserveSpawn(1) {
                    gReserve = t0 - gasleft();
                    break;
                } catch {
                    assertTrue(attempts < 24, "reserve never found a flag match");
                    vm.roll(block.number + 1);
                    vm.warp(block.timestamp + 13);
                }
            }
            console2.log("reserve attempts (incl. tail retries):", attempts);
        }

        uint256 gBirth1 = _measureComposedAndCheckSplitBirth();

        // round 3, fresh entropy. Rules v4 demands a real death (launch →
        // clock → detonate → freeze) before reserveSpawn — the direct
        // markDestroyed primitive no longer opens the freeze gate; a 40-mix
        // boot fits under round 2's carry. The gas properties under test
        // are birth's, not the clock's.
        RoundController c2 = factory.getRound(2).controller;
        vm.roll(block.number + 7);
        _kill(c2, 40e18);
        factory.reserveSpawn(2);

        uint256 gBirth2 = _measureComposedAndCheckSplitBirth();

        console2.log("pure reserveSpawn :", gReserve);
        console2.log("birthRound round 2:", gBirth1);
        console2.log("birthRound round 3:", gBirth2);

        assertLe(gReserve, 12_500_000, "reserve over cap");
        // Composed birth remains a measurement, not the capped-chain release
        // path. Each actual birthStep is checked against the stricter 12M cap.
        // 133k observed spread == the seedCarry path (round 2 seeded a
        // 400-mix carry, round 3 none) — structural, not mining variance
        // (birth contains zero mining by construction).
        uint256 spread = gBirth1 > gBirth2 ? gBirth1 - gBirth2 : gBirth2 - gBirth1;
        assertLt(spread, 250_000, "birth gas variance");
    }

    function _measureComposedAndCheckSplitBirth() private returns (uint256 composedGas) {
        uint256 snapshot = vm.snapshotState();
        vm.prank(rando);
        uint256 start = gasleft();
        factory.birthRound();
        composedGas = start - gasleft();
        assertTrue(vm.revertToStateAndDelete(snapshot));
        for (uint256 i; i < 3; ++i) {
            vm.prank(rando);
            start = gasleft();
            factory.birthStep{gas: 12_000_000}();
            uint256 used = start - gasleft();
            console2.log("split birth step gas:", used);
            assertLe(used, 12_000_000, "split birth over cap");
        }
        assertFalse(factory.reservationActive(), "split birth completed");
    }

    /// The reserve's flag-mine respects the caller's bound: a scan whose
    /// entropy yields no match within the bound reverts (CapExhausted from
    /// the library or MiningExhausted from the budget guard) instead of
    /// running the historical 160k-candidate lottery.
    function test_mining_bound_enforced() public {
        _kill(controller1);
        factory.reserveSpawn(1);
        PSPFactory.SpawnReservation memory r = _reservation();

        // The mined hook address must actually carry the v4 flag bits —
        // the reservation is a real flag-matched candidate.
        assertTrue(uint160(uint256(uint160(r.hook))) & 0x3FFF != 0, "hook flags nonempty");

        // A cap of 0 must revert MiningExhausted, not scan forever —
        // exercises the budget-underflow guard in HookDeployer.mineHook.
        // (hoist the view calls: expectRevert binds to the NEXT call)
        HookDeployer hd = factory.hookDeployer();
        IPoolManager pm = IPoolManager(address(poolManager));
        address reg = factory.referralRegistryOf(2);
        CurveMath.CurveConfig memory cfg = _curve();
        address cutTo = factory.deployerCutTo(); // hoisted with the rest: expectRevert binds to the NEXT call — an inline getter staticcall would eat it
        vm.expectRevert(HookDeployer.MiningExhausted.selector);
        hd.mineHook(pm, r.controller, reg, cfg, cutTo, 0);
    }
}
