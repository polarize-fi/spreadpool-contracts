// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

import {SpreadPoolMath} from "../src/SpreadPoolMath.sol";
import {TestSetup} from "./helpers/TestSetup.sol";

/// @title IHandlerCallbacks
/// @notice Interface so the handler can call back into the invariant test.
interface IHandlerCallbacks {
    function handlerMintA(uint256 amount) external;
    function handlerMintB(uint256 amount) external;
    function handlerBurnA(uint256 amount) external;
    function handlerBurnB(uint256 amount) external;
    function handlerSwitchAtoB(uint256 amount) external;
    function handlerChangeOracle(int256 lnRho, uint256 timeDelta) external;
    function getTokenABalance() external view returns (uint256);
    function getTokenBBalance() external view returns (uint256);
}

/// @title SpreadPoolHandler
/// @notice Handler for invariant testing — exposes protocol operations to the fuzzer.
contract SpreadPoolHandler is Test {
    IHandlerCallbacks internal setup;

    uint256 public mintACalls;
    uint256 public mintBCalls;
    uint256 public burnACalls;
    uint256 public burnBCalls;
    uint256 public switchCalls;

    constructor(IHandlerCallbacks _setup) {
        setup = _setup;
    }

    /// @dev Mint tokens on side A with a bounded collateral amount.
    function mintA(uint256 amount) external {
        amount = bound(amount, 1e6, 100_000e6);
        setup.handlerMintA(amount);
        mintACalls++;
    }

    /// @dev Mint tokens on side B with a bounded collateral amount.
    function mintB(uint256 amount) external {
        amount = bound(amount, 1e6, 100_000e6);
        setup.handlerMintB(amount);
        mintBCalls++;
    }

    /// @dev Burn tokens on side A. Bounded to available balance, leaving a minimum reserve.
    function burnA(uint256 amount) external {
        uint256 balance = setup.getTokenABalance();
        uint256 reserve = 1000e18; // keep at least 1000 tokens
        if (balance < reserve + 1e18) return;
        amount = bound(amount, 1e18, balance - reserve);
        setup.handlerBurnA(amount);
        burnACalls++;
    }

    /// @dev Burn tokens on side B. Bounded to available balance, leaving a minimum reserve.
    function burnB(uint256 amount) external {
        uint256 balance = setup.getTokenBBalance();
        uint256 reserve = 1000e18;
        if (balance < reserve + 1e18) return;
        amount = bound(amount, 1e18, balance - reserve);
        setup.handlerBurnB(amount);
        burnBCalls++;
    }

    /// @dev Switch from side A to side B.
    function switchAtoB(uint256 amount) external {
        uint256 balance = setup.getTokenABalance();
        uint256 reserve = 1000e18;
        if (balance < reserve + 1e18) return;
        amount = bound(amount, 1e18, balance - reserve);
        setup.handlerSwitchAtoB(amount);
        switchCalls++;
    }

    /// @dev Advance time and change oracle price.
    function changeOracle(int256 lnRho, uint256 timeDelta) external {
        lnRho = bound(lnRho, -0.5e18, 0.5e18);
        timeDelta = bound(timeDelta, 0, 7 days);
        setup.handlerChangeOracle(lnRho, timeDelta);
    }
}

/// @title SpreadPoolInvariantsTest
/// @notice Invariant tests for the SpreadPool protocol.
///         The fuzzer calls random sequences of handler operations, and after each
///         sequence the invariants below are checked.
contract SpreadPoolInvariantsTest is TestSetup, IHandlerCallbacks {
    using FixedPointMathLib for uint256;

    uint256 constant WAD = 1e18;

    SpreadPoolHandler handler;

    function setUp() public override {
        super.setUp();

        // Grant the handler access to collateral
        handler = new SpreadPoolHandler(IHandlerCallbacks(address(this)));

        // Target only the handler for invariant fuzzing
        targetContract(address(handler));
    }

    // ---------------------------------------------------------------
    // Handler callbacks (called by the handler via this contract)
    // ---------------------------------------------------------------

    function handlerMintA(uint256 amount) external {
        collateral.mint(address(this), amount);
        _mintA(amount);
    }

    function handlerMintB(uint256 amount) external {
        collateral.mint(address(this), amount);
        _mintB(amount);
    }

    function handlerBurnA(uint256 amount) external {
        _burnA(amount);
    }

    function handlerBurnB(uint256 amount) external {
        _burnB(amount);
    }

    function handlerSwitchAtoB(uint256 amount) external {
        _switchAtoB(amount);
    }

    function handlerChangeOracle(int256 lnRho, uint256 timeDelta) external {
        vm.warp(block.timestamp + timeDelta);
        oracle.setLnRho(lnRho);
    }

    function getTokenABalance() external view returns (uint256) {
        return tokenA.balanceOf(address(this));
    }

    function getTokenBBalance() external view returns (uint256) {
        return tokenB.balanceOf(address(this));
    }

    // ---------------------------------------------------------------
    // Invariant: Conservation — NAV_A * sA + NAV_B * sB = V
    // ---------------------------------------------------------------

    function invariant_conservation() public view {
        uint256 v = hook.V();
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        // Use effective supply (sA/sB) since NAV functions use sA/sB internally.
        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();

        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        // The algebraic identity V*fR + V*(1-fR) = V holds exactly, but the NAV view
        // functions introduce rounding via a divWad/mulWad round-trip:
        //   navX = V.mulWad(fSide).divWad(sX)  then  navX.mulWad(sX)
        // Each round-trip loses at most ceil(sX / WAD) due to integer truncation, plus
        // up to 1 from each V.mulWad(...) call. The total error is bounded by:
        //   (sA + sB) / WAD + 2
        // When one side's tokens are very cheap (e.g. fR far from 0.5), supply can grow
        // far beyond V, making a fixed tolerance insufficient. The real conservation
        // guarantee is invariant_solvency, which checks collateral claims == V exactly.
        uint256 tolerance = (effSA + effSB) / WAD + 2;
        assertApproxEqAbs(totalValue, v, tolerance, "INVARIANT: NAV_A * sA + NAV_B * sB must equal V");
    }

    // ---------------------------------------------------------------
    // Invariant: Vault solvency — collateral held equals V
    // ---------------------------------------------------------------

    function invariant_solvency() public view {
        uint256 v = hook.V();
        uint256 claims = _collateralClaims();
        assertEq(claims * COLLATERAL_SCALE, v, "INVARIANT: ERC-6909 collateral claims * scale must equal V");
    }

    // ---------------------------------------------------------------
    // Invariant: NAV positivity — both NAVs always > 0
    // ---------------------------------------------------------------

    function invariant_navPositivity() public view {
        assertGt(hook.getNavA(), 0, "INVARIANT: NAV_A must be positive");
        assertGt(hook.getNavB(), 0, "INVARIANT: NAV_B must be positive");
    }

    // ---------------------------------------------------------------
    // Invariant: Supply positivity — both supplies > 0
    // ---------------------------------------------------------------

    function invariant_supplyPositivity() public view {
        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();
        assertGt(effSA, 0, "INVARIANT: effective sA must be positive");
        assertGt(effSB, 0, "INVARIANT: effective sB must be positive");
    }

    // ---------------------------------------------------------------
    // Invariant: V positivity
    // ---------------------------------------------------------------

    function invariant_vPositivity() public view {
        assertGt(hook.V(), 0, "INVARIANT: V must be positive");
    }

    // ---------------------------------------------------------------
    // Invariant: Router holds no residual tokens or collateral
    // ---------------------------------------------------------------

    function invariant_routerEmpty() public view {
        assertEq(collateral.balanceOf(address(v4Router)), 0, "INVARIANT: router must hold no collateral");
        assertEq(tokenA.balanceOf(address(v4Router)), 0, "INVARIANT: router must hold no tokenA");
        assertEq(tokenB.balanceOf(address(v4Router)), 0, "INVARIANT: router must hold no tokenB");
    }

    // ---------------------------------------------------------------
    // Summary helper for debugging
    // ---------------------------------------------------------------

    function invariant_callSummary() public view {
        // This invariant always passes; it exists to log operation counts
        // visible with -vvv output.
    }
}

/// @title SpreadPoolMonotonicityTest
/// @notice Standalone fuzz test: splitFraction is monotonically non-decreasing in lnR.
contract SpreadPoolMonotonicityTest is Test {
    function testFuzz_splitFraction_monotonic(int256 lnR1, int256 lnR2, uint8 n) public pure {
        n = uint8(bound(n, 1, 20));
        // expWad domain is ~[-42.14e18, 135.3e18]. With n up to 20,
        // n * lnR must stay in range → limit lnR to [-2e18, 2e18].
        lnR1 = bound(lnR1, -2e18, 2e18);
        lnR2 = bound(lnR2, -2e18, 2e18);

        uint256 f1 = SpreadPoolMath.splitFraction(lnR1, n);
        uint256 f2 = SpreadPoolMath.splitFraction(lnR2, n);

        if (lnR1 <= lnR2) {
            assertLe(f1, f2, "splitFraction must be monotonically non-decreasing");
        } else {
            assertGe(f1, f2, "splitFraction must be monotonically non-decreasing");
        }
    }
}
