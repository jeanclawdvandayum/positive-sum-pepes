// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Plamen audit — iteration 3 curve lane. Direct differential checks on
///      CurveMath's zone pricing (the NON-PRODUCTION path: production is
///      sine-only). Complements test/audit/AuditCurveMath.t.sol,
///      test/wave2/auditorB/B4_CurveMathFuzz.t.sol, test/unit/CurveMathAdversarial.t.sol
///      with: exact buy-output vs integral discrepancy, output monotonicity
///      in input, marginal price vs discrete derivative of curveIntegral,
///      zone-edge left/right limits on the PRODUCTION Curve1Zones config.

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {FixedPointMathLib as FPML} from "solady/src/utils/FixedPointMathLib.sol";

import {CurveMath} from "../../src/libraries/CurveMath.sol";
import {Curve1Zones} from "../../src/curves/Curve1Zones.sol";

contract CurveMathExposer {
    function buy(uint256 x, uint256 s, CurveMath.CurveConfig memory c) external pure returns (uint256) {
        return CurveMath.computeBuyOutput(x, s, c);
    }

    function sell(uint256 p, uint256 s, CurveMath.CurveConfig memory c) external pure returns (uint256) {
        return CurveMath.computeSellOutput(p, s, c);
    }

    function integral(uint256 a, uint256 b, CurveMath.CurveConfig memory c) external pure returns (uint256) {
        return CurveMath.curveIntegral(a, b, c);
    }

    function price(uint256 s, CurveMath.CurveConfig memory c) external pure returns (uint256) {
        return CurveMath.marginalPrice(s, c);
    }
}

contract CurveMathDifferential is Test {
    CurveMathExposer internal X;
    CurveMath.CurveConfig internal prod; // production Curve1Zones (30 zones)
    CurveMath.CurveConfig internal single; // harness/legacy single S-curve

    function setUp() public {
        X = new CurveMathExposer();
        prod = Curve1Zones.config();
        CurveMath.validate(prod);
        single = CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18);
        CurveMath.validate(single);
    }

    function mulWad(uint256 a, uint256 b) internal pure returns (uint256) {
        return a * b / 1e18;
    }

    function _boundaries(CurveMath.CurveConfig memory c) internal pure returns (uint256[] memory b) {
        b = new uint256[](c.zones.length - 1);
        for (uint256 i; i < b.length; ++i) b[i] = c.zones[i].endSupply;
    }

    // 1. buy-then-sell round trip, library level (no fees), production config
    function test_D1_roundTripSign_production(uint128 input, uint96 supplyRaw) public view {
        uint256 x = bound(uint256(input), 1e12, 1_000_000e18);
        uint256 maxS = prod.zones[prod.zones.length - 2].endSupply; // last finite zone edge
        uint256 s = bound(uint256(supplyRaw), 0, maxS);
        uint256 out = X.buy(x, s, prod);
        if (out == 0) return;
        uint256 back = X.sell(out - 1, s + out, prod);
        assertLe(back, x, "round trip paid >= input");
        assertGt(back, 0, "round trip of a real buy pays dust");
    }

    function test_D1b_roundTrip_single(uint128 input, uint96 supplyRaw) public view {
        uint256 x = bound(uint256(input), 1e12, 100_000e18);
        uint256 s = bound(uint256(supplyRaw), 0, 1e27);
        uint256 out = X.buy(x, s, single);
        if (out == 0) return;
        assertLt(X.sell(out - 1, s + out, single), x, "round trip paid >= input");
    }

    // 2. monotonicity of output in input
    function test_D2_outputMonotoneInInput(uint128 a, uint96 supplyRaw, uint8 cfgId) public view {
        CurveMath.CurveConfig memory c = cfgId % 2 == 0 ? prod : single;
        uint256 maxS = cfgId % 2 == 0 ? prod.zones[prod.zones.length - 2].endSupply : 1e27;
        uint256 s = bound(uint256(supplyRaw), 0, maxS);
        uint256 x1 = bound(uint256(a), 0.005e18, 1_000_000e18);
        uint256 x2 = x1 + 1 + x1 / 1000;
        assertLe(X.buy(x1, s, c), X.buy(x2, s, c), "output not monotone in input");
    }

    // 3. integral consistency: integral(S, S+out) vs input — exact discrepancy
    function test_D3_integralDiscrepancy(uint128 input, uint96 supplyRaw, uint8 cfgId) public view {
        CurveMath.CurveConfig memory c = cfgId % 2 == 0 ? prod : single;
        uint256 maxS = cfgId % 2 == 0 ? prod.zones[prod.zones.length - 2].endSupply : 1e27;
        uint256 s = bound(uint256(supplyRaw), 0, maxS);
        uint256 x = bound(uint256(input), 0.005e18, 1_000_000e18);
        uint256 out = X.buy(x, s, c);
        if (out == 0) return;
        uint256 spent = X.integral(s, s + out, c);
        if (spent == 0) return;
        assertLe(spent, x, "minted beyond integral bound");
        // documented model: 1 wei + 1 bp haircut -> spent ~ 0.9999*x, never above x
        assertGe(x - spent, x / 10000 - x / 10000 / 100 - 1e9, "under-mint smaller than the 1 bp haircut");
        // 1 bp of PSP is worth (P_marginal / P_average) times 1 bp of input
        uint256 pM = X.price(s + out, c);
        uint256 pA = FPML.mulDiv(spent, 1e18, out); // average price (wad): mixETH wei per PSP wei
        if (pA == 0) return;
        uint256 hi = x / 10000 * pM / pA * 102 / 100 + x / 10000 / 100 + 1e9; // pM/pA dimensionless, 2% tol
        assertLe(x - spent, hi, "under-mint larger than the 1 bp PSP haircut valued at marginal price");
    }

    /// @dev DOCUMENTED: below the hook's zone-mode minimum buy the solver is
    ///      quantised and not monotone in the input (dust only).
    function test_D2b_dustNonMonotone_pinned() public view {
        uint256 s = 545942331;
        uint256 a = X.buy(7282372, s, prod);
        uint256 b = X.buy(7290611, s, prod); // 0.11% MORE input
        uint256 c2 = X.buy(7282373, s, prod); // 1 wei more input
        console2.log("D2b out(7282372 wei)", a);
        console2.log("D2b out(7290611 wei)", b);
        console2.log("D2b out(7282373 wei)", c2);
        console2.log("D2b drop bps", (a - b) * 10000 / a);
        assertLt(b, a); // reproduced: more input, 24.7% less output (dust regime)
    }

    function test_D3b_integralDiscrepancy_pinned() public view {
        // production config, 1 mixETH at supply 0: report exact numbers
        uint256 x = 1e18;
        uint256 out = X.buy(x, 0, prod);
        uint256 spent = X.integral(0, out, prod);
        console2.log("D3b out (1 mixETH @ S=0)", out);
        console2.log("D3b integral spent", spent);
        console2.log("D3b unspent wei", x - spent);
        console2.log("D3b unspent bps*1e6", (x - spent) * 1e10 / x);
        // the un-minted slice is what Newton solved for before the haircuts
        assertGt(x - spent, 0);
        assertLt(x - spent, x / 5000);
    }

    // 4. zone-edge continuity: left vs right limit at each zone edge
    function test_D4_zoneEdgeContinuity_production() public view {
        uint256[] memory b = _boundaries(prod);
        uint256 worstAbs;
        uint256 worstEdge;
        for (uint256 i; i < b.length; ++i) {
            uint256 e = b[i];
            if (e == 0) continue;
            uint256 pl = X.price(e - 1, prod);
            uint256 pm = X.price(e, prod);
            uint256 pr = X.price(e + 1, prod);
            assertLe(pl, pm, "price falls into edge");
            assertLe(pm, pr, "price falls after edge");
            uint256 jump = pr - pl;
            if (jump > worstAbs) {
                worstAbs = jump;
                worstEdge = e;
            }
        }
        console2.log("D4 worst 2-wei step at edge (abs)", worstAbs);
        console2.log("D4 at supply", worstEdge);
        console2.log("D4 price there", X.price(worstEdge, prod));
    }

    // 5. MAX_SUPPLY / overflow edges
    function test_D5_maxSupplyEdges() public view {
        uint256 MS = 1e28;
        assertEq(X.buy(1e18, MS, single), 0, "buy at MAX_SUPPLY must be 0");
        // just below: output bounded by remaining supply
        uint256 out = X.buy(1_000_000e18, MS - 1, single);
        assertLe(out, 1);
        // sell: supply above MAX is clamped, output is an integral of a clamped span
        uint256 s = X.sell(1, MS + 1e24, single);
        console2.log("D5 sell(1 wei) at supply MAX+1e6 PSP", s);
        console2.log("D5 marginal(MAX)", X.price(MS, single));
        // curveIntegral over a span ending above MAX — used by computeSellOutput after clamp
        console2.log("D5 integral(MAX, MAX+1)", X.integral(MS, MS + 1, single));
    }

    // 6. marginal price vs discrete derivative of the integral
    function test_D6_marginalVsDiscreteDerivative(uint96 supplyRaw, uint8 cfgId) public view {
        CurveMath.CurveConfig memory c = cfgId % 2 == 0 ? prod : single;
        uint256 maxS = cfgId % 2 == 0 ? prod.zones[prod.zones.length - 2].endSupply - 1e6 : 1e27;
        uint256 s = bound(uint256(supplyRaw), 0, maxS);
        uint256 h = 1e18; // 1 PSP (integral granularity is 1 wei mixETH)
        if (s < h) s = h;
        uint256 d = X.integral(s - h, s + h, c); // ~ 2h * P(s)
        uint256 pAvg = FPML.mulDiv(d, 1e18, 2 * h); // P(wad) = integral * 1e18 / (2h)
        uint256 p = X.price(s, c);
        // central difference; price is monotone so P(s-h) <= avg <= P(s+h)
        uint256 pl = X.price(s - h, c);
        uint256 pr = X.price(s + h, c);
        assertGe(pAvg + pAvg / 100 + 1, pl, "derivative below price(s-h)");
        assertLe(pAvg, pr + pr / 100 + 1, "derivative above price(s+h)");
    }

    function test_D6b_marginalVsDerivative_pinned() public view {
        // report the relative gap on the steepest production zone
        uint256[] memory b = _boundaries(prod);
        uint256 worstBps;
        for (uint256 i; i < b.length; ++i) {
            uint256 s = b[i] - 1e12;
            uint256 h = 1e18;
            uint256 pAvg = FPML.mulDiv(X.integral(s - h, s + h, prod), 1e18, 2 * h);
            uint256 p = X.price(s, prod);
            uint256 rel = pAvg > p ? (pAvg - p) * 10000 / p : (p - pAvg) * 10000 / p;
            if (rel > worstBps) worstBps = rel;
        }
        console2.log("D6b worst |dIntegral/dS - P| bps (prod edges)", worstBps);
        assertLt(worstBps, 5 * 10000); // sanity: same order of magnitude
    }
}
