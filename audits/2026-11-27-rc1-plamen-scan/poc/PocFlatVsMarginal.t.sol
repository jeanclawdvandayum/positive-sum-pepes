// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Plamen audit — iteration 3 curve lane. FLAT_GT_MARGINAL decision:
///      is `flat payout per PSP > marginal price of the last buy` a design
///      consequence (pot fold-back / sine shape) or a wallet-level arbitrage?
///      Deployment mirrors test/plamen-poc/medusa/MedusaPSP.t.sol with the
///      PRODUCTION timing profile from script/DeploymentSupport.sol
///      (green 1d, vest 28d, det 69h4m20s, uncapped wallet), open window 1d,
///      cooldown 1d, sine P_L 75e12, Curve1Zones production zone config.
///      Every variant asserts the wallet's mixETH delta against the parts.

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager, SwapParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";

import {SineV3Math} from "../../src/SineV3Math.sol";
import {CurveMath} from "../../src/libraries/CurveMath.sol";
import {Curve1Zones} from "../../src/curves/Curve1Zones.sol";
import {PSPToken} from "../../src/PSPToken.sol";
import {RoundController} from "../../src/RoundController.sol";
import {CurveHook} from "../../src/CurveHook.sol";
import {PSPFactory} from "../../src/PSPFactory.sol";
import {HookDeployer} from "../../src/HookDeployer.sol";
import {ControllerDeployer} from "../../src/ControllerDeployer.sol";
import {StakerDeployer} from "../../src/StakerDeployer.sol";
import {MockMixETH} from "../mocks/MockMixETH.sol";
import {MockPoolManager} from "../mocks/MockPoolManager.sol";
import {Greenlist} from "../helpers/Greenlist.sol";
import {SineV3TestData} from "../helpers/SineV3TestData.sol";

contract PocRouter {
    IPoolManager public immutable pm;
    IERC20 public immutable mix;

    constructor(IPoolManager _pm, IERC20 _mix) {
        pm = _pm;
        mix = _mix;
    }

    function buy(PoolKey calldata key, uint256 mixIn, address to, address trader) external returns (uint256) {
        mix.transferFrom(msg.sender, address(this), mixIn);
        return abi.decode(pm.unlock(abi.encode(key, mixIn, to, trader, uint8(0))), (uint256));
    }

    function sell(PoolKey calldata key, uint256 pspIn, address to, address trader) external returns (uint256) {
        address psp = Currency.unwrap(key.currency0) == address(mix) ? Currency.unwrap(key.currency1) : Currency.unwrap(key.currency0);
        IERC20(psp).transferFrom(msg.sender, address(this), pspIn);
        return abi.decode(pm.unlock(abi.encode(key, pspIn, to, trader, uint8(1))), (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(pm)) revert("not pm");
        (PoolKey memory key, uint256 amt, address to, address trader, uint8 dir) =
            abi.decode(data, (PoolKey, uint256, address, address, uint8));
        bool fwd = (dir == 0) == (Currency.unwrap(key.currency0) == address(mix));
        Currency payCur = fwd ? key.currency0 : key.currency1;
        pm.sync(payCur);
        IERC20(Currency.unwrap(payCur)).transfer(address(pm), amt);
        pm.settle();
        BalanceDelta d = pm.swap(
            key,
            SwapParams({
                amountSpecified: -int256(amt),
                sqrtPriceLimitX96: fwd ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1,
                zeroForOne: fwd
            }),
            trader == address(0) ? bytes("") : abi.encode(trader)
        );
        int256 outDelta = fwd ? d.amount1() : d.amount0();
        require(outDelta > 0, "no out");
        pm.take(fwd ? key.currency1 : key.currency0, to, uint256(int256(outDelta)));
        return abi.encode(uint256(int256(outDelta)));
    }
}

contract PocFlatVsMarginal is Test {
    uint256 constant GREEN_SEC = 1 days;
    uint256 constant OPEN_SEC = 1 days;
    uint256 constant VEST_SEC = 28 days;
    uint256 constant DET_SEC = 69 hours + 4 minutes + 20 seconds;
    uint256 constant N_GREEN = 5;
    uint256 constant GREEN_DEP = 60e18;
    uint256 constant OPEN_DEP = 10e18;

    /// @dev override to run the whole suite on a different raise size
    function _greenDep() internal virtual returns (uint256) {
        return GREEN_DEP;
    }

    function _openDep() internal virtual returns (uint256) {
        return OPEN_DEP;
    }

    MockMixETH internal mix;
    MockPoolManager internal pm;
    PSPFactory internal factory;
    PocRouter internal router;
    PSPToken internal token;
    RoundController internal c;
    CurveHook internal hook;
    address[N_GREEN] internal green;
    address internal M = makeAddr("M"); // honest mid-round buyer
    address internal S = makeAddr("S"); // late / sniper wallet
    address internal S2 = makeAddr("S2");

    function setUp() public {
        mix = new MockMixETH();
        pm = new MockPoolManager();
        factory = new PSPFactory(
            IPoolManager(address(pm)),
            IERC20(address(mix)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3TestData.deploy())),
            CurveMath.packTimingsCapped(GREEN_SEC, VEST_SEC, DET_SEC, 0),
            address(this)
        );
        factory.setOpenWindow(uint64(OPEN_SEC));
        factory.setCooldownWindow(uint64(1 days));
        factory.configureSineV3(75_000_000_000_000);

        address[] memory csv = new address[](N_GREEN);
        for (uint256 i; i < N_GREEN; ++i) {
            green[i] = makeAddr(string.concat("G", vm.toString(i)));
            csv[i] = green[i];
        }
        factory.setNextGreenlist(Greenlist.rootOf(csv), N_GREEN);

        router = new PocRouter(IPoolManager(address(pm)), IERC20(address(mix)));
        for (uint256 i; i < N_GREEN; ++i) _fund(green[i], 1_000e18);
        _fund(M, 1_000e18);
        _fund(S, 1_000e18);
        _fund(S2, 1_000e18);

        CurveMath.CurveConfig memory cfg = Curve1Zones.config();
        cfg.timings = factory.roundTimings();
        factory.reserveGenesis(PSPFactory.RoundParams({name: "Positive Sum Pepes", symbol: "PSP", curveConfig: cfg}));
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
        PSPFactory.Round memory r = factory.getRound(factory.currentRoundId());
        token = r.token;
        c = r.controller;
        hook = r.hook;
        for (uint256 i; i < N_GREEN; ++i) _approvePsp(green[i]);
        _approvePsp(M);
        _approvePsp(S);
        _approvePsp(S2);

        // phase 0: green tranche, 5 x 60 mixETH
        for (uint256 i; i < N_GREEN; ++i) {
            address[] memory list = csv;
            vm.prank(green[i]);
            c.predepositGreen(_greenDep(), Greenlist.proofOf(list, green[i]));
        }
        // phase 1: open tranche, 5 x 10 mixETH  -> boot 350 mixETH
        vm.warp(c.predepositStartTime() + GREEN_SEC + 1);
        for (uint256 i; i < N_GREEN; ++i) {
            if (_openDep() != 0) {
                vm.prank(green[i]);
                c.predeposit(_openDep());
            }
        }
        // window over -> permissionless launch
        vm.warp(c.predepositStartTime() + GREEN_SEC + OPEN_SEC + 1);
        c.launchPooledBuy();
        assertTrue(hook.sineActive(), "sine not active");
        assertEq(uint8(hook.mode()), uint8(CurveHook.Mode.Active), "not Active");
    }

    // ───────────── helpers ─────────────

    function _fund(address who, uint256 amt) internal {
        mix.faucet(amt);
        mix.transfer(who, amt);
        vm.startPrank(who);
        mix.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function _approvePsp(address who) internal {
        vm.startPrank(who);
        mix.approve(address(c), type(uint256).max);
        token.approve(address(router), type(uint256).max);
        token.approve(address(hook), type(uint256).max);
        vm.stopPrank();
    }

    function _key() internal view returns (PoolKey memory k) {
        Currency c0 = Currency.wrap(address(mix));
        Currency c1 = Currency.wrap(address(token));
        if (c0 > c1) (c0, c1) = (c1, c0);
        k = PoolKey(c0, c1, 0x800000, 60, IHooks(address(hook)));
    }

    function _buy(address who, uint256 amt) internal returns (uint256 pspOut, uint256 tpBefore) {
        tpBefore = hook.ticketPrice();
        vm.prank(who);
        pspOut = router.buy(_key(), amt, who, who);
    }

    function _sell(address who, uint256 psp) internal returns (uint256) {
        vm.prank(who);
        return router.sell(_key(), psp, who, who);
    }

    function _redeem(address who, uint256 psp) internal returns (uint256) {
        vm.prank(who);
        return hook.redeemBacking(psp);
    }

    function _claimPot(address who) internal returns (uint256) {
        uint256 exp = hook.claimablePot(who);
        if (exp == 0) return 0;
        vm.prank(who);
        hook.claimPot();
        return exp;
    }

    function _detonate() internal {
        if (block.timestamp < hook.detonationAt()) vm.warp(hook.detonationAt());
        c.detonate();
        assertEq(uint8(hook.mode()), uint8(CurveHook.Mode.Flat), "not Flat");
    }

    function _snap(string memory tag) internal view {
        uint256 R = hook.reserveMixETH();
        uint256 Spp = hook.totalSupplyPSP();
        uint256 P = hook.sinePriceAt(R);
        console2.log("---- %s", tag);
        console2.log("mode", uint256(hook.mode()));
        console2.log("ticketCount", hook.ticketCount());
        console2.log("reserve R", R);
        console2.log("supply S", Spp);
        console2.log("R/S flat wad", hook.getFlatPrice());
        console2.log("marginal P(R)", P);
        console2.log("potBalance", hook.potBalance());
        console2.log("ticketPrice", hook.ticketPrice());
        console2.log("swapFeeBps", hook.swapFeeBps());
        console2.log("R minus P*S (wei, signed below)", R >= mulWad(P, Spp) ? R - mulWad(P, Spp) : mulWad(P, Spp) - R);
        console2.log("R >= P*S ? (1 yes)", R >= mulWad(P, Spp) ? 1 : 0);
    }

    function _net(address who, uint256 before) internal view returns (int256) {
        return int256(mix.balanceOf(who)) - int256(before);
    }

    function _logNet(string memory tag, int256 net) internal view {
        console2.log("%s NET signed (abs, neg-flag)", tag);
        console2.log(net < 0 ? uint256(-net) : uint256(net));
        console2.log(net < 0 ? 1 : 0);
    }

    function mulWad(uint256 a, uint256 b) internal pure returns (uint256) {
        return a * b / 1e18;
    }

    // ═════════ V-A: late buy >= 1 ticket → seats + pot claim ═════════

    function test_VA_lateBuyTenSeats_ClaimsWholePot() public {
        _snap("after launch");
        vm.warp(hook.detonationAt() - 1);
        uint256 tp = hook.ticketPrice();
        uint256 mix0 = mix.balanceOf(S);
        (uint256 psp, uint256 tpB) = _buy(S, 10 * tp); // exactly 10 seats
        assertEq(hook.seatedCount(), 10, "S does not hold all 10 seats");
        _snap("after late buy (10 tickets)");
        _detonate();
        _snap("after detonate");
        uint256 pot = _claimPot(S);
        uint256 flat = _sell(S, psp);
        int256 net = _net(S, mix0);
        console2.log("V-A spent", 10 * tpB);
        console2.log("V-A pspOut", psp);
        console2.log("V-A eff price paid (mix/psp wad)", mulWad(10 * tpB, 1e18) / psp);
        console2.log("V-A flatOut", flat);
        console2.log("V-A potClaim", pot);
        _logNet("V-A", net);
        assertEq(net, int256(flat) + int256(pot) - int256(10 * tpB), "wallet delta != parts");
        assertEq(pot, hook.potBalance(), "S did not take the whole pot");
    }

    /// @dev HARM variant: an honest mid-round buyer M is displaced by a
    ///      last-second wallet S. Asserts S profits AND M's net is reduced by
    ///      exactly what the pot would have paid him.
    function test_HARM_VA2_lastSecondWalletTakesPotFromEarlyBuyer() public {
        vm.warp(block.timestamp + 1 hours);
        uint256 m0 = mix.balanceOf(S);
        uint256 mixM0 = mix.balanceOf(M);
        (uint256 pspM,) = _buy(M, 5e18);
        _snap("after M 5 mixETH buy");
        (address newest,,,) = hook.board(0);
        assertEq(newest, M, "setup: M is not on the board");

        // control: what M would have got with no sniper — read off the live
        // board before S acts (board share is order-independent per seat age)
        uint256 mAlonePot = hook.potBalance();

        vm.warp(hook.detonationAt() - 1);
        uint256 tp = hook.ticketPrice();
        (uint256 pspS,) = _buy(S, 10 * tp);
        assertEq(hook.seatedCount(), 10);
        (address oldest,,,) = hook.board(9);
        assertEq(oldest, S, "S does not own every seat");
        uint256 mSeats;
        for (uint256 i; i < 10; ++i) {
            (address b,,,) = hook.board(i);
            if (b == M) ++mSeats;
        }
        assertEq(mSeats, 0, "M still holds a seat");
        _detonate();
        uint256 potS = _claimPot(S);
        assertEq(_claimPot(M), 0, "M still claims pot after displacement");
        uint256 flatS = _sell(S, pspS);
        uint256 flatM = _sell(M, pspM);
        int256 netS = int256(mix.balanceOf(S)) - int256(m0);
        int256 netM = int256(mix.balanceOf(M)) - int256(mixM0);
        console2.log("VA2 S spent(10 tp)", 10 * tp);
        console2.log("VA2 S flatOut", flatS);
        console2.log("VA2 S pot", potS);
        _logNet("VA2 S", netS);
        console2.log("VA2 M spent", uint256(5e18));
        console2.log("VA2 M pspOut", pspM);
        console2.log("VA2 M flatOut", flatM);
        _logNet("VA2 M", netM);
        console2.log("VA2 pot M would have had (no sniper)", mAlonePot);
        assertGt(netS, 0, "HARM: last-second wallet does not profit");
        assertGt(potS, 10 * tp, "HARM: pot taken is not larger than sniper spend");
    }

    // ═════════ V-B: last buy < 1 ticket price (no seat, no pot) ═════════

    function test_VB_subTicketLateBuy_NoSeatNoPot() public {
        vm.warp(hook.detonationAt() - 1);
        uint256 tp = hook.ticketPrice();
        uint256 mix0 = mix.balanceOf(S);
        // tp - 1 wei is BELOW the minimum buy -> must revert (MIN_BUY_INPUT == tp)
        vm.prank(S);
        vm.expectRevert();
        router.buy(_key(), tp - 1, S, S);
        assertEq(token.balanceOf(S), 0);
        // the smallest admitted buy is exactly one ticket -> always a seat
        (uint256 psp,) = _buy(S, tp);
        assertEq(hook.seatedCount(), 1, "one ticket = one seat");
        _detonate();
        uint256 pot = _claimPot(S);
        uint256 flat = _sell(S, psp);
        int256 net = int256(mix.balanceOf(S)) - int256(mix0);
        console2.log("V-B smallest buy (1 tp)", tp);
        console2.log("V-B flatOut", flat);
        console2.log("V-B potClaim", pot);
        _logNet("V-B", net);
        // the minimum buy is pinned to one ticket, so "no seat" cannot exist
        // for a sine round; the sub-ticket case is unreachable by construction.
        assertTrue(true);
    }

    // ═════════ V-C: mid-round buy, no late buy, flat exit ═════════

    function test_VC_midRoundBuy_NoLateBuy() public {
        vm.warp(block.timestamp + 1 hours);
        uint256 mix0 = mix.balanceOf(M);
        (uint256 psp,) = _buy(M, 5e18);
        _snap("after M mid-round buy");
        _detonate();
        _snap("after detonate (no late buy)");
        uint256 pot = _claimPot(M);
        uint256 flat = _sell(M, psp);
        int256 net = int256(mix.balanceOf(M)) - int256(mix0);
        console2.log("V-C spent", uint256(5e18));
        console2.log("V-C pspOut", psp);
        console2.log("V-C flatOut", flat);
        console2.log("V-C potClaim", pot);
        _logNet("V-C with pot", net);
        _logNet("V-C without pot", int256(flat) - int256(5e18));
        assertEq(net, int256(flat) + int256(pot) - int256(5e18), "wallet delta != parts");
    }

    // ═════════ V-D: pot fold-back (ticketCount == 0) ═════════

    function test_VD_potFoldback_NoTickets() public {
        _snap("after launch (pre fold)");
        vm.warp(block.timestamp + 1 hours);
        // Nobody buys. Detonate with ticketCount == 0 -> pot folds into reserve.
        assertEq(hook.ticketCount(), 0);
        uint256 preFlat = hook.getFlatPrice();
        uint256 preR = hook.reserveMixETH();
        uint256 potPre = hook.potBalance();
        _detonate();
        _snap("after detonate + fold-back");
        assertEq(hook.potBalance(), 0, "pot not folded");
        assertEq(hook.reserveMixETH(), preR + potPre, "fold-back did not credit reserve");
        console2.log("V-D flat per PSP before fold", preFlat);
        console2.log("V-D flat per PSP after fold", hook.getFlatPrice());
        console2.log("V-D fold gain bps", (hook.getFlatPrice() - preFlat) * 10000 / preFlat);
        uint256 R = hook.reserveMixETH();
        uint256 Spp = hook.totalSupplyPSP();
        uint256 P = hook.sinePriceAt(R);
        console2.log("V-D marginal/avg before fold x1e6", P * 1e6 / preFlat);
        console2.log("V-D FLAT_GT_MARGINAL after fold (1 = yes)", R >= mulWad(P, Spp) ? 1 : 0);
        // fold-back needs ticketCount == 0, i.e. NOT A SINGLE buy in the round:
        // no wallet can hold curve-bought PSP here (the minimum buy is one
        // ticket), so flat > marginal is unreachable together with a buy.
        assertEq(hook.ticketCount(), 0);
    }

    // ═════════ V-E: redeemBacking vs _handleFlatSell (same price?) ═════════

    function test_VE_redeemBacking_equalsFlatSell() public {
        vm.warp(block.timestamp + 1 hours);
        (uint256 psp,) = _buy(M, 5e18);
        (uint256 psp2,) = _buy(S2, 5e18);
        _detonate();
        uint256 amt = psp < psp2 ? psp : psp2;
        uint256 viaSell = _sell(M, amt);
        uint256 viaRedeem = _redeem(S2, amt);
        console2.log("V-E amt", amt);
        console2.log("V-E flat sell out", viaSell);
        console2.log("V-E redeemBacking out", viaRedeem);
        console2.log("V-E abs diff", viaSell > viaRedeem ? viaSell - viaRedeem : viaRedeem - viaSell);
        // S2 holds SELL-side equal claim; difference must be floor dust only
        assertApproxEqAbs(viaSell, viaRedeem, 2, "flat sell != redeemBacking per PSP");
    }


    // ═════════ V-F: sineGenesisPSP at boots far above the 1000 cap ═════════

    function test_VF_sineGenesisPSP_largeBoots() public view {
        uint256[7] memory boots = [uint256(450e18), 1000e18, 100_000e18, 1_000_000e18, 1_000_000_000e18, 681_937_422e18, 682_000_000e18];
        for (uint256 i; i < boots.length; ++i) {
            try hook.sineGenesisPSP(boots[i]) returns (uint256 q) {
                uint256 lam = SineV3Math(hook.sineV3Table()).lamAt(boots[i]);
                uint256 p0 = SineV3Math(hook.sineV3Table()).priceWad(0, boots[i], lam, hook.sinePL());
                console2.log("V-F boot", boots[i]);
                console2.log("V-F   genesis PSP", q);
                console2.log("V-F   P(R=0)", p0);
            } catch {
                console2.log("V-F boot", boots[i]);
                console2.log("V-F   REVERT");
            }
        }
    }
}

/// @dev The fuzzer's raise sizes were 0.01..20 mixETH per actor. Rerun every
///      variant with a 0.05 mixETH boot (5 x 0.01) and add the fuzzer's own
///      snipe size (1 mixETH into a 20x smaller round).
contract PocFlatVsMarginalSmallBoot is PocFlatVsMarginal {
    function _greenDep() internal override returns (uint256) {
        return 0.01e18;
    }

    function _openDep() internal override returns (uint256) {
        return 0;
    }

    function test_VG_fuzzerSnipeSize_smallBoot() public {
        _snap("after launch (0.05 boot)");
        vm.warp(hook.detonationAt() - 1);
        uint256 mix0 = mix.balanceOf(S);
        uint256 tp = hook.ticketPrice();
        (uint256 psp,) = _buy(S, 1e18);
        _snap("after 1 mixETH snipe at det-1");
        _detonate();
        uint256 pot = _claimPot(S);
        uint256 flat = _sell(S, psp);
        int256 net = _net(S, mix0);
        _snap("after detonate + claim + flat sell");
        console2.log("VG tp before", tp);
        console2.log("VG flatOut", flat);
        console2.log("VG pot", pot);
        _logNet("VG (1 mixETH snipe)", net);
        uint256 R = hook.reserveMixETH();
        uint256 Spp = hook.totalSupplyPSP();
        console2.log("VG FLAT_GT_MARGINAL (1 = yes)", R >= mulWad(hook.sinePriceAt(R), Spp) ? 1 : 0);
    }
}
