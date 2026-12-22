# Assignment 20: Chainlink CCIP (Cross-Chain Messaging + Token Transfer)

**Course:** Saylani Mass IT Training. Blockchain & Smart Contract Development
**Topic:** Cross-chain interoperability with Chainlink CCIP
**Tooling:** Solidity 0.8.24 · Foundry · [chainlink-local](https://github.com/smartcontractkit/chainlink-local) v0.2.9 (`CCIPLocalSimulator`)

Blockchains are isolated systems: a contract on Ethereum cannot read Arbitrum's state or call an
Arbitrum contract. **Chainlink CCIP** (Cross-Chain Interoperability Protocol) solves this. A contract
calls the CCIP **Router** on its own chain; the message goes to an **OnRamp**, is picked up and
committed by Chainlink's **Decentralized Oracle Networks (DONs)**, is independently checked by the
**Risk Management Network (RMN)**, and is delivered by the **OffRamp** + Router to the receiving
contract on the destination chain.

This project contains:

- **`Sender`**: owner-only. Builds a `Client.EVM2AnyMessage`, asks the router for the fee
  (`getFee`), pays it in **LINK**, and calls `ccipSend`. It can send a plain text message
  (`sendMessage`) or text **plus tokens** in one message (`sendTokens`, a *programmable token transfer*).
- **`Receiver`**: inherits `CCIPReceiver`. Its `_ccipReceive` checks an **allowlist** (source chain
  selector + sender address), stores the last message, sender, source chain and received tokens,
  and emits `MessageReceived`.

Everything is tested **locally** with Chainlink's official `CCIPLocalSimulator`, which deploys a mock
router, LINK and the CCIP-BnM test token, and delivers messages instantly on one chain.

- 📘 Theory notes and a line-by-line code walkthrough (Roman Urdu): [NOTES.md](NOTES.md)

---

## 1. Project structure

```
20-chainlink-ccip/
├── src/
│   ├── Sender.sol             sendMessage / sendTokens, pays fees in LINK
│   └── Receiver.sol           CCIPReceiver + allowlist, stores last message and tokens
├── test/
│   ├── CCIP.t.sol             20 tests with CCIPLocalSimulator (incl. a fuzz test)
│   └── DeployCCIP.t.sol       5 tests that exercise the deploy script
├── script/DeployCCIP.s.sol    Sepolia → Sender, Arbitrum Sepolia → Receiver, local → both
├── lib/chainlink-local        CCIPLocalSimulator (+ nested chainlink-ccip and chainlink-evm)
└── NOTES.md
```

### Dependencies

| Submodule | Version | Why |
|---|---|---|
| `lib/chainlink-local` | `v0.2.9` | `CCIPLocalSimulator`, mock router, LINK, CCIP-BnM |
| `lib/chainlink-local/lib/chainlink-ccip` (nested) | `contracts-ccip-v1.6.2` | `Client`, `IRouterClient`, `CCIPReceiver` |
| `lib/chainlink-local/lib/chainlink-evm` (nested) | `contracts-v1.5.0` | Shared Chainlink utils used by the mock router |
| `lib/forge-std` | `v1.18.0` | Foundry test framework |

The CCIP contracts are nested submodules of chainlink-local, so **`--recursive` is required** when cloning.
Remappings are in `foundry.toml`.

## 2. How to run

```bash
git clone --recursive <this-repo>
cd 20-chainlink-ccip
forge build
forge test -vv
```

### Deploying to testnets (Sepolia → Arbitrum Sepolia)

```bash
# 1) Sender on Ethereum Sepolia
forge script script/DeployCCIP.s.sol --rpc-url $SEPOLIA_RPC_URL --account <keystore> --broadcast
# 2) Receiver on Arbitrum Sepolia, allowlisting the Sender from step 1
SENDER_ADDRESS=<sender-from-step-1> forge script script/DeployCCIP.s.sol \
    --rpc-url $ARBITRUM_SEPOLIA_RPC_URL --account <keystore> --broadcast
# 3) Fund the Sender with testnet LINK (faucets.chain.link), then:
cast send <sender> "sendMessage(uint64,address,string)" 3478487238524512106 <receiver> "Salam" \
    --rpc-url $SEPOLIA_RPC_URL --account <keystore>
# 4) Track the message id on https://ccip.chain.link
```

| Network | Chain selector | Router | LINK | CCIP-BnM |
|---|---|---|---|---|
| Ethereum Sepolia | `16015286601757825753` | `0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59` | `0x779877A7B0D9E8603169DdbD7836e478b4624789` | `0xFd57b4ddBf88a4e07fF4e34C487b99af2Fe82a05` |
| Arbitrum Sepolia | `3478487238524512106` | `0x2a9C5afB0d0e4BAb2BCdaE109EC4b0c4Be15a165` | `0xb1D4538B4571d411F07960EF2838Ce337FE1E80E` | `0xA8C0c11bf64AF62CDCA6f93D3769B88BdD7cb93D` |

> These values were taken from the Chainlink CCIP Directory. Testnet addresses can change, so
> **check https://docs.chain.link/ccip/directory before deploying.** The values above were re-checked against the
> directory on 2026-12-22 and used for the live deployment in [section 7](#7-live-deployment-sepolia--arbitrum-sepolia).

## 3. Message flow

```
 Source chain (Sepolia)                                         Destination chain (Arbitrum Sepolia)
 ┌──────────┐ ccipSend ┌────────┐   ┌────────┐                ┌─────────┐   ┌────────┐ ccipReceive ┌──────────┐
 │  Sender  │ ───────► │ Router │ ─►│ OnRamp │ ── DON ──────► │ OffRamp │ ─►│ Router │ ──────────► │ Receiver │
 └──────────┘  + LINK  └────────┘   └────────┘  (commit +     └─────────┘   └────────┘             └──────────┘
                                                 execute,
                                                 RMN checks)
```

In the local simulator, the mock router delivers the message to the receiver **inside the same
`ccipSend` call**, so a test can assert on the receiver right after sending.

## 4. Contract functions

### Sender

| Function | Who | Description |
|---|---|---|
| `constructor(router, link)` | deployer | Stores router and LINK; deployer becomes owner |
| `sendMessage(destSelector, receiver, text)` | owner | Sends text only; pays the fee in LINK; emits `MessageSent` |
| `sendTokens(destSelector, receiver, text, token, amount)` | owner | Programmable token transfer: text + tokens from the contract's balance |
| `withdrawToken(token, to)` | owner | Recovers leftover LINK or tokens |
| `router()`, `linkToken()`, `owner()`, `GAS_LIMIT` | view | Config |

### Receiver

| Function | Who | Description |
|---|---|---|
| `constructor(router)` | deployer | `CCIPReceiver(router)`; deployer becomes owner |
| `allowSourceChain(selector, allowed)` | owner | Allowlist a source chain |
| `allowSender(sender, allowed)` | owner | Allowlist a sender contract |
| `ccipReceive(message)` | **router only** | Inherited; calls the internal `_ccipReceive` |
| `_ccipReceive(message)` | internal | Checks allowlist, stores data, emits `MessageReceived` |
| `withdrawToken(token, to)` | owner | Withdraws received tokens |
| `lastMessageId`, `lastSourceChainSelector`, `lastSender`, `lastText`, `lastToken`, `lastTokenAmount`, `messageCount` | view | Last received message |

## 5. Concepts → where in code

| Concept | Where |
|---|---|
| CCIP Router | `IRouterClient public immutable router` in `Sender`; `CCIPReceiver(_router)` in `Receiver` |
| Chain selector (not chainId) | `uint64 destinationChainSelector`; values in `DeployCCIP.getSepoliaConfig()` |
| CCIP message | `Client.EVM2AnyMessage` built in `Sender._send` |
| Receiver encoded as bytes | `receiver: abi.encode(receiver)`; decoded with `abi.decode(message.sender, (address))` |
| Extra args / destination gas limit | `Client.GenericExtraArgsV2({gasLimit: GAS_LIMIT, allowOutOfOrderExecution: true})` |
| Fees in LINK | `feeToken: address(linkToken)`, `router.getFee`, `forceApprove`, `NotEnoughLink` |
| Fees in native (alternative) | `feeToken: address(0)` + `ccipSend{value: fees}` (comment in `_send`) |
| Token transfer | `Client.EVMTokenAmount[]`, `approve(router, amount)` in `sendTokens` |
| Programmable token transfer | `sendTokens` (data + tokens in one message) |
| Only router can deliver | `CCIPReceiver.onlyRouter` → `test_RevertWhen_CcipReceiveNotCalledByRouter` |
| Allowlist (defense in depth) | `allowlistedSourceChains`, `allowlistedSenders` in `Receiver._ccipReceive` |
| Local testing | `CCIPLocalSimulator.configuration()`, `requestLinkFromFaucet`, `ccipBnM.drip` |

## 6. Tests

| Area | Tests |
|---|---|
| Deployment | constructor values, zero-address reverts (Sender + Receiver) |
| Messaging | send + assert stored data, events, two messages, non-owner revert |
| Fees | LINK actually deducted when the router charges a fee; `NotEnoughLink` revert |
| Tokens | CCIP-BnM arrives at the receiver with the text; not-enough-tokens and non-owner reverts |
| Security | source chain not allowlisted, sender not allowlisted, `ccipReceive` by a non-router, non-owner allowlist/withdraw |
| Fuzz | `testFuzz_SendTokens(text, amount)`: any text ≤ 100 bytes and any amount arrives exactly |
| Deploy script | local run wires simulator + contracts and sends a message; Sepolia and Arbitrum Sepolia branches |

### `forge test` output

```
$ forge test

Ran 5 tests for test/DeployCCIP.t.sol:DeployCCIPTest
[PASS] test_ArbitrumSepoliaConfig() (gas: 7755)
[PASS] test_RunLocal_DeploysAndWires() (gas: 13037896)
[PASS] test_RunOnArbitrumSepolia_DeploysReceiverWithAllowlist() (gas: 1655972)
[PASS] test_RunOnSepolia_DeploysSenderOnly() (gas: 1356759)
[PASS] test_SepoliaConfig() (gas: 7753)
Suite result: ok. 5 passed; 0 failed; 0 skipped; finished in 4.63ms (3.34ms CPU time)

Ran 20 tests for test/CCIP.t.sol:CCIPTest
[PASS] testFuzz_SendTokens(string,uint256) (runs: 256, μ: 443302, ~: 423028)
[PASS] test_Constructor() (gas: 35417)
[PASS] test_PaysFeesInLink() (gas: 311480)
[PASS] test_RevertWhen_CcipReceiveNotCalledByRouter() (gas: 42607)
[PASS] test_RevertWhen_NonOwnerSendsMessage() (gas: 39936)
[PASS] test_RevertWhen_NonOwnerSendsTokens() (gas: 115179)
[PASS] test_RevertWhen_NonOwnerSetsAllowlist() (gas: 59376)
[PASS] test_RevertWhen_NonOwnerWithdraws() (gas: 67159)
[PASS] test_RevertWhen_NotEnoughLink() (gas: 105641)
[PASS] test_RevertWhen_NotEnoughTokens() (gas: 47196)
[PASS] test_RevertWhen_ReceiverZeroRouter() (gas: 212670)
[PASS] test_RevertWhen_SenderNotAllowed() (gas: 1579296)
[PASS] test_RevertWhen_SenderZeroAddress() (gas: 197129)
[PASS] test_RevertWhen_SourceChainNotAllowed() (gas: 134278)
[PASS] test_SendMessage() (gas: 269918)
[PASS] test_SendMessage_EmitsEvents() (gas: 223901)
[PASS] test_SendTokens() (gas: 425381)
[PASS] test_TwoMessages_LastOneStored() (gas: 357361)
[PASS] test_WithdrawLinkFromSender() (gas: 78334)
[PASS] test_WithdrawTokensFromReceiver() (gas: 436801)
Suite result: ok. 20 passed; 0 failed; 0 skipped; finished in 48.39ms (51.44ms CPU time)

Ran 2 test suites in 51.07ms (53.03ms CPU time): 25 tests passed, 0 failed, 0 skipped (25 total tests)
```

## 7. Live deployment (Sepolia → Arbitrum Sepolia)

The same contracts run on the real CCIP testnet lane **Ethereum Sepolia → Arbitrum Sepolia**. Both are verified.

### Contracts

| Chain | Contract | Address | Deploy tx |
|---|---|---|---|
| Ethereum Sepolia | `Sender` | [`0xfe57EE37F003FCcdc0D19D7996566b27197f58f7`](https://sepolia.etherscan.io/address/0xfe57EE37F003FCcdc0D19D7996566b27197f58f7#code) | [`0x51b904da…`](https://sepolia.etherscan.io/tx/0x51b904daaa0f3dacfbd0b4525d59e7b6544c7fc05d54887420bcd55fac7a8412) |
| Arbitrum Sepolia | `Receiver` | [`0x7BeA263a6B06a141635c6Fc0CfFBe09e4393Ab6e`](https://sepolia.arbiscan.io/address/0x7BeA263a6B06a141635c6Fc0CfFBe09e4393Ab6e#code) | [`0x306ee5cb…`](https://sepolia.arbiscan.io/tx/0x306ee5cb07112362582507d5ef8b32e2eded8e285bf7ff739e2d8a24c1911f0c) |

### Setup transactions

| Step | Chain | Tx |
|---|---|---|
| `Receiver.allowSourceChain(16015286601757825753, true)` | Arbitrum Sepolia | [`0x812e49b0…`](https://sepolia.arbiscan.io/tx/0x812e49b0667cde9f38951316b144647861a4a6c65cfca586b23ccd5b0fa8eb9a) |
| `Receiver.allowSender(Sender, true)` | Arbitrum Sepolia | [`0x02eb9af5…`](https://sepolia.arbiscan.io/tx/0x02eb9af50dfdcb2a5589fbbe9197ef5466557afceeaed4e8416363ceb17a7855) |
| Fund `Sender` with 5 LINK | Sepolia | [`0xc73d7b56…`](https://sepolia.etherscan.io/tx/0xc73d7b56a3542307058123cb18e2f9cfc15256ae02914d7a8fbe6aeff5be39cb) |
| `CCIP-BnM.drip(Sender)` (1 CCIP-BnM) | Sepolia | [`0x0d2bdd56…`](https://sepolia.etherscan.io/tx/0x0d2bdd56c8339eca2944876725e88ad42213ef9ea171732a3ad7f3c86ea3989f) |

### Messages

| # | Call on Sepolia | Send tx | CCIP Explorer | Delivered on Arbitrum Sepolia |
|---|---|---|---|---|
| 1 | `sendMessage(…, "Salam from Sepolia - Saylani CCIP")` | [`0xf3cdac32…`](https://sepolia.etherscan.io/tx/0xf3cdac321ff3a293b04b7ae1aea1bb33e0c11f1bf1e5b420aeb6e4e4209a54c0) | [`0xc5c8b28e…`](https://ccip.chain.link/msg/0xc5c8b28ebf76dc2b18ccb71b526872233cfcba57fc8178b350465eb216a37832) | [`0xa5241156…`](https://sepolia.arbiscan.io/tx/0xa5241156a0e1660a4201ae49fcff957eda5484f050c24009e19e68e4972e70a3) |
| 2 | `sendTokens(…, "Salam + 1 CCIP-BnM", CCIP-BnM, 1e18)` | [`0xd02eb334…`](https://sepolia.etherscan.io/tx/0xd02eb334e980e80c1033a985c7855ab357bea4c9a9105b3a5c6ff241c58aa794) | [`0x78050ea7…`](https://ccip.chain.link/msg/0x78050ea78206c95bee859178d2db921a921cb8edcfb427d2d244976621ebffd5) | [`0x366e83a9…`](https://sepolia.arbiscan.io/tx/0x366e83a986acc8dea9368fc4a4b8a4e7b42a5bdc0d304948156381026c3e3df6) |

Both messages reached **Success** on the CCIP Explorer about 16 minutes after sending (Sepolia finality
first, then commit + execute). The two sends together cost about 0.134 LINK in fees.

### Checked on-chain on the Receiver (Arbitrum Sepolia)

| Check | Result |
|---|---|
| `messageCount()` | `2` |
| `lastSender()` / `lastSourceChainSelector()` | Sender `0xfe57…58f7` / `16015286601757825753` (Sepolia) |
| `MessageReceived` in delivery tx 1 | text `"Salam from Sepolia - Saylani CCIP"`, no token |
| `MessageReceived` in delivery tx 2 | text `"Salam + 1 CCIP-BnM"`, token `0xA8C0…b93D` (CCIP-BnM on Arbitrum Sepolia), amount `1e18` |
| `CCIP-BnM.balanceOf(Receiver)` | `1e18` |

Because `allowOutOfOrderExecution: true` is set, message 2 was executed **before** message 1, so
`lastText()` now shows message 1's text and `lastTokenAmount()` is `0`. The `MessageReceived` events
in the two delivery transactions show the full data of each message.
