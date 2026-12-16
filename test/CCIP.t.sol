// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {
    CCIPLocalSimulator,
    IRouterClient,
    WETH9,
    LinkToken,
    BurnMintERC677Helper
} from "@chainlink/local/src/ccip/CCIPLocalSimulator.sol";
import {MockCCIPRouter} from "@chainlink/local/src/vendor/chainlink-ccip/test/mocks/MockRouter.sol";
import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";
import {CCIPReceiver} from "@chainlink/contracts-ccip/contracts/applications/CCIPReceiver.sol";
import {Sender} from "../src/Sender.sol";
import {Receiver} from "../src/Receiver.sol";

/// @notice CCIPLocalSimulator ek hi local chain pe "source" aur "destination" dono ka kirdar ada karta hai.
/// Router message ko foran Receiver tak pohancha deta hai (asal mein yeh kaam DON karta hai, minutes lagte hain).
contract CCIPTest is Test {
    CCIPLocalSimulator simulator;
    uint64 chainSelector;
    IRouterClient router;
    LinkToken link;
    BurnMintERC677Helper ccipBnM; // test token: "burn and mint" waala

    Sender sender;
    Receiver receiver;

    address stranger = makeAddr("stranger");

    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainSelector,
        address receiver,
        string text,
        address token,
        uint256 tokenAmount,
        uint256 fees
    );
    event MessageReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address indexed sender,
        string text,
        address token,
        uint256 tokenAmount
    );

    function setUp() public {
        simulator = new CCIPLocalSimulator();
        // configuration(): chainSelector, sourceRouter, destRouter, WETH, LINK, CCIP-BnM, CCIP-LnM
        (chainSelector, router,,, link, ccipBnM,) = simulator.configuration();

        sender = new Sender(address(router), address(link)); // owner = yeh test contract
        receiver = new Receiver(address(router));

        // Allowlist: sirf hamari source chain aur hamara Sender
        receiver.allowSourceChain(chainSelector, true);
        receiver.allowSender(address(sender), true);

        // Sender ko fees ke liye LINK do
        simulator.requestLinkFromFaucet(address(sender), 10 ether);
    }

    // ---------------- Deployment ----------------

    function test_Constructor() public view {
        assertEq(address(sender.router()), address(router));
        assertEq(address(sender.linkToken()), address(link));
        assertEq(sender.owner(), address(this));
        assertEq(receiver.owner(), address(this));
        assertEq(receiver.getRouter(), address(router));
    }

    function test_RevertWhen_SenderZeroAddress() public {
        vm.expectRevert(Sender.ZeroAddress.selector);
        new Sender(address(0), address(link));
    }

    function test_RevertWhen_ReceiverZeroRouter() public {
        vm.expectRevert(abi.encodeWithSelector(CCIPReceiver.InvalidRouter.selector, address(0)));
        new Receiver(address(0));
    }

    // ---------------- Message ----------------

    function test_SendMessage() public {
        bytes32 id = sender.sendMessage(chainSelector, address(receiver), "Salam from Sepolia!");

        assertEq(receiver.lastMessageId(), id);
        assertEq(receiver.lastText(), "Salam from Sepolia!");
        assertEq(receiver.lastSender(), address(sender));
        assertEq(receiver.lastSourceChainSelector(), chainSelector);
        assertEq(receiver.lastToken(), address(0));
        assertEq(receiver.lastTokenAmount(), 0);
        assertEq(receiver.messageCount(), 1);
    }

    function test_SendMessage_EmitsEvents() public {
        // messageId pehle se nahi pata, is liye topic1 check nahi karte (false).
        // Local simulator mein Receiver PEHLE chalta hai (ccipSend ke andar), is liye MessageReceived pehle aata hai.
        vm.expectEmit(false, true, true, true, address(receiver));
        emit MessageReceived(bytes32(0), chainSelector, address(sender), "hello", address(0), 0);
        vm.expectEmit(false, true, false, true, address(sender));
        emit MessageSent(bytes32(0), chainSelector, address(receiver), "hello", address(0), 0, 0);

        sender.sendMessage(chainSelector, address(receiver), "hello");
    }

    function test_TwoMessages_LastOneStored() public {
        sender.sendMessage(chainSelector, address(receiver), "first");
        sender.sendMessage(chainSelector, address(receiver), "second");
        assertEq(receiver.lastText(), "second");
        assertEq(receiver.messageCount(), 2);
    }

    function test_RevertWhen_NonOwnerSendsMessage() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Sender.NotOwner.selector, stranger));
        sender.sendMessage(chainSelector, address(receiver), "hack");
    }

    // ---------------- Fees (LINK) ----------------

    function test_PaysFeesInLink() public {
        MockCCIPRouter(address(router)).setFee(0.5 ether); // mock router ab fees maangega
        uint256 before = link.balanceOf(address(sender));

        sender.sendMessage(chainSelector, address(receiver), "paid");

        assertEq(link.balanceOf(address(sender)), before - 0.5 ether);
        assertEq(link.balanceOf(address(router)), 0.5 ether); // fees router ke paas gayi
    }

    function test_RevertWhen_NotEnoughLink() public {
        MockCCIPRouter(address(router)).setFee(20 ether); // Sender ke paas sirf 10 LINK hai
        vm.expectRevert(abi.encodeWithSelector(Sender.NotEnoughLink.selector, 10 ether, 20 ether));
        sender.sendMessage(chainSelector, address(receiver), "too poor");
    }

    // ---------------- Token transfer ----------------

    function test_SendTokens() public {
        ccipBnM.drip(address(sender)); // faucet: 1 CCIP-BnM (1e18)
        uint256 amount = 0.4 ether;

        sender.sendTokens(chainSelector, address(receiver), "fees for course", address(ccipBnM), amount);

        assertEq(ccipBnM.balanceOf(address(receiver)), amount);
        assertEq(ccipBnM.balanceOf(address(sender)), 1 ether - amount);
        assertEq(receiver.lastToken(), address(ccipBnM));
        assertEq(receiver.lastTokenAmount(), amount);
        assertEq(receiver.lastText(), "fees for course");
    }

    function test_RevertWhen_NotEnoughTokens() public {
        // Sender ke paas CCIP-BnM hai hi nahi
        vm.expectRevert(abi.encodeWithSelector(Sender.NotEnoughToken.selector, 0, 1 ether));
        sender.sendTokens(chainSelector, address(receiver), "x", address(ccipBnM), 1 ether);
    }

    function test_RevertWhen_NonOwnerSendsTokens() public {
        ccipBnM.drip(address(sender));
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Sender.NotOwner.selector, stranger));
        sender.sendTokens(chainSelector, address(receiver), "x", address(ccipBnM), 1);
    }

    // ---------------- Receiver allowlist ----------------

    function test_RevertWhen_SourceChainNotAllowed() public {
        receiver.allowSourceChain(chainSelector, false);
        // Receiver revert kare to mock router ReceiverError ke saath revert karta hai
        vm.expectRevert();
        sender.sendMessage(chainSelector, address(receiver), "blocked");
    }

    function test_RevertWhen_SenderNotAllowed() public {
        Sender otherSender = new Sender(address(router), address(link)); // allowlist mein nahi
        bytes memory innerError = abi.encodeWithSelector(Receiver.SenderNotAllowed.selector, address(otherSender));
        vm.expectRevert(abi.encodeWithSelector(MockCCIPRouter.ReceiverError.selector, innerError));
        otherSender.sendMessage(chainSelector, address(receiver), "who am i");
    }

    function test_RevertWhen_CcipReceiveNotCalledByRouter() public {
        Client.Any2EVMMessage memory fake = Client.Any2EVMMessage({
            messageId: bytes32("fake"),
            sourceChainSelector: chainSelector,
            sender: abi.encode(address(sender)),
            data: abi.encode("fake message"),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });
        // Koi bhi seedha ccipReceive call kare to base contract roknay deta (onlyRouter)
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(CCIPReceiver.InvalidRouter.selector, stranger));
        receiver.ccipReceive(fake);
    }

    function test_RevertWhen_NonOwnerSetsAllowlist() public {
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Receiver.NotOwner.selector, stranger));
        receiver.allowSourceChain(1, true);
        vm.expectRevert(abi.encodeWithSelector(Receiver.NotOwner.selector, stranger));
        receiver.allowSender(stranger, true);
        vm.stopPrank();
    }

    // ---------------- Withdraw ----------------

    function test_WithdrawLinkFromSender() public {
        sender.withdrawToken(address(link), stranger);
        assertEq(link.balanceOf(stranger), 10 ether);
        assertEq(link.balanceOf(address(sender)), 0);
    }

    function test_WithdrawTokensFromReceiver() public {
        ccipBnM.drip(address(sender));
        sender.sendTokens(chainSelector, address(receiver), "x", address(ccipBnM), 1 ether);
        receiver.withdrawToken(address(ccipBnM), stranger);
        assertEq(ccipBnM.balanceOf(stranger), 1 ether);
    }

    function test_RevertWhen_NonOwnerWithdraws() public {
        vm.startPrank(stranger);
        vm.expectRevert(abi.encodeWithSelector(Sender.NotOwner.selector, stranger));
        sender.withdrawToken(address(link), stranger);
        vm.expectRevert(abi.encodeWithSelector(Receiver.NotOwner.selector, stranger));
        receiver.withdrawToken(address(link), stranger);
        vm.stopPrank();
    }

    // ---------------- Fuzz ----------------

    /// @notice Koi bhi text (100 bytes tak) aur koi bhi amount (1 wei se 1 token tak) sahi pohanchna chahiye
    function testFuzz_SendTokens(string calldata text, uint256 amount) public {
        amount = bound(amount, 1, 1 ether);
        vm.assume(bytes(text).length <= 100); // bohat lamba text = zyada storage gas, GAS_LIMIT se bahar
        ccipBnM.drip(address(sender));

        sender.sendTokens(chainSelector, address(receiver), text, address(ccipBnM), amount);

        assertEq(receiver.lastText(), text);
        assertEq(receiver.lastTokenAmount(), amount);
        assertEq(ccipBnM.balanceOf(address(receiver)), amount);
        assertEq(ccipBnM.balanceOf(address(sender)) + amount, 1 ether); // koi token zaya nahi hua
    }
}
