// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title OptionsMath
 * @notice Mathematical library for options pricing and Greeks calculations
 * @dev Uses fixed-point arithmetic with 18 decimals precision
 */
library OptionsMath {
    
    uint256 constant PRECISION = 1e18;
    uint256 constant PRICE_PRECISION = 1e8;
    uint256 constant BASIS_POINTS = 10000;
    int256 constant INT_PRECISION = 1e18;
    
    // Constants for normal distribution approximation
    int256 constant A1 = 254829592;
    int256 constant A2 = -284496736;
    int256 constant A3 = 1421413741;
    int256 constant A4 = -1453152027;
    int256 constant A5 = 1061405429;
    int256 constant P = 327591100;
    
    // Square root of 2*PI * 1e18
    uint256 constant SQRT_2PI = 2506628274631000502;
    
    // e constant * 1e18
    uint256 constant E = 2718281828459045235;
    
    // PI * 1e18
    uint256 constant PI = 3141592653589793238;
    
    /**
     * @notice Calculate the natural logarithm using Taylor series
     * @param x Input value (scaled by 1e18)
     * @return ln Natural log result (scaled by 1e18)
     */
    function ln(uint256 x) internal pure returns (int256) {
        require(x > 0, "ln of zero");
        
        int256 result = 0;
        int256 xi = int256(x);
        
        // Scale to range [1, 2]
        while (xi > 2 * INT_PRECISION) {
            xi = xi / 2;
            result += 693147180559945309; // ln(2) * 1e18
        }
        while (xi < INT_PRECISION) {
            xi = xi * 2;
            result -= 693147180559945309;
        }
        
        // Taylor series for ln(1+y) where y = (x-1)
        int256 y = xi - INT_PRECISION;
        int256 term = y;
        int256 sum = term;
        
        for (uint256 i = 2; i <= 10; i++) {
            term = (term * y) / INT_PRECISION;
            if (i % 2 == 0) {
                sum -= term / int256(i);
            } else {
                sum += term / int256(i);
            }
        }
        
        return result + sum;
    }
    
    /**
     * @notice Calculate exponential using Taylor series
     * @param x Input value (scaled by 1e18)
     * @return exp Exponential result (scaled by 1e18)
     */
    function exp(int256 x) internal pure returns (uint256) {
        // Handle overflow
        if (x > 130 * INT_PRECISION) return type(uint256).max;
        if (x < -41 * INT_PRECISION) return 0;
        
        bool negative = x < 0;
        if (negative) x = -x;
        
        // Taylor series: e^x = 1 + x + x^2/2! + x^3/3! + ...
        int256 result = INT_PRECISION;
        int256 term = INT_PRECISION;
        
        for (uint256 i = 1; i <= 30; i++) {
            term = (term * x) / (int256(i) * INT_PRECISION);
            result += term;
            if (term == 0) break;
        }
        
        if (negative) {
            return uint256(INT_PRECISION * INT_PRECISION / result);
        }
        return uint256(result);
    }
    
    /**
     * @notice Calculate square root using Babylonian method
     * @param x Input value
     * @return Square root result
     */
    function sqrt(uint256 x) internal pure returns (uint256) {
        if (x == 0) return 0;
        
        uint256 z = (x + 1) / 2;
        uint256 y = x;
        
        while (z < y) {
            y = z;
            z = (x / z + z) / 2;
        }
        
        return y;
    }
    
    /**
     * @notice Calculate standard normal cumulative distribution function
     * @param x Input value (scaled by 1e18)
     * @return cdf CDF value (scaled by 1e18)
     */
    function normalCDF(int256 x) internal pure returns (uint256) {
        // Approximation using Abramowitz and Stegun
        bool negative = x < 0;
        if (negative) x = -x;
        
        uint256 ux = uint256(x);
        
        // t = 1 / (1 + p*x)
        uint256 t = PRECISION * PRECISION / (PRECISION + (uint256(P) * ux / PRECISION));
        
        // Polynomial approximation
        int256 poly = A1;
        poly = (poly * int256(t)) / INT_PRECISION + A2;
        poly = (poly * int256(t)) / INT_PRECISION + A3;
        poly = (poly * int256(t)) / INT_PRECISION + A4;
        poly = (poly * int256(t)) / INT_PRECISION + A5;
        
        // exp(-x^2/2)
        int256 expArg = -(int256(ux) * int256(ux)) / (2 * INT_PRECISION);
        uint256 expVal = exp(expArg);
        
        uint256 pdf = (expVal * PRECISION) / SQRT_2PI;
        uint256 result = PRECISION - (pdf * uint256(poly) * t) / (PRECISION * PRECISION);
        
        if (negative) {
            return PRECISION - result;
        }
        return result;
    }
    
    /**
     * @notice Calculate d1 for Black-Scholes formula
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals, e.g., 0.05e18 for 5%)
     * @param sigma Volatility (18 decimals, e.g., 0.3e18 for 30%)
     * @return d1 value (18 decimals)
     */
    function calculateD1(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) internal pure returns (int256) {
        require(T > 0, "Invalid time to expiry");
        require(sigma > 0, "Invalid volatility");
        require(S > 0 && K > 0, "Invalid prices");
        
        // Scale prices to 18 decimals
        uint256 scaledS = S * 1e10;  // From 8 to 18 decimals
        uint256 scaledK = K * 1e10;
        
        // ln(S/K)
        int256 lnSK = ln((scaledS * PRECISION) / scaledK);
        
        // r + sigma^2/2
        uint256 sigmaSquared = (sigma * sigma) / PRECISION;
        uint256 rPlusSigma = r + sigmaSquared / 2;
        
        // (r + sigma^2/2) * T
        int256 numerator = lnSK + int256((rPlusSigma * T) / PRECISION);
        
        // sigma * sqrt(T)
        uint256 sqrtT = sqrt(T * PRECISION);
        uint256 denominator = (sigma * sqrtT) / PRECISION;
        
        return (numerator * INT_PRECISION) / int256(denominator);
    }
    
    /**
     * @notice Calculate d2 for Black-Scholes formula
     * @param d1 The d1 value
     * @param sigma Volatility (18 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @return d2 value (18 decimals)
     */
    function calculateD2(
        int256 d1,
        uint256 sigma,
        uint256 T
    ) internal pure returns (int256) {
        uint256 sqrtT = sqrt(T * PRECISION);
        int256 sigmaSqrtT = int256((sigma * sqrtT) / PRECISION);
        return d1 - sigmaSqrtT;
    }
    
    /**
     * @notice Calculate call option price using Black-Scholes
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @return Call option price (8 decimals)
     */
    function blackScholesCall(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) internal pure returns (uint256) {
        if (T == 0) {
            // At expiry, return intrinsic value
            return S > K ? S - K : 0;
        }
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        int256 d2 = calculateD2(d1, sigma, T);
        
        uint256 Nd1 = normalCDF(d1);
        uint256 Nd2 = normalCDF(d2);
        
        // S * N(d1)
        uint256 term1 = (S * Nd1) / PRECISION;
        
        // K * e^(-rT) * N(d2)
        int256 discountFactor = -int256((r * T) / PRECISION);
        uint256 expDiscount = exp(discountFactor);
        uint256 term2 = (K * expDiscount * Nd2) / (PRECISION * PRECISION);
        
        return term1 > term2 ? term1 - term2 : 0;
    }
    
    /**
     * @notice Calculate put option price using Black-Scholes
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @return Put option price (8 decimals)
     */
    function blackScholesPut(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) internal pure returns (uint256) {
        if (T == 0) {
            // At expiry, return intrinsic value
            return K > S ? K - S : 0;
        }
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        int256 d2 = calculateD2(d1, sigma, T);
        
        uint256 Nminusd1 = normalCDF(-d1);
        uint256 Nminusd2 = normalCDF(-d2);
        
        // K * e^(-rT) * N(-d2)
        int256 discountFactor = -int256((r * T) / PRECISION);
        uint256 expDiscount = exp(discountFactor);
        uint256 term1 = (K * expDiscount * Nminusd2) / (PRECISION * PRECISION);
        
        // S * N(-d1)
        uint256 term2 = (S * Nminusd1) / PRECISION;
        
        return term1 > term2 ? term1 - term2 : 0;
    }
    
    /**
     * @notice Calculate option delta
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @param isCall True for call, false for put
     * @return Delta value (18 decimals, -1e18 to 1e18)
     */
    function calculateDelta(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma,
        bool isCall
    ) internal pure returns (int256) {
        if (T == 0) {
            if (isCall) {
                return S > K ? INT_PRECISION : int256(0);
            } else {
                return K > S ? -INT_PRECISION : int256(0);
            }
        }
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        
        if (isCall) {
            return int256(normalCDF(d1));
        } else {
            return int256(normalCDF(d1)) - INT_PRECISION;
        }
    }
    
    /**
     * @notice Calculate option gamma
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @return Gamma value (18 decimals)
     */
    function calculateGamma(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) internal pure returns (int256) {
        if (T == 0) return 0;
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        
        // N'(d1) = exp(-d1^2/2) / sqrt(2*pi)
        int256 d1Squared = (d1 * d1) / INT_PRECISION;
        uint256 pdf = exp(-d1Squared / 2);
        pdf = (pdf * PRECISION) / SQRT_2PI;
        
        // Gamma = N'(d1) / (S * sigma * sqrt(T))
        uint256 sqrtT = sqrt(T * PRECISION);
        uint256 denominator = (S * 1e10 * sigma * sqrtT) / (PRECISION * PRECISION);
        
        if (denominator == 0) return 0;
        return int256((pdf * PRECISION) / denominator);
    }
    
    /**
     * @notice Calculate option theta (time decay per day)
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @param isCall True for call, false for put
     * @return Theta value per day (18 decimals)
     */
    function calculateTheta(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma,
        bool isCall
    ) internal pure returns (int256) {
        if (T == 0) return 0;
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        int256 d2 = calculateD2(d1, sigma, T);
        
        // N'(d1)
        int256 d1Squared = (d1 * d1) / INT_PRECISION;
        uint256 pdf = exp(-d1Squared / 2);
        pdf = (pdf * PRECISION) / SQRT_2PI;
        
        uint256 scaledS = S * 1e10;
        uint256 sqrtT = sqrt(T * PRECISION);
        
        // First term: -S * N'(d1) * sigma / (2 * sqrt(T))
        int256 term1 = -int256((scaledS * pdf * sigma) / (2 * sqrtT * PRECISION));
        
        int256 discountFactor = -int256((r * T) / PRECISION);
        uint256 expDiscount = exp(discountFactor);
        
        int256 term2;
        if (isCall) {
            uint256 Nd2 = normalCDF(d2);
            term2 = -int256((r * K * 1e10 * expDiscount * Nd2) / (PRECISION * PRECISION));
        } else {
            uint256 Nminusd2 = normalCDF(-d2);
            term2 = int256((r * K * 1e10 * expDiscount * Nminusd2) / (PRECISION * PRECISION));
        }
        
        // Convert to per day (divide by 365)
        return (term1 + term2) / 365;
    }
    
    /**
     * @notice Calculate option vega
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @return Vega value (18 decimals)
     */
    function calculateVega(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma
    ) internal pure returns (int256) {
        if (T == 0) return 0;
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        
        // N'(d1)
        int256 d1Squared = (d1 * d1) / INT_PRECISION;
        uint256 pdf = exp(-d1Squared / 2);
        pdf = (pdf * PRECISION) / SQRT_2PI;
        
        uint256 scaledS = S * 1e10;
        uint256 sqrtT = sqrt(T * PRECISION);
        
        // Vega = S * N'(d1) * sqrt(T)
        return int256((scaledS * pdf * sqrtT) / (PRECISION * PRECISION));
    }
    
    /**
     * @notice Calculate option rho
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param T Time to expiry in years (18 decimals)
     * @param r Risk-free rate (18 decimals)
     * @param sigma Volatility (18 decimals)
     * @param isCall True for call, false for put
     * @return Rho value (18 decimals)
     */
    function calculateRho(
        uint256 S,
        uint256 K,
        uint256 T,
        uint256 r,
        uint256 sigma,
        bool isCall
    ) internal pure returns (int256) {
        if (T == 0) return 0;
        
        int256 d1 = calculateD1(S, K, T, r, sigma);
        int256 d2 = calculateD2(d1, sigma, T);
        
        int256 discountFactor = -int256((r * T) / PRECISION);
        uint256 expDiscount = exp(discountFactor);
        
        if (isCall) {
            uint256 Nd2 = normalCDF(d2);
            return int256((K * 1e10 * T * expDiscount * Nd2) / (PRECISION * PRECISION));
        } else {
            uint256 Nminusd2 = normalCDF(-d2);
            return -int256((K * 1e10 * T * expDiscount * Nminusd2) / (PRECISION * PRECISION));
        }
    }
    
    /**
     * @notice Calculate intrinsic value
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param isCall True for call, false for put
     * @return Intrinsic value (8 decimals)
     */
    function intrinsicValue(
        uint256 S,
        uint256 K,
        bool isCall
    ) internal pure returns (uint256) {
        if (isCall) {
            return S > K ? S - K : 0;
        } else {
            return K > S ? K - S : 0;
        }
    }
    
    /**
     * @notice Calculate time value
     * @param premium Option premium (8 decimals)
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param isCall True for call, false for put
     * @return Time value (8 decimals)
     */
    function timeValue(
        uint256 premium,
        uint256 S,
        uint256 K,
        bool isCall
    ) internal pure returns (uint256) {
        uint256 intrinsic = intrinsicValue(S, K, isCall);
        return premium > intrinsic ? premium - intrinsic : 0;
    }
    
    /**
     * @notice Check if option is in the money
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @param isCall True for call, false for put
     * @return True if ITM
     */
    function isITM(
        uint256 S,
        uint256 K,
        bool isCall
    ) internal pure returns (bool) {
        return isCall ? S > K : K > S;
    }
    
    /**
     * @notice Calculate moneyness
     * @param S Spot price (8 decimals)
     * @param K Strike price (8 decimals)
     * @return Moneyness ratio (18 decimals)
     */
    function moneyness(uint256 S, uint256 K) internal pure returns (uint256) {
        return (S * PRECISION) / K;
    }
    
    /**
     * @notice Convert timestamp to time to expiry in years
     * @param expiration Expiration timestamp
     * @return Time to expiry in years (18 decimals)
     */
    function timeToExpiry(uint256 expiration) internal view returns (uint256) {
        if (block.timestamp >= expiration) return 0;
        uint256 secondsRemaining = expiration - block.timestamp;
        // 31536000 = seconds in a year
        return (secondsRemaining * PRECISION) / 31536000;
    }
}
