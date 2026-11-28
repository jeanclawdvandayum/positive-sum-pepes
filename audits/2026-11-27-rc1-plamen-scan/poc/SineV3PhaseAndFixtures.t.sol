// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Plamen audit — iteration 3 curve lane.
///      (a) SineV3Price.phaseAt truncation (SLITHER-5 / provisional M-08):
///          compare the on-chain `v / (CONTROL_SCALE / WAD)` with a
///          fullMulDiv reference and with exact-rational vectors generated
///          off-chain (scripts in the findings file).
///      (b) SineV3Fixtures row consistency vs the on-chain SineV3Math
///          helper (provisional L-29).

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {FixedPointMathLib as FPML} from "solady/src/utils/FixedPointMathLib.sol";

import {SineV3Price} from "../../src/SineV3Price.sol";
import {SineV3Math} from "../../src/SineV3Math.sol";
import {SineV3Fixtures} from "../SineV3Fixtures.sol";
import {SineV3TestData} from "../helpers/SineV3TestData.sol";

contract PhaseHarness {
    function phaseAt(int256 x) external pure returns (int256) {
        return SineV3Price.phaseAt(x);
    }

    /// @dev Reference: same Bernstein value path, but the final rescale done
    ///      with fullMulDiv instead of an integer division by 1e9.
    function phaseAtMulDiv(int256 x) external pure returns (int256) {
        uint256 WAD = 1e18;
        uint256 CS = 1e27;
        uint256 a = uint256(x < 0 ? -x : x);
        uint256 whole = a / WAD;
        uint256 fraction = a % WAD;
        bool reflected = fraction > WAD / 2;
        if (reflected) fraction = WAD - fraction;
        uint256 v = fraction <= WAD / 4 ? _fq(4 * fraction) : _sq(4 * fraction - WAD);
        if (reflected) v = CS - v;
        // reference: mulDiv(v, WAD, CS) — mathematically floor(v / 1e9)
        uint256 value = whole * WAD + FPML.fullMulDiv(v, WAD, CS);
        return x < 0 ? -int256(value) : int256(value);
    }

    function _fq(uint256 t) private pure returns (uint256) {
        uint256[19] memory b = [
            uint256(0),
            0,
            0,
            151188792908844341587538,
            604755171635377366350152,
            1509838240110574572843411,
            3011477724309673773558945,
            5248602596947330567578391,
            8352096329518822444599188,
            12442976034969226106338304,
            17630720663490293131960428,
            24011780309052452696374896,
            31668294667838982216475365,
            40667043896797455959054193,
            51058649720958279258897657,
            62877038826114528816035019,
            76139174555164297767650985,
            90845056908104664231116236,
            0
        ];
        return _dc(b, 18, t);
    }

    function _sq(uint256 t) private pure returns (uint256) {
        uint256[19] memory b = [
            uint256(90845056908104664231116236),
            104733945796993553120005125,
            119906165018231213756632022,
            136361714571817646140996927,
            154087400746610974328376478,
            173056836120327446429323955,
            193230618428647962852157243,
            214556688303431132787934783,
            236970862536534144903708516,
            260397536182244024175631936,
            284750543559487048378925513,
            309934165146477130576396330,
            335844264562909974233395223,
            362369537387756352762167688,
            389392851531918370888632614,
            416792657327424034340027812,
            444444444444444454983342156,
            472222222222222162074663631,
            500000000000000000000000000
        ];
        return _dc(b, 19, t);
    }

    function _dc(uint256[19] memory b, uint256 length, uint256 t) private pure returns (uint256) {
        unchecked {
            for (uint256 n = length - 1; n > 0; --n) {
                for (uint256 i; i < n; ++i) {
                    b[i] += (b[i + 1] - b[i]) * t / 1e18;
                }
            }
        }
        return b[0];
    }
}

contract SineV3PhaseAndFixtures is Test {
    uint256 constant WAD = 1e18;
    uint256 constant P_L = 75_000_000_000_000;
    PhaseHarness internal H;
    SineV3Math internal math;

    function setUp() public {
        H = new PhaseHarness();
        math = new SineV3Math(SineV3TestData.deploy());
    }

    // ───────── (a) phaseAt truncation ─────────

    function test_P1_phaseAt_vs_mulDivReference_boundaries() public view {
        int256[24] memory xs = [
            int256(0),
            int256(1),
            int256(WAD / 4),
            int256(WAD / 4 + 1),
            int256(WAD / 2),
            int256(WAD / 2 + 1),
            int256(WAD / 2 - 1),
            int256(3 * WAD / 4),
            int256(3 * WAD / 4 + 1),
            int256(WAD - 1),
            int256(WAD),
            int256(WAD + 1),
            int256(2 * WAD - 1),
            int256(7 * WAD / 2),
            int256(100 * WAD),
            int256(711 * WAD),
            int256(453 * WAD),
            int256(707 * WAD),
            int256(715 * WAD),
            int256(969 * WAD),
            int256(-1),
            int256(-int256(WAD / 2 + 1)),
            int256(-int256(WAD - 1)),
            int256(-int256(100 * WAD))
        ];
        uint256 maxAbs;
        uint256 maxRelBps; // in 1e-6 bps of one wave
        for (uint256 i; i < xs.length; ++i) {
            int256 a = H.phaseAt(xs[i]);
            int256 b = H.phaseAtMulDiv(xs[i]);
            uint256 d = a > b ? uint256(a - b) : uint256(b - a);
            if (d > maxAbs) maxAbs = d;
            // relative to one wave (1e18)
            uint256 rel = d * 1e18 / 1e18;
            if (rel > maxRelBps) maxRelBps = rel;
            // exact-rational vector check: see test_P3
            assertEq(a, b, "phaseAt != mulDiv reference");
        }
        console2.log("P1 max |phaseAt - mulDiv ref| (phase wei)", maxAbs);
        console2.log("P1 max error relative to one wave (wei/wave)", maxRelBps);
    }

    function test_P1b_phaseAt_vs_mulDivReference_fuzz(int128 x) public view {
        int256 a = H.phaseAt(int256(x));
        int256 b = H.phaseAtMulDiv(int256(x));
        assertEq(a, b);
    }

    /// @dev Order preservation across adjacent integer coordinates.
    function test_P2_monotoneAdjacent(int128 x) public view {
        int256 xx = int256(x);
        vm.assume(xx != type(int256).max && xx != type(int256).min);
        assertLe(H.phaseAt(xx), H.phaseAt(xx + 1), "phase not monotone");
    }

    /// @dev Odd symmetry in magnitude (reflection is exact).
    function test_P2b_symmetry(int128 x) public view {
        vm.assume(x != type(int128).min);
        assertEq(H.phaseAt(-int256(x)), -H.phaseAt(int256(x)));
    }

    /// @dev Vectors computed off-chain with EXACT rational Bernstein / de
    ///      Casteljau (no intermediate floors), floored to phase wei.
    function test_P3_exactVectors() public view {
        int256[21] memory xs = [
            int256(1),
            int256(1000000000),
            int256(250000000000000000),
            int256(250000000000000001),
            int256(499999999999999999),
            int256(500000000000000000),
            int256(749999999999999999),
            int256(999999999999999999),
            int256(123456789012345678901),
            int256(250000000000000017),
            int256(250000000000000033),
            int256(-250000000000000001),
            int256(-499999999999999999),
            int256(2624989531201712630),
            int256(291028859863088069),
            int256(543804029693342781),
            int256(2177846766610798756),
            int256(1750666214957304860),
            int256(968245658092422679),
            int256(2249841721318256269),
            int256(1797675826803946419)
        ];
        int256[21] memory exp = [
            int256(0),
            int256(0),
            int256(90845056908104664),
            int256(90845056908104665),
            int256(499999999999999997),
            int256(500000000000000000),
            int256(909154943091895334),
            int256(999999999999999999),
            int256(123414106945011907431),
            int256(90845056908104681),
            int256(90845056908104697),
            int256(-90845056908104665),
            int256(-499999999999999997),
            int256(2737521667919635837),
            int256(137133148286963681),
            int256(587057117715370138),
            int256(2034769022046842083),
            int256(1909819763679309337),
            int256(999789741585925482),
            int256(2090686856929976874),
            int256(1949743216692668315)
        ];
        uint256 worst;
        uint256 ups;
        uint256 downs;
        for (uint256 i; i < xs.length; ++i) {
            int256 got = H.phaseAt(xs[i]);
            int256 d = got - exp[i];
            if (d > 0) ++ups;
            if (d < 0) ++downs;
            uint256 ad = d < 0 ? uint256(-d) : uint256(d);
            if (ad > worst) worst = ad;
            if (ad != 0) {
                console2.log("P3 vector", i);
                console2.log("P3   x", uint256(xs[i] < 0 ? -xs[i] : xs[i]));
                console2.log("P3   on-chain", uint256(got < 0 ? -got : got));
                console2.log("P3   exact-floor", uint256(exp[i] < 0 ? -exp[i] : exp[i]));
            }
        }
        console2.log("P3 worst |on-chain - exact| phase wei", worst);
        console2.log("P3 points above exact", ups);
        console2.log("P3 points below exact", downs);
        assertLe(worst, 1, "truncation error above 1 phase wei");
    }

    /// @dev Downstream effect on buyOut / sellOut at the one vector where the
    ///      phase is 1 wei above exact: spot-bound caps vs a twin boot.
    function test_P4_downstreamBuySellAtBoundary() public view {
        uint256 boot = 450e18;
        uint256 lam = math.lamAt(boot);
        // x = (R - boot)/lam = WAD - 1  ->  R = boot + lam*(1 - 1e-18)
        uint256 R = boot + lam - lam / 1e18;
        uint256 p = math.priceWad(R, boot, lam, P_L);
        uint256 spend = 1e18;
        uint256 out = math.buyOut(R, boot, lam, P_L, spend);
        uint256 spotBound = spend * 1e18 / p;
        uint256 back = math.sellOut(R + spend, boot, lam, P_L, out);
        console2.log("P4 R", R);
        console2.log("P4 price wei", p);
        console2.log("P4 buyOut", out);
        console2.log("P4 spot bound", spotBound);
        console2.log("P4 sellOut(all) gross", back);
        assertGt(out, 0);
        assertLt(back, spend, "library round trip at the phase edge is profitable");
    }

    // ───────── (b) fixture rows vs on-chain helper ─────────

    function test_F1_fixtureRowsVsOnChain() public view {
        SineV3Fixtures.Row[24] memory rows = SineV3Fixtures.rows();
        uint256 worstPriceRel; // 1e-18 units
        uint256 worstSupplyRel;
        uint256 worstRow;
        for (uint256 i; i < rows.length; ++i) {
            SineV3Fixtures.Row memory r = rows[i];
            uint256 lamOnc = math.lamAt(r.boot);
            uint256 p = math.priceWad(r.R, r.boot, r.lam, P_L);
            uint256 prel = p > r.price ? (p - r.price) * 1e18 / r.price : (r.price - p) * 1e18 / r.price;
            if (prel > worstPriceRel) worstPriceRel = prel;
            if (r.supply != 0) {
                uint256 q = math.supplyWad(r.R, r.boot, r.lam, P_L);
                uint256 srel = q > r.supply ? (q - r.supply) * 1e18 / r.supply : (r.supply - q) * 1e18 / r.supply;
                if (srel > worstSupplyRel) {
                    worstSupplyRel = srel;
                    worstRow = i;
                }
                assertEq(lamOnc, r.lam, "fixture lam != lamAt(boot)");
            }
        }
        console2.log("F1 worst price rel diff (1e-18)", worstPriceRel);
        console2.log("F1 worst supply rel diff (1e-18)", worstSupplyRel);
        console2.log("F1 worst supply row", worstRow);
        assertLt(worstPriceRel, 1e7); // < 1e-11
        assertLt(worstSupplyRel, 1e9); // < 1e-9
    }

    /// @dev Provisional L-29: "fixture supply for a 100k boot is 20x above
    ///      the integral bound of its own price row". Test the bound itself.
    function test_F2_100kBootRow_boundCheck() public view {
        SineV3Fixtures.Row[24] memory rows = SineV3Fixtures.rows();
        SineV3Fixtures.Row memory r = rows[22]; // boot = R = 100,000 mixETH
        SineV3Math m = math;
        uint256 lam = m.lamAt(r.boot);
        uint256 pTop = m.priceWad(r.R, r.boot, lam, P_L); // price at the TOP of the range
        uint256 pBot = m.priceWad(0, r.boot, lam, P_L); // price at the BOTTOM
        uint256 qOnc = m.supplyWad(r.R, r.boot, lam, P_L);
        // supply = int_0^R dR'/P(R'); P is monotone up in R => bounds:
        uint256 lo = r.R * 1e18 / pTop; // R / P(top)  (largest price)
        uint256 hi = r.R * 1e18 / pBot; // R / P(bottom) (smallest price)
        console2.log("F2 boot", r.boot);
        console2.log("F2 P(R=boot) (fixture)", r.price);
        console2.log("F2 P(R=boot) on-chain", pTop);
        console2.log("F2 P(R=0)", pBot);
        console2.log("F2 fixture supply", r.supply);
        console2.log("F2 on-chain supply", qOnc);
        console2.log("F2 valid lower bound R/P(top)", lo);
        console2.log("F2 valid upper bound R/P(0)", hi);
        console2.log("F2 fixture / (R/P(top)) ratio x1e6", r.supply * 1e6 / lo);
        console2.log("F2 fixture / on-chain x1e18", r.supply * 1e18 / qOnc);
        assertGe(r.supply, lo, "fixture below integral lower bound");
        assertLe(r.supply, hi, "fixture above integral upper bound");
        assertApproxEqAbs(qOnc, r.supply, r.supply / 1_000_000_000, "on-chain helper != fixture");
    }
}
