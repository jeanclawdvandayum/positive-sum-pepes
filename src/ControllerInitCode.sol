// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {RoundController} from "./RoundController.sol";
import {PSPToken} from "./PSPToken.sol";
import {PSPStaker} from "./PSPStaker.sol";
import {StakerDeployer} from "./StakerDeployer.sol";
import {CurveMath} from "./libraries/CurveMath.sol";
import {SSTORE2} from "solady/src/utils/SSTORE2.sol";
import {LibBytes} from "solady/src/utils/LibBytes.sol";

/// @title ControllerInitCode — the single on-chain home of RoundController's creation code
/// @notice EIP-170 vessel arithmetic: ControllerDeployer's runtime embedded
///         `type(RoundController).creationCode` (~21.6KB) under three
///         deploy/predict wrappers and outgrew its 24,000-byte internal
///         budget (24,227B observed). Same AUD-10 shape as HookInitCode: the
///         literal lives HERE as two STOP-prefixed SSTORE2 shards written at
///         construction, and the vessel carries only machinery. Byte identity
///         with `type(RoundController).creationCode` holds by construction,
///         so every CREATE2 landing and every plain-CREATE nonce derivation is
///         unchanged.
contract ControllerInitCode {
    address public immutable first;
    address public immutable second;

    constructor() {
        bytes memory code = type(RoundController).creationCode;
        uint256 middle = code.length / 2;
        first = SSTORE2.write(LibBytes.slice(code, 0, middle));
        second = SSTORE2.write(LibBytes.slice(code, middle));
    }

    /// @notice The bare creation program — the raw-calldata deploy path
    ///         appends its own constructor-arg tail.
    function creationCode() external view returns (bytes memory) {
        return bytes.concat(SSTORE2.read(first), SSTORE2.read(second));
    }

    /// @notice Canonical controller initCode: creation code ++ the standard
    ///         abi encoding of the constructor args. Both the salted deploy
    ///         and the address prediction read this one construction.
    function controllerInitCode(
        PSPToken token,
        IERC20 mixETH,
        CurveMath.CurveConfig calldata config,
        address ownerFactory,
        address descriptor,
        StakerDeployer stakerDeployer,
        uint64 greenSec,
        uint64 openSec,
        bytes32 greenRoot,
        uint256 csvCount,
        uint256 openPerWalletWad,
        uint64 cooldownSec,
        PSPStaker prevStaker
    ) external view returns (bytes memory) {
        return bytes.concat(
            SSTORE2.read(first),
            SSTORE2.read(second),
            abi.encode(
                token, mixETH, config, ownerFactory, descriptor, stakerDeployer,
                greenSec, openSec, greenRoot, csvCount, openPerWalletWad, cooldownSec, prevStaker
            )
        );
    }
}
