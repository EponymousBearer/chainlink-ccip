// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {CCIPLocalSimulator, IRouterClient, LinkToken} from "@chainlink/local/src/ccip/CCIPLocalSimulator.sol";
import {Sender} from "../src/Sender.sol";
import {Receiver} from "../src/Receiver.sol";

/// @title DeployCCIP
/// @notice Sepolia pe Sender, Arbitrum Sepolia pe Receiver deploy karta hai.
/// Local (chainId 31337) pe CCIPLocalSimulator ke saath dono deploy kar deta hai.
/// @dev Addresses Chainlink CCIP Directory se hain. Deploy se pehle docs.chain.link/ccip/directory pe zaroor check karo.
contract DeployCCIP is Script {
    // Har chain ki CCIP settings
    struct NetworkConfig {
        uint64 chainSelector; // CCIP ki apni chain id (chainId se alag!)
        address router; // CCIP Router
        address link; // LINK token (fees)
        address ccipBnM; // test token jo CCIP pe bheja ja sakta hai
    }

    uint256 public constant SEPOLIA_CHAIN_ID = 11155111;
    uint256 public constant ARBITRUM_SEPOLIA_CHAIN_ID = 421614;

    /// @notice Ethereum Sepolia (source chain)
    function getSepoliaConfig() public pure returns (NetworkConfig memory) {
        return NetworkConfig({
            chainSelector: 16015286601757825753,
            router: 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59,
            link: 0x779877A7B0D9E8603169DdbD7836e478b4624789,
            ccipBnM: 0xFd57b4ddBf88a4e07fF4e34C487b99af2Fe82a05
        });
    }

    /// @notice Arbitrum Sepolia (destination chain)
    function getArbitrumSepoliaConfig() public pure returns (NetworkConfig memory) {
        return NetworkConfig({
            chainSelector: 3478487238524512106,
            router: 0x2a9C5afB0d0e4BAb2BCdaE109EC4b0c4Be15a165,
            link: 0xb1D4538B4571d411F07960EF2838Ce337FE1E80E,
            ccipBnM: 0xA8C0c11bf64AF62CDCA6f93D3769B88BdD7cb93D
        });
    }

    /// @notice Chain ke hisaab se kaam: Sepolia → Sender, Arbitrum Sepolia → Receiver, local → dono
    function run() external returns (Sender sender, Receiver receiver) {
        if (block.chainid == SEPOLIA_CHAIN_ID) {
            sender = deploySender(getSepoliaConfig());
        } else if (block.chainid == ARBITRUM_SEPOLIA_CHAIN_ID) {
            // Receiver sirf Sepolia ke messages qabool kare. SENDER_ADDRESS env mein do (pehle Sepolia pe deploy karo)
            receiver = deployReceiver(
                getArbitrumSepoliaConfig(), getSepoliaConfig().chainSelector, vm.envAddress("SENDER_ADDRESS")
            );
        } else {
            (sender, receiver) = deployLocal();
        }
    }

    function deploySender(NetworkConfig memory config) public returns (Sender sender) {
        vm.startBroadcast();
        sender = new Sender(config.router, config.link);
        vm.stopBroadcast();
        console2.log("Sender deployed at", address(sender));
    }

    function deployReceiver(NetworkConfig memory config, uint64 sourceChainSelector, address allowedSender)
        public
        returns (Receiver receiver)
    {
        vm.startBroadcast();
        receiver = new Receiver(config.router);
        receiver.allowSourceChain(sourceChainSelector, true); // sirf Sepolia
        receiver.allowSender(allowedSender, true); // sirf hamara Sender
        vm.stopBroadcast();
        console2.log("Receiver deployed at", address(receiver));
    }

    /// @notice Local: simulator + Sender + Receiver, allowlist set, Sender ko LINK
    function deployLocal() public returns (Sender sender, Receiver receiver) {
        vm.startBroadcast();
        CCIPLocalSimulator simulator = new CCIPLocalSimulator();
        (uint64 selector, IRouterClient router,,, LinkToken link,,) = simulator.configuration();
        sender = new Sender(address(router), address(link));
        receiver = new Receiver(address(router));
        receiver.allowSourceChain(selector, true);
        receiver.allowSender(address(sender), true);
        simulator.requestLinkFromFaucet(address(sender), 10 ether);
        vm.stopBroadcast();
    }
}
