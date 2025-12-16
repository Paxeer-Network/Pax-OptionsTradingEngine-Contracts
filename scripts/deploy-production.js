const { ethers, upgrades } = require("hardhat");
const fs = require("fs");

// Official USDT token on Paxeer Network
const PAXEER_USDT = "0xb74737f617A7a6aC0699A9c668a23FFFd96f67e4";

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("========================================");
  console.log("  PRODUCTION DEPLOYMENT - PAXEER OPTIONS");
  console.log("========================================");
  console.log("\nDeploying contracts with account:", deployer.address);
  console.log("Account balance:", ethers.formatEther(await ethers.provider.getBalance(deployer.address)), "PAX");
  console.log("\nUsing official USDT token:", PAXEER_USDT);

  const deployedAddresses = {
    settlementToken: PAXEER_USDT,
  };

  const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms));

  // ============ Deploy Price Oracle ============
  console.log("\n--- Deploying Price Oracle ---");
  const PriceOracle = await ethers.getContractFactory("PriceOracle");
  const priceOracle = await upgrades.deployProxy(PriceOracle, [deployer.address], {
    initializer: "initialize",
    kind: "uups",
  });
  await priceOracle.waitForDeployment();
  deployedAddresses.priceOracle = await priceOracle.getAddress();
  console.log("PriceOracle deployed to:", deployedAddresses.priceOracle);
  await delay(2000);

  // ============ Deploy Volatility Oracle ============
  console.log("\n--- Deploying Volatility Oracle ---");
  const VolatilityOracle = await ethers.getContractFactory("VolatilityOracle");
  const volatilityOracle = await upgrades.deployProxy(VolatilityOracle, [deployer.address], {
    initializer: "initialize",
    kind: "uups",
  });
  await volatilityOracle.waitForDeployment();
  deployedAddresses.volatilityOracle = await volatilityOracle.getAddress();
  console.log("VolatilityOracle deployed to:", deployedAddresses.volatilityOracle);
  await delay(2000);

  // ============ Deploy Token Registry ============
  console.log("\n--- Deploying Token Registry ---");
  const TokenRegistry = await ethers.getContractFactory("TokenRegistry");
  const tokenRegistry = await upgrades.deployProxy(TokenRegistry, [deployer.address], {
    initializer: "initialize",
    kind: "uups",
  });
  await tokenRegistry.waitForDeployment();
  deployedAddresses.tokenRegistry = await tokenRegistry.getAddress();
  console.log("TokenRegistry deployed to:", deployedAddresses.tokenRegistry);
  await delay(2000);

  // ============ Deploy Collateral Manager ============
  console.log("\n--- Deploying Collateral Manager ---");
  const CollateralManager = await ethers.getContractFactory("CollateralManager");
  const collateralManager = await upgrades.deployProxy(
    CollateralManager,
    [deployer.address, deployedAddresses.priceOracle, PAXEER_USDT],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await collateralManager.waitForDeployment();
  deployedAddresses.collateralManager = await collateralManager.getAddress();
  console.log("CollateralManager deployed to:", deployedAddresses.collateralManager);
  await delay(2000);

  // ============ Deploy Options Engine ============
  console.log("\n--- Deploying Options Engine ---");
  const OptionsEngine = await ethers.getContractFactory("OptionsEngine");
  const optionsEngine = await upgrades.deployProxy(
    OptionsEngine,
    [deployer.address, deployedAddresses.priceOracle, deployedAddresses.collateralManager, PAXEER_USDT],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await optionsEngine.waitForDeployment();
  deployedAddresses.optionsEngine = await optionsEngine.getAddress();
  console.log("OptionsEngine deployed to:", deployedAddresses.optionsEngine);
  await delay(2000);

  // ============ Deploy Order Book ============
  console.log("\n--- Deploying Order Book ---");
  const OrderBook = await ethers.getContractFactory("OrderBook");
  const orderBook = await upgrades.deployProxy(
    OrderBook,
    [deployer.address, deployedAddresses.optionsEngine, deployedAddresses.collateralManager],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await orderBook.waitForDeployment();
  deployedAddresses.orderBook = await orderBook.getAddress();
  console.log("OrderBook deployed to:", deployedAddresses.orderBook);
  await delay(2000);

  // ============ Deploy Settlement Engine ============
  console.log("\n--- Deploying Settlement Engine ---");
  const SettlementEngine = await ethers.getContractFactory("SettlementEngine");
  const settlementEngine = await upgrades.deployProxy(
    SettlementEngine,
    [deployer.address, deployedAddresses.optionsEngine, deployedAddresses.priceOracle, deployedAddresses.collateralManager],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await settlementEngine.waitForDeployment();
  deployedAddresses.settlementEngine = await settlementEngine.getAddress();
  console.log("SettlementEngine deployed to:", deployedAddresses.settlementEngine);
  await delay(2000);

  // ============ Deploy Risk Manager ============
  console.log("\n--- Deploying Risk Manager ---");
  const RiskManager = await ethers.getContractFactory("RiskManager");
  const riskManager = await upgrades.deployProxy(
    RiskManager,
    [deployer.address, deployedAddresses.optionsEngine, deployedAddresses.priceOracle, deployedAddresses.collateralManager],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await riskManager.waitForDeployment();
  deployedAddresses.riskManager = await riskManager.getAddress();
  console.log("RiskManager deployed to:", deployedAddresses.riskManager);
  await delay(2000);

  // ============ Deploy Governance ============
  console.log("\n--- Deploying Governance ---");
  const OptionsGovernance = await ethers.getContractFactory("OptionsGovernance");
  const governance = await upgrades.deployProxy(OptionsGovernance, [deployer.address], {
    initializer: "initialize",
    kind: "uups",
  });
  await governance.waitForDeployment();
  deployedAddresses.governance = await governance.getAddress();
  console.log("OptionsGovernance deployed to:", deployedAddresses.governance);
  await delay(2000);

  // ============ Deploy Options Controller ============
  console.log("\n--- Deploying Options Controller ---");
  const OptionsController = await ethers.getContractFactory("OptionsController");
  const controller = await upgrades.deployProxy(
    OptionsController,
    [
      deployer.address,
      deployedAddresses.optionsEngine,
      deployedAddresses.orderBook,
      deployedAddresses.collateralManager,
      deployedAddresses.riskManager,
    ],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await controller.waitForDeployment();
  deployedAddresses.controller = await controller.getAddress();
  console.log("OptionsController deployed to:", deployedAddresses.controller);
  await delay(2000);

  // ============ Configure System ============
  console.log("\n--- Configuring System ---");

  // Grant OPTIONS_ENGINE_ROLE to options engine on collateral manager
  const OPTIONS_ENGINE_ROLE = ethers.keccak256(ethers.toUtf8Bytes("OPTIONS_ENGINE_ROLE"));
  await collateralManager.grantRole(OPTIONS_ENGINE_ROLE, deployedAddresses.optionsEngine);
  console.log("Granted OPTIONS_ENGINE_ROLE to OptionsEngine");
  await delay(2000);

  // Set volatility oracle on options engine
  await optionsEngine.setVolatilityOracle(deployedAddresses.volatilityOracle);
  console.log("Set VolatilityOracle on OptionsEngine");
  await delay(2000);

  // Set settlement engine on options engine
  await optionsEngine.setSettlementEngine(deployedAddresses.settlementEngine);
  console.log("Set SettlementEngine on OptionsEngine");
  await delay(2000);

  // Set order book on options engine
  await optionsEngine.setOrderBook(deployedAddresses.orderBook);
  console.log("Set OrderBook on OptionsEngine");
  await delay(2000);

  // Configure governance with system addresses
  await governance.setSystemConfig(
    deployedAddresses.priceOracle,
    deployedAddresses.volatilityOracle,
    deployedAddresses.tokenRegistry,
    deployedAddresses.collateralManager,
    deployedAddresses.optionsEngine,
    deployedAddresses.orderBook,
    ethers.ZeroAddress, // Liquidity pool - deploy separately per asset
    deployedAddresses.settlementEngine,
    deployedAddresses.riskManager
  );
  console.log("Configured Governance with system addresses");
  await delay(2000);

  // ============ Add Sample Assets ============
  console.log("\n--- Adding Sample Assets ---");

  // Add BTC as a supported asset
  const btcAssetId = ethers.keccak256(ethers.toUtf8Bytes("BTC"));
  await priceOracle.addAsset(btcAssetId, "BTC", 0, 3600, 500); // Crypto, 1h heartbeat, 5% deviation
  console.log("Added BTC to PriceOracle");
  await delay(2000);

  // Add ETH as a supported asset
  const ethAssetId = ethers.keccak256(ethers.toUtf8Bytes("ETH"));
  await priceOracle.addAsset(ethAssetId, "ETH", 0, 3600, 500);
  console.log("Added ETH to PriceOracle");
  await delay(2000);

  // Add AAPL (tokenized stock) as a supported asset
  const aaplAssetId = ethers.keccak256(ethers.toUtf8Bytes("AAPL"));
  await priceOracle.addAsset(aaplAssetId, "AAPL", 1, 60, 200); // Stock, 1min heartbeat, 2% deviation
  console.log("Added AAPL to PriceOracle");
  await delay(2000);

  // Add deployer as oracle node
  await priceOracle.addOracleNode(deployer.address);
  console.log("Added deployer as oracle node");
  await delay(2000);

  // List assets in Token Registry
  await tokenRegistry.listAsset("BTC", "Bitcoin", 0, ethers.ZeroAddress, 8, btcAssetId);
  console.log("Listed BTC in TokenRegistry");
  await delay(2000);

  await tokenRegistry.listAsset("ETH", "Ethereum", 0, ethers.ZeroAddress, 18, ethAssetId);
  console.log("Listed ETH in TokenRegistry");
  await delay(2000);

  await tokenRegistry.listAsset("AAPL", "Apple Inc.", 1, ethers.ZeroAddress, 8, aaplAssetId);
  console.log("Listed AAPL in TokenRegistry");

  // ============ Output Summary ============
  console.log("\n========================================");
  console.log("  PRODUCTION DEPLOYMENT COMPLETE ✅");
  console.log("========================================");
  console.log("\nCollateral Token (Official USDT):", PAXEER_USDT);
  console.log("\nDeployed Contract Addresses:");
  console.log(JSON.stringify(deployedAddresses, null, 2));

  // Save to file
  const deploymentData = {
    network: "paxeer-network",
    chainId: 229,
    deployedAt: new Date().toISOString(),
    deployer: deployer.address,
    isProduction: true,
    contracts: deployedAddresses,
    configurationStatus: {
      optionsEngineRole: true,
      volatilityOracleSet: true,
      settlementEngineSet: true,
      orderBookSet: true,
      governanceConfigured: true,
      btcAddedToOracle: true,
      ethAddedToOracle: true,
      aaplAddedToOracle: true,
      oracleNodeAdded: true,
      tokenRegistryAssetsListed: true,
    },
  };

  fs.writeFileSync(
    "./production-deployment.json",
    JSON.stringify(deploymentData, null, 2)
  );
  console.log("\nAddresses saved to production-deployment.json");

  return deployedAddresses;
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
