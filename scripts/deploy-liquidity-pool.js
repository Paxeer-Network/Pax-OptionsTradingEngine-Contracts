const { ethers, upgrades } = require("hardhat");
const fs = require("fs");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploying Liquidity Pool with account:", deployer.address);

  // Load deployed addresses
  let deployedAddresses;
  try {
    deployedAddresses = JSON.parse(fs.readFileSync("./deployedAddresses.json", "utf8"));
  } catch (e) {
    console.error("Please run deploy.js first to deploy core contracts");
    process.exit(1);
  }

  // Asset to create pool for
  const assetSymbol = process.env.ASSET_SYMBOL || "BTC";
  const assetId = ethers.keccak256(ethers.toUtf8Bytes(assetSymbol));

  console.log(`\n--- Deploying Liquidity Pool for ${assetSymbol} ---`);

  const LiquidityPool = await ethers.getContractFactory("LiquidityPool");
  const liquidityPool = await upgrades.deployProxy(
    LiquidityPool,
    [
      deployer.address,
      deployedAddresses.optionsEngine,
      deployedAddresses.priceOracle,
      assetId,
      deployedAddresses.settlementToken,
    ],
    {
      initializer: "initialize",
      kind: "uups",
    }
  );
  await liquidityPool.waitForDeployment();

  const poolAddress = await liquidityPool.getAddress();
  console.log(`LiquidityPool for ${assetSymbol} deployed to:`, poolAddress);

  // Save pool address
  if (!deployedAddresses.liquidityPools) {
    deployedAddresses.liquidityPools = {};
  }
  deployedAddresses.liquidityPools[assetSymbol] = poolAddress;

  fs.writeFileSync(
    "./deployedAddresses.json",
    JSON.stringify(deployedAddresses, null, 2)
  );
  console.log("Updated deployedAddresses.json");

  return poolAddress;
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
