// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title Errors
 * @notice Custom errors for the options trading system
 */
library Errors {
    
    // ============ General Errors ============
    error ZeroAddress();
    error ZeroAmount();
    error InvalidParameter();
    error Unauthorized();
    error Paused();
    error NotPaused();
    error Reentrancy();
    error DeadlineExpired();
    error SignatureInvalid();
    error SignatureExpired();
    
    // ============ Oracle Errors ============
    error OracleNotSet();
    error PriceStale();
    error PriceInvalid();
    error AssetNotSupported();
    error HeartbeatExceeded();
    error DeviationTooHigh();
    error OracleNodeNotAuthorized();
    error PriceNotPositive();
    error RoundNotComplete();
    
    // ============ Option Errors ============
    error OptionNotFound();
    error OptionExpired();
    error OptionNotExpired();
    error OptionAlreadyExercised();
    error OptionNotExercisable();
    error InvalidOptionType();
    error InvalidOptionStyle();
    error InvalidStrikePrice();
    error InvalidExpiration();
    error InvalidContractSize();
    error SeriesNotFound();
    error SeriesNotActive();
    error StrikeNotAvailable();
    error ExpirationTooSoon();
    error ExpirationTooFar();
    
    // ============ Position Errors ============
    error PositionNotFound();
    error PositionAlreadyClosed();
    error InsufficientPosition();
    error NotPositionHolder();
    error PositionLocked();
    error CannotCloseShort();
    error ShortPositionRequired();
    error LongPositionRequired();
    
    // ============ Order Errors ============
    error OrderNotFound();
    error OrderAlreadyCancelled();
    error OrderAlreadyFilled();
    error OrderExpired();
    error InvalidOrderType();
    error InvalidOrderSide();
    error InvalidOrderPrice();
    error InvalidOrderQuantity();
    error OrderNotCancellable();
    error NotOrderOwner();
    error SelfTradingNotAllowed();
    error PriceBelowMinimum();
    error PriceAboveMaximum();
    error SlippageExceeded();
    
    // ============ Collateral Errors ============
    error InsufficientCollateral();
    error InsufficientBalance();
    error CollateralNotAccepted();
    error CollateralLocked();
    error WithdrawalExceedsAvailable();
    error MarginRequirementNotMet();
    error DepositFailed();
    error WithdrawalFailed();
    error TransferFailed();
    
    // ============ Margin Errors ============
    error MarginCallActive();
    error MarginLevelTooLow();
    error NotLiquidatable();
    error LiquidationFailed();
    error InsufficientMargin();
    error MaintenanceMarginBreached();
    
    // ============ Settlement Errors ============
    error SettlementNotFound();
    error SettlementAlreadyProcessed();
    error SettlementFailed();
    error InvalidSettlementType();
    error SettlementPriceNotSet();
    error DeliveryFailed();
    error AssignmentFailed();
    error ExerciseWindowClosed();
    error AutoExerciseNotEnabled();
    
    // ============ Pool Errors ============
    error PoolNotActive();
    error PoolCapacityExceeded();
    error InsufficientPoolLiquidity();
    error LiquidityLocked();
    error MinLiquidityNotMet();
    error MaxUtilizationExceeded();
    error SharesNotAvailable();
    error PositionNotUnlocked();
    error InvalidShareAmount();
    
    // ============ Risk Errors ============
    error PositionLimitExceeded();
    error OpenInterestLimitExceeded();
    error DailyVolumeLimitExceeded();
    error ConcentrationLimitExceeded();
    error LeverageLimitExceeded();
    error CircuitBreakerActive();
    error RiskCheckFailed();
    error ExposureLimitExceeded();
    
    // ============ Token Registry Errors ============
    error AssetAlreadyListed();
    error AssetNotListed();
    error AssetDelisted();
    error TradingHalted();
    error NotWithinTradingHours();
    error InvalidTickSize();
    error TradeSizeTooSmall();
    error TradeSizeTooLarge();
    
    // ============ Access Control Errors ============
    error NotAdmin();
    error NotOperator();
    error NotOracle();
    error NotSettler();
    error NotLiquidator();
    error NotGovernance();
    error RoleNotGranted();
    error RoleAlreadyGranted();
}
