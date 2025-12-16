/**
 * Oracle Service
 * Off-chain service to push prices to the on-chain oracle
 * This is the hybrid component that bridges off-chain data to on-chain
 */

const { ethers } = require("ethers");
const axios = require("axios");
require("dotenv").config();

// Configuration
const RPC_URL = process.env.RPC_URL || "https://public-rpc.paxeer.app/rpc";
const PRIVATE_KEY = process.env.PRIVATE_KEY;
const ORACLE_ADDRESS = process.env.ORACLE_ADDRESS;
const UPDATE_INTERVAL = parseInt(process.env.UPDATE_INTERVAL) || 60000; // 1 minute

// Price feed sources (configure based on your needs)
const PRICE_SOURCES = {
  crypto: {
    url: "https://api.coingecko.com/api/v3/simple/price",
    assets: {
      BTC: "bitcoin",
      ETH: "ethereum",
      SOL: "solana",
    },
  },
  // For stocks, you'd integrate with a financial data provider
  // stocks: {
  //   url: "YOUR_STOCK_API",
  //   apiKey: process.env.STOCK_API_KEY,
  // }
};

// Oracle ABI (minimal)
const ORACLE_ABI = [
  "function updatePrice(bytes32 assetId, uint256 price) external",
  "function batchUpdatePrices(bytes32[] calldata assetIds, uint256[] calldata prices) external",
  "function updatePriceWithSignature(bytes32 assetId, uint256 price, uint256 timestamp, uint8 v, bytes32 r, bytes32 s) external",
  "function updateImpliedVolatility(bytes32 assetId, uint256 iv) external",
  "function getPrice(bytes32 assetId) external view returns (uint256 price, uint256 timestamp)",
];

class OracleService {
  constructor() {
    this.provider = new ethers.JsonRpcProvider(RPC_URL);
    this.wallet = new ethers.Wallet(PRIVATE_KEY, this.provider);
    this.oracle = new ethers.Contract(ORACLE_ADDRESS, ORACLE_ABI, this.wallet);
    this.running = false;
  }

  async start() {
    console.log("Starting Oracle Service...");
    console.log("Oracle Address:", ORACLE_ADDRESS);
    console.log("Update Interval:", UPDATE_INTERVAL, "ms");

    this.running = true;

    while (this.running) {
      try {
        await this.updatePrices();
      } catch (error) {
        console.error("Error updating prices:", error.message);
      }

      await this.sleep(UPDATE_INTERVAL);
    }
  }

  stop() {
    this.running = false;
    console.log("Oracle Service stopped");
  }

  async updatePrices() {
    console.log("\n--- Fetching prices at", new Date().toISOString(), "---");

    const assetIds = [];
    const prices = [];

    // Fetch crypto prices
    try {
      const cryptoPrices = await this.fetchCryptoPrices();
      for (const [symbol, price] of Object.entries(cryptoPrices)) {
        const assetId = ethers.keccak256(ethers.toUtf8Bytes(symbol));
        // Convert to 8 decimals
        const priceScaled = BigInt(Math.round(price * 1e8));

        assetIds.push(assetId);
        prices.push(priceScaled);

        console.log(`${symbol}: $${price} (${priceScaled})`);
      }
    } catch (error) {
      console.error("Error fetching crypto prices:", error.message);
    }

    // Fetch stock prices (implement based on your provider)
    // try {
    //   const stockPrices = await this.fetchStockPrices();
    //   ...
    // } catch (error) {
    //   console.error("Error fetching stock prices:", error.message);
    // }

    // Batch update on-chain
    if (assetIds.length > 0) {
      try {
        console.log("Submitting batch update to oracle...");
        const tx = await this.oracle.batchUpdatePrices(assetIds, prices);
        const receipt = await tx.wait();
        console.log("Prices updated! Tx:", receipt.hash);
      } catch (error) {
        console.error("Error submitting to oracle:", error.message);

        // Try individual updates if batch fails
        for (let i = 0; i < assetIds.length; i++) {
          try {
            const tx = await this.oracle.updatePrice(assetIds[i], prices[i]);
            await tx.wait();
            console.log(`Updated ${assetIds[i]} individually`);
          } catch (e) {
            console.error(`Failed to update ${assetIds[i]}:`, e.message);
          }
        }
      }
    }
  }

  async fetchCryptoPrices() {
    const { url, assets } = PRICE_SOURCES.crypto;
    const ids = Object.values(assets).join(",");

    const response = await axios.get(url, {
      params: {
        ids,
        vs_currencies: "usd",
      },
    });

    const prices = {};
    for (const [symbol, coingeckoId] of Object.entries(assets)) {
      if (response.data[coingeckoId]) {
        prices[symbol] = response.data[coingeckoId].usd;
      }
    }

    return prices;
  }

  async fetchStockPrices() {
    // Implement based on your stock data provider
    // Examples: Alpha Vantage, Yahoo Finance, Bloomberg, Refinitiv
    return {};
  }

  async signPriceUpdate(assetId, price, timestamp) {
    // Create signed price update for trustless submission
    const messageHash = ethers.solidityPackedKeccak256(
      ["bytes32", "uint256", "uint256"],
      [assetId, price, timestamp]
    );

    const signature = await this.wallet.signMessage(ethers.getBytes(messageHash));
    const { v, r, s } = ethers.Signature.from(signature);

    return { v, r, s };
  }

  sleep(ms) {
    return new Promise((resolve) => setTimeout(resolve, ms));
  }
}

// Volatility Oracle Service
class VolatilityService {
  constructor(oracleAddress) {
    this.provider = new ethers.JsonRpcProvider(RPC_URL);
    this.wallet = new ethers.Wallet(PRIVATE_KEY, this.provider);

    const VOL_ORACLE_ABI = [
      "function updateIV(bytes32 assetId, uint256 expiry, uint256 strike, uint256 iv) external",
      "function batchUpdateIV(bytes32 assetId, uint256 expiry, uint256[] calldata strikes, uint256[] calldata ivs) external",
      "function updateSmileParams(bytes32 assetId, uint256 expiry, uint256 atmVol, int256 skew, uint256 kurtosis) external",
      "function updateTermStructure(bytes32 assetId, uint256 shortTermVol, uint256 midTermVol, uint256 longTermVol, uint256 meanReversion, uint256 longTermMean) external",
    ];

    this.oracle = new ethers.Contract(oracleAddress, VOL_ORACLE_ABI, this.wallet);
  }

  async updateVolatilitySurface(assetId, expiry, strikes, ivs) {
    const tx = await this.oracle.batchUpdateIV(assetId, expiry, strikes, ivs);
    return await tx.wait();
  }

  async updateSmileParameters(assetId, expiry, atmVol, skew, kurtosis) {
    const tx = await this.oracle.updateSmileParams(assetId, expiry, atmVol, skew, kurtosis);
    return await tx.wait();
  }
}

// Main
async function main() {
  if (!PRIVATE_KEY) {
    console.error("PRIVATE_KEY not set in environment");
    process.exit(1);
  }

  if (!ORACLE_ADDRESS) {
    console.error("ORACLE_ADDRESS not set in environment");
    process.exit(1);
  }

  const service = new OracleService();

  // Handle shutdown
  process.on("SIGINT", () => {
    console.log("\nShutting down...");
    service.stop();
    process.exit(0);
  });

  await service.start();
}

// Export for use as module
module.exports = { OracleService, VolatilityService };

// Run if called directly
if (require.main === module) {
  main().catch(console.error);
}
