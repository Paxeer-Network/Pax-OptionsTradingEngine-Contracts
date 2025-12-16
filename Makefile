# Paxeer Options - Makefile
# =========================

.PHONY: all build test clean deploy verify help

# Default target
all: clean install build test

# Help
help:
	@echo "Paxeer Options Trading System"
	@echo ""
	@echo "Usage:"
	@echo "  make install     - Install dependencies"
	@echo "  make build       - Compile contracts"
	@echo "  make test        - Run all tests"
	@echo "  make coverage    - Run test coverage"
	@echo "  make lint        - Run linters"
	@echo "  make format      - Format code"
	@echo "  make clean       - Clean build artifacts"
	@echo "  make deploy      - Deploy to Paxeer network"
	@echo "  make verify      - Verify contracts"
	@echo "  make snapshot    - Create gas snapshot"
	@echo "  make slither     - Run Slither analysis"

# Installation
install:
	pnpm install
	forge install

# Build
build:
	pnpm run compile
	forge build

build-hardhat:
	pnpm run compile

build-foundry:
	forge build

# Testing
test:
	pnpm run test
	forge test -vvv

test-hardhat:
	pnpm run test

test-foundry:
	forge test -vvv

test-gas:
	REPORT_GAS=true pnpm run test

# Coverage
coverage:
	pnpm run coverage

coverage-foundry:
	forge coverage

# Linting
lint:
	pnpm run lint:sol
	pnpm run lint:js

lint-sol:
	pnpm run lint:sol

lint-js:
	pnpm run lint:js

# Formatting
format:
	pnpm run format

format-check:
	pnpm run format:check

# Cleaning
clean:
	rm -rf artifacts cache out coverage typechain-types
	forge clean

# Deployment
deploy:
	pnpm run deploy:production

deploy-test:
	pnpm run deploy

# Verification
verify:
	pnpm run verify

# Gas
snapshot:
	forge snapshot

snapshot-diff:
	forge snapshot --diff

# Security
slither:
	slither . --config-file slither.config.json

mythril:
	myth analyze contracts/**/*.sol

# Documentation
docs:
	forge doc

# Size check
size:
	forge build --sizes

# Local node
node:
	pnpm run node

# Console
console:
	pnpm run console
