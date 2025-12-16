# Security Policy

## Supported Versions

| Version | Supported          |
| ------- | ------------------ |
| 1.0.x   | :white_check_mark: |
| < 1.0   | :x:                |

## Reporting a Vulnerability

We take the security of Paxeer Options Trading System seriously. If you believe you have found a security vulnerability, please report it to us as described below.

### How to Report

**Please do not report security vulnerabilities through public GitHub issues.**

Instead, please report them via email to: **security@paxeer.com**

You should receive a response within 48 hours. If for some reason you do not, please follow up via email to ensure we received your original message.

Please include the following information in your report:

- Type of issue (e.g., reentrancy, access control, overflow, etc.)
- Full paths of source file(s) related to the manifestation of the issue
- The location of the affected source code (tag/branch/commit or direct URL)
- Any special configuration required to reproduce the issue
- Step-by-step instructions to reproduce the issue
- Proof-of-concept or exploit code (if possible)
- Impact of the issue, including how an attacker might exploit the issue

### Bug Bounty Program

We offer a bug bounty program for qualifying security vulnerabilities:

| Severity | Reward |
|----------|--------|
| Critical | Up to $50,000 |
| High     | Up to $25,000 |
| Medium   | Up to $10,000 |
| Low      | Up to $2,500 |

### Smart Contract Security

Our smart contracts have undergone:

- Internal security review
- Automated testing with 90%+ coverage
- Static analysis with Slither
- Formal verification of critical functions

### Scope

The following are in scope for security reports:

- Smart contracts in `/contracts`
- Deployment scripts in `/scripts`
- Oracle service implementations

The following are out of scope:

- Third-party dependencies (report to respective maintainers)
- Issues already reported or known
- Issues in test files or mock contracts

## Security Best Practices

When interacting with the Paxeer Options contracts:

1. Always verify contract addresses before interaction
2. Use hardware wallets for significant transactions
3. Review transaction details before signing
4. Be cautious of phishing attempts

## Audit Reports

Audit reports are available in the `/audits` directory once completed.

## Contact

- Security Email: security@paxeer.com
- PGP Key: [Available on request]
