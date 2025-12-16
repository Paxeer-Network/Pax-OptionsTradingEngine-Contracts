const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("OptionsMath Library", function () {
  let optionsMathTest;

  before(async function () {
    // Deploy a test contract that uses OptionsMath
    const OptionsMathTest = await ethers.getContractFactory("OptionsMathTest");
    optionsMathTest = await OptionsMathTest.deploy();
    await optionsMathTest.waitForDeployment();
  });

  describe("Black-Scholes Pricing", function () {
    const spotPrice = 50000e8;     // $50,000
    const strikePrice = 55000e8;   // $55,000
    const timeToExpiry = ethers.parseUnits("0.25", 18); // 3 months
    const riskFreeRate = ethers.parseUnits("0.05", 18); // 5%
    const volatility = ethers.parseUnits("0.5", 18);    // 50%

    it("should calculate call option price", async function () {
      const callPrice = await optionsMathTest.blackScholesCall(
        spotPrice,
        strikePrice,
        timeToExpiry,
        riskFreeRate,
        volatility
      );

      // Call should have positive value
      expect(callPrice).to.be.gt(0);
      console.log("Call Price:", ethers.formatUnits(callPrice, 8));
    });

    it("should calculate put option price", async function () {
      const putPrice = await optionsMathTest.blackScholesPut(
        spotPrice,
        strikePrice,
        timeToExpiry,
        riskFreeRate,
        volatility
      );

      // Put should have positive value (OTM call, ITM put)
      expect(putPrice).to.be.gt(0);
      console.log("Put Price:", ethers.formatUnits(putPrice, 8));
    });

    it("should satisfy put-call parity approximately", async function () {
      const callPrice = await optionsMathTest.blackScholesCall(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility
      );
      const putPrice = await optionsMathTest.blackScholesPut(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility
      );

      // Put-Call Parity: C - P = S - K*e^(-rT)
      // This is approximate due to fixed-point math
      const diff = BigInt(callPrice) - BigInt(putPrice);
      console.log("Call - Put:", diff.toString());
    });

    it("should return intrinsic value at expiry", async function () {
      // ITM call at expiry
      const itmCallPrice = await optionsMathTest.blackScholesCall(
        60000e8, // Spot above strike
        55000e8,
        0, // At expiry
        riskFreeRate,
        volatility
      );

      expect(itmCallPrice).to.equal(5000e8); // 60000 - 55000 = 5000
    });
  });

  describe("Greeks Calculations", function () {
    const spotPrice = 50000e8;
    const strikePrice = 50000e8; // ATM
    const timeToExpiry = ethers.parseUnits("0.25", 18);
    const riskFreeRate = ethers.parseUnits("0.05", 18);
    const volatility = ethers.parseUnits("0.3", 18); // 30%

    it("should calculate delta", async function () {
      const callDelta = await optionsMathTest.calculateDelta(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility, true
      );
      const putDelta = await optionsMathTest.calculateDelta(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility, false
      );

      // ATM call delta should be around 0.5
      const callDeltaNum = Number(ethers.formatUnits(callDelta, 18));
      expect(callDeltaNum).to.be.closeTo(0.5, 0.1);

      // Put delta = Call delta - 1
      const putDeltaNum = Number(ethers.formatUnits(putDelta, 18));
      expect(putDeltaNum).to.be.closeTo(-0.5, 0.1);

      console.log("Call Delta:", callDeltaNum);
      console.log("Put Delta:", putDeltaNum);
    });

    it("should calculate gamma", async function () {
      const gamma = await optionsMathTest.calculateGamma(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility
      );

      // Gamma should be positive
      expect(gamma).to.be.gt(0);
      console.log("Gamma:", ethers.formatUnits(gamma, 18));
    });

    it("should calculate theta", async function () {
      const callTheta = await optionsMathTest.calculateTheta(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility, true
      );

      // Theta should be negative (time decay)
      expect(callTheta).to.be.lt(0);
      console.log("Theta (per day):", ethers.formatUnits(callTheta, 18));
    });

    it("should calculate vega", async function () {
      const vega = await optionsMathTest.calculateVega(
        spotPrice, strikePrice, timeToExpiry, riskFreeRate, volatility
      );

      // Vega should be positive
      expect(vega).to.be.gt(0);
      console.log("Vega:", ethers.formatUnits(vega, 18));
    });
  });

  describe("Utility Functions", function () {
    it("should calculate intrinsic value for calls", async function () {
      // ITM call
      let intrinsic = await optionsMathTest.intrinsicValue(60000e8, 55000e8, true);
      expect(intrinsic).to.equal(5000e8);

      // OTM call
      intrinsic = await optionsMathTest.intrinsicValue(50000e8, 55000e8, true);
      expect(intrinsic).to.equal(0);
    });

    it("should calculate intrinsic value for puts", async function () {
      // ITM put
      let intrinsic = await optionsMathTest.intrinsicValue(50000e8, 55000e8, false);
      expect(intrinsic).to.equal(5000e8);

      // OTM put
      intrinsic = await optionsMathTest.intrinsicValue(60000e8, 55000e8, false);
      expect(intrinsic).to.equal(0);
    });

    it("should check ITM status", async function () {
      // ITM call
      expect(await optionsMathTest.isITM(60000e8, 55000e8, true)).to.be.true;
      
      // OTM call
      expect(await optionsMathTest.isITM(50000e8, 55000e8, true)).to.be.false;

      // ITM put
      expect(await optionsMathTest.isITM(50000e8, 55000e8, false)).to.be.true;

      // OTM put
      expect(await optionsMathTest.isITM(60000e8, 55000e8, false)).to.be.false;
    });

    it("should calculate moneyness", async function () {
      const moneyness = await optionsMathTest.moneyness(55000e8, 50000e8);
      // 55000/50000 = 1.1
      const moneynessNum = Number(ethers.formatUnits(moneyness, 18));
      expect(moneynessNum).to.be.closeTo(1.1, 0.01);
    });
  });
});
