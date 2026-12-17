// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {PSPFactory} from "../src/PSPFactory.sol";
import {PSPToken} from "../src/PSPToken.sol";
import {PSPStaker} from "../src/PSPStaker.sol";
import {PSPReferralRegistry} from "../src/PSPReferralRegistry.sol";
import {PSPZapIn} from "../src/PSPZapIn.sol";
import {PSPZapOut} from "../src/PSPZapOut.sol";
import {CurveHook} from "../src/CurveHook.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";

import {Curve1Zones} from "../src/curves/Curve1Zones.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";

/// @title DeploymentSupport
/// @notice Shared release configuration and read-only checks before broadcasts.
abstract contract DeploymentSupport is Script {
    address internal constant BASE_SEPOLIA_PM = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    // Reservation mining uses fresh block entropy, so a successful simulation's
    // gas usage is not a bound for the actual transaction. Leave room for the
    // factory's 131,072-candidate scan while staying below Base Sepolia's cap.
    uint256 internal constant GENESIS_RESERVATION_GAS = 15_000_000;

    function _validateModes(bool anvil, bool testnet) internal view {
        require(!(anvil && testnet), "PSP_ANVIL conflicts with PSP_TESTNET");
        require(
            bytes(vm.envOr("PSP_GREEN_CSV", string(""))).length == 0,
            "PSP_GREEN_CSV is retired: the round-1 IBCO has no whitelist"
        );
        if (anvil) require(block.chainid == 31337, "mock deployment requires local chain 31337");
    }

    function _validatePoolManager(address pm, bool testnet) internal view {
        if (testnet) {
            require(block.chainid == 84532, "testnet deployment requires Base Sepolia 84532");
            require(pm == BASE_SEPOLIA_PM, "wrong Base Sepolia PoolManager");
        }
        require(pm.code.length != 0, "PoolManager has no code");
    }

    /// @dev Greenlist-IBCO (rules v4): packed slot [0] is the GREEN window
    ///      of every rebirth (PSP_GREEN_SEC, default 1 day). The open window
    ///      rides the factory: genesisOpenWindowSec for the round-1 IBCO
    ///      (PSP_GENESIS_OPEN_SEC, default 7 days) and openWindowSec for
    ///      every rebirth (PSP_OPEN_SEC, default 1 day), both wired by
    ///      DeployPSP.
    ///      The old PSP_PREDEPOSIT_SEC knob is RETIRED — setting it fails
    ///      loudly instead of silently shaping a different window.
    function _testnetTimings() internal view returns (uint256) {
        require(
            bytes(vm.envOr("PSP_PREDEPOSIT_SEC", string(""))).length == 0,
            "PSP_PREDEPOSIT_SEC is retired under predeposit rules v3 (use PSP_GREEN_SEC)"
        );
        return CurveMath.packTimingsCapped(
            vm.envOr("PSP_GREEN_SEC", uint256(1 days)),
            vm.envOr("PSP_VEST_SEC", uint256(28 days)),
            vm.envOr("PSP_DET_SEC", uint256(69 hours + 4 minutes + 20 seconds)),
            vm.envOr("PSP_WALLET_CAP_MIX", uint256(0))
        );
    }

    function _htmlPath(bool testnet) internal view returns (string memory) {
        return vm.envOr("PSP_HTML", testnet ? string("script/testnet-status.html") : string("script/app.html"));
    }

    function _validateFactory(PSPFactory factory, bool testnet) internal view {
        require(address(factory).code.length != 0, "factory has no code");
        _validatePoolManager(address(factory.poolManager()), testnet);
        require(address(factory.mixETH()).code.length != 0, "mixETH has no code");
        require(IERC20Metadata(address(factory.mixETH())).decimals() == 18, "mixETH must use 18 decimals");
        require(factory.descriptor().code.length != 0, "factory descriptor missing");
        require(factory.useSine(), "factory sine configuration missing");
    }

    /// @dev Resume from the deployed factory's timing profile and current phase.
    /// Never re-reserve a partially completed genesis or repeat a finished step.
    function _completeGenesis(PSPFactory factory) internal {
        if (factory.currentRoundId() != 0) return;
        if (!factory.reservationActive()) {
            require(factory.owner() == msg.sender, "genesis reservation requires factory owner");
            CurveMath.CurveConfig memory config = Curve1Zones.config();
            config.timings = factory.roundTimings();
            vm.startBroadcast(msg.sender);
            factory.reserveGenesis{gas: GENESIS_RESERVATION_GAS}(PSPFactory.RoundParams({
                name: "Positive Sum Pepes", symbol: "PSP", curveConfig: config
            }));
            vm.stopBroadcast();
        }
        for (uint256 i; i < 3 && factory.currentRoundId() == 0; ++i) {
            vm.startBroadcast(msg.sender);
            factory.birthStep();
            vm.stopBroadcast();
        }
        require(factory.currentRoundId() == 1 && !factory.reservationActive(), "genesis birth incomplete");
    }

    function _validateZapIn(address zap, PSPFactory factory) internal view {
        require(zap.code.length != 0, "ZapIn has no code");
        require(address(PSPZapIn(zap).mixETH()) == address(factory.mixETH()), "ZapIn mixETH mismatch");
        require(address(PSPZapIn(zap).poolManager()) == address(factory.poolManager()), "ZapIn PoolManager mismatch");
        // AUD-14 compatibility probe. A zero trader reverts before token access.
        // This checks the owner-attribution API, not executable source identity.
        PoolKey memory key;
        (bool ok, bytes memory result) = zap.staticcall(abi.encodeCall(
            PSPZapIn.buyWithMixFor, (key, 0, 0, 0, address(0))
        ));
        require(!ok && keccak256(result) == keccak256(abi.encodeWithSelector(PSPZapIn.ZeroTrader.selector)),
            "ZapIn owner attribution unavailable");
    }

    function _validateZapOut(address zap, PSPFactory factory) internal view {
        require(zap.code.length != 0, "ZapOut has no code");
        require(address(PSPZapOut(payable(zap)).mixETH()) == address(factory.mixETH()), "ZapOut mixETH mismatch");
        require(address(PSPZapOut(payable(zap)).poolManager()) == address(factory.poolManager()), "ZapOut PoolManager mismatch");
    }

    function _validateCurrentRound(PSPFactory factory, uint256 roundId) internal view returns (PSPFactory.Round memory r) {
        require(roundId != 0 && roundId == factory.currentRoundId(), "select the completed current round");
        require(!factory.reservationActive(), "finish reserved birth first");
        r = factory.getRound(roundId);
        require(address(r.controller).code.length != 0 && address(r.hook).code.length != 0
            && address(r.token).code.length != 0, "round code missing");
        require(!r.destroyed && uint8(r.hook.mode()) < uint8(CurveHook.Mode.Flat), "round already settled");
        require(r.controller.factory() == address(factory) && r.controller.factoryRoundId() == roundId,
            "controller factory mismatch");
        require(r.controller.getPSP() == address(r.token) && address(r.controller.mixETH()) == address(factory.mixETH()),
            "controller token mismatch");
        require(r.controller.hookAddress() == address(r.hook) && address(r.hook.controller()) == address(r.controller)
            && r.token.controller() == address(r.controller), "round wiring mismatch");
        require(address(r.hook.poolManager()) == address(factory.poolManager()), "hook PoolManager mismatch");
        // v3 game rules: the minimum IS the live ticket price (both read the
        // same pot), tickets are pot-priced, and the round's hook is pinned
        // to the factory's exact settlement helper.
        require(r.hook.TICKET_RULES_VERSION() == 3 && r.hook.SINE_RULES_VERSION() == 3
            && r.hook.MIN_BUY_INPUT() == r.hook.ticketPrice() && r.hook.TIME_PER_UNIT() == 69,
            "game rules mismatch");
        require(r.hook.sineV3Table() == factory.sineV3Table() && r.hook.sinePL() == factory.gameSinePL(),
            "sine v3 helper or launch price mismatch");
        // Greenlist-IBCO rules v4: version, both windows, the cooldown, and
        // the greenlist sizing must match the deploy env exactly. Round 1 is
        // the open IBCO: NO greenlist (one pool, PREDEPOSIT_CAP) and the
        // genesis window; every rebirth takes the open window.
        require(r.controller.PREDEPOSIT_RULES_VERSION() == 4 && r.controller.PREDEPOSIT_CAP() == 1000 ether,
            "predeposit rules mismatch");
        PSPStaker prevStaker = r.controller.PREV_STAKER();
        bool genesis = address(prevStaker) == address(0);
        require(!genesis || r.controller.GREEN_PER_WALLET() == 0, "round 1 must not carry a greenlist");
        require(
            r.controller.GREEN_DURATION() == vm.envOr("PSP_GREEN_SEC", uint256(1 days))
                && r.controller.OPEN_DURATION()
                    == vm.envOr(genesis ? "PSP_GENESIS_OPEN_SEC" : "PSP_OPEN_SEC", genesis ? uint256(7 days) : uint256(1 days)),
            "green/open window mismatch"
        );
        require(factory.genesisOpenWindowSec() == uint64(vm.envOr("PSP_GENESIS_OPEN_SEC", uint256(7 days)))
            && factory.openWindowSec() == uint64(vm.envOr("PSP_OPEN_SEC", uint256(1 days))), "factory open windows mismatch");
        require(r.controller.COOLDOWN_DURATION() == factory.cooldownWindowSec()
            && factory.cooldownWindowSec() == uint64(vm.envOr("PSP_COOLDOWN_SEC", uint256(1 days))),
            "cooldown window mismatch");
        // Greenlist sizing (rules v4): round 1 = none; rebirths = previous
        // round's frozen survivor count. N == 0 disables the green phase;
        // otherwise the cap is 500 mixETH / N exactly as the controller
        // computes it at birth.
        uint256 n = genesis ? 0 : prevStaker.survivorCount();
        require(r.controller.GREEN_PER_WALLET() == (n == 0 ? 0 : 500 ether / n), "greenlist sizing mismatch");
        require(r.controller.OPEN_PER_WALLET() == 10 ether, "open per-wallet cap mismatch");
        PSPStaker staker = r.controller.staker();
        require(address(staker).code.length != 0 && address(staker.controller()) == address(r.controller)
            && address(staker.psp()) == address(r.token), "staker wiring mismatch");
        // Fresh deploys carry ON-CHAIN ART RELEASE 3 (420 edition): the
        // staker freezes its descriptor's ART_VERSION, so PEPE_DNA_VERSION 3
        // proves both the v3 descriptor and the matching collision codec.
        require(staker.NFT_INTERFACE_VERSION() == 1 && staker.PEPE_DNA_VERSION() == 3
            && staker.supportsInterface(0x80ac58cd), "NFT capabilities missing");
        require(staker.descriptor() == factory.descriptor(), "staker descriptor mismatch");
        PSPReferralRegistry registry = PSPReferralRegistry(factory.referralRegistryOf(roundId));
        require(address(registry).code.length != 0 && address(registry) == address(r.hook.referralRegistry())
            && address(registry.staker()) == address(staker), "referral wiring mismatch");
        require(registry.PURCHASE_REFERRAL_VERSION() == 1, "atomic referral purchases missing");
    }

    function _roundParams(uint256 timings) internal pure returns (PSPFactory.RoundParams memory) {
        // Sine-only (scoopy 2026-08-30): the zone config is creation-code
        // SHAPE — the armed sine overrides all zone pricing at launch. The
        // 1-zone shape is the smallest legal config, keeping the staged
        // create2 initcodes (and birth gas) lean.
        CurveMath.CurveConfig memory cc = Curve1Zones.config();
        cc.timings = timings;
        return PSPFactory.RoundParams({
            name: "Positive Sum Pepes",
            symbol: "PSP",
            curveConfig: cc
        });
    }

    /// @dev Sine rules v3 (2026-09-14): one continuous curve; the only
    ///      deployment knob left is the launch spot price P_L (default
    ///      0.000075 mixETH/PSP). The v2 overrides are RETIRED — setting
    ///      any of them fails loudly instead of being silently ignored.
    function _sinePL() internal view returns (uint128) {
        string[5] memory retired = [
            "PSP_SINE_P0",
            "PSP_SINE_PREK",
            "PSP_SINE_PTARGET",
            "PSP_SINE_TARGET_RESERVE",
            "PSP_SINE_AMPBPS"
        ];
        for (uint256 i; i < retired.length; ++i) {
            require(bytes(vm.envOr(retired[i], string(""))).length == 0,
                string.concat(retired[i], " is retired under sine rules v3"));
        }
        uint256 pL = vm.envOr("PSP_SINE_PL", uint256(75_000_000_000_000)); // 0.000075
        require(pL >= 1e9 && pL <= 1e18, "PSP_SINE_PL out of bounds");
        return uint128(pL);
    }
}
