const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");

describe("Options Trading System", function () {
  let priceOracle;
  let volatilityOracle;
  let tokenRegistry;
  let collateralManager;
  let optionsEngine;
  let orderBook;
  let settlementEngine;
  let riskManager;
  let mockUSDC;

  let owner;
  let trader1;
  let trader2;
  let oracleNode;

  const BTC_ASSET_ID = ethers.keccak256(ethers.toUtf8Bytes("BTC"));
  const ETH_ASSET_ID = ethers.keccak256(ethers.toUtf8Bytes("ETH"));

  beforeEach(async function () {
    [owner, trader1, trader2, oracleNode] = await ethers.getSigners();

    // Deploy Mock USDC
    const MockUSDC = await ethers.getContractFactory("MockUSDC");
    mockUSDC = await MockUSDC.deploy();
    await mockUSDC.waitForDeployment();

    // Deploy Price Oracle
    const PriceOracle = await ethers.getContractFactory("PriceOracle");
    priceOracle = await upgrades.deployProxy(PriceOracle, [owner.address], {
      initializer: "initialize",
      kind: "uups",
    });
    await priceOracle.waitForDeployment();

    // Deploy Volatility Oracle
    const VolatilityOracle = await ethers.getContractFactory("VolatilityOracle");
    volatilityOracle = await upgrades.deployProxy(VolatilityOracle, [owner.address], {
      initializer: "initialize",
      kind: "uups",
    });
    await volatilityOracle.waitForDeployment();

    // Deploy Token Registry
    const TokenRegistry = await ethers.getContractFactory("TokenRegistry");
    tokenRegistry = await upgrades.deployProxy(TokenRegistry, [owner.address], {
      initializer: "initialize",
      kind: "uups",
    });
    await tokenRegistry.waitForDeployment();

    // Deploy Collateral Manager
    const CollateralManager = await ethers.getContractFactory("CollateralManager");
    collateralManager = await upgrades.deployProxy(
      CollateralManager,
      [owner.address, await priceOracle.getAddress(), await mockUSDC.getAddress()],
      { initializer: "initialize", kind: "uups" }
    );
    await collateralManager.waitForDeployment();

    // Deploy Options Engine
    const OptionsEngine = await ethers.getContractFactory("OptionsEngine");
    optionsEngine = await upgrades.deployProxy(
      OptionsEngine,
      [
        owner.address,
        await priceOracle.getAddress(),
        await collateralManager.getAddress(),
        await mockUSDC.getAddress(),
      ],
      { initializer: "initialize", kind: "uups" }
    );
    await optionsEngine.waitForDeployment();

    // Deploy Order Book
    const OrderBook = await ethers.getContractFactory("OrderBook");
    orderBook = await upgrades.deployProxy(
      OrderBook,
      [owner.address, await optionsEngine.getAddress(), await collateralManager.getAddress()],
      { initializer: "initialize", kind: "uups" }
    );
    await orderBook.waitForDeployment();

    // Deploy Settlement Engine
    const SettlementEngine = await ethers.getContractFactory("SettlementEngine");
    settlementEngine = await upgrades.deployProxy(
      SettlementEngine,
      [
        owner.address,
        await optionsEngine.getAddress(),
        await priceOracle.getAddress(),
        await collateralManager.getAddress(),
      ],
      { initializer: "initialize", kind: "uups" }
    );
    await settlementEngine.waitForDeployment();

    // Deploy Risk Manager
    const RiskManager = await ethers.getContractFactory("RiskManager");
    riskManager = await upgrades.deployProxy(
      RiskManager,
      [
        owner.address,
        await optionsEngine.getAddress(),
        await priceOracle.getAddress(),
        await collateralManager.getAddress(),
      ],
      { initializer: "initialize", kind: "uups" }
    );
    await riskManager.waitForDeployment();

    // Setup roles
    const OPTIONS_ENGINE_ROLE = ethers.keccak256(ethers.toUtf8Bytes("OPTIONS_ENGINE_ROLE"));
    await collateralManager.grantRole(OPTIONS_ENGINE_ROLE, await optionsEngine.getAddress());

    // Add oracle node
    await priceOracle.addOracleNode(oracleNode.address);

    // Add assets to oracle
    await priceOracle.addAsset(BTC_ASSET_ID, "BTC", 0, 3600, 500);
    await priceOracle.addAsset(ETH_ASSET_ID, "ETH", 0, 3600, 500);

    // Set initial prices
    await priceOracle.connect(oracleNode).updatePrice(BTC_ASSET_ID, 50000e8); // $50,000
    await priceOracle.connect(oracleNode).updatePrice(ETH_ASSET_ID, 3000e8); // $3,000

    // Set volatility oracle
    await optionsEngine.setVolatilityOracle(await volatilityOracle.getAddress());

    // Mint USDC to traders
    await mockUSDC.mint(trader1.address, ethers.parseUnits("1000000", 6)); // 1M USDC
    await mockUSDC.mint(trader2.address, ethers.parseUnits("1000000", 6));
  });

  describe("Price Oracle", function () {
    it("should update and retrieve prices", async function () {
      const newPrice = 52000e8;
      await priceOracle.connect(oracleNode).updatePrice(BTC_ASSET_ID, newPrice);

      const [price, timestamp] = await priceOracle.getPrice(BTC_ASSET_ID);
      expect(price).to.equal(newPrice);
      expect(timestamp).to.be.gt(0);
    });

    it("should batch update prices", async function () {
      const assetIds = [BTC_ASSET_ID, ETH_ASSET_ID];
      const prices = [55000e8, 3500e8];

      await priceOracle.connect(oracleNode).batchUpdatePrices(assetIds, prices);

      const [btcPrice] = await priceOracle.getPrice(BTC_ASSET_ID);
      const [ethPrice] = await priceOracle.getPrice(ETH_ASSET_ID);

      expect(btcPrice).to.equal(55000e8);
      expect(ethPrice).to.equal(3500e8);
    });

    it("should detect stale prices", async function () {
      // Fast forward time past heartbeat
      await ethers.provider.send("evm_increaseTime", [7200]); // 2 hours
      await ethers.provider.send("evm_mine");

      const isStale = await priceOracle.isPriceStale(BTC_ASSET_ID);
      expect(isStale).to.be.true;
    });
  });

  describe("Options Engine", function () {
    let optionId;
    const strikePrice = 55000e8; // $55,000 strike
    const expiration = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60; // 1 week

    beforeEach(async function () {
      // Grant OPERATOR_ROLE to create options
      const OPERATOR_ROLE = ethers.keccak256(ethers.toUtf8Bytes("OPERATOR_ROLE"));
      await optionsEngine.grantRole(OPERATOR_ROLE, owner.address);

      // Create a call option
      const tx = await optionsEngine.createOption(
        BTC_ASSET_ID,
        0, // CALL
        0, // EUROPEAN
        strikePrice,
        expiration,
        100e8, // 100 BTC contract size
        0, // CASH settlement
        await mockUSDC.getAddress()
      );

      const receipt = await tx.wait();
      // Get optionId from event (simplified - in production parse logs)
      optionId = 1;
    });

    it("should create options", async function () {
      const option = await optionsEngine.getOption(optionId);
      expect(option.underlyingAsset).to.equal(BTC_ASSET_ID);
      expect(option.strikePrice).to.equal(strikePrice);
      expect(option.optionType).to.equal(0); // CALL
    });

    it("should calculate option premium", async function () {
      const premium = await optionsEngine.calculatePremium(optionId);
      expect(premium).to.be.gt(0);
    });

    it("should calculate option Greeks", async function () {
      const [delta, gamma, theta, vega, rho] = await optionsEngine.getOptionGreeks(optionId);
      
      // Call delta should be positive (0-1)
      expect(delta).to.be.gt(0);
      // Gamma should be positive
      expect(gamma).to.be.gt(0);
      // Theta should be negative (time decay)
      expect(theta).to.be.lt(0);
    });

    it("should calculate intrinsic value", async function () {
      // Update price to make option ITM
      await priceOracle.connect(oracleNode).updatePrice(BTC_ASSET_ID, 60000e8); // $60,000

      const intrinsic = await optionsEngine.calculateIntrinsicValue(optionId);
      // Intrinsic = Spot - Strike = 60000 - 55000 = 5000
      expect(intrinsic).to.equal(5000e8);
    });
  });

  describe("Order Book", function () {
    let optionId;

    beforeEach(async function () {
      const OPERATOR_ROLE = ethers.keccak256(ethers.toUtf8Bytes("OPERATOR_ROLE"));
      await optionsEngine.grantRole(OPERATOR_ROLE, owner.address);

      const expiration = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;
      await optionsEngine.createOption(
        BTC_ASSET_ID,
        0, // CALL
        0, // EUROPEAN
        55000e8,
        expiration,
        100e8,
        0,
        await mockUSDC.getAddress()
      );
      optionId = 1;
    });

    it("should place limit orders", async function () {
      const orderId = await orderBook.connect(trader1).placeLimitOrder(
        optionId,
        0, // BUY
        1000e8, // $1000 premium
        10 // 10 contracts
      );

      const order = await orderBook.getOrder(1);
      expect(order.trader).to.equal(trader1.address);
      expect(order.quantity).to.equal(10);
    });

    it("should match crossing orders", async function () {
      // Trader 1 places buy order
      await orderBook.connect(trader1).placeLimitOrder(optionId, 0, 1000e8, 10);
      
      // Trader 2 places sell order at same price
      await orderBook.connect(trader2).placeLimitOrder(optionId, 1, 1000e8, 10);

      // Check orders are filled
      const buyOrder = await orderBook.getOrder(1);
      const sellOrder = await orderBook.getOrder(2);

      expect(buyOrder.status).to.equal(2); // FILLED
      expect(sellOrder.status).to.equal(2); // FILLED
    });

    it("should get market depth", async function () {
      // Place multiple buy orders at different prices
      await orderBook.connect(trader1).placeLimitOrder(optionId, 0, 1000e8, 10);
      await orderBook.connect(trader1).placeLimitOrder(optionId, 0, 990e8, 20);
      
      // Place sell orders
      await orderBook.connect(trader2).placeLimitOrder(optionId, 1, 1050e8, 15);
      await orderBook.connect(trader2).placeLimitOrder(optionId, 1, 1100e8, 25);

      const depth = await orderBook.getMarketDepth(optionId, 5);
      expect(depth.bids.length).to.be.lte(5);
      expect(depth.asks.length).to.be.lte(5);
    });
  });

  describe("Collateral Manager", function () {
    it("should accept collateral deposits", async function () {
      const depositAmount = ethers.parseUnits("10000", 6); // 10,000 USDC

      await mockUSDC.connect(trader1).approve(await collateralManager.getAddress(), depositAmount);
      await collateralManager.connect(trader1).deposit(await mockUSDC.getAddress(), depositAmount);

      const balance = await collateralManager.getCollateralBalance(
        trader1.address,
        await mockUSDC.getAddress()
      );
      expect(balance).to.equal(depositAmount);
    });

    it("should calculate total collateral value", async function () {
      const depositAmount = ethers.parseUnits("10000", 6);

      await mockUSDC.connect(trader1).approve(await collateralManager.getAddress(), depositAmount);
      await collateralManager.connect(trader1).deposit(await mockUSDC.getAddress(), depositAmount);

      const totalValue = await collateralManager.getTotalCollateralValue(trader1.address);
      expect(totalValue).to.equal(depositAmount);
    });

    it("should allow withdrawals when sufficient available", async function () {
      const depositAmount = ethers.parseUnits("10000", 6);
      const withdrawAmount = ethers.parseUnits("5000", 6);

      await mockUSDC.connect(trader1).approve(await collateralManager.getAddress(), depositAmount);
      await collateralManager.connect(trader1).deposit(await mockUSDC.getAddress(), depositAmount);
      await collateralManager.connect(trader1).withdraw(await mockUSDC.getAddress(), withdrawAmount);

      const balance = await collateralManager.getCollateralBalance(
        trader1.address,
        await mockUSDC.getAddress()
      );
      expect(balance).to.equal(depositAmount - withdrawAmount);
    });
  });

  describe("Risk Manager", function () {
    it("should validate trades", async function () {
      const OPERATOR_ROLE = ethers.keccak256(ethers.toUtf8Bytes("OPERATOR_ROLE"));
      await optionsEngine.grantRole(OPERATOR_ROLE, owner.address);

      const expiration = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;
      await optionsEngine.createOption(
        BTC_ASSET_ID, 0, 0, 55000e8, expiration, 100e8, 0, await mockUSDC.getAddress()
      );

      const [allowed, reason] = await riskManager.validateTrade(
        trader1.address,
        1,
        10,
        1000e8
      );

      // Should fail due to insufficient margin
      expect(allowed).to.be.false;
    });

    it("should check position limits", async function () {
      const withinLimits = await riskManager.checkPositionLimits(
        trader1.address,
        1, // optionId
        100 // quantity
      );

      expect(withinLimits).to.be.true;
    });
  });

  describe("Integration", function () {
    it("should execute full options trading flow", async function () {
      // 1. Setup - create option
      const OPERATOR_ROLE = ethers.keccak256(ethers.toUtf8Bytes("OPERATOR_ROLE"));
      await optionsEngine.grantRole(OPERATOR_ROLE, owner.address);

      const expiration = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;
      await optionsEngine.createOption(
        BTC_ASSET_ID, 0, 0, 55000e8, expiration, 100e8, 0, await mockUSDC.getAddress()
      );

      // 2. Traders deposit collateral
      const depositAmount = ethers.parseUnits("100000", 6);
      await mockUSDC.connect(trader1).approve(await collateralManager.getAddress(), depositAmount);
      await collateralManager.connect(trader1).deposit(await mockUSDC.getAddress(), depositAmount);

      await mockUSDC.connect(trader2).approve(await collateralManager.getAddress(), depositAmount);
      await collateralManager.connect(trader2).deposit(await mockUSDC.getAddress(), depositAmount);

      // 3. Place orders
      await orderBook.connect(trader1).placeLimitOrder(1, 0, 2000e8, 5); // Buy 5 @ $2000
      await orderBook.connect(trader2).placeLimitOrder(1, 1, 2000e8, 5); // Sell 5 @ $2000

      // 4. Verify trade executed
      const lastPrice = await orderBook.getLastTradePrice(1);
      expect(lastPrice).to.equal(2000e8);

      console.log("Full trading flow executed successfully!");
    });
  });
});
