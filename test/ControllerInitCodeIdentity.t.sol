// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ControllerInitCode} from "../src/ControllerInitCode.sol";
import {RoundController} from "../src/RoundController.sol";
import {PSPStaker} from "../src/PSPStaker.sol";
import {PSPToken} from "../src/PSPToken.sol";
import {StakerDeployer} from "../src/StakerDeployer.sol";
import {CurveMath} from "../src/libraries/CurveMath.sol";

/// @title ControllerInitCodeIdentityTest
/// @notice The immutable data shards reconstruct the exact creation program,
///         so every CREATE2 landing and nonce-derived controller address is
///         unchanged by the oracle split.
contract ControllerInitCodeIdentityTest is Test {
    function test_ShardedCreationCodeIsByteIdentical() public {
        ControllerInitCode oracle = new ControllerInitCode();
        CurveMath.CurveConfig memory config = CurveMath.singleCurve(1e13, 1_000_000e18, 1e12, 5e16);
        assertEq(oracle.creationCode(), type(RoundController).creationCode);
        bytes memory expected = bytes.concat(
            type(RoundController).creationCode,
            abi.encode(address(1), address(2), config, address(3), address(4), address(5), uint64(6), uint64(7), bytes32(uint256(8)), uint256(9), uint256(10), uint64(11), address(12))
        );
        assertEq(
            oracle.controllerInitCode(
                PSPToken(address(1)), IERC20(address(2)), config, address(3), address(4), StakerDeployer(address(5)),
                6, 7, bytes32(uint256(8)), 9, 10, 11, PSPStaker(address(12))
            ),
            expected
        );
        assertEq(uint8(oracle.first().code[0]), 0, "first shard is STOP-prefixed");
        assertEq(uint8(oracle.second().code[0]), 0, "second shard is STOP-prefixed");
        assertLt(oracle.first().code.length, 24576);
        assertLt(oracle.second().code.length, 24576);
        assertLt(oracle.first().code.length + oracle.second().code.length - 2, 49152);
    }
}
