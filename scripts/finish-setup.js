const { ethers } = require("hardhat");
const fs = require("fs");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Finishing setup with account:", deployer.address);

  // Load deployed addresses
  const addresses = JSON.parse(fs.readFileSync("./deployedAddresses.json", "utf8"));
  const contracts = addresses.contracts;

  // Get contract instances
  const tokenRegistry = await ethers.getContractAt("TokenRegistry", contracts.tokenRegistry);

  // Asset IDs
  const btcAssetId = ethers.keccak256(ethers.toUtf8Bytes("BTC"));
  const ethAssetId = ethers.keccak256(ethers.toUtf8Bytes("ETH"));
  const aaplAssetId = ethers.keccak256(ethers.toUtf8Bytes("AAPL"));

  console.log("\n--- Listing Assets in TokenRegistry ---");

  // Add delay between transactions to avoid rate limiting
  const delay = (ms) => new Promise(resolve => setTimeout(resolve, ms));

  try {
    console.log("Listing BTC...");
    const tx1 = await tokenRegistry.listAsset("BTC", "Bitcoin", 0, ethers.ZeroAddress, 8, btcAssetId);
    await tx1.wait();
    console.log("BTC listed!");
    await delay(3000);

    console.log("Listing ETH...");
    const tx2 = await tokenRegistry.listAsset("ETH", "Ethereum", 0, ethers.ZeroAddress, 18, ethAssetId);
    await tx2.wait();
    console.log("ETH listed!");
    await delay(3000);

    console.log("Listing AAPL...");
    const tx3 = await tokenRegistry.listAsset("AAPL", "Apple Inc.", 1, ethers.ZeroAddress, 8, aaplAssetId);
    await tx3.wait();
    console.log("AAPL listed!");

    // Update deployment status
    addresses.configurationStatus.tokenRegistryAssetsListed = true;
    fs.writeFileSync("./deployedAddresses.json", JSON.stringify(addresses, null, 2));

    console.log("\n========================================");
    console.log("SETUP COMPLETE!");
    console.log("========================================");
  } catch (error) {
    console.error("Error:", error.message);
    console.log("\nIf rate limited, wait a few minutes and try again.");
  }
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
