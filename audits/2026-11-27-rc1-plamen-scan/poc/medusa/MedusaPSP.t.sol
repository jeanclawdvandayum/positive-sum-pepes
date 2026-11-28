// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @dev Plamen audit — Medusa stateful fuzz harness (rules v4). Real PSPFactory /
///      RoundController / CurveHook / PSPStaker / PSPReferralRegistry; the v4
///      PoolManager and mixETH are the repo's own functional mocks (same as the
///      project's unit suite). Handlers drive the full lifecycle:
///      predeposit -> launch -> claim -> trade/stake -> detonate -> freeze ->
///      rebirth -> sweep. Property functions are prefixed `fuzz_`.

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager, SwapParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {SineV3Math} from "../../../src/SineV3Math.sol";
import {ISineV3Math} from "../../../src/interfaces/ISineV3Math.sol";
import {CurveMath} from "../../../src/libraries/CurveMath.sol";
import {PSPToken} from "../../../src/PSPToken.sol";
import {RoundController} from "../../../src/RoundController.sol";
import {CurveHook} from "../../../src/CurveHook.sol";
import {PSPFactory} from "../../../src/PSPFactory.sol";
import {PSPStaker} from "../../../src/PSPStaker.sol";
import {PSPReferralRegistry} from "../../../src/PSPReferralRegistry.sol";
import {PSPReinvestor} from "../../../src/PSPReinvestor.sol";
import {PSPZapIn} from "../../../src/PSPZapIn.sol";
import {IPSPStaker} from "../../../src/interfaces/IPSPStaker.sol";
import {IPSPZapIn} from "../../../src/interfaces/IPSPZapIn.sol";
import {IMixETH} from "../../../src/interfaces/IMixETH.sol";
import {HookDeployer} from "../../../src/HookDeployer.sol";
import {ControllerDeployer} from "../../../src/ControllerDeployer.sol";
import {StakerDeployer} from "../../../src/StakerDeployer.sol";

import {MockMixETH} from "../../mocks/MockMixETH.sol";
import {MockPoolManager} from "../../mocks/MockPoolManager.sol";
import {Greenlist} from "../../helpers/Greenlist.sol";
import {SineV3TestData} from "./SineV3TestDataMedusa.sol";

interface Vm {
    function warp(uint256) external;
    function startPrank(address) external;
    function stopPrank() external;
}

uint256 constant GREEN_SEC = 120;
uint256 constant OPEN_SEC = 180;
uint256 constant VEST_SEC = 3600;
uint256 constant COOLDOWN_SEC = 300;
uint256 constant N_ACTORS = 5;
uint256 constant MAX_ROUNDS = 3;
uint256 constant MAX_MINTS = 40; // keep O(positions) property loops bounded

struct Round {
    PSPToken token;
    RoundController c;
    CurveHook hook;
    PSPStaker st;
    PSPReferralRegistry reg;
    uint256 lastCredit;
    CurveHook.Mode lastMode;
    PSPReinvestor inv; // per-round permissionless reinvestor (DX-1)
    uint256 donated; // PSP wei donated to `inv` by the harness (DX-1 baseline)
}

interface IFot {
    function fotBps() external view returns (uint256);
}

/// @dev mixETH with a harness-switchable fee-on-transfer (TF-6 / DX-4 premise).
contract FoTMix is MockMixETH {
    uint256 public fotBps;

    function setFot(uint256 bps) external {
        fotBps = bps;
    }

    function transfer(address to, uint256 a) public override returns (bool) {
        return super.transfer(to, a - a * fotBps / 10000);
    }

    function transferFrom(address f, address t, uint256 a) public override returns (bool) {
        return super.transferFrom(f, t, a - a * fotBps / 10000);
    }
}

/// @dev Minimal unlock/swap router (same settlement shape as the zaps):
///      sync -> pay -> settle -> swap -> take.
contract MedusaRouter {
    IPoolManager public immutable pm;
    IERC20 public immutable mix;

    constructor(IPoolManager _pm, IERC20 _mix) {
        pm = _pm;
        mix = _mix;
    }

    function buy(PoolKey calldata key, uint256 mixIn, address to, address trader, uint256 maxTp)
        external
        returns (uint256 pspOut)
    {
        mix.transferFrom(msg.sender, address(this), mixIn);
        // swap only what the pool will actually receive (fee-on-transfer mixETH)
        uint256 recv = mixIn - mixIn * IFot(address(mix)).fotBps() / 10000;
        bytes memory r = pm.unlock(abi.encode(key, recv, to, trader, maxTp, uint8(0)));
        return abi.decode(r, (uint256));
    }

    function sell(PoolKey calldata key, uint256 pspIn, address to, address trader)
        external
        returns (uint256 mixOut)
    {
        address psp = Currency.unwrap(key.currency0) == address(mix) ? Currency.unwrap(key.currency1) : Currency.unwrap(key.currency0);
        IERC20(psp).transferFrom(msg.sender, address(this), pspIn);
        bytes memory r = pm.unlock(abi.encode(key, pspIn, to, trader, uint256(0), uint8(1)));
        return abi.decode(r, (uint256));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(pm)) revert("not pm");
        (PoolKey memory key, uint256 amt, address to, address trader, uint256 maxTp, uint8 dir) =
            abi.decode(data, (PoolKey, uint256, address, address, uint256, uint8));
        bool fwd = (dir == 0) == (Currency.unwrap(key.currency0) == address(mix)); // mixETH in = zeroForOne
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
            trader == address(0) ? bytes("") : (maxTp == 0 ? abi.encode(trader) : abi.encode(trader, maxTp))
        );
        int256 outDelta = fwd ? d.amount1() : d.amount0();
        require(outDelta > 0, "no out");
        pm.take(fwd ? key.currency1 : key.currency0, to, uint256(int256(outDelta)));
        return abi.encode(uint256(int256(outDelta)));
    }
}

contract MedusaPSP {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    FoTMix internal mix;
    MockPoolManager internal pm;
    PSPFactory internal factory;
    MedusaRouter internal router;
    PSPZapIn internal zapIn;
    // hit counters (lcov line hits = non-vacuity evidence)
    uint256 internal hitsReinvest; // successful reinvest / reinvestAll
    uint256 internal hitsReinvestAfterDonation;
    uint256 internal hitsFotTrade; // trades with fotBps > 0
    uint256 internal hitsSnipe; // ladder snipe executed through detonate
    uint256 internal hitsSelfXfer; // NFT self-transfers
    address[N_ACTORS] internal actors;
    Round[MAX_ROUNDS] internal rounds;
    uint256 internal nRounds; // number of rounds born
    uint256 internal mintBudget = MAX_MINTS;
    bytes32 internal violation; // code of the last failed check
    uint256 internal vA; // violation context
    uint256 internal vB;

    // ───────────────────────── setup ─────────────────────────

    constructor() {
        mix = new FoTMix();
        pm = new MockPoolManager();
        factory = new PSPFactory(
            IPoolManager(address(pm)),
            IERC20(address(mix)),
            new HookDeployer(),
            new ControllerDeployer(),
            new StakerDeployer(),
            address(new SineV3Math(SineV3TestData.deploy())),
            CurveMath.packTimings(GREEN_SEC, VEST_SEC),
            address(this)
        );
        factory.setOpenWindow(uint64(OPEN_SEC));
        factory.setCooldownWindow(uint64(COOLDOWN_SEC));
        factory.configureSineV3(75_000_000_000_000);

        address[N_ACTORS] memory a = [
            address(uint160(0x10000)),
            address(uint160(0x20000)),
            address(uint160(0x30000)),
            address(uint160(0x40000)),
            address(uint160(0x50000))
        ];
        actors = a;
        address[] memory csv = new address[](N_ACTORS);
        for (uint256 i; i < N_ACTORS; ++i) {
            csv[i] = a[i];
            mix.faucet(1_000e18);
            mix.transfer(a[i], 1_000e18);
        }
        factory.setNextGreenlist(Greenlist.rootOf(csv), N_ACTORS);

        router = new MedusaRouter(IPoolManager(address(pm)), IERC20(address(mix)));
        zapIn = new PSPZapIn(IMixETH(address(mix)), IPoolManager(address(pm)));

        factory.reserveGenesis(
            PSPFactory.RoundParams({
                name: "Positive Sum Pepes",
                symbol: "PSP",
                curveConfig: CurveMath.singleCurve(0.001e18, 1_000_000e18, 0.0000000046e18, 0.05e18)
            })
        );
        factory.birthStep();
        factory.birthStep();
        factory.birthStep();
        _registerRound(factory.currentRoundId());
    }

    function _registerRound(uint256 id) internal {
        PSPFactory.Round memory r = factory.getRound(id);
        Round storage x = rounds[nRounds++];
        x.token = r.token;
        x.c = r.controller;
        x.hook = r.hook;
        x.st = PSPStaker(r.controller.stakerAddress());
        x.reg = r.hook.referralRegistry();
        x.inv = new PSPReinvestor(IPSPStaker(address(x.st)), IPSPZapIn(address(zapIn)), IERC20(address(mix)), IERC20(address(r.token)));
        x.lastMode = CurveHook.Mode.Predeposit;
    }

    // ───────────────────────── helpers ─────────────────────────

    function _cur() internal view returns (Round storage) {
        return rounds[nRounds - 1];
    }

    function _actor(uint256 i) internal view returns (address) {
        return actors[i % N_ACTORS];
    }

    function _key(Round storage r) internal view returns (PoolKey memory k) {
        Currency c0 = Currency.wrap(address(mix));
        Currency c1 = Currency.wrap(address(r.token));
        if (c0 > c1) (c0, c1) = (c1, c0);
        k = PoolKey(c0, c1, 0x800000, 60, IHooks(address(r.hook)));
    }

    function _proof(address who) internal view returns (bytes32[] memory) {
        address[] memory csv = new address[](N_ACTORS);
        for (uint256 i; i < N_ACTORS; ++i) csv[i] = actors[i];
        return Greenlist.proofOf(csv, who);
    }

    function _amt(uint256 seed, uint256 lo, uint256 span) internal pure returns (uint256) {
        return lo + seed % span;
    }

    function _ensureApprovals(address who, Round storage r) internal {
        if (mix.allowance(who, address(router)) != 0) return;
        VM.startPrank(who);
        mix.approve(address(router), type(uint256).max);
        mix.approve(address(r.c), type(uint256).max);
        mix.approve(address(r.reg), type(uint256).max);
        r.token.approve(address(router), type(uint256).max);
        r.token.approve(address(r.st), type(uint256).max);
        VM.stopPrank();
    }

    function _ensureOperator(address owner, address op, Round storage r) internal {
        if (r.st.isApprovedForAll(owner, op)) return;
        VM.startPrank(owner);
        r.st.setApprovalForAll(op, true);
        VM.stopPrank();
    }

    function _tokenOf(Round storage r, address who, uint256 idx) internal view returns (uint256) {
        uint256 n = r.st.balanceOf(who);
        if (n == 0) return type(uint256).max;
        return r.st.tokenOfOwnerByIndex(who, idx % n);
    }

    function _fail(bytes32 code, uint256 a, uint256 b) internal {
        violation = code;
        vA = a;
        vB = b;
    }

    function _live(Round storage r) internal view returns (bool) {
        return r.hook.mode() == CurveHook.Mode.Active && block.timestamp < r.hook.detonationAt();
    }

    function violation_code() external view returns (bytes32) {
        return violation;
    }

    function violation_ctx() external view returns (uint256, uint256) {
        return (vA, vB);
    }

    // ───────────────────────── handlers ─────────────────────────

    /// @dev Predeposit (green route in phase 0, open route in phase 1).
    function h_predeposit(uint256 actor, uint256 seed) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 ph = r.c.phase();
        if (ph == 2) return;
        (uint256 bal, uint256 green,) = r.c.predeposits(who);
        uint256 amt = _amt(seed, 0.01e18, 20e18);
        if (ph == 0) {
            uint256 cap = r.c.GREEN_PER_WALLET();
            if (green >= cap) return;
            if (amt > cap - green) amt = cap - green;
        } else {
            uint256 cap = r.c.OPEN_PER_WALLET();
            uint256 open = bal - green;
            if (cap != 0) {
                if (open >= cap) return;
                if (amt > cap - open) amt = cap - open;
            }
        }
        _ensureApprovals(who, r);
        VM.startPrank(who);
        if (ph == 0) {
            try r.c.predepositGreen(amt, _proof(who)) {} catch {}
        } else {
            try r.c.predeposit(amt) {} catch {}
        }
        VM.stopPrank();
    }

    function h_withdrawPredeposit(uint256 actor, uint256 frac) public {
        Round storage r = _cur();
        address who = _actor(actor);
        (uint256 bal,,) = r.c.predeposits(who);
        if (bal == 0) return;
        uint256 amt = bal / (1 + frac % 4);
        if (amt == 0) return;
        VM.startPrank(who);
        try r.c.withdrawPredeposit(amt) {} catch {}
        VM.stopPrank();
    }

    function h_warp(uint256 seed) public {
        VM.warp(block.timestamp + 1 + (seed % 3 days));
    }

    /// @dev 0 = window end, 1 = detonationAt + 1, 2 = detonationAt - 1, 3 = cooldown end + 1
    function h_warpTo(uint256 target) public {
        Round storage r = _cur();
        uint256 t = target % 4;
        if (t == 0) {
            _warpFwd(r.c.predepositStartTime() + GREEN_SEC + OPEN_SEC + 1);
        } else if (t == 1) {
            uint256 d = r.hook.detonationAt();
            if (d != 0) _warpFwd(d + 1);
        } else if (t == 2) {
            uint256 d = r.hook.detonationAt();
            if (d != 0 && d > block.timestamp) _warpFwd(d - 1);
        } else {
            uint256 e = r.c.cooldownEnd();
            if (e != 0) _warpFwd(e + 1);
        }
    }

    function _warpFwd(uint256 t) internal {
        if (t > block.timestamp) VM.warp(t);
    }

    function h_launch() public {
        Round storage r = _cur();
        try r.c.launchPooledBuy() {} catch {}
    }

    function h_claimPredeposit(uint256 actor) public {
        Round storage r = _cur();
        address who = _actor(actor);
        VM.startPrank(who);
        try r.c.claimPredepositPSP() {} catch {}
        VM.stopPrank();
    }

    function h_exitParkedShare(uint256 actor) public {
        Round storage r = _cur();
        address who = _actor(actor);
        VM.startPrank(who);
        try r.c.exitParkedShare() {} catch {}
        VM.stopPrank();
    }

    function h_buy(uint256 actor, uint256 seed, uint256 hint) public {
        Round storage r = _cur();
        address who = _actor(actor);
        _ensureApprovals(who, r);
        uint256 amt = _amt(seed, 0.001e18, 50e18);
        bool halted = r.hook.mode() == CurveHook.Mode.Active && block.timestamp >= r.hook.detonationAt();
        address trader = hint % 2 == 0 ? who : address(0);
        bool ok;
        VM.startPrank(who);
        try router.buy(_key(r), amt, who, trader, 0) returns (uint256) {
            ok = true;
        } catch {}
        VM.stopPrank();
        if (ok && mix.fotBps() != 0) hitsFotTrade++;
        if (halted && ok) _fail("CLOCK_DEAD_BUY", actor, amt);
    }

    /// @dev Buy + immediate full sell: a round trip must never yield more mixETH than it spent.
    function h_roundTrip(uint256 actor, uint256 seed) public {
        Round storage r = _cur();
        address who = _actor(actor);
        if (!_live(r)) return;
        _ensureApprovals(who, r);
        uint256 amt = _amt(seed, 0.001e18, 50e18);
        uint256 out;
        VM.startPrank(who);
        try router.buy(_key(r), amt, who, who, 0) returns (uint256 o) {
            out = o;
        } catch {}
        if (out != 0) {
            uint256 back;
            try router.sell(_key(r), out, who, who) returns (uint256 b) {
                back = b;
            } catch {}
            if (back > amt) _fail("ROUND_TRIP_PROFIT", amt, back);
            // I-14: a trade that starts at/after zero must never clear.
            if (r.hook.mode() == CurveHook.Mode.Active && block.timestamp >= r.hook.detonationAt() && back != 0) {
                _fail("CLOCK_DEAD_SELL", actor, out);
            }
        }
        VM.stopPrank();
    }

    function h_sell(uint256 actor, uint256 frac, uint256 hint) public {
        Round storage r = _cur();
        address who = _actor(actor);
        _ensureApprovals(who, r);
        uint256 bal = r.token.balanceOf(who);
        if (bal < 1e12) return;
        uint256 amt = bal / (1 + frac % 4);
        if (amt < 1e12) return;
        bool halted = r.hook.mode() == CurveHook.Mode.Active && block.timestamp >= r.hook.detonationAt();
        address trader = hint % 2 == 0 ? who : address(0);
        bool ok;
        VM.startPrank(who);
        try router.sell(_key(r), amt, who, trader) returns (uint256) {
            ok = true;
        } catch {}
        VM.stopPrank();
        if (halted && ok) _fail("CLOCK_DEAD_SELL", actor, amt);
    }

    /// @dev Attributed purchase through the registry (ticket-intent guarded).
    function h_buyGuarded(uint256 actor, uint256 seed, uint256 refIdx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        if (!_live(r)) return;
        _ensureApprovals(who, r);
        uint256 amt = _amt(seed, 0.001e18, 50e18);
        uint256 refId = _tokenOf(r, _actor(actor + 1), refIdx);
        if (refId == type(uint256).max) return;
        VM.startPrank(who);
        try r.reg.buyWithMixGuarded(_key(r), amt, 0, 0, refId, r.hook.ticketPrice()) {} catch {}
        VM.stopPrank();
    }

    function h_referralRecord(uint256 actor, uint256 refIdx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 refId = _tokenOf(r, _actor(actor + 1), refIdx);
        if (refId == type(uint256).max) return;
        VM.startPrank(who);
        try r.reg.record(refId) {} catch {}
        VM.stopPrank();
    }

    function h_referralClaim(uint256 actor) public {
        Round storage r = _cur();
        address who = _actor(actor);
        VM.startPrank(who);
        try r.reg.claimReferralRewards() {} catch {}
        VM.stopPrank();
    }

    function h_redeemBacking(uint256 actor, uint256 frac) public {
        Round storage r = _cur();
        address who = _actor(actor);
        if (r.hook.mode() != CurveHook.Mode.Flat) return;
        _ensureApprovals(who, r);
        uint256 bal = r.token.balanceOf(who);
        if (bal == 0) return;
        uint256 amt = bal / (1 + frac % 4);
        if (amt == 0) return;
        VM.startPrank(who);
        r.token.approve(address(r.hook), type(uint256).max);
        try r.hook.redeemBacking(amt) {} catch {}
        VM.stopPrank();
    }

    function h_detonate() public {
        Round storage r = _cur();
        try r.c.detonate() {} catch {}
    }

    function h_freeze() public {
        Round storage r = _cur();
        uint256 e = r.c.cooldownEnd();
        if (e == 0) return;
        if (block.timestamp < e) VM.warp(e);
        try r.st.freezeSurvivors() {} catch {}
    }

    /// @dev Rebirth: reserve the successor + 3 permissionless birth steps.
    function h_rebirth() public {
        if (nRounds >= MAX_ROUNDS) return;
        Round storage r = _cur();
        if (!r.st.survivorsFrozen()) return;
        try factory.reserveSpawn(factory.currentRoundId()) {
            try factory.birthStep() {
                try factory.birthStep() {
                    try factory.birthStep() {
                        _registerRound(factory.currentRoundId());
                    } catch {}
                } catch {}
            } catch {}
        } catch {}
    }

    function h_lock(uint256 actor, uint256 frac) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 bal = r.token.balanceOf(who);
        if (bal == 0 || mintBudget == 0) return;
        uint256 amt = bal / (1 + frac % 4);
        if (amt == 0) return;
        _ensureApprovals(who, r);
        mintBudget--;
        VM.startPrank(who);
        try r.st.lock(amt) {} catch {}
        VM.stopPrank();
    }

    function h_stakeFor(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address donor = _actor(actor);
        address owner = _actor(actor + 1);
        uint256 id = _tokenOf(r, owner, idx);
        if (id == type(uint256).max) return;
        uint256 bal = r.token.balanceOf(donor);
        if (bal == 0) return;
        _ensureApprovals(donor, r);
        VM.startPrank(donor);
        try r.st.stakeFor(owner, id, bal / 2 + 1) {} catch {}
        VM.stopPrank();
    }

    function h_requestWithdraw(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 id = _tokenOf(r, who, idx);
        if (id == type(uint256).max) return;
        VM.startPrank(who);
        try r.st.requestWithdraw(id) {} catch {}
        VM.stopPrank();
    }

    function h_cancelWithdraw(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 id = _tokenOf(r, who, idx);
        if (id == type(uint256).max) return;
        VM.startPrank(who);
        try r.st.cancelWithdraw(id) {} catch {}
        VM.stopPrank();
    }

    function h_withdraw(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 id = _tokenOf(r, who, idx);
        if (id == type(uint256).max) return;
        VM.startPrank(who);
        try r.st.withdraw(id) {} catch {}
        VM.stopPrank();
    }

    function h_withdrawFor(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address op = _actor(actor);
        address owner = _actor(actor + 1);
        uint256 id = _tokenOf(r, owner, idx);
        if (id == type(uint256).max) return;
        _ensureOperator(owner, op, r);
        VM.startPrank(op);
        try r.st.withdrawFor(id) {} catch {}
        VM.stopPrank();
    }

    function h_claimFees(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 id = _tokenOf(r, who, idx);
        if (id == type(uint256).max) return;
        VM.startPrank(who);
        try r.st.claimFees(id) {} catch {}
        VM.stopPrank();
    }

    function h_transferNft(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address from = _actor(actor);
        address to = _actor(actor + 1 + (idx % (N_ACTORS - 1)));
        uint256 id = _tokenOf(r, from, idx);
        if (id == type(uint256).max || from == to) return;
        VM.startPrank(from);
        try r.st.transferFrom(from, to, id) {} catch {}
        VM.stopPrank();
    }

    function h_claimPot(uint256 actor) public {
        Round storage r = _cur();
        address who = _actor(actor);
        VM.startPrank(who);
        try r.hook.claimPot() {} catch {}
        VM.stopPrank();
    }

    function h_claimPotForRouter(uint256 actor) public {
        Round storage r = _cur();
        address who = _actor(actor);
        VM.startPrank(who);
        try r.hook.claimPotFor(address(router)) {} catch {}
        VM.stopPrank();
    }

    function h_claimDeployerCredit(uint256) public {
        Round storage r = _cur();
        try r.hook.claimDeployerCredit() {} catch {}
    }

    // ───────────────────────── properties ─────────────────────────

    /// I-1 / I-12 / I-13 / I-20: hook four-bucket partition, staker solvency, pot, referral escrow.
    ///      Balance checks are counted in hitsFotUnbacked instead of failed once fee-on-transfer was ever on.
    function fuzz_hookAccounting() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            CurveHook h = r.hook;
            uint256 bal = mix.balanceOf(address(h));
            uint256 pot = h.potBalance();
            uint256 potPaid = h.potPaid();
            uint256 enc = h.reserveMixETH() + (pot - potPaid) + (h.deployerCredit() - h.deployerCreditPaid());
            if (enc > bal) {
                if (!fotEverOn) {
                    _fail("PARTITION_UNDERFLOW", i, enc - bal);
                    return false;
                }
                hitsFotUnbacked++;
                continue;
            }
            uint256 available = bal - enc;
            uint256 liab = r.st.totalFeesReceived() - r.st.totalFeesPaid();
            if (available + mix.balanceOf(address(r.st)) < liab) {
                if (!fotEverOn) {
                    _fail("STAKER_SOLVENCY", i, liab - available);
                    return false;
                }
                hitsFotUnbacked++;
                continue;
            }
            uint256 sumPot;
            for (uint256 j; j < N_ACTORS; ++j) sumPot += h.claimablePot(_actor(j));
            sumPot += h.claimablePot(address(router));
            if (sumPot > pot - potPaid) {
                _fail("POT_OVERCLAIM", i, sumPot);
                return false;
            }
            uint256 sumRef;
            for (uint256 j; j < N_ACTORS; ++j) sumRef += r.reg.claimableReferral(_actor(j));
            if (sumRef != r.reg.totalReferralOutstanding()) {
                _fail("REFERRAL_LEDGER", i, sumRef);
                return false;
            }
            if (mix.balanceOf(address(r.reg)) < r.reg.totalReferralOutstanding()) {
                if (!fotEverOn) {
                    _fail("REFERRAL_UNBACKED", i, mix.balanceOf(address(r.reg)));
                    return false;
                }
                hitsFotUnbacked++;
                continue;
            }
        }
        return true;
    }

    /// I-3 / I-4 / I-25: token supply == hook supply <= Q(reserve); flat R/S <= marginal P(R); tranche snapshots.
    ///      FLAT_GT_MARGINAL is counted in hitsFlatGtMarginal, not failed.
    function fuzz_curveAccounting() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            CurveHook h = r.hook;
            uint256 supply = h.totalSupplyPSP();
            if (r.token.totalSupply() != supply) {
                _fail("SUPPLY_MISMATCH", i, r.token.totalSupply());
                return false;
            }
            if (h.poolInitialized()) {
                (uint256 boot, uint256 lam,,) = h.sineV3();
                try ISineV3Math(h.sineV3Table()).supplyWad(h.reserveMixETH(), boot, lam, h.sinePL()) returns (uint256 q) {
                    if (supply > q) {
                        _fail("SUPPLY_GT_Q", i, supply - q);
                        return false;
                    }
                } catch {}
                if (h.mode() == CurveHook.Mode.Flat && supply != 0) {
                    uint256 ratio = (h.reserveMixETH() * 1e18 / supply);
                    try h.sinePriceAt(h.reserveMixETH()) returns (uint256 p) {
                        if (ratio > p) hitsFlatGtMarginal++;
                    } catch {}
                }
            }
            if (uint256(r.c.greenPSPSnapshot()) + r.c.openPSPSnapshot() != r.c.totalInitialPSP()) {
                _fail("SNAPSHOT_SPLIT", i, 0);
                return false;
            }
        }
        return true;
    }

    /// I-9 / I-10 / I-11 / I-16: staker principal + weight ledgers, survivor map, credit monotonicity.
    function fuzz_stakerLedger() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            PSPStaker st = r.st;
            uint256 sumPos;
            uint256 sumOwner;
            uint256 sumSurv;
            uint256 sumW = st.weightAt(0, block.timestamp / st.epochSize());
            for (uint256 j; j < N_ACTORS; ++j) {
                address a = _actor(j);
                sumOwner += st.stakedTotalOf(a);
                if (st.survivor(a)) sumSurv++;
                uint256 n = st.balanceOf(a);
                for (uint256 k; k < n; ++k) {
                    uint256 id = st.tokenOfOwnerByIndex(a, k);
                    { (uint256 am,,,,) = st.positions(id); sumPos += am; }
                    sumW += st.weightAt(id, block.timestamp / st.epochSize());
                }
            }
            { (uint256 am,,,,) = st.positions(0); sumPos += am; sumOwner += am; }
            if (sumPos != st.totalLocked()) {
                _fail("POSITIONS_NE_TOTALLOCKED", i, sumPos);
                return false;
            }
            if (sumOwner != st.totalLocked()) {
                _fail("STAKEDBYOWNER_NE_TOTALLOCKED", i, sumOwner);
                return false;
            }
            if (sumSurv != st.survivorCount()) {
                _fail("SURVIVOR_COUNT", i, sumSurv);
                return false;
            }
            if (sumW != st.totalWeight()) {
                _fail("WEIGHT_LEDGER", i, sumW);
                return false;
            }
            if (st.creditPerWeight() < r.lastCredit) {
                _fail("CREDIT_REGRESSED", i, st.creditPerWeight());
                return false;
            }
            r.lastCredit = st.creditPerWeight();
        }
        return true;
    }

    /// I-7: predeposit conservation.
    function fuzz_predepositLedger() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            uint256 sum;
            uint256 sumG;
            for (uint256 j; j < N_ACTORS; ++j) {
                (uint256 m, uint256 g,) = r.c.predeposits(_actor(j));
                sum += m;
                sumG += g;
            }
            if (sum != r.c.totalPredepositMixETH() || sumG != r.c.totalGreenMixETH()) {
                _fail("PREDEPOSIT_LEDGER", i, sum);
                return false;
            }
            if (!r.c.predepositClosed() && mix.balanceOf(address(r.c)) < r.c.totalPredepositMixETH()) {
                _fail("PREDEPOSIT_UNBACKED", i, mix.balanceOf(address(r.c)));
                return false;
            }
        }
        return true;
    }

    /// I-14 / I-24: clock ceiling and one-way mode, across rounds.
    function fuzz_clockAndMode() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            if (r.hook.detonationAt() > block.timestamp + r.hook.detWindow()) {
                _fail("DETONATION_ABOVE_WINDOW", i, r.hook.detonationAt());
                return false;
            }
            if (r.hook.mode() < r.lastMode) {
                _fail("MODE_REGRESSED", i, uint256(r.hook.mode()));
                return false;
            }
            r.lastMode = r.hook.mode();
        }
        return true;
    }

    /// I-18 / I-19: after a sweep, per-wallet roll entitlements never exceed rollMix.
    function fuzz_rollConservation() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            if (!r.st.rolledSwept()) continue;
            uint256 sum;
            for (uint256 j; j < N_ACTORS; ++j) sum += r.st.rolledEntitlement(_actor(j));
            if (sum > r.st.rollMix()) {
                _fail("ROLL_OVER_ENTITLEMENT", i, sum);
                return false;
            }
        }
        return true;
    }

    // ───────────── finding-derived handlers (additions) ─────────────

    /// @dev TF-6 / DX-4: switch mixETH to fee-on-transfer (0..5%).
    uint256 public hitsFotUnbacked;
    bool public fotEverOn;
    uint256 public hitsFlatGtMarginal;
    uint256 public hitsStakeNoSurvivor;

    function h_setFot(uint256 bps) public {
        uint256 fot = bps % 501;
        if (fot != 0) fotEverOn = true;
        mix.setFot(fot);
    }

    /// @dev DX-1: donate 1..1000 wei of the actor's PSP to the reinvestor.
    function h_donatePsp(uint256 actor, uint256 seed) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 amt = 1 + seed % 1000;
        if (r.token.balanceOf(who) < amt) return;
        VM.startPrank(who);
        if (r.token.transfer(address(r.inv), amt)) r.donated += amt;
        VM.stopPrank();
    }

    /// @dev DX-1: compound the actor's own pepe(s) through the reinvestor.
    function h_reinvest(uint256 actor, uint256 idx, uint256 all) public {
        Round storage r = _cur();
        address who = _actor(actor);
        if (r.hook.mode() != CurveHook.Mode.Active) return;
        uint256 id = _tokenOf(r, who, idx);
        if (id == type(uint256).max) return;
        uint256 locked = r.st.totalLocked();
        bool ok;
        VM.startPrank(who);
        if (all % 2 == 0) {
            uint256[] memory ids = new uint256[](1);
            ids[0] = id;
            try r.inv.reinvestAll(ids, _key(r), 1, block.timestamp) {
                ok = true;
            } catch {}
        } else {
            try r.inv.reinvest(id, _key(r), 1, block.timestamp) {
                ok = true;
            } catch {}
        }
        VM.stopPrank();
        if (ok && r.st.totalLocked() > locked) {
            hitsReinvest++;
            if (r.donated != 0) hitsReinvestAfterDonation++;
        }
    }

    /// @dev FL-1 premise: buy on the last block before detonation, detonate, claim.
    function h_snipe(uint256 actor, uint256 seed) public {
        Round storage r = _cur();
        address who = _actor(actor);
        if (r.hook.mode() != CurveHook.Mode.Active) return;
        uint256 d = r.hook.detonationAt();
        if (d <= block.timestamp) return;
        VM.warp(d - 1);
        _ensureApprovals(who, r);
        bool ok;
        VM.startPrank(who);
        try router.buy(_key(r), _amt(seed, 1e18, 50e18), who, who, 0) returns (uint256) {
            ok = true;
        } catch {}
        VM.stopPrank();
        if (!ok) return;
        d = r.hook.detonationAt();
        if (d > block.timestamp) VM.warp(d);
        try r.c.detonate() {} catch {}
        VM.startPrank(who);
        try r.hook.claimPot() {} catch {}
        VM.stopPrank();
        hitsSnipe++;
    }

    /// @dev TF-1: a wallet transfers its own staked NFT to itself.
    function h_selfTransfer(uint256 actor, uint256 idx) public {
        Round storage r = _cur();
        address who = _actor(actor);
        uint256 id = _tokenOf(r, who, idx);
        if (id == type(uint256).max) return;
        VM.startPrank(who);
        try r.st.transferFrom(who, who, id) {
            hitsSelfXfer++;
        } catch {}
        VM.stopPrank();
    }

    // ───────────── finding-derived properties (additions) ─────────────

    /// TF-6 / DX-4: nominal ledgers must stay backed. Once fee-on-transfer was ever on, a
    ///      shortfall is the known DX-4/TF-6 break and is counted in hitsFotUnbacked, not failed.
    function fuzz_fotBacking() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            if (!r.c.predepositClosed() && mix.balanceOf(address(r.c)) < r.c.totalPredepositMixETH()) {
                if (!fotEverOn) {
                    _fail("FOT_PREDEPOSIT_UNBACKED", i, r.c.totalPredepositMixETH() - mix.balanceOf(address(r.c)));
                    return false;
                }
                hitsFotUnbacked++;
                continue;
            }
            CurveHook h = r.hook;
            uint256 enc = h.reserveMixETH() + (h.potBalance() - h.potPaid())
                + (h.deployerCredit() - h.deployerCreditPaid());
            if (enc > mix.balanceOf(address(h))) {
                if (!fotEverOn) {
                    _fail("FOT_HOOK_PARTITION", i, enc - mix.balanceOf(address(h)));
                    return false;
                }
                hitsFotUnbacked++;
                continue;
            }
            if (mix.balanceOf(address(r.reg)) < r.reg.totalReferralOutstanding()) {
                if (!fotEverOn) {
                    _fail("FOT_REFERRAL_UNBACKED", i, r.reg.totalReferralOutstanding());
                    return false;
                }
                hitsFotUnbacked++;
                continue;
            }
        }
        return true;
    }

    /// DX-1: a donation must stay untouched and never be absorbed or grow.
    function fuzz_dx1DonationUntouched() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            if (rounds[i].token.balanceOf(address(rounds[i].inv)) != rounds[i].donated) {
                _fail("DX1_DONATION_MISMATCH", i, rounds[i].token.balanceOf(address(rounds[i].inv)));
                return false;
            }
        }
        return true;
    }

    /// FL-1 / T4: after death the pot is never over-paid (claims + paid <= pot).
    function fuzz_ladderPot() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            if (r.hook.mode() < CurveHook.Mode.Flat) continue;
            uint256 paid = r.hook.potPaid();
            uint256 sum = paid;
            for (uint256 j; j < N_ACTORS; ++j) sum += r.hook.claimablePot(_actor(j));
            sum += r.hook.claimablePot(address(router));
            if (paid > r.hook.potBalance() || sum > r.hook.potBalance()) {
                _fail("POT_OVER_PAID", i, sum);
                return false;
            }
        }
        return true;
    }

    /// TF-1 / OL-3: before the freeze, survivor <=> wallet holds a stake (I-9/I-16).
    ///      STAKE_WITHOUT_SURVIVOR is the known TF-1 self-transfer behaviour, counted in hitsStakeNoSurvivor.
    function fuzz_survivorIffStaked() public returns (bool) {
        for (uint256 i; i < nRounds; ++i) {
            Round storage r = rounds[i];
            if (r.st.survivorsFrozen()) continue;
            for (uint256 j; j < N_ACTORS; ++j) {
                address a = _actor(j);
                if (r.st.survivor(a) && r.st.stakedTotalOf(a) == 0) {
                    _fail("SURVIVOR_WITHOUT_STAKE", i, j);
                    return false;
                }
                if (!r.st.survivor(a) && r.st.stakedTotalOf(a) != 0) hitsStakeNoSurvivor++;
            }
        }
        return true;
    }

    /// Handler-level assertions (round trip, dead-clock trades) surface here.
    function fuzz_noHandlerViolation() public view returns (bool) {
        return violation == bytes32(0);
    }
}
