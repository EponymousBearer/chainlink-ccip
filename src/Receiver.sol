// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {CCIPReceiver} from "@chainlink/contracts-ccip/contracts/applications/CCIPReceiver.sol";
import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";
import {IERC20} from "@openzeppelin/contracts@5.0.2/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts@5.0.2/token/ERC20/utils/SafeERC20.sol";

/// @title Receiver (destination chain, misaal: Arbitrum Sepolia)
/// @notice CCIP message receive karta hai: aakhri message, sender, source chain aur tokens yaad rakhta hai.
/// Allowlist: sirf owner ki pasand ki chain + sender ka message qabool hota hai.
contract Receiver is CCIPReceiver {
    using SafeERC20 for IERC20;

    // ---------- State ----------
    address public immutable owner;

    // Allowlist: kaun si chain aur kaun sa sender message bhej sakta hai
    mapping(uint64 => bool) public allowlistedSourceChains;
    mapping(address => bool) public allowlistedSenders;

    // Aakhri message ki details
    bytes32 public lastMessageId;
    uint64 public lastSourceChainSelector;
    address public lastSender;
    string public lastText;
    address public lastToken; // address(0) agar koi token nahi aaya
    uint256 public lastTokenAmount;
    uint256 public messageCount;

    // ---------- Events ----------
    event MessageReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address indexed sender,
        string text,
        address token,
        uint256 tokenAmount
    );

    // ---------- Errors ----------
    error NotOwner(address caller);
    error SourceChainNotAllowed(uint64 sourceChainSelector);
    error SenderNotAllowed(address sender);

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner(msg.sender);
        _;
    }

    // CCIPReceiver(router): base contract router ka address yaad rakhta hai
    constructor(address _router) CCIPReceiver(_router) {
        owner = msg.sender;
    }

    // ---------- Owner settings ----------
    function allowSourceChain(uint64 chainSelector, bool allowed) external onlyOwner {
        allowlistedSourceChains[chainSelector] = allowed;
    }

    function allowSender(address sender, bool allowed) external onlyOwner {
        allowlistedSenders[sender] = allowed;
    }

    /// @notice Aaye hue tokens owner nikal sakta hai
    function withdrawToken(address token, address to) external onlyOwner {
        IERC20(token).safeTransfer(to, IERC20(token).balanceOf(address(this)));
    }

    // ---------- CCIP entry point ----------
    /// @dev Router `ccipReceive` call karta hai → base contract `onlyRouter` check karta hai → yeh function chalta hai.
    /// Tokens is function ke chalne se PEHLE hi is contract mein aa chuke hote hain.
    function _ccipReceive(Client.Any2EVMMessage memory message) internal override {
        address sender = abi.decode(message.sender, (address)); // bytes → address

        // Allowlist checks: anjaan chain ya anjaan contract ka message reject
        if (!allowlistedSourceChains[message.sourceChainSelector]) {
            revert SourceChainNotAllowed(message.sourceChainSelector);
        }
        if (!allowlistedSenders[sender]) revert SenderNotAllowed(sender);

        // Message save karo
        lastMessageId = message.messageId;
        lastSourceChainSelector = message.sourceChainSelector;
        lastSender = sender;
        lastText = abi.decode(message.data, (string)); // Sender ne abi.encode(text) kiya tha
        messageCount++;

        // Tokens aaye hain? (programmable token transfer)
        if (message.destTokenAmounts.length > 0) {
            lastToken = message.destTokenAmounts[0].token;
            lastTokenAmount = message.destTokenAmounts[0].amount;
        } else {
            lastToken = address(0);
            lastTokenAmount = 0;
        }

        emit MessageReceived(
            message.messageId, message.sourceChainSelector, sender, lastText, lastToken, lastTokenAmount
        );
    }
}
