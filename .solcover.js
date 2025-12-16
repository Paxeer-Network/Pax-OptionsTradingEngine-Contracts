module.exports = {
  skipFiles: [
    "mocks/",
    "test/",
    "interfaces/",
  ],
  configureYulOptimizer: true,
  solcOptimizerDetails: {
    yul: true,
    yulDetails: {
      stackAllocation: true,
    },
  },
  mocha: {
    grep: "@skip-on-coverage",
    invert: true,
  },
};
