// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {DeployCCIP} from "../script/DeployCCIP.s.sol";
import {Sender} from "../src/Sender.sol";
import {Receiver} from "../src/Receiver.sol";

/// @notice Deploy script ka test: local pe chalao aur check karo ke sab sahi jura hai
contract DeployCCIPTest is Test {
    DeployCCIP deployer;

    function setUp() public {
        deployer = new DeployCCIP();
    }

    function test_RunLocal_DeploysAndWires() public {
        (Sender sender, Receiver receiver) = deployer.run(); // chainId 31337 → local branch

        assertEq(address(sender.router()), receiver.getRouter()); // dono ek hi (mock) router
        assertEq(sender.linkToken().balanceOf(address(sender)), 10 ether); // fees ke liye LINK mila
        assertTrue(receiver.allowlistedSenders(address(sender)));
        assertTrue(receiver.allowlistedSourceChains(16015286601757825753));

        // Script se bane contracts ke zariye asal message bhej ke dekho
        vm.prank(sender.owner());
        sender.sendMessage(16015286601757825753, address(receiver), "deployed!");
        assertEq(receiver.lastText(), "deployed!");
    }

    function test_SepoliaConfig() public view {
        DeployCCIP.NetworkConfig memory c = deployer.getSepoliaConfig();
        assertEq(c.chainSelector, 16015286601757825753);
        assertTrue(c.router != address(0) && c.link != address(0));
    }

    function test_ArbitrumSepoliaConfig() public view {
        DeployCCIP.NetworkConfig memory c = deployer.getArbitrumSepoliaConfig();
        assertEq(c.chainSelector, 3478487238524512106);
        assertTrue(c.router != address(0) && c.link != address(0));
    }

    function test_RunOnSepolia_DeploysSenderOnly() public {
        vm.chainId(11155111);
        // Sepolia pe asal router code nahi (fork nahi), magar constructor sirf address save karta hai
        (Sender sender, Receiver receiver) = deployer.run();
        assertEq(address(sender.router()), deployer.getSepoliaConfig().router);
        assertEq(address(receiver), address(0));
    }

    function test_RunOnArbitrumSepolia_DeploysReceiverWithAllowlist() public {
        vm.chainId(421614);
        address fakeSender = makeAddr("senderOnSepolia");
        vm.setEnv("SENDER_ADDRESS", vm.toString(fakeSender));
        (Sender sender, Receiver receiver) = deployer.run();
        assertEq(address(sender), address(0));
        assertEq(receiver.getRouter(), deployer.getArbitrumSepoliaConfig().router);
        assertTrue(receiver.allowlistedSenders(fakeSender));
        assertTrue(receiver.allowlistedSourceChains(16015286601757825753));
    }
}
