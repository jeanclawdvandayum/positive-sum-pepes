// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title InvariantFuzzFindings — second (small) invariant harness, campaign B.
/// @notice Reuses campaign A's deployment and 41 fuzz handlers (InvariantFuzz.t.sol
///         setUp). Harness A's setUp() is non-virtual, so new ACTIONS cannot be
///         registered as fuzz targets here; instead a probe contract performs them
///         from inside the invariant step, on the SAME fuzzed deployment:
///         DX-1 (PSP dust donation then reinvest/reinvestAll) and OL-1
///         (exitParkedShare conservation). Pure-assertion invariants added for
///         FL-1 (board cost / pot accounting), OL-2/TE-5 (exit window) and
///         SA-1/TE-1 (green vs open PSP-per-mixETH).
///         Every probe call is try/catch; handler-internal checks only set ghost
///         flags (a reverting handler call is discarded, not failed).

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

import {PSPReinvestor} from "../../src/PSPReinvestor.sol";
import {IPSPStaker} from "../../src/interfaces/IPSPStaker.sol";
import {IPSPZapIn} from "../../src/interfaces/IPSPZapIn.sol";
import {PSPStaker} from "../../src/PSPStaker.sol";
import {RoundController} from "../../src/RoundController.sol";
import {CurveHook} from "../../src/CurveHook.sol";
import {PSPFactory} from "../../src/PSPFactory.sol";
import {Test} from "forge-std/Test.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {InvariantFuzz, PlamenHandler} from "./InvariantFuzz.t.sol";

contract FindingsProbe is Test {
    PlamenHandler public immutable H;
    address public reinvestor; // per-round PSPReinvestor (lazy)
    address public reinvestorStaker;
    uint256 public ghostDustDonated; // PSP wei donated to the current reinvestor
    uint256 public ghostReinvestAttempts;
    uint256 public ghostReinvests; // successful reinvest/reinvestAll AFTER a donation
    uint256 public ghostDustStranded; // calls that reverted DustStranded
    bool public ghostExitOk = true; // OL-1 conservation checks (exitParkedShare)
    uint256 public ghostExits;

    constructor(PlamenHandler h) {
        H = h;
    }

    /// @dev Same pool key recipe as PlamenHandler._bind (key has no getter).
    function _key() internal view returns (PoolKey memory) {
        Currency c0 = Currency.wrap(address(H.mixETH()));
        Currency c1 = Currency.wrap(address(H.psp()));
        if (c0 > c1) (c0, c1) = (c1, c0);
        return PoolKey({currency0: c0, currency1: c1, fee: 0x800000, tickSpacing: 60, hooks: H.hook()});
    }

    function _ensureReinvestor() internal {
        PSPStaker st = H.staker();
        if (reinvestorStaker == address(st)) return;
        reinvestorStaker = address(st);
        reinvestor = address(
            new PSPReinvestor(
                IPSPStaker(address(st)),
                IPSPZapIn(address(H.zapIn())),
                IERC20(address(H.mixETH())),
                IERC20(address(H.psp()))
            )
        );
        ghostDustDonated = 0;
    }

    /// @dev DX-1 probe: donate PSP dust (1…1000 wei) to the permissionless
    ///      reinvestor, then compound the actor's own pepe(s) through it.
    function probeDustReinvest(uint256 seed, bool all) external {
        _ensureReinvestor();
        PSPStaker st = H.staker();
        IERC20 psp = IERC20(address(H.psp()));
        if (H.hook().mode() != CurveHook.Mode.Active) return;
        // every actor's first pepe (the fuzzer's seed only picks where the loop starts)
        for (uint256 k; k < 5; ++k) {
            address a = H.actor(seed + k);
            uint256 n = st.balanceOf(a);
            if (n == 0) continue;
            uint256 id = st.tokenOfOwnerByIndex(a, seed % n);
            if (st.isWithdrawing(id)) continue;
            _donateAndReinvest(a, id, dust(seed));
        }
    }

    function dust(uint256 seed) internal pure returns (uint256) {
        return bound(seed, 1, 1000);
    }

    function _donateAndReinvest(address a, uint256 id, uint256 dustAmt) internal {
        IERC20 psp = IERC20(address(H.psp()));
        vm.startPrank(a);
        psp.transfer(reinvestor, dustAmt);
        ghostDustDonated += dustAmt;
        ghostReinvestAttempts++;
        try PSPReinvestor(reinvestor).reinvest(id, _key(), 1, block.timestamp) {
            ghostReinvests++;
        } catch (bytes memory d) {
            if (bytes4(d) == bytes4(keccak256("DustStranded(uint256)"))) ghostDustStranded++;
        }
        vm.stopPrank();
    }

    function probeDustReinvestAll(uint256 seed) external {
        _ensureReinvestor();
        PSPStaker st = H.staker();
        IERC20 psp = IERC20(address(H.psp()));
        if (H.hook().mode() != CurveHook.Mode.Active) return;
        uint256 n = st.balanceOf(H.actor(seed));
        if (n == 0 || n > 64) return;
        address a = H.actor(seed);
        uint256[] memory ids = new uint256[](n);
        for (uint256 i; i < n; ++i) ids[i] = st.tokenOfOwnerByIndex(a, i);
        uint256 dustAmt = dust(seed);
        vm.startPrank(a);
        psp.transfer(reinvestor, dustAmt);
        ghostDustDonated += dustAmt;
        ghostReinvestAttempts++;
        try PSPReinvestor(reinvestor).reinvestAll(ids, _key(), 1, block.timestamp) {
            ghostReinvests++;
        } catch (bytes memory d) {
            if (bytes4(d) == bytes4(keccak256("DustStranded(uint256)"))) ghostDustStranded++;
        }
        vm.stopPrank();
    }

    /// @dev OL-1 probe: explicit exit from the default roll; checks conservation.
    function probeExitParked(uint256 seed) external {
        RoundController c = H.controller();
        CurveHook hk = H.hook();
        PSPStaker st = H.staker();
        if (c.flatTime() == 0 || st.rolledSwept()) return;
        for (uint256 k; k < 5; ++k) _exitOne(H.actor(seed + k));
    }

    function _exitOne(address a) internal {
        RoundController c = H.controller();
        CurveHook hk = H.hook();
        PSPStaker st = H.staker();
        uint256 r = hk.reserveMixETH();
        uint256 s = hk.totalSupplyPSP();
        uint256 tl = st.totalLocked();
        (uint256 g,,,,) = st.positions(0);
        uint256 mixB = H.mixETH().balanceOf(a);
        vm.prank(a);
        try c.exitParkedShare() {
            ghostExits++;
            uint256 share = tl - st.totalLocked();
            uint256 r2 = hk.reserveMixETH();
            uint256 s2 = hk.totalSupplyPSP();
            (uint256 g2,,,,) = st.positions(0);
            // supply, totalLocked and the genesis position all drop by `share`
            if (s - s2 != share || g2 != g - share) ghostExitOk = false;
            // principal + fees reach the user: >= floor(share*R/S)
            if (H.mixETH().balanceOf(a) - mixB + 1 < Math.mulDiv(share, r, s)) ghostExitOk = false;
            // flat backing per PSP not diluted: R'*S >= R*S'
            if (r2 * s < r * s2) ghostExitOk = false;
        } catch {}
    }

    /// @return total gross mixETH paid by every seat on the board (whole-board cost)
    function boardCost() external view returns (uint256 total) {
        CurveHook hk = H.hook();
        uint256 n = hk.seatedCount();
        for (uint256 i; i < n; ++i) {
            (,, uint256 mixPaid,) = hk.board(i);
            total += mixPaid;
        }
    }
}

contract InvariantFuzzFindings is InvariantFuzz {
    FindingsProbe internal p;

    /// @dev Probes are created lazily (no setUp override possible) and act on the
    ///      SAME deployment the 41 fuzz handlers mutate.
    function _probe(uint256 seed, uint8 what) internal {
        if (address(p) == address(0)) p = new FindingsProbe(h);
        if (what == 0) p.probeDustReinvest(seed, false);
        else if (what == 1) p.probeDustReinvestAll(seed);
        else p.probeExitParked(seed);
    }

    /// B-1 [FL-1 premise]: the whole 10-seat board costs ≤ ~1% of the pot
    /// (one ladder spot = ticketPrice = ceil(pot/1e4) per seat, 10 seats = 10 bp).
    function invariant_B_FL1_boardCostBoundedByOnePercent() public {
        _probe(gasleft(), 2); // ensures the probe exists (no-op unless a parked share can exit)
        CurveHook hk = _hook();
        uint256 n = hk.seatedCount();
        if (n == 0) return;
        assertLe(p.boardCost(), hk.potBalance() / 100 + n * 2 + 2, "FL-1: board cost > ~1% of pot");
    }

    /// B-2 [FL-1/T4 accounting]: after detonation potPaid + Σ UNCLAIMED seats
    /// == potBalance (<= 1 wei floor dust per seat). A shortfall would be value lost.
    function invariant_B_FL1b_potFullyAccounted() public view {
        CurveHook hk = _hook();
        if (hk.mode() == CurveHook.Mode.Predeposit || hk.mode() == CurveHook.Mode.Active) return;
        uint256 n = hk.seatedCount();
        uint256 unclaimed;
        for (uint256 i; i < n; ++i) {
            (address b,,,) = hk.board(i);
            bool seen;
            for (uint256 k; k < i && !seen; ++k) {
                (address b0,,,) = hk.board(k);
                seen = b0 == b;
            }
            if (!seen) unclaimed += hk.claimablePot(b);
        }
        assertLe(hk.potPaid() + unclaimed, hk.potBalance(), "FL-1: paid + claimable > pot");
        assertGe(hk.potPaid() + unclaimed + n, hk.potBalance(), "FL-1: pot share neither paid nor claimable");
    }

    /// B-3 [DX-1]: a PSP dust donation must not make reinvest/reinvestAll revert DustStranded
    /// or strand more than the donated dust on the reinvestor.
    function invariant_B_DX1_reinvestSurvivesDustDonation() public {
        _probe(gasleft(), uint8(gasleft() % 2)); // 0 = reinvest, 1 = reinvestAll, after a dust donation
        FindingsProbe f = p;
        assertEq(f.ghostDustStranded(), 0, "DX-1: DustStranded after a PSP dust donation");
        if (f.reinvestorStaker() == address(_staker())) {
            assertLe(h.psp().balanceOf(f.reinvestor()), f.ghostDustDonated(), "DX-1: reinvestor holds PSP beyond the donation");
        }
    }

    /// B-4 [OL-1]: exitParkedShare conserves supply/lock/genesis ledgers, pays ≥ share·R/S
    /// and never dilutes flat backing (R'·S ≥ R·S').
    function invariant_B_OL1_parkedExitConserves() public {
        _probe(gasleft(), 2);
        assertTrue(p.ghostExitOk(), "OL-1: exitParkedShare broke conservation");
    }

    /// B-5 [OL-2/TE-5]: the roll exit window closes ONLY with the successor launch
    /// (rolledSwept ⇒ a successor round exists); the cap still holds meanwhile.
    function invariant_B_OL2_exitWindowClosesOnlyWithSuccessor() public view {
        RoundController c = _ctl();
        if (_staker().rolledSwept()) {
            assertTrue(PSPFactory(h.controller().factory()).currentRoundId() != c.factoryRoundId(), "OL-2: roll swept without a successor launch");
        }
        assertLe(c.totalPredepositMixETH(), c.PREDEPOSIT_CAP(), "TE-5: predeposit cap exceeded");
    }

    /// B-6 [SA-1 vs TE-1 direction]: PSP per mixETH for the green tranche must not be
    /// worse than for the open tranche (green priced in the cheaper, pre-boot segment).
    function invariant_B_SA1_greenNotPricierThanOpen() public view {
        RoundController c = _ctl();
        if (!c.predepositClosed()) return;
        uint256 gm = c.totalGreenMixETH();
        uint256 om = c.totalPredepositMixETH() - gm;
        if (gm == 0 || om == 0) return;
        uint256 greenRate = c.greenPSPSnapshot() * 1e18 / gm;
        uint256 openRate = c.openPSPSnapshot() * 1e18 / om;
        assertGe(greenRate * 100, openRate * 99, "SA-1/TE-1: green tranche PSP-per-mixETH < open (by > 1%)");
    }
}
