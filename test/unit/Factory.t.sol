// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console} from "forge-std/Test.sol";
import {SineV3Math} from "../../src/SineV3Math.sol";
import {SineV3TestData as SineV3Data} from "../helpers/SineV3TestData.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";

import {PSPToken} from "../../src/PSPToken.sol";
import {RoundController} from "../../src/RoundController.sol";
import {CurveHook} from "../../src/CurveHook.sol";
import {PSPFactory} from "../../src/PSPFactory.sol";
import {HookDeployer} from "../../src/HookDeployer.sol";
import {ControllerDeployer} from "../../src/ControllerDeployer.sol";
import {Greenlist} from "../helpers/Greenlist.sol";
import {CurveMath} from "../../src/libraries/CurveMath.sol";
import {PSPStaker} from "../../src/PSPStaker.sol";
import {PSPZapIn} from "../../src/PSPZapIn.sol";
import {PSPZapOut} from "../../src/PSPZapOut.sol";
import {IMixETH} from "../../src/interfaces/IMixETH.sol";

import {MockMixETH} from "../mocks/MockMixETH.sol";
import {MockPoolManager} from "../mocks/MockPoolManager.sol";
import {StakerDeployer} from "src/StakerDeployer.sol";


/// @title FactoryTest — PSPFactory unit tests (no fork, no real V4 state)
/// @notice Covers the L-1 (carryToNextRound access), L-2 (pool-key gate) and
///         H-2 (deployment gas bound) findings. The HookMiner/factory path
///         never ran in the non-integration suite before — which is exactly
///         why a 136M-gas mining loop went unnoticed (foundry's default gas
///         limit is ~2^63).
contract FactoryTest is Test {
    MockPoolManager poolManager;
    MockMixETH mixETH;
    PSPFactory factory;

    // Round 1 (deployed in setUp)
    PSPToken pspToken;
    RoundController controller;
    CurveHook hook;

    address alice = makeAddr("alice");
    address bob = makeAddr("bob");
    address attacker = makeAddr("attacker");

    uint160 constant SQRT_RATIO_1_1 = 79228162514264337593543950336;

    function setUp() public {
        mixETH = new MockMixETH();
        mixETH.depositETH{value: 100_000e18}();
        poolManager = new MockPoolManager();
        factory = new PSPFactory(IPoolManager(address(poolManager)), IERC20(address(mixETH)), new HookDeployer(), new ControllerDeployer(), new StakerDeployer(), address(new SineV3Math(SineV3Data.deploy())), 0, address(this));

        // rules v3: the harness boots ride the round-1 GREEN window via a
        // csv greenlist of the depositors (500/N = 250 each — fits both the
        // 100-mix and 2x200-mix boots); the open phase caps wallets at 10.
        _greenCsvCommit();
        _deployRound1();
    }

    function _deployRound1() internal {
        PSPFactory.RoundParams memory params = PSPFactory.RoundParams({
            name: "Positive Sum Pepes",
            symbol: "PSP",
            curveConfig: CurveMath.singleCurve(
                0.001e18,        // P0 = 0.001 ETH
                1_000_000e18,    // inflection at 1M supply
                0.0000000046e18, // exponential rate
                0.05e18          // logarithmic rate
            )
        });

        (uint256 roundId,) = factory.deployRound(params);
        PSPFactory.Round memory round = factory.getRound(roundId);
        pspToken = round.token;
        controller = round.controller;
        hook = round.hook;
    }

    function _canonicalKey() internal view returns (PoolKey memory) {
        // Same key the factory built (sorted)
        Currency c0 = Currency.wrap(address(mixETH));
        Currency c1 = Currency.wrap(address(pspToken));
        if (c0 > c1) (c0, c1) = (c1, c0);
        return PoolKey({currency0: c0, currency1: c1, fee: 0x800000, tickSpacing: 60, hooks: hook});
    }

    // ═══════════════════════════════════════════════════════════════
    //  H-2 gas bound: full round deployment (incl. on-chain hook mining)
    //  must fit far below a mainnet block gas limit
    // ═══════════════════════════════════════════════════════════════

    function _freshFactory() internal returns (PSPFactory f) {
        f = new PSPFactory(
            IPoolManager(address(poolManager)),
            IERC20(address(mixETH)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3Data.deploy())),
            0,
            address(this)
        );
    }

    function test_Gas_ComposedContainmentAndStagedBudgets() public {
        // The release script has used reserveGenesis + three birthStep calls
        // since September 3. Mining draws remain variable; retain the original
        // 30M composed containment check, and enforce tighter per-call budgets
        // on the actual supported deployment path instead of min-of-four luck.
        // Plamen rc1 M-01: a csv genesis can no longer be reserved on top of
        // a live round, so every measured birth is a true genesis on its own
        // factory (cold deployers — the conservative draw).
        string[4] memory names = ["Alpha Round", "Bravo Round", "Charlie Round", "Delta Round"];
        for (uint256 i; i < 4; i++) {
            PSPFactory.RoundParams memory params = PSPFactory.RoundParams({
                name: names[i],
                symbol: "PSP",
                curveConfig: CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
            });
            PSPFactory composed = _freshFactory();
            uint256 gasBefore = gasleft();
            composed.deployRound(params);
            uint256 gasUsed = gasBefore - gasleft();
            console.log("composed deployRound gas used:", gasUsed);
            assertLt(gasUsed, 30_000_000, "single deployRound exceeds 30M containment");

            PSPFactory staged = _freshFactory();
            staged.reserveGenesis(params);
            uint256 expectedRound = staged.currentRoundId() + 1;
            staged.birthStep{gas: 10_000_000}();
            assertEq(staged.reservationPhase(), 2);
            staged.birthStep{gas: 10_000_000}();
            assertEq(staged.reservationPhase(), 3);
            staged.birthStep{gas: 2_000_000}();
            assertEq(staged.currentRoundId(), expectedRound);
            assertFalse(staged.reservationActive());
        }
    }

    // ═══════════════════════════════════════════════════════════════
    //  L-2: hook only serves the canonical {mixETH, PSP} pool
    // ═══════════════════════════════════════════════════════════════

    function test_L2_DecoyPoolInitializationReverts() public {
        // Decoy pair: two unrelated currencies keyed to the round's hook
        address tokenA = makeAddr("tokenA");
        address tokenB = makeAddr("tokenB");
        PoolKey memory decoy = PoolKey({
            currency0: Currency.wrap(tokenA),
            currency1: Currency.wrap(tokenB),
            fee: 0x800000,
            tickSpacing: 60,
            hooks: hook
        });

        vm.prank(attacker);
        vm.expectRevert(CurveHook.WrongPoolCurrencies.selector);
        poolManager.initialize(decoy, SQRT_RATIO_1_1);

        // Half-decoy pair: correct mixETH but wrong counterparty token
        PoolKey memory halfDecoy = PoolKey({
            currency0: Currency.wrap(address(mixETH)),
            currency1: Currency.wrap(tokenB),
            fee: 0x800000,
            tickSpacing: 60,
            hooks: hook
        });

        vm.prank(attacker);
        vm.expectRevert(CurveHook.WrongPoolCurrencies.selector);
        poolManager.initialize(halfDecoy, SQRT_RATIO_1_1);
    }

    /// 2026-09-03: the genesis pooled buy routes 10% of the boot into the
    /// hook's ladder pot; the remaining 90% seeds the curve and mints the
    /// pro-rata genesis supply.
    /// @dev Commit the harness csv greenlist (alice + bob) to the factory.
    function _greenCsvCommit() internal {
        address[] memory csv = new address[](2);
        csv[0] = alice;
        csv[1] = bob;
        factory.setNextGreenlist(Greenlist.rootOf(csv), 2);
    }

    function _greenProof(address who) internal view returns (bytes32[] memory) {
        address[] memory csv = new address[](2);
        csv[0] = alice;
        csv[1] = bob;
        return Greenlist.proofOf(csv, who);
    }

    function test_GenesisLaunch_PotFee() public {
        mixETH.depositETH{value: 200e18}();
        mixETH.transfer(alice, 100e18);
        vm.startPrank(alice); // green proofs bind to the depositor
        mixETH.approve(address(controller), 100e18);
        controller.predepositGreen(100e18, _greenProof(alice));
        vm.stopPrank();

        assertEq(hook.potBalance(), 0, "pot empty pre-launch");
        vm.prank(address(factory)); // the factory is the controller's owner
        controller.launchPooledBuy();

        // 10% of the 100-mix boot went to the ladder pot...
        assertEq(hook.potBalance(), 10e18, "genesis pot fee");
        // ...the other 90 seeds the curve reserve
        assertEq(hook.reserveMixETH(), 90e18, "curve seeded with 90%");
        // and the genesis supply is what 90 mix bought on the curve
        assertEq(
            hook.totalSupplyPSP(),
            CurveMath.computeBuyOutput(
                90e18,
                0,
                CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
            ),
            "supply = post-fee boot bought"
        );
    }

    function test_L2_CanonicalPairPassesGateBothOrderings() public {
        // Sorted order (exactly what the factory initialized in setUp —
        // re-invoking through the mock proves the gate accepts it explicitly)
        PoolKey memory key = _canonicalKey();
        vm.prank(address(factory));
        poolManager.initialize(key, SQRT_RATIO_1_1);

        // Reversed order: the gate is pair-based, not order-based
        PoolKey memory reversed = PoolKey({
            currency0: key.currency1,
            currency1: key.currency0,
            fee: 0x800000,
            tickSpacing: 60,
            hooks: hook
        });
        vm.prank(address(factory));
        poolManager.initialize(reversed, SQRT_RATIO_1_1);
    }

    function test_L2_HookAddressCarriesBeforeInitializeFlag() public view {
        assertTrue(
            uint160(address(hook)) & Hooks.BEFORE_INITIALIZE_FLAG != 0,
            "hook address must carry BEFORE_INITIALIZE_FLAG"
        );
    }

    // ═══════════════════════════════════════════════════════════════
    //  L-1 evolution: detonate births the next round automatically
    // ═══════════════════════════════════════════════════════════════

    function test_L1_CarrySpawnsNextRoundAutomatically() public {
        // Kill round 1 through the real clock flow
        mixETH.transfer(alice, 200e18);
        mixETH.transfer(bob, 200e18);

        vm.startPrank(alice);
        mixETH.approve(address(controller), 200e18);
        controller.predepositGreen(200e18, _greenProof(alice));
        vm.stopPrank();

        vm.startPrank(bob);
        mixETH.approve(address(controller), 200e18);
        controller.predepositGreen(200e18, _greenProof(bob));
        vm.stopPrank();

        vm.prank(address(factory));
        controller.launchPooledBuy();

        vm.prank(alice);
        controller.claimPredepositPSP();
        vm.prank(bob);
        controller.claimPredepositPSP();

        // CLOCK-REDESIGN: the clock armed at launch is the only death
        // authority. Strike zero and detonate — one permissionless tx.
        vm.warp(hook.detonationAt() + 1);
        vm.prank(attacker); // anyone
        controller.detonate();

        // rules v4: detonation no longer births — complete the permissionless
        // rebirth chain (freeze at cooldown end → reserve → birth).
        vm.warp(controller.cooldownEnd());
        PSPStaker(controller.stakerAddress()).freezeSurvivors();
        factory.reserveSpawn(1);
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();

        assertEq(uint8(hook.mode()), uint8(CurveHook.Mode.Flat), "round flat (hook stays Flat; redemption is indefinite)");
        assertGt(controller.flatTime(), 0, "flatTime set (locks open)");
        assertTrue(factory.getRound(1).destroyed, "round 1 flagged destroyed on the factory");

        // detonate birthed round 2 — under indefinite redemption (2026-08-30)
        // the dead hook KEEPS its backing; round 2 carries NOTHING unless the
        // factory was donated mixETH. The birth must still complete cleanly.
        assertEq(factory.currentRoundId(), 2, "round 2 spawned");
        PSPFactory.Round memory r2 = factory.getRound(2);
        uint256 carried = mixETH.balanceOf(address(r2.controller));
        assertEq(carried, 0, "no drain - no carry");
        assertGt(mixETH.balanceOf(address(hook)), 0, "dying hook keeps the backing");
        assertEq(mixETH.balanceOf(address(factory)), 0, "factory drained");
        assertFalse(r2.controller.predepositClosed(), "round 2 awaiting its own window");
        (uint256 factoryDeposit,,) = r2.controller.predeposits(address(factory));
        assertEq(
            factoryDeposit,
            carried,
            "factory recorded as depositor"
        );
        assertEq(r2.token.symbol(), "PSP2", "spawned round naming");
        assertEq(r2.token.name(), "Positive Sum Pepes 2", "spawned round naming");

        // spam is impossible: round 1 is no longer the latest round
        vm.prank(attacker);
        vm.expectRevert(PSPFactory.NotLatestRound.selector);
        factory.spawnNextRound(1);
        // round 2 exists but is not destroyed
        vm.prank(attacker);
        vm.expectRevert(PSPFactory.RoundNotDestroyed.selector);
        factory.spawnNextRound(2);
    }

    // ═══════════════════════════════════════════════════════════════
    //  I-4: markDestroyed error semantics
    // ═══════════════════════════════════════════════════════════════

    /// @dev Only the round's own controller may markDestroyed; everyone
    ///      else (including calls against nonexistent rounds) reverts with
    ///      the dedicated NotRoundController instead of the misleading
    ///      ZeroAddress.
    function test_I4_MarkDestroyedOnlyFromRoundController() public {
        address rando = makeAddr("rando");

        vm.prank(rando);
        vm.expectRevert(PSPFactory.NotRoundController.selector);
        factory.markDestroyed(1);

        // Nonexistent round: controller is address(0) != rando → same revert
        vm.prank(rando);
        vm.expectRevert(PSPFactory.NotRoundController.selector);
        factory.markDestroyed(999);

        // The round's own controller succeeds
        PSPFactory.Round memory r = factory.getRound(1);
        vm.prank(address(r.controller));
        factory.markDestroyed(1);
        assertTrue(factory.getRound(1).destroyed, "round marked destroyed");
    }

    // ═══════════════════════════════════════════════════════════════
    //  EIP-170 guard: every contract that can live on-chain must stay
    //  under the 24,576-byte runtime limit. The factory hit 41KB before
    //  the deployer-vessel split because `new X` embeds creation code;
    //  this test makes that class of regression a hard failure.
    // ═══════════════════════════════════════════════════════════════

    function test_EIP170_AllDeployablesUnderLimit() public {
        // Fresh deployers (setUp creates them inline; we want them anyway)
        HookDeployer hd = new HookDeployer();
        ControllerDeployer cd = new ControllerDeployer();

        assertLe(address(hd).code.length, 24_576, "HookDeployer over EIP-170");
        assertLe(address(cd).code.length, 24_576, "ControllerDeployer over EIP-170");
        assertLe(address(factory).code.length, 24_576, "PSPFactory over EIP-170");

        // Live children from setUp's round 1
        assertLe(address(controller).code.length, 24_576, "RoundController over EIP-170");
        assertLe(address(hook).code.length, 24_576, "CurveHook over EIP-170");
        assertLe(address(pspToken).code.length, 24_576, "PSPToken over EIP-170");

        // QoL routers
        PSPZapIn zi = new PSPZapIn(IMixETH(address(mixETH)), IPoolManager(address(poolManager)));
        PSPZapOut zo = new PSPZapOut(IMixETH(address(mixETH)), IPoolManager(address(poolManager)));
        assertLe(address(zi).code.length, 24_576, "PSPZapIn over EIP-170");
        assertLe(address(zo).code.length, 24_576, "PSPZapOut over EIP-170");
    }

    // ControllerDeployer embeds the creation code of RoundController AND
    // PSPToken, so its size tracks theirs. Fail early if headroom shrinks
    // below ~0.5KB so nobody ships an undeployable vessel by accident.
    // (Side-pot feature ate ~600B of headroom; controller itself has ~1.2KB
    // of growth left before the vessel math breaks — refactor before big adds.)
    function test_EIP170_ControllerDeployerHeadroom() public {
        ControllerDeployer cd = new ControllerDeployer();
        assertLt(
            address(cd).code.length,
            24_000,
            "ControllerDeployer headroom < ~0.5KB; shrink before adding code"
        );
    }

    function test_EIP170_StakerDeployerHeadroom() public {
        // 2026-08-23: PSPStaker's creation code moved here out of
        // RoundController's creation program (lockWithPepe growth pushed
        // the ControllerDeployer stack past budget). Same vessel rules.
        StakerDeployer sd = new StakerDeployer();
        assertLt(
            address(sd).code.length,
            24_000,
            "StakerDeployer headroom < ~0.5KB; shrink before adding code"
        );
    }

    // ═══════════════════════════════════════════════════════════════
    //  EIP-170 HEADROOM, hook side (2026-09-01): HookDeployer embeds
    //  CurveHook's creation code, so its runtime silently tracks every
    //  CurveHook feature — the CLOCK-REDESIGN clock/ladder/pot additions
    //  pushed it to 25,266B (690 over the deploy limit) while 308 tests
    //  stayed green: `forge test` does not enforce EIP-170, only a real
    //  CREATE does. The literal now lives in HookInitCode (born per
    //  vessel); BOTH must stay under 24,576 with ~500B of headroom so the
    //  next CurveHook feature fails HERE, at the size test, instead of at
    //  the next broadcast. The floor is a ratchet: bump it deliberately
    //  and document the remaining budget in this comment.
    //    current sizes (2026-09-01): HookDeployer ~1.4KB,
    //    HookInitCode ~24.0KB, CurveHook runtime 21,738B.
    // ═══════════════════════════════════════════════════════════════

    function test_EIP170_HookSideHeadroom_500B() public {
        HookDeployer hd = new HookDeployer();
        assertLt(address(hd).code.length, 24_076, "HookDeployer headroom < 500B; shrink before adding code");
        assertLt(
            address(hd.initOracle()).code.length,
            24_076,
            "HookInitCode (creation-code oracle) headroom < 500B; shrink CurveHook before adding code"
        );
        // the product itself, for completeness (also asserted in C3 sizes)
        assertLt(address(hook).code.length, 24_076, "CurveHook headroom < 500B");
    }
}
