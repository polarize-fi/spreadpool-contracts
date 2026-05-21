// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";

import {IV4Router} from "@uniswap/v4-periphery/src/interfaces/IV4Router.sol";
import {Actions} from "@uniswap/v4-periphery/src/libraries/Actions.sol";
import {ActionConstants} from "@uniswap/v4-periphery/src/libraries/ActionConstants.sol";
import {Plan, Planner} from "@uniswap/v4-periphery/test/shared/Planner.sol";
import {PathKey} from "@uniswap/v4-periphery/src/libraries/PathKey.sol";

import {SafeCastLib} from "solady/utils/SafeCastLib.sol";

import {SpreadPoolHook} from "../../src/SpreadPoolHook.sol";
import {SpreadPoolToken} from "../../src/SpreadPoolToken.sol";
import {ISpreadPoolOracle} from "../../src/interfaces/ISpreadPoolOracle.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockOracle} from "../mocks/MockOracle.sol";
import {HookMiner} from "./HookMiner.sol";
import {TestV4Router} from "./TestV4Router.sol";

/// @title TestSetup
/// @notice Shared test base deploying the full SpreadPool stack for integration tests.
abstract contract TestSetup is Test {
    using PoolIdLibrary for PoolKey;
    using Planner for Plan;

    // --- Constants ---
    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336; // sqrt(1) * 2^96
    uint24 constant FEE = 3000;
    int24 constant TICK_SPACING = 60;
    uint8 constant N = 6;
    uint256 constant HALF_LIFE = 604_800; // 7 days
    uint256 constant COLLATERAL_DECIMALS = 6; // USDC
    uint256 constant COLLATERAL_SCALE = 1e12; // 10^(18-6)
    uint256 constant INIT_COLLATERAL = 1_000_000e6; // 1M USDC

    // --- Deployed contracts ---
    IPoolManager manager;
    TestV4Router v4Router;
    MockERC20 collateral;
    MockOracle oracle;
    SpreadPoolHook hook;
    SpreadPoolToken tokenA;
    SpreadPoolToken tokenB;

    // --- Pool keys ---
    PoolKey poolKeyA;
    PoolKey poolKeyB;

    // --- Required hook flags ---
    // BEFORE_ADD_LIQUIDITY (1<<11) | BEFORE_REMOVE_LIQUIDITY (1<<9) |
    // BEFORE_SWAP (1<<7) | BEFORE_SWAP_RETURNS_DELTA (1<<3)
    uint160 constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
            | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    function setUp() public virtual {
        // 1. Deploy PoolManager
        manager = new PoolManager(address(this));

        // 2. Deploy standard V4 action router
        v4Router = new TestV4Router(manager);

        // 3. Deploy mock collateral (USDC-like, 6 decimals)
        collateral = new MockERC20("USD Coin", "USDC", 6);

        // 4. Deploy mock oracle (lnRho = 0 -> rho = 1.0 -> equal prices)
        oracle = new MockOracle(0);

        // 5. Mine CREATE2 salt and deploy hook at correct address
        bytes memory creationCode = abi.encodePacked(
            type(SpreadPoolHook).creationCode,
            abi.encode(
                address(manager),
                address(oracle),
                address(collateral),
                COLLATERAL_SCALE,
                N,
                HALF_LIFE,
                "SpreadPool Token A",
                "spA",
                "SpreadPool Token B",
                "spB",
                FEE,
                TICK_SPACING,
                address(this)
            )
        );

        (uint256 salt, address expectedAddr) = HookMiner.find(address(this), HOOK_FLAGS, creationCode);

        // Deploy via CREATE2
        hook = new SpreadPoolHook{salt: bytes32(salt)}(
            manager,
            ISpreadPoolOracle(address(oracle)),
            address(collateral),
            COLLATERAL_SCALE,
            N,
            HALF_LIFE,
            "SpreadPool Token A",
            "spA",
            "SpreadPool Token B",
            "spB",
            FEE,
            TICK_SPACING,
            address(this)
        );

        require(address(hook) == expectedAddr, "Hook address mismatch");

        tokenA = hook.TOKEN_A();
        tokenB = hook.TOKEN_B();

        // 6. Build pool keys
        Currency col = Currency.wrap(address(collateral));
        Currency tA = Currency.wrap(address(tokenA));
        Currency tB = Currency.wrap(address(tokenB));

        // currency0 < currency1 required by Uniswap v4
        if (address(collateral) < address(tokenA)) {
            poolKeyA = PoolKey({
                currency0: col, currency1: tA, fee: FEE, tickSpacing: TICK_SPACING, hooks: IHooks(address(hook))
            });
        } else {
            poolKeyA = PoolKey({
                currency0: tA, currency1: col, fee: FEE, tickSpacing: TICK_SPACING, hooks: IHooks(address(hook))
            });
        }

        if (address(collateral) < address(tokenB)) {
            poolKeyB = PoolKey({
                currency0: col, currency1: tB, fee: FEE, tickSpacing: TICK_SPACING, hooks: IHooks(address(hook))
            });
        } else {
            poolKeyB = PoolKey({
                currency0: tB, currency1: col, fee: FEE, tickSpacing: TICK_SPACING, hooks: IHooks(address(hook))
            });
        }

        // 7. Initialize pools in PoolManager
        manager.initialize(poolKeyA, SQRT_PRICE_1_1);
        manager.initialize(poolKeyB, SQRT_PRICE_1_1);

        // 8. Bootstrap the vault
        collateral.mint(address(this), INIT_COLLATERAL);
        collateral.approve(address(hook), INIT_COLLATERAL);
        hook.initialize(INIT_COLLATERAL);

        // 9. Approve V4 router to spend our tokens
        collateral.approve(address(v4Router), type(uint256).max);
        tokenA.approve(address(v4Router), type(uint256).max);
        tokenB.approve(address(v4Router), type(uint256).max);
    }

    /// @dev Helper: perform an exact-input swap through the standard V4 router.
    function _swap(PoolKey memory key, bool zeroForOne, uint256 amountIn) internal {
        Currency inputCcy = zeroForOne ? key.currency0 : key.currency1;
        Currency outputCcy = zeroForOne ? key.currency1 : key.currency0;

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_IN_SINGLE,
            abi.encode(
                IV4Router.ExactInputSingleParams({
                    poolKey: key,
                    zeroForOne: zeroForOne,
                    amountIn: SafeCastLib.toUint128(amountIn),
                    amountOutMinimum: 0,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );
        v4Router.executeActions(plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER));
    }

    /// @dev Helper: mint tokens on side A by depositing collateral.
    function _mintA(uint256 collateralAmount) internal {
        _swap(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), collateralAmount);
    }

    /// @dev Helper: mint tokens on side B by depositing collateral.
    function _mintB(uint256 collateralAmount) internal {
        _swap(poolKeyB, hook.COLLATERAL_IS_CURRENCY0_B(), collateralAmount);
    }

    /// @dev Helper: burn tokens on side A to receive collateral.
    function _burnA(uint256 tokenAmount) internal {
        _swap(poolKeyA, !hook.COLLATERAL_IS_CURRENCY0_A(), tokenAmount);
    }

    /// @dev Helper: burn tokens on side B to receive collateral.
    function _burnB(uint256 tokenAmount) internal {
        _swap(poolKeyB, !hook.COLLATERAL_IS_CURRENCY0_B(), tokenAmount);
    }

    /// @dev Helper: switch from side A to side B via multi-hop routing.
    function _switchAtoB(uint256 tokenAmount) internal {
        Currency tokenACcy = Currency.wrap(address(tokenA));
        Currency tokenBCcy = Currency.wrap(address(tokenB));

        PathKey[] memory path = new PathKey[](2);
        path[0] = PathKey({
            intermediateCurrency: Currency.wrap(address(collateral)),
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook)),
            hookData: bytes("")
        });
        path[1] = PathKey({
            intermediateCurrency: tokenBCcy,
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook)),
            hookData: bytes("")
        });

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_IN,
            abi.encode(
                IV4Router.ExactInputParams({
                    currencyIn: tokenACcy,
                    path: path,
                    minHopPriceX36: new uint256[](0),
                    amountIn: SafeCastLib.toUint128(tokenAmount),
                    amountOutMinimum: 0
                })
            )
        );
        v4Router.executeActions(plan.finalizeSwap(tokenACcy, tokenBCcy, ActionConstants.MSG_SENDER));
    }

    /// @dev Helper: switch from side B to side A via multi-hop routing.
    function _switchBtoA(uint256 tokenAmount) internal {
        Currency tokenACcy = Currency.wrap(address(tokenA));
        Currency tokenBCcy = Currency.wrap(address(tokenB));

        PathKey[] memory path = new PathKey[](2);
        path[0] = PathKey({
            intermediateCurrency: Currency.wrap(address(collateral)),
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook)),
            hookData: bytes("")
        });
        path[1] = PathKey({
            intermediateCurrency: tokenACcy,
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook)),
            hookData: bytes("")
        });

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_IN,
            abi.encode(
                IV4Router.ExactInputParams({
                    currencyIn: tokenBCcy,
                    path: path,
                    minHopPriceX36: new uint256[](0),
                    amountIn: SafeCastLib.toUint128(tokenAmount),
                    amountOutMinimum: 0
                })
            )
        );
        v4Router.executeActions(plan.finalizeSwap(tokenBCcy, tokenACcy, ActionConstants.MSG_SENDER));
    }

    /// @dev Helper: get the hook's ERC-6909 collateral claim balance on PM.
    function _collateralClaims() internal view returns (uint256) {
        return manager.balanceOf(address(hook), Currency.wrap(address(collateral)).toId());
    }
}
