// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../libraries/OptionsMath.sol";

/**
 * @title OptionsMathTest
 * @notice Test wrapper for OptionsMath library
 */
contract OptionsMathTest {
    using OptionsMath for uint256;

    function blackScholesCall(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) external pure returns (uint256) {
        return OptionsMath.blackScholesCall(S, K, T, r, sigma);
    }

    function blackScholesPut(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) external pure returns (uint256) {
        return OptionsMath.blackScholesPut(S, K, T, r, sigma);
    }

    function calculateDelta(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma,
        bool isCall
    ) external pure returns (int256) {
        return OptionsMath.calculateDelta(S, K, T, r, sigma, isCall);
    }

    function calculateGamma(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) external pure returns (int256) {
        return OptionsMath.calculateGamma(S, K, T, r, sigma);
    }

    function calculateTheta(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma,
        bool isCall
    ) external pure returns (int256) {
        return OptionsMath.calculateTheta(S, K, T, r, sigma, isCall);
    }

    function calculateVega(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) external pure returns (int256) {
        return OptionsMath.calculateVega(S, K, T, r, sigma);
    }

    function calculateRho(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma,
        bool isCall
    ) external pure returns (int256) {
        return OptionsMath.calculateRho(S, K, T, r, sigma, isCall);
    }

    function intrinsicValue(
        uint256 S,
        uint256 K,
        bool isCall
    ) external pure returns (uint256) {
        return OptionsMath.intrinsicValue(S, K, isCall);
    }

    function timeValue(
        uint256 premium,
        uint256 S,
        uint256 K,
        bool isCall
    ) external pure returns (uint256) {
        return OptionsMath.timeValue(premium, S, K, isCall);
    }

    function isITM(
        uint256 S,
        uint256 K,
        bool isCall
    ) external pure returns (bool) {
        return OptionsMath.isITM(S, K, isCall);
    }

    function moneyness(uint256 S, uint256 K) external pure returns (uint256) {
        return OptionsMath.moneyness(S, K);
    }

    function ln(uint256 x) external pure returns (int256) {
        return OptionsMath.ln(x);
    }

    function exp(int256 x) external pure returns (uint256) {
        return OptionsMath.exp(x);
    }

    function sqrt(uint256 x) external pure returns (uint256) {
        return OptionsMath.sqrt(x);
    }

    function normalCDF(int256 x) external pure returns (uint256) {
        return OptionsMath.normalCDF(x);
    }
}
