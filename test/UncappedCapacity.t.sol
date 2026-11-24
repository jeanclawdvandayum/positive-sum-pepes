// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SineV3Math} from "src/SineV3Math.sol";
import {SineV3Data} from "src/SineV3Data.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Greenlist} from "./helpers/Greenlist.sol";
import {IPoolManager, SwapParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {CurveHook} from "../src/CurveHook.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPStaker} from "../src/PSPStaker.sol";
import {HookDeployer} from "../src/HookDeployer.sol";
import {ControllerDeployer} from "../src/ControllerDeployer.sol";
import {StakerDeployer} from "../src/StakerDeployer.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";
import {SineMath} from "../src/libraries/SineMath.sol";
import {SepoliaMixETH} from "../src/testnet/SepoliaMixETH.sol";
import {MockPoolManager} from "./mocks/MockPoolManager.sol";
import {TicketSwapper} from "./wave2/auditorC/CBase.sol";

/// @title UncappedCapacityTest
/// @notice Large boots (public deposits within the pooled cap plus the
///         factory's cap-exempt carry) keep claim and exit arithmetic valid;
///         individual V4 swaps fit their delta widths.
contract UncappedCapacityTest is Test {
    SepoliaMixETH mix;
    MockPoolManager manager;
    PSPFactory factory;
    PSPFactory.Round round;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        mix = new SepoliaMixETH();
        manager = new MockPoolManager();
        factory = _newFactory();
        factory.configureSineV3(75_000_000_000_000);
        factory.deployRound(PSPFactory.RoundParams("PSP", "PSP", CurveMath.singleCurve(
            0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)));
        round = factory.getRound(1);
    }

    /// @dev rules v3: the 500-mix public boot rides the GREEN window via a
    ///      one-entry csv greenlist (500/N = 500 for the solo member); the
    ///      public open phase is capped at 10 mixETH per wallet.
    function _newFactory() private returns (PSPFactory f) {
        f = new PSPFactory(IPoolManager(address(manager)), IERC20(address(mix)),
            new HookDeployer(), new ControllerDeployer(), new StakerDeployer(),
            address(new SineV3Math(SineV3Data.deploy())),
            CurveMath.packTimingsCapped(60, 120, 180, 0), address(this));
        address[] memory csv = new address[](1);
        csv[0] = alice;
        f.setNextGreenlist(Greenlist.rootOf(csv), 1);
    }

    function _deposit(RoundController ctl, address who, uint256 amount) private {
        mix.mint(who, amount);
        vm.startPrank(who);
        mix.approve(address(ctl), amount);
        address[] memory csv = new address[](1);
        csv[0] = alice;
        ctl.predepositGreen(amount, Greenlist.proofOf(csv, who));
        vm.stopPrank();
    }

    /// @dev Factory carry is exempt from the pooled cap — the only route to
    ///      a boot larger than 1000 mixETH of public deposits.
    function _carry(uint256 amount) private {
        mix.mint(address(factory), amount);
        vm.startPrank(address(factory));
        mix.approve(address(round.controller), amount);
        round.controller.seedCarry(amount);
        vm.stopPrank();
    }

    function _launch() private {
        skip(60);
        // the factory (the controller's owner) launches — sub-cap boots no
        // longer permission-launch once the green window alone has passed
        vm.prank(address(factory));
        round.controller.launchPooledBuy();
    }

    function _key() private view returns (PoolKey memory key) {
        Currency a = Currency.wrap(address(mix));
        Currency b = Currency.wrap(address(round.token));
        if (a > b) (a, b) = (b, a);
        return PoolKey(a, b, 0x800000, 60, IHooks(address(round.hook)));
    }

    function _expectSwapTooLarge(bool isBuy, uint256 amount) private {
        PoolKey memory key = _key();
        bool buyZeroForOne = Currency.unwrap(key.currency0) == address(mix);
        uint256 reserves = round.hook.reserveMixETH();
        uint256 supply = round.hook.totalSupplyPSP();
        vm.prank(address(manager));
        vm.expectRevert(CurveHook.SwapTooLarge.selector);
        round.hook.beforeSwap(alice, key, SwapParams(isBuy ? buyZeroForOne : !buyZeroForOne,
            -int256(amount), 0), "");
        assertEq(round.hook.reserveMixETH(), reserves);
        assertEq(round.hook.totalSupplyPSP(), supply);
    }

    function test_LargeBootLaunchClaimsAndDirectRedemption() public {
        // A large launch keeps proportional allocations and indefinite exits.
        // The boot pairs the full public cap with exempt factory carry; the
        // price-derived upper-capacity cases have their own lifecycle suite.
        _deposit(round.controller, alice, 500e18); // public leg first: carry counts
        _carry(449_500e18); // cap-exempt remainder of the 450k boot
        _launch();
        // rules v3: alice's 500-mix green boot owns buy #1's segment only
        // (the carry rides buy #2) — her principal is the green snapshot
        uint256 snapshot = round.controller.greenPSPSnapshot();
        uint256 expected = snapshot; // sole green depositor: full tranche
        vm.prank(alice);
        round.controller.claimPredepositPSP();
        PSPStaker staker = round.controller.staker();
        uint256 id = staker.primaryOf(alice);
        (uint256 principal,,,,) = staker.positions(id);
        assertEq(principal, expected);
        skip(180);
        round.controller.detonate{gas: 1_000_000}();
        vm.startPrank(alice);
        staker.withdraw(id);
        round.token.approve(address(round.hook), principal);
        uint256 paid = round.hook.redeemBacking(principal);
        vm.stopPrank();
        // rules v3: the flat payout follows PSP ownership, and the green
        // tranche owns F(450)/F(405000) of the supply (not 500/450000 of a
        // single buy) — the two-buy segmentation is exactly that
        uint256 totalPSP = round.controller.genesisPSPSnapshot();
        assertApproxEqAbs(paid, principal * 450_000e18 / totalPSP, 1);
    }

    function test_UnrepresentableDepositRollsBackBeforeItCanPoisonLaunch() public {
        _deposit(round.controller, alice, 500e18);
        uint256 oversized = type(uint256).max / 2;
        // rules v3: run in the OPEN window (the premise is capacity, not
        // phase) — the public path hits the open-phase wallet cap first,
        // before any transfer or pooled-cap arithmetic
        skip(round.controller.GREEN_DURATION() + 1);
        mix.mint(bob, oversized);
        vm.startPrank(bob);
        mix.approve(address(round.controller), oversized);
        vm.expectRevert(RoundController.WalletCapExceeded.selector);
        round.controller.predeposit(oversized);
        vm.stopPrank();
        assertEq(mix.balanceOf(bob), oversized);
        // the exempt carry path still meets the arithmetic domain guard
        vm.prank(bob);
        mix.transfer(address(factory), oversized); // reuse the funds — no second max/2 mint (supply would overflow)
        vm.startPrank(address(factory));
        mix.approve(address(round.controller), oversized);
        vm.expectRevert(RoundController.PredepositCapacityExceeded.selector);
        round.controller.seedCarry(oversized);
        vm.stopPrank();
        assertEq(mix.balanceOf(address(factory)), oversized);
        assertEq(round.controller.totalPredepositMixETH(), 500e18);
        _launch();
        assertEq(uint8(round.hook.mode()), uint8(CurveHook.Mode.Active));
    }

    function test_UnrepresentableFactoryDonationCannotBlockTheNextRound() public {
        _deposit(round.controller, alice, 500e18);
        _launch();
        skip(180);
        round.controller.detonate{gas: 1_000_000}();
        uint256 oversized = type(uint256).max / 2;
        mix.mint(address(factory), oversized);
        vm.warp(round.controller.cooldownEnd());
        PSPStaker(round.controller.stakerAddress()).freezeSurvivors();
        factory.reserveSpawn(1);
        for (uint256 i; i < 3; ++i) factory.birthStep();
        PSPFactory.Round memory next = factory.getRound(2);
        assertEq(mix.balanceOf(address(factory)), oversized);
        assertEq(next.controller.totalPredepositMixETH(), 0);
        assertEq(mix.allowance(address(factory), address(next.controller)), 0);
        // rules v3: round 2's green window (round-1 holders) passes, bob
        // seeds a public open deposit, the factory (owner) launches
        skip(next.controller.GREEN_DURATION() + 1);
        _openDeposit(next.controller, bob, 10e18);
        vm.prank(address(factory));
        next.controller.launchPooledBuy();
        assertEq(uint8(next.hook.mode()), uint8(CurveHook.Mode.Active));
    }

    function _openDeposit(RoundController ctl, address who, uint256 amount) private {
        mix.mint(who, amount);
        vm.startPrank(who);
        mix.approve(address(ctl), amount);
        ctl.predeposit(amount);
        vm.stopPrank();
    }

    function test_V4RejectsInputsBeyondSigned128Bits() public {
        _carry(450_000e18); // top of the supported band, via exempt carry
        _launch();
        uint256 oversized = uint256(uint128(type(int128).max)) + 1;
        vm.expectRevert(CurveHook.SwapTooLarge.selector);
        round.hook.getBuyOutput(oversized);
        _expectSwapTooLarge(true, oversized);
        _expectSwapTooLarge(false, oversized);
        skip(180);
        round.controller.detonate{gas: 1_000_000}();
        _expectSwapTooLarge(false, oversized);
    }

    function test_V4RejectsBuyBeyondTheWaveDomain() public {
        // An input far past the remaining-output capacity must fail before
        // it changes reserves or mints PSP. Signed delta guards also apply.
        _carry(450_000e18);
        _launch();
        PoolKey memory key = _key();
        bool buyZeroForOne = Currency.unwrap(key.currency0) == address(mix);
        uint256 reserves = round.hook.reserveMixETH();
        uint256 supply = round.hook.totalSupplyPSP();
        vm.prank(address(manager));
        vm.expectRevert(SineV3Math.SineV3Domain.selector);
        round.hook.beforeSwap(alice, key, SwapParams(buyZeroForOne, -int256(1e35), 0), "");
        assertEq(round.hook.reserveMixETH(), reserves);
        assertEq(round.hook.totalSupplyPSP(), supply);
    }

    function test_V4RejectsOversizedActiveAndFlatSellOutputs() public {
        // A sell larger than the minted supply fails in both live and flat
        // modes, with reserve and supply accounting intact.
        _useHighPriceCurve();
        _carry(450_000e18);
        _launch();
        _expectSellExceedsSupply(1e38);
        skip(180);
        round.controller.detonate{gas: 1_000_000}();
        _expectSellExceedsSupply(1e38);
    }

    function _expectSellExceedsSupply(uint256 amount) private {
        PoolKey memory key = _key();
        bool buyZeroForOne = Currency.unwrap(key.currency0) == address(mix);
        uint256 reserves = round.hook.reserveMixETH();
        uint256 supply = round.hook.totalSupplyPSP();
        vm.prank(address(manager));
        vm.expectRevert(CurveHook.SellExceedsSupply.selector);
        round.hook.beforeSwap(alice, key, SwapParams(!buyZeroForOne, -int256(amount), 0), "");
        assertEq(round.hook.reserveMixETH(), reserves);
        assertEq(round.hook.totalSupplyPSP(), supply);
    }
    function _useHighPriceCurve() private {
        factory = _newFactory();
        factory.configureSineV3(75_000_000_000_000);
        factory.deployRound(PSPFactory.RoundParams("PSP", "PSP", CurveMath.singleCurve(
            0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)));
        round = factory.getRound(1);
    }

    function test_LargeRepresentablePotRemainsClaimable() public {
        _useHighPriceCurve();
        _carry(500_000e18);
        _launch();
        TicketSwapper swapper = new TicketSwapper(IPoolManager(address(manager)), IERC20(address(mix)));
        // A one-million-mix buy earns about 200k tickets with bounded seat
        // writes and leaves a pot well above its genesis balance.
        mix.mint(alice, 1e24);
        vm.startPrank(alice);
        mix.approve(address(swapper), 1e24);
        swapper.buy(_key(), 1e24, alice, alice);
        vm.stopPrank();
        assertGt(round.hook.ticketCount(), 100_000);
        (uint256 boot, uint256 lam,,) = round.hook.sineV3();
        assertLe(round.hook.reserveMixETH(), SineV3Math(factory.sineV3Table()).maxReserve(boot, lam, 75e12));
        uint256 pot = round.hook.potBalance();
        skip(180);
        round.controller.detonate{gas: 1_000_000}();
        uint256 claim = round.hook.claimablePot(alice);
        assertApproxEqAbs(claim, pot, 10);
        uint256 before = mix.balanceOf(alice);
        vm.prank(alice);
        round.hook.claimPot();
        assertEq(mix.balanceOf(alice) - before, claim);
    }

}
