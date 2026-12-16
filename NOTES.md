# Notes 20: Chainlink CCIP (Cross-Chain Messaging + Token Transfer)

> Practical project: `20-chainlink-ccip/src/Sender.sol` aur `src/Receiver.sol`
> Tests: `forge test` (25 tests, CCIPLocalSimulator ke saath). Code walkthrough isi file ke aakhir mein hai.

**CCIP** (Cross-Chain Interoperability Protocol) Chainlink ka protocol hai jis se ek blockchain ka smart contract **dusri blockchain** ke contract ko **message** aur **tokens** bhej sakta hai. Misaal: Ethereum Sepolia se Arbitrum Sepolia pe "Salam" aur 1 token bhejna.

---

## 1. Blockchains aapas mein baat kyun nahi kar sakti? ⭐

| Wajah | Matlab |
|---|---|
| **Alag alag state** | Har chain ki apni ledger hai. Ethereum ko pata hi nahi ke Arbitrum pe kya ho raha hai |
| **Alag consensus** | Har chain ke validators sirf apni chain ke blocks verify karte hain |
| **Deterministic execution** | EVM bahar ki duniya se (internet, dusri chain) data nahi la sakti, warna har node ka result alag aa sakta hai |
| **Koi shared clock / shared address space nahi** | Ek chain ka contract dusri chain ka function call kar hi nahi sakta |

Is liye beech mein koi **"messenger"** chahiye jo ek chain pe event dekhe aur dusri chain pe transaction kare. Yeh messenger hi **bridge** ya **cross-chain protocol** kehlata hai. Masla yeh hai: **is messenger pe bharosa kaise karein?** CCIP ka jawab: ek decentralized oracle network (DON) + alag Risk Management Network.

**Misaal (analogy):** Do mulk hain, Pakistan aur Japan. Dono ki apni currency, apne qanoon, apni zaban. Pakistan ka bank Japan ke bank ka ledger nahi dekh sakta. Paise bhejne ke liye beech mein **SWIFT / Western Union** jaisa bharosemand network chahiye. CCIP blockchains ke liye yahi "Western Union" hai, magar ek company ki jagah **bohat saare independent nodes** chalate hain, aur ek **alag security guard (RMN)** har parcel dobara check karta hai.

---

## 2. CCIP architecture ⭐⭐

```
 Source chain (Sepolia)                                       Destination chain (Arbitrum Sepolia)
 Sender ──ccipSend──► Router ──► OnRamp ── DON (commit + execute) ──► OffRamp ──► Router ──ccipReceive──► Receiver
            + LINK fee                        ▲                       ▲
                                              └──── Risk Management Network (RMN) alag se verify karta hai
```

| Hissa | Kahan | Kaam |
|---|---|---|
| **Router** | Har chain pe | CCIP ka **darwaza**. User contracts sirf isi se baat karte hain (`getFee`, `ccipSend`, aur receive side pe `ccipReceive` call) |
| **OnRamp** | Source chain | Message check karta hai (size, gas limit, tokens), fees leta hai, `CCIPSendRequested` event nikalta hai, tokens ko Token Pool ke hawale karta hai |
| **Committing DON** | Off-chain nodes | Source chain ke messages ko jama kar ke un ka **Merkle root** destination chain pe commit karta hai |
| **Executing DON** | Off-chain nodes | Commit ho chuke messages ko destination pe **execute** karta hai (OffRamp call) |
| **Risk Management Network (RMN)** | Alag nodes, alag code | Independent "guard". Committed roots ko dobara verify karta hai ("bless"). Gadbad lage to **curse** kar ke CCIP rok deta hai |
| **OffRamp** | Destination chain | Proof check karta hai, tokens release/mint karwata hai, Router ke zariye Receiver ko call karta hai |
| **Token Pool** | Har chain pe, har token ka | Tokens lock/burn (source) aur release/mint (destination) karta hai |

- ⭐ **Defense in depth:** DON message laata hai, RMN alag code aur alag operators ke saath dobara check karta hai. Dono ko ek saath dhoka dena bohat mushkil hai.
- Hamare code mein sirf **Router** nazar aata hai. OnRamp, OffRamp, DON, RMN sab Router ke peeche chhupe hain.

---

## 3. Chain selector ⭐

`chainId` (jaise Sepolia = 11155111) EVM ka number hai. CCIP apna alag **`uint64 chainSelector`** use karta hai, kyunke CCIP non-EVM chains (Solana, Aptos waghera) ko bhi support karta hai jin ka "chainId" hota hi nahi.

| Network | chainId | CCIP chain selector |
|---|---|---|
| Ethereum Sepolia | 11155111 | `16015286601757825753` |
| Arbitrum Sepolia | 421614 | `3478487238524512106` |

⚠️ **Aam ghalti:** `ccipSend(11155111, ...)` likhna. ChainId nahi, **selector** dena hota hai. Selectors aur addresses hamesha `docs.chain.link/ccip/directory` se lo.

---

## 4. CCIP message ka dhaancha: `Client.EVM2AnyMessage`

| Field | Type | Hamare code mein | Matlab |
|---|---|---|---|
| `receiver` | `bytes` | `abi.encode(receiver)` | Dusri chain pe kis ko milega. `bytes` is liye kyunke non-EVM chain ka address 20 byte ka nahi hota |
| `data` | `bytes` | `abi.encode(text)` | Asal message (kuch bhi encode kar sakte ho) |
| `tokenAmounts` | `EVMTokenAmount[]` | khaali ya 1 token | Kaun se tokens kitne |
| `extraArgs` | `bytes` | `GenericExtraArgsV2{gasLimit, allowOutOfOrderExecution}` | Destination pe kitni gas, aur order zaroori hai ya nahi |
| `feeToken` | `address` | `address(linkToken)` | Fees kis token mein. `address(0)` = native (ETH) |

Receive side pe yahi cheez `Client.Any2EVMMessage` ban kar aati hai: `messageId`, `sourceChainSelector`, `sender` (bytes), `data`, `destTokenAmounts`.

---

## 5. Fees: LINK ya native ⭐

| Tareeqa | `feeToken` | Kaise pay hoti hai |
|---|---|---|
| **LINK** (hamara project) | `address(linkToken)` | Contract ke paas LINK ho → `approve(router, fees)` → Router `transferFrom` kar leta hai |
| **Native** (ETH) | `address(0)` | `router.ccipSend{value: fees}(...)` |

- Fees = destination chain ki **gas** + **DON / network fee**. `router.getFee(selector, message)` pehle se bata deta hai.
- LINK mein fees aam tor pe thori **sasti** hoti hai (discount), is liye LINK recommended hai.
- ⚠️ Contract ke paas LINK kam ho to hamara `NotEnoughLink(balance, fees)` error aata hai.

---

## 6. Token transfer ke tareeqe ⭐⭐

Tokens asal mein ek chain se dusri chain "udte" nahi. Ek chain pe **band / khatam** hote hain aur dusri pe **khulte / bante** hain.

| Mechanism | Source chain | Destination chain | Kab use hota hai | Misaal |
|---|---|---|---|---|
| **Lock and Mint** | Token **lock** (pool mein band) | **Wrapped** token **mint** | Token sirf ek chain pe native hai | ETH ko dusri chain pe "wETH" banana |
| **Burn and Mint** | Token **burn** | Naya token **mint** | Token issuer ne har chain pe mint ki ijazat di ho | CCIP-BnM (hamare test mein), USDC (CCTP) |
| **Lock and Unlock** | Token **lock** | Pehle se pare token **unlock** | Dono chains pe asal token pehle se liquidity ke tor pe maujood ho | Bara pool dono taraf |
| **Burn and Unlock** | Burn | Unlock | Wapsi wala raasta (wrapped → native) | |

- ⭐ **Total supply** har chain ko mila kar **barabar** rehni chahiye. Agar mint ho gaya magar lock nahi hua, to tokens "hawa se" ban gaye: yahi bridge hack hota hai.
- Hamare test mein **CCIP-BnM** ("Burn and Mint") test token use hua.

---

## 7. Programmable token transfer

Ek hi message mein **data + tokens** dono. Misaal: "Yeh 100 USDC hain, inhe Aave mein deposit kar do". Receiver ko tokens **pehle** milte hain, phir `_ccipReceive` chalta hai, to woh foran un tokens ke saath kaam kar sakta hai.

| Qisam | `data` | `tokenAmounts` | Hamara function |
|---|---|---|---|
| Arbitrary messaging | ✅ | ❌ | `sendMessage` |
| Token transfer | ❌ (ya khaali) | ✅ | |
| **Programmable token transfer** | ✅ | ✅ | `sendTokens` |

---

## 8. Receiver ki hifazat (security) ⭐

1. **onlyRouter:** `CCIPReceiver` base contract ka `ccipReceive` sirf **Router** call kar sakta hai. Koi aur call kare to `InvalidRouter(caller)`. Warna koi bhi jhoota message bhej deta.
2. **Allowlist:** Router to sach bata raha hai ke message aaya, magar **kis ne** bheja? Koi bhi kisi bhi chain se hamare Receiver ko message bhej sakta hai. Is liye:
   - `allowlistedSourceChains[selector]`: sirf pasand ki chains
   - `allowlistedSenders[sender]`: sirf hamara Sender contract
3. **Gas limit:** `extraArgs` mein gas limit kam di to destination pe `_ccipReceive` **out of gas** ho kar fail hoga. Asal CCIP pe aisa message "failed" ho jata hai aur baad mein **manual execution** se dobara chalaya ja sakta hai. Hamare fuzz test ne yeh pakra: 200,000 gas lambi string save karne ke liye kam thi, is liye `GAS_LIMIT = 400_000` kiya.

---

## 9. Local testing: CCIPLocalSimulator

Asal CCIP mein message pohanchne mein **minutes** lagte hain aur testnet LINK chahiye. Chainlink ka `chainlink-local` package ek **simulator** deta hai:

| Function | Kaam |
|---|---|
| `new CCIPLocalSimulator()` | Mock Router, LINK, WETH, CCIP-BnM, CCIP-LnM deploy |
| `configuration()` | `(chainSelector, sourceRouter, destinationRouter, WETH, LINK, CCIP-BnM, CCIP-LnM)` |
| `requestLinkFromFaucet(to, amount)` | Kisi ko LINK de do |
| `ccipBnM.drip(to)` | 1 CCIP-BnM token (faucet) |
| `MockCCIPRouter.setFee(x)` | Fees set karo (default 0) |

- Source aur destination **ek hi local chain** pe hain, aur Router message ko **usi transaction mein** Receiver tak pohancha deta hai. Is liye test mein `sendMessage` ke foran baad `receiver.lastText()` check ho sakta hai.
- Is wajah se events ka order ulta hota hai: `MessageReceived` **pehle**, `MessageSent` **baad** mein (kyunke `ccipSend` ke andar hi receive ho gaya).

---

## 10. Code walkthrough: Sender.sol

### Part 1: State aur constructor
```solidity
using SafeERC20 for IERC20;
IRouterClient public immutable router;     // CCIP ka darwaza
IERC20 public immutable linkToken;         // fees ka token
address public immutable owner;
uint256 public constant GAS_LIMIT = 400_000;

constructor(address _router, address _link) {
    if (_router == address(0) || _link == address(0)) revert ZeroAddress();
    router = IRouterClient(_router);
    linkToken = IERC20(_link);
    owner = msg.sender;
}
```
- `immutable`: deploy pe ek dafa set, phir kabhi nahi badalta, aur gas sasti.
- Router aur LINK ka address har chain pe alag hai, is liye constructor mein dete hain (hard-code nahi).
- `SafeERC20`: agar `transfer`/`approve` fail ho ya `false` return kare to khud revert.

### Part 2: sendMessage
```solidity
function sendMessage(uint64 destinationChainSelector, address receiver, string calldata text)
    external onlyOwner returns (bytes32 messageId)
{
    Client.EVMTokenAmount[] memory noTokens = new Client.EVMTokenAmount[](0);
    messageId = _send(destinationChainSelector, receiver, text, noTokens, address(0), 0);
}
```
- `onlyOwner`: warna koi bhi hamare contract ki LINK khatam kar deta.
- Khaali token array = sirf data jayega.
- `messageId` return hota hai, is se CCIP Explorer (`ccip.chain.link`) pe message track karte hain.

### Part 3: sendTokens (programmable token transfer)
```solidity
uint256 balance = IERC20(token).balanceOf(address(this));
if (balance < amount) revert NotEnoughToken(balance, amount);

Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
tokenAmounts[0] = Client.EVMTokenAmount({token: token, amount: amount});

IERC20(token).forceApprove(address(router), amount);
messageId = _send(destinationChainSelector, receiver, text, tokenAmounts, token, amount);
```
- Tokens **contract ke balance** se jaate hain, is liye pehle owner contract ko tokens bhejta hai.
- Router tokens `transferFrom` se khenchta hai, is liye **approve** zaroori hai.

### Part 4: _send (dil)
```solidity
Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
    receiver: abi.encode(receiver),
    data: abi.encode(text),
    tokenAmounts: tokenAmounts,
    extraArgs: Client._argsToBytes(
        Client.GenericExtraArgsV2({gasLimit: GAS_LIMIT, allowOutOfOrderExecution: true})
    ),
    feeToken: address(linkToken)
});
uint256 fees = router.getFee(destinationChainSelector, message);
uint256 linkBalance = linkToken.balanceOf(address(this));
if (fees > linkBalance) revert NotEnoughLink(linkBalance, fees);
linkToken.forceApprove(address(router), fees);
messageId = router.ccipSend(destinationChainSelector, message);
emit MessageSent(messageId, destinationChainSelector, receiver, text, token, amount, fees);
```
Line by line:
1. `receiver: abi.encode(receiver)`: address ko `bytes` banaya (non-EVM chains ki wajah se).
2. `data: abi.encode(text)`: string ko bytes banaya. Receiver `abi.decode(data, (string))` karega.
3. `extraArgs`: destination pe 400k gas, aur `allowOutOfOrderExecution: true` matlab yeh message pichle message ka intezar kiye baghair execute ho sakta hai.
4. `feeToken`: LINK mein fees.
5. `getFee`: Router se fees poochhi.
6. Balance check: LINK kam ho to saaf error, warna Router ke andar se uljha hua error aata.
7. `forceApprove`: Router ko sirf utni LINK ki ijazat jitni fees hai.
8. `ccipSend`: message chala gaya. Returns `messageId`.
9. Event: off-chain tracking ke liye.

---

## 11. Code walkthrough: Receiver.sol

### Part 1: Inheritance aur allowlist
```solidity
contract Receiver is CCIPReceiver {
    mapping(uint64 => bool) public allowlistedSourceChains;
    mapping(address => bool) public allowlistedSenders;

    constructor(address _router) CCIPReceiver(_router) { owner = msg.sender; }

    function allowSourceChain(uint64 chainSelector, bool allowed) external onlyOwner { ... }
    function allowSender(address sender, bool allowed) external onlyOwner { ... }
```
- `CCIPReceiver(_router)`: parent ka constructor. Parent router yaad rakhta hai, `ccipReceive` ko `onlyRouter` se bachata hai, aur ERC-165 `supportsInterface` deta hai (Router isi se check karta hai ke contract message le sakta hai).

### Part 2: _ccipReceive
```solidity
function _ccipReceive(Client.Any2EVMMessage memory message) internal override {
    address sender = abi.decode(message.sender, (address));
    if (!allowlistedSourceChains[message.sourceChainSelector]) revert SourceChainNotAllowed(...);
    if (!allowlistedSenders[sender]) revert SenderNotAllowed(sender);

    lastMessageId = message.messageId;
    lastSourceChainSelector = message.sourceChainSelector;
    lastSender = sender;
    lastText = abi.decode(message.data, (string));
    messageCount++;

    if (message.destTokenAmounts.length > 0) {
        lastToken = message.destTokenAmounts[0].token;
        lastTokenAmount = message.destTokenAmounts[0].amount;
    } else { lastToken = address(0); lastTokenAmount = 0; }

    emit MessageReceived(...);
}
```
1. `internal override`: hum `ccipReceive` (external) ko nahi chherte. Parent ka `ccipReceive` pehle `onlyRouter` check karta hai, phir hamara `_ccipReceive` chalata hai.
2. `abi.decode(message.sender, (address))`: sender bhi bytes mein aata hai.
3. Allowlist checks: anjaan chain ya anjaan contract ho to revert.
4. Data save. `abi.decode(message.data, (string))`: Sender ne `abi.encode(text)` kiya tha, ulta kaam.
5. `destTokenAmounts`: tokens is function ke chalne se **pehle** hi contract mein aa chuke hote hain. Hum sirf record kar rahe hain.

---

## 12. Deploy script

`script/DeployCCIP.s.sol` `block.chainid` dekh kar faisla karta hai:

| Chain | Kya deploy hota hai |
|---|---|
| Sepolia (11155111) | `Sender(router, LINK)` |
| Arbitrum Sepolia (421614) | `Receiver(router)` + allowlist (Sepolia selector + `SENDER_ADDRESS` env) |
| Local (31337) | `CCIPLocalSimulator` + Sender + Receiver + allowlist + 10 LINK |

Test (`DeployCCIP.t.sol`) teeno raaste `vm.chainId(...)` se chala ke check karta hai.

---

## 13. Tests (kya prove karte hain)

| Test | Kya prove karta hai |
|---|---|
| `test_SendMessage` | Text, sender, source chain, messageId Receiver mein sahi save hue |
| `test_SendTokens` | CCIP-BnM Receiver ke paas aaya, Sender se kam hua, text bhi aaya |
| `test_PaysFeesInLink` | `setFee(0.5)` ke baad Sender ki LINK 0.5 kam hui |
| `test_RevertWhen_NotEnoughLink` | Fees > balance ho to `NotEnoughLink` |
| `test_RevertWhen_NonOwnerSendsMessage` | Sirf owner bhej sakta hai |
| `test_RevertWhen_SenderNotAllowed` | Anjaan Sender ka message reject (`ReceiverError(SenderNotAllowed)`) |
| `test_RevertWhen_CcipReceiveNotCalledByRouter` | Koi seedha `ccipReceive` call kare to `InvalidRouter` |
| `testFuzz_SendTokens` | 256 random text + amount: sab sahi pohanchta hai, koi token zaya nahi |

---

## 14. Common mistakes ⚠️

| Ghalti | Nateeja | Sahi tareeqa |
|---|---|---|
| chainId dena selector ki jagah | `ccipSend` revert (unsupported chain) | Directory se `uint64` selector |
| LINK approve bhool jana | Router `transferFrom` fail | `approve(router, fees)` |
| Token approve bhool jana | Token transfer fail | `approve(router, amount)` |
| Contract mein LINK na dalna | `NotEnoughLink` | Faucet se LINK contract ko bhejo |
| Gas limit bohat kam | Destination pe out of gas, message failed | Receiver ki zaroorat ke hisaab se `gasLimit` (hamare case mein 400k) |
| `ccipReceive` ko override karna aur `onlyRouter` hata dena | Koi bhi jhoota message bhej sakta hai | Sirf `_ccipReceive` override karo |
| Allowlist na lagana | Kisi bhi chain ka koi bhi contract message bhej sakta hai | Source chain + sender allowlist |
| `receiver` ko `abi.encodePacked` ya seedha address dena | Mock/Router `InvalidAddress` | `abi.encode(receiver)` (32 bytes) |
| Message turant aane ki umeed | Testnet pe minutes lagte hain (finality ka intezar) | CCIP Explorer pe messageId track karo |

---

## 15. Ek line mein yaad karo
- **Blockchains** aapas mein baat nahi kar sakti: alag state, alag consensus. Beech mein messenger chahiye.
- **CCIP** = Chainlink ka cross-chain messenger: **Router → OnRamp → DON → OffRamp → Router → Receiver**
- **Router** = darwaza, **OnRamp** = bhejne wala counter, **OffRamp** = lene wala counter
- **DON** = message laane wale nodes, **RMN** = alag security guard jo "curse" kar ke sab rok sakta hai
- **Chain selector** = CCIP ka `uint64` chain number, **chainId nahi**
- **EVM2AnyMessage** = receiver (bytes), data, tokenAmounts, extraArgs (gasLimit), feeToken
- **Fees** = `getFee` se poochho, LINK (`approve`) ya native (`msg.value`)
- **Lock & mint**, **burn & mint**, **lock & unlock**: token ek taraf band/khatam, dusri taraf khula/bana
- **Programmable token transfer** = data + tokens ek hi message mein
- **Receiver security** = onlyRouter + source chain allowlist + sender allowlist
- **CCIPLocalSimulator** = ek hi local chain pe poora CCIP, message foran deliver
