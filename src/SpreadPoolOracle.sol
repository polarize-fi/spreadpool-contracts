// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";
import {ISpreadPoolOracle} from "./interfaces/ISpreadPoolOracle.sol";
import {IPyth, PythPrice} from "./interfaces/IPyth.sol";

/// @notice Minimal Chainlink AggregatorV3 interface (read-only).
interface IAggregatorV3 {
    function decimals() external view returns (uint8);

    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}

/// @title SpreadPoolOracle
/// @notice Oracle adapter: Chainlink primary, Pyth Network fallback.
/// @dev Reads two price feeds (Asset 1/USD, Asset 2/USD), computes rho = P1/P2,
///      applies staleness and deviation checks, and returns ln(rho) in WAD.
///      See white paper Section 7.3 for oracle design rationale.
contract SpreadPoolOracle is ISpreadPoolOracle {
    using FixedPointMathLib for uint256;

    uint256 internal constant WAD = 1e18;

    // -- Immutable oracle configuration --

    /// @notice Chainlink feed for Asset 1 (e.g. BTC/USD).
    IAggregatorV3 public immutable CHAINLINK_FEED1;
    /// @notice Chainlink feed for Asset 2 (e.g. ETH/USD).
    IAggregatorV3 public immutable CHAINLINK_FEED2;
    /// @notice Pyth Network oracle contract.
    IPyth public immutable PYTH_ORACLE;
    /// @notice Pyth price feed ID for Asset 1.
    bytes32 public immutable PYTH_FEED_ID1;
    /// @notice Pyth price feed ID for Asset 2.
    bytes32 public immutable PYTH_FEED_ID2;
    /// @notice Maximum age (in seconds) for a price feed to be considered fresh.  [Section 7.3]
    uint256 public immutable STALENESS_THRESHOLD;
    /// @notice Maximum allowed relative change in rho between consecutive readings (WAD).  [Section 7.3]
    uint256 public immutable DEVIATION_THRESHOLD_WAD;

    /// @notice WAD scale factor for Chainlink feed 1: 10^(18 - feed1.decimals()).
    uint256 internal immutable CHAINLINK_SCALE1;
    /// @notice WAD scale factor for Chainlink feed 2: 10^(18 - feed2.decimals()).
    uint256 internal immutable CHAINLINK_SCALE2;

    // -- Mutable state --

    /// @notice Previous rho (WAD) for deviation tracking. Zero before first reading.
    uint256 public lastRhoWad;

    constructor(
        address chainlinkFeed1_,
        address chainlinkFeed2_,
        address pythOracle_,
        bytes32 pythFeedId1_,
        bytes32 pythFeedId2_,
        uint256 stalenessThreshold_,
        uint256 deviationThresholdWad_
    ) {
        CHAINLINK_FEED1 = IAggregatorV3(chainlinkFeed1_);
        CHAINLINK_FEED2 = IAggregatorV3(chainlinkFeed2_);
        PYTH_ORACLE = IPyth(pythOracle_);
        PYTH_FEED_ID1 = pythFeedId1_;
        PYTH_FEED_ID2 = pythFeedId2_;
        STALENESS_THRESHOLD = stalenessThreshold_;
        DEVIATION_THRESHOLD_WAD = deviationThresholdWad_;

        // Pre-compute scale factors for Chainlink decimal normalisation.
        // Chainlink typically uses 8 decimals; scale = 10^(18-8) = 1e10.
        CHAINLINK_SCALE1 = 10 ** (18 - uint256(IAggregatorV3(chainlinkFeed1_).decimals()));
        CHAINLINK_SCALE2 = 10 ** (18 - uint256(IAggregatorV3(chainlinkFeed2_).decimals()));
    }

    /// @inheritdoc ISpreadPoolOracle
    /// @dev Flow:
    ///   1. Read Chainlink feeds, normalise to WAD, check staleness.
    ///   2. If either stale, read Pyth fallback.
    ///   3. Deviation check against previous rho (skip on first call).
    ///   4. Store rho, return ln(rho).
    function getRho() external override returns (int256 lnRho) {
        uint256 rhoWad;
        bool hasRho;

        // 1. Try Chainlink primary  [Section 7.3]
        (uint256 cl1, bool clFresh1) = _readChainlink(CHAINLINK_FEED1, CHAINLINK_SCALE1);
        (uint256 cl2, bool clFresh2) = _readChainlink(CHAINLINK_FEED2, CHAINLINK_SCALE2);

        if (clFresh1 && clFresh2) {
            rhoWad = cl1.divWad(cl2);
            hasRho = true;
        }

        // 2. If Chainlink stale, try Pyth fallback  [Section 7.3]
        if (!hasRho) {
            (uint256 py1, bool pyFresh1) = _readPyth(PYTH_FEED_ID1);
            (uint256 py2, bool pyFresh2) = _readPyth(PYTH_FEED_ID2);

            if (pyFresh1 && pyFresh2) {
                rhoWad = py1.divWad(py2);
                hasRho = true;
            }
        }

        if (!hasRho) revert OracleStale();

        // 3. Deviation check (skip on first reading)  [Section 7.3]
        uint256 prev = lastRhoWad;
        if (prev != 0) {
            uint256 diff = rhoWad > prev ? rhoWad - prev : prev - rhoWad;
            if (diff.divWad(prev) > DEVIATION_THRESHOLD_WAD) {
                revert OracleDeviationTooLarge();
            }
        }

        // 4. Store and return ln(rho)  [Section 4.1]
        lastRhoWad = rhoWad;

        // forge-lint: disable-next-line(unsafe-typecast)
        lnRho = FixedPointMathLib.lnWad(int256(rhoWad));
    }

    // ----------------------------------------------------------------
    // Internal helpers
    // ----------------------------------------------------------------

    /// @notice Read a Chainlink feed, normalise answer to WAD, check staleness.
    /// @param feed The Chainlink aggregator to read.
    /// @param scale Pre-computed 10^(18 - feed.decimals()).
    /// @return priceWad The price scaled to WAD.
    /// @return fresh True if updatedAt is within stalenessThreshold of now.
    function _readChainlink(IAggregatorV3 feed, uint256 scale)
        internal
        view
        returns (uint256 priceWad, bool fresh)
    {
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        if (answer <= 0) revert OracleInvalidPrice();

        // forge-lint: disable-next-line(unsafe-typecast)
        priceWad = uint256(answer) * scale;
        fresh = (block.timestamp <= updatedAt + STALENESS_THRESHOLD);
    }

    /// @notice Read a Pyth feed, normalise price to WAD, check staleness.
    /// @dev Pyth prices have variable exponents (typically negative, e.g. -8).
    ///      Normalisation: priceWad = price * 10^(18 + expo).
    /// @param feedId The Pyth feed identifier.
    /// @return priceWad The price scaled to WAD.
    /// @return fresh True if publishTime is within stalenessThreshold of now.
    function _readPyth(bytes32 feedId) internal view returns (uint256 priceWad, bool fresh) {
        PythPrice memory p = PYTH_ORACLE.getPriceUnsafe(feedId);
        if (p.price <= 0) revert OracleInvalidPrice();

        // Normalise to WAD: price * 10^(18 + expo).
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 absPrice = uint256(int256(p.price));
        int32 expo = p.expo;

        if (expo >= 0) {
            // forge-lint: disable-next-line(unsafe-typecast)
            priceWad = absPrice * (10 ** (18 + uint256(uint32(expo))));
        } else {
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 absExpo = uint256(uint32(-expo));
            if (absExpo <= 18) {
                priceWad = absPrice * (10 ** (18 - absExpo));
            } else {
                // Very high precision source: divide to scale down.
                priceWad = absPrice / (10 ** (absExpo - 18));
            }
        }

        // Guard against rounding to zero for very-high-precision feeds.  [audit-2026-04-04 L-3]
        if (priceWad == 0) revert OracleInvalidPrice();

        fresh = (block.timestamp <= p.publishTime + STALENESS_THRESHOLD);
    }
}
