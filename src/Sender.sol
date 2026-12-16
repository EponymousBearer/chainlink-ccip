// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IRouterClient} from "@chainlink/contracts-ccip/contracts/interfaces/IRouterClient.sol";
import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";
import {IERC20} from "@openzeppelin/contracts@5.0.2/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts@5.0.2/token/ERC20/utils/SafeERC20.sol";

/// @title Sender (source chain, misaal: Ethereum Sepolia)
/// @notice CCIP ke zariye dusri chain pe (1) sirf text message, ya (2) text + tokens bhejta hai.
/// Fees LINK token mein deta hai. Sirf owner bhej sakta hai.
contract Sender {
    using SafeERC20 for IERC20; // transfer/approve fail ho to khud revert

    // ---------- State ----------
    IRouterClient public immutable router; // CCIP Router: CCIP ka "darwaza" is chain pe
    IERC20 public immutable linkToken; // fees isi token mein jaati hai
    address public immutable owner; // sirf yeh message bhej sakta hai

    uint256 public constant GAS_LIMIT = 400_000; // destination pe _ccipReceive ke liye gas (kam ho to message fail)

    // ---------- Events ----------
    event MessageSent(
        bytes32 indexed messageId, // CCIP ki di hui unique id (CCIP Explorer pe track karo)
        uint64 indexed destinationChainSelector,
        address receiver,
        string text,
        address token, // address(0) agar sirf message tha
        uint256 tokenAmount,
        uint256 fees // kitni LINK fees di
    );

    // ---------- Errors ----------
    error NotOwner(address caller);
    error NotEnoughLink(uint256 balance, uint256 fees);
    error NotEnoughToken(uint256 balance, uint256 amount);
    error ZeroAddress();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    constructor(address _router, address _link) {
        if (_router == address(0) || _link == address(0)) revert ZeroAddress();
        router = IRouterClient(_router);
        linkToken = IERC20(_link);
        owner = msg.sender;
    }

    /// @notice Sirf text message bhejo (koi token nahi)
    function sendMessage(uint64 destinationChainSelector, address receiver, string calldata text)
        external
        onlyOwner
        returns (bytes32 messageId)
    {
        // tokenAmounts khaali array: sirf data jayega
        Client.EVMTokenAmount[] memory noTokens = new Client.EVMTokenAmount[](0);
        messageId = _send(destinationChainSelector, receiver, text, noTokens, address(0), 0);
    }

    /// @notice Programmable token transfer: text + tokens EK hi message mein
    /// @dev Tokens is contract ke balance se jaate hain. Pehle owner contract ko tokens bheje.
    function sendTokens(
        uint64 destinationChainSelector,
        address receiver,
        string calldata text,
        address token,
        uint256 amount
    ) external onlyOwner returns (bytes32 messageId) {
        uint256 balance = IERC20(token).balanceOf(address(this));
        if (balance < amount) revert NotEnoughToken(balance, amount);

        // Ek token bhej rahe hain, is liye array ka size 1
        Client.EVMTokenAmount[] memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({token: token, amount: amount});

        // Router tokens hum se khenchega, is liye pehle approve
        IERC20(token).forceApprove(address(router), amount);

        messageId = _send(destinationChainSelector, receiver, text, tokenAmounts, token, amount);
    }

    /// @notice Bachi hui LINK ya koi bhi token owner wapas nikal sakta hai
    function withdrawToken(address token, address to) external onlyOwner {
        IERC20(token).safeTransfer(to, IERC20(token).balanceOf(address(this)));
    }

    // ---------- Internal ----------
    /// @dev Message banao → fees poochho → LINK approve karo → ccipSend → event
    function _send(
        uint64 destinationChainSelector,
        address receiver,
        string calldata text,
        Client.EVMTokenAmount[] memory tokenAmounts,
        address token,
        uint256 amount
    ) internal returns (bytes32 messageId) {
        // 1) CCIP message ka dhaancha (EVM2AnyMessage = "EVM se kisi bhi chain ki taraf")
        Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
            receiver: abi.encode(receiver), // address ko bytes mein (dusri chain non-EVM bhi ho sakti hai)
            data: abi.encode(text), // hamara asal message
            tokenAmounts: tokenAmounts, // bhejne wale tokens (ya khaali)
            extraArgs: Client._argsToBytes(
                Client.GenericExtraArgsV2({gasLimit: GAS_LIMIT, allowOutOfOrderExecution: true})
            ),
            feeToken: address(linkToken) // fees LINK mein. address(0) likho to native ETH mein
        });

        // 2) Router se poochho: is message ki fees kitni hai?
        uint256 fees = router.getFee(destinationChainSelector, message);
        uint256 linkBalance = linkToken.balanceOf(address(this));
        if (fees > linkBalance) revert NotEnoughLink(linkBalance, fees);

        // 3) Router ko fees khenchne ki ijazat do
        linkToken.forceApprove(address(router), fees);

        // 4) Bhej do! Router OnRamp ko deta hai, DON dusri chain tak pohanchata hai
        messageId = router.ccipSend(destinationChainSelector, message);

        emit MessageSent(messageId, destinationChainSelector, receiver, text, token, amount, fees);
    }
}
