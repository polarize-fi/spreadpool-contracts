// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";


import {SpreadPoolHook} from "../src/SpreadPoolHook.sol";
import {ISpreadPoolOracle} from "../src/interfaces/ISpreadPoolOracle.sol";

/// @title Deploy
/// @notice Deployment script for the SpreadPool protocol.
/// @dev Reads all configuration from environment variables.
///
///      Required environment variables:
///        POOL_MANAGER        - Address of the deployed Uniswap v4 PoolManager
///        ORACLE              - Address of the deployed SpreadPoolOracle
///        COLLATERAL_TOKEN    - Address of the collateral ERC-20 (e.g. USDC)
///        COLLATERAL_DECIMALS - Decimal count of the collateral token (e.g. 6)
///        EXPONENT_N          - Split function exponent (e.g. 6)
///        HALF_LIFE           - EMA half-life in seconds (e.g. 604800)
///        TOKEN_A_NAME        - Name for Token A (e.g. "SpreadPool Token A")
///        TOKEN_A_SYMBOL      - Symbol for Token A (e.g. "spA")
///        TOKEN_B_NAME        - Name for Token B (e.g. "SpreadPool Token B")
///        TOKEN_B_SYMBOL      - Symbol for Token B (e.g. "spB")
///        POOL_FEE            - Pool fee in hundredths of a bip (use 0: hook consumes full
///                               amountSpecified via BeforeSwapDelta so Pool.swap fee math never runs)
///        TICK_SPACING         - Tick spacing (use 1: Pool.swap early-returns before tick iteration)
///        OWNER               - Owner address for pause/unpause
///        INIT_COLLATERAL     - Initial collateral amount in native decimals (e.g. 1000000000000 for 1M USDC)
contract Deploy is Script {
    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    uint160 constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    /// @dev Forge routes `new {salt:}` in broadcast scripts through the
    ///      deterministic deployment proxy (EIP-2470 / Nick's factory).
    address constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    function run() external {
        // --- Read configuration from environment ---
        IPoolManager poolManager = IPoolManager(vm.envAddress("POOL_MANAGER"));
        address oracleAddr = vm.envAddress("ORACLE");
        address collateralToken = vm.envAddress("COLLATERAL_TOKEN");
        uint256 collateralDecimals = vm.envUint("COLLATERAL_DECIMALS");
        uint8 n = uint8(vm.envUint("EXPONENT_N"));
        uint256 halfLife = vm.envUint("HALF_LIFE");
        string memory nameA = vm.envString("TOKEN_A_NAME");
        string memory symbolA = vm.envString("TOKEN_A_SYMBOL");
        string memory nameB = vm.envString("TOKEN_B_NAME");
        string memory symbolB = vm.envString("TOKEN_B_SYMBOL");
        uint24 fee = uint24(vm.envUint("POOL_FEE"));
        int24 tickSpacing = int24(int256(vm.envUint("TICK_SPACING")));
        address owner = vm.envAddress("OWNER");
        uint256 initCollateral = vm.envUint("INIT_COLLATERAL");

        uint256 collateralScale = 10 ** (18 - collateralDecimals);

        vm.startBroadcast();

        // --- Mine CREATE2 salt and deploy hook ---
        bytes memory creationCode = abi.encodePacked(
            type(SpreadPoolHook).creationCode,
            abi.encode(
                address(poolManager),
                oracleAddr,
                collateralToken,
                collateralScale,
                n,
                halfLife,
                nameA,
                symbolA,
                nameB,
                symbolB,
                fee,
                tickSpacing,
                owner
            )
        );

        (uint256 salt, address expectedAddr) = _findSalt(CREATE2_DEPLOYER, HOOK_FLAGS, creationCode);
        console.log("CREATE2 salt:", salt);
        console.log("Expected hook address:", expectedAddr);

        SpreadPoolHook hook = new SpreadPoolHook{salt: bytes32(salt)}(
            poolManager,
            ISpreadPoolOracle(oracleAddr),
            collateralToken,
            collateralScale,
            n,
            halfLife,
            nameA,
            symbolA,
            nameB,
            symbolB,
            fee,
            tickSpacing,
            owner
        );

        require(address(hook) == expectedAddr, "Hook address mismatch");
        console.log("SpreadPoolHook:", address(hook));
        console.log("TokenA:", address(hook.TOKEN_A()));
        console.log("TokenB:", address(hook.TOKEN_B()));

        // --- Build pool keys and initialize pools ---
        Currency col = Currency.wrap(collateralToken);
        Currency tA = Currency.wrap(address(hook.TOKEN_A()));
        Currency tB = Currency.wrap(address(hook.TOKEN_B()));

        PoolKey memory poolKeyA;
        PoolKey memory poolKeyB;

        if (collateralToken < address(hook.TOKEN_A())) {
            poolKeyA = PoolKey({
                currency0: col,
                currency1: tA,
                fee: fee,
                tickSpacing: tickSpacing,
                hooks: IHooks(address(hook))
            });
        } else {
            poolKeyA = PoolKey({
                currency0: tA,
                currency1: col,
                fee: fee,
                tickSpacing: tickSpacing,
                hooks: IHooks(address(hook))
            });
        }

        if (collateralToken < address(hook.TOKEN_B())) {
            poolKeyB = PoolKey({
                currency0: col,
                currency1: tB,
                fee: fee,
                tickSpacing: tickSpacing,
                hooks: IHooks(address(hook))
            });
        } else {
            poolKeyB = PoolKey({
                currency0: tB,
                currency1: col,
                fee: fee,
                tickSpacing: tickSpacing,
                hooks: IHooks(address(hook))
            });
        }

        poolManager.initialize(poolKeyA, SQRT_PRICE_1_1);
        poolManager.initialize(poolKeyB, SQRT_PRICE_1_1);
        console.log("Pools initialized");

        // --- Bootstrap vault ---
        if (initCollateral > 0) {
            // Caller must have approved `collateralToken` to the hook before running.
            hook.initialize(initCollateral);
            console.log("Vault bootstrapped with:", initCollateral);
        }

        vm.stopBroadcast();
    }

    /// @dev Mine CREATE2 salt for hook address with required flag bits.
    function _findSalt(address deployer, uint160 requiredFlags, bytes memory creationCode)
        internal
        pure
        returns (uint256 salt, address hookAddress)
    {
        bytes32 initCodeHash = keccak256(creationCode);
        uint160 mask = (1 << 14) - 1;

        // Expected iterations: 2^14 = 16,384 (14-bit flag match).
        // Cap high enough that the failure tail is negligible — with
        // 100,000 iterations the per-pool failure probability was ~0.22%
        // (≈1.1% across a 5-pool deploy), which does happen. 1,000,000
        // iterations drops that to ~1e-26, effectively zero.
        for (salt = 0; salt < 1_000_000; salt++) {
            hookAddress = address(
                uint160(
                    uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, bytes32(salt), initCodeHash)))
                )
            );
            if (uint160(hookAddress) & mask == requiredFlags) {
                return (salt, hookAddress);
            }
        }

        revert("Deploy: could not find CREATE2 salt");
    }
}
