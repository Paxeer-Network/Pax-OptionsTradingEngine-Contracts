const { run, upgrades } = require("hardhat");
const fs = require("fs");

async function main() {
  console.log("Verifying contracts on Paxscan...\n");

  const addresses = JSON.parse(fs.readFileSync("./deployedAddresses.json", "utf8"));
  const contracts = addresses.contracts;

  const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms));

  // 1. Verify MockUSDC (not a proxy)
  console.log("--- Verifying MockUSDC ---");
  try {
    await run("verify:verify", {
      address: contracts.settlementToken,
      contract: "contracts/mocks/MockERC20.sol:MockUSDC",
      constructorArguments: [],
    });
    console.log("MockUSDC verified!\n");
  } catch (error) {
    if (error.message.includes("Already Verified")) {
      console.log("MockUSDC already verified!\n");
    } else {
      console.log(`Error: ${error.message}\n`);
    }
  }
  await delay(5000);

  // 2. Verify UUPS Proxy implementations
  const proxyContracts = [
    { name: "PriceOracle", address: contracts.priceOracle, contract: "contracts/oracle/PriceOracle.sol:PriceOracle" },
    { name: "VolatilityOracle", address: contracts.volatilityOracle, contract: "contracts/oracle/VolatilityOracle.sol:VolatilityOracle" },
    { name: "TokenRegistry", address: contracts.tokenRegistry, contract: "contracts/registry/TokenRegistry.sol:TokenRegistry" },
    { name: "CollateralManager", address: contracts.collateralManager, contract: "contracts/collateral/CollateralManager.sol:CollateralManager" },
    { name: "OptionsEngine", address: contracts.optionsEngine, contract: "contracts/options/OptionsEngine.sol:OptionsEngine" },
    { name: "OrderBook", address: contracts.orderBook, contract: "contracts/orderbook/OrderBook.sol:OrderBook" },
    { name: "SettlementEngine", address: contracts.settlementEngine, contract: "contracts/settlement/SettlementEngine.sol:SettlementEngine" },
    { name: "RiskManager", address: contracts.riskManager, contract: "contracts/risk/RiskManager.sol:RiskManager" },
    { name: "OptionsGovernance", address: contracts.governance, contract: "contracts/governance/OptionsGovernance.sol:OptionsGovernance" },
    { name: "OptionsController", address: contracts.controller, contract: "contracts/core/OptionsController.sol:OptionsController" },
  ];

  for (const proxy of proxyContracts) {
    console.log(`--- Verifying ${proxy.name} ---`);
    try {
      // Get implementation address from proxy
      const implAddress = await upgrades.erc1967.getImplementationAddress(proxy.address);
      console.log(`Proxy: ${proxy.address}`);
      console.log(`Implementation: ${implAddress}`);

      await run("verify:verify", {
        address: implAddress,
        contract: proxy.contract,
        constructorArguments: [],
      });
      console.log(`${proxy.name} implementation verified!\n`);
    } catch (error) {
      if (error.message.includes("Already Verified")) {
        console.log(`${proxy.name} already verified!\n`);
      } else {
        console.log(`Error: ${error.message}\n`);
      }
    }
    await delay(5000);
  }

  console.log("========================================");
  console.log("VERIFICATION COMPLETE");
  console.log("========================================");
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
