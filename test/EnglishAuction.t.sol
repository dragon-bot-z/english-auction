// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console} from "forge-std/Test.sol";
import {EnglishAuction} from "../src/EnglishAuction.sol";

/// @dev Minimal ERC721 for testing
contract MockNFT {
    string public name = "Mock NFT";
    string public symbol = "MNFT";
    
    mapping(uint256 => address) public ownerOf;
    mapping(address => mapping(address => bool)) public isApprovedForAll;
    mapping(uint256 => address) public getApproved;
    
    uint256 private _tokenId;

    function mint(address to) external returns (uint256) {
        _tokenId++;
        ownerOf[_tokenId] = to;
        return _tokenId;
    }

    function approve(address spender, uint256 tokenId) external {
        require(ownerOf[tokenId] == msg.sender, "Not owner");
        getApproved[tokenId] = spender;
    }

    function setApprovalForAll(address operator, bool approved) external {
        isApprovedForAll[msg.sender][operator] = approved;
    }

    function transferFrom(address from, address to, uint256 tokenId) external {
        require(
            ownerOf[tokenId] == from &&
            (msg.sender == from || 
             msg.sender == getApproved[tokenId] ||
             isApprovedForAll[from][msg.sender]),
            "Not authorized"
        );
        ownerOf[tokenId] = to;
        getApproved[tokenId] = address(0);
    }
}

contract EnglishAuctionTest is Test {
    EnglishAuction public auction;
    MockNFT public nft;

    address public seller = makeAddr("seller");
    address public bidder1 = makeAddr("bidder1");
    address public bidder2 = makeAddr("bidder2");
    address public bidder3 = makeAddr("bidder3");

    uint256 public tokenId;

    event AuctionCreated(
        bytes32 indexed auctionId,
        address indexed nft,
        uint256 indexed tokenId,
        address seller,
        uint256 startTime,
        uint256 endTime,
        uint256 reservePrice
    );

    event BidPlaced(
        bytes32 indexed auctionId,
        address indexed bidder,
        uint256 amount,
        uint256 newEndTime
    );

    event AuctionSettled(
        bytes32 indexed auctionId,
        address indexed winner,
        uint256 amount
    );

    event AuctionCancelled(bytes32 indexed auctionId);

    event Withdrawal(address indexed bidder, uint256 amount);

    function setUp() public {
        auction = new EnglishAuction();
        nft = new MockNFT();

        // Mint NFT to seller
        vm.prank(seller);
        tokenId = nft.mint(seller);

        // Fund bidders
        vm.deal(bidder1, 100 ether);
        vm.deal(bidder2, 100 ether);
        vm.deal(bidder3, 100 ether);
    }

    /*//////////////////////////////////////////////////////////////
                            CREATE AUCTION
    //////////////////////////////////////////////////////////////*/

    function test_CreateAuction() public {
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);

        bytes32 auctionId = auction.createAuction(
            address(nft),
            tokenId,
            0,           // start now
            1 days,      // duration
            1 ether      // reserve price
        );
        vm.stopPrank();

        (
            address _seller,
            address _nft,
            uint256 _tokenId,
            uint256 _startTime,
            uint256 _endTime,
            uint256 _reservePrice,
            uint256 _highestBid,
            address _highestBidder,
            bool _settled
        ) = auction.getAuction(auctionId);

        assertEq(_seller, seller);
        assertEq(_nft, address(nft));
        assertEq(_tokenId, tokenId);
        assertEq(_startTime, block.timestamp);
        assertEq(_endTime, block.timestamp + 1 days);
        assertEq(_reservePrice, 1 ether);
        assertEq(_highestBid, 0);
        assertEq(_highestBidder, address(0));
        assertFalse(_settled);

        // NFT transferred to auction contract
        assertEq(nft.ownerOf(tokenId), address(auction));
    }

    function test_CreateAuction_FutureStart() public {
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);

        uint256 futureStart = block.timestamp + 1 hours;
        bytes32 auctionId = auction.createAuction(
            address(nft),
            tokenId,
            futureStart,
            1 days,
            0
        );
        vm.stopPrank();

        (,,,uint256 _startTime,,,,, ) = auction.getAuction(auctionId);
        assertEq(_startTime, futureStart);
    }

    function test_CreateAuction_RevertInvalidDuration() public {
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);

        // Too short
        vm.expectRevert(EnglishAuction.InvalidDuration.selector);
        auction.createAuction(address(nft), tokenId, 0, 30 minutes, 0);

        // Too long
        vm.expectRevert(EnglishAuction.InvalidDuration.selector);
        auction.createAuction(address(nft), tokenId, 0, 31 days, 0);
        vm.stopPrank();
    }

    function test_CreateAuction_RevertInvalidNFT() public {
        vm.expectRevert(EnglishAuction.InvalidNFT.selector);
        auction.createAuction(address(0), 1, 0, 1 days, 0);
    }

    /*//////////////////////////////////////////////////////////////
                                BID
    //////////////////////////////////////////////////////////////*/

    function test_Bid_First() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        (,,,,,,uint256 _highestBid, address _highestBidder,) = auction.getAuction(auctionId);
        assertEq(_highestBid, 1 ether);
        assertEq(_highestBidder, bidder1);
    }

    function test_Bid_NoReserve_MinimumBid() public {
        bytes32 auctionId = _createAuction(0, 0); // No reserve

        // First bid just needs MIN_BID_INCREMENT_ABS
        vm.prank(bidder1);
        auction.bid{value: 0.01 ether}(auctionId);

        (,,,,,,uint256 _highestBid,,) = auction.getAuction(auctionId);
        assertEq(_highestBid, 0.01 ether);
    }

    function test_Bid_Outbid() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        // First bid
        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        // Outbid (must be 5% higher = 1.05 ether)
        vm.prank(bidder2);
        auction.bid{value: 1.05 ether}(auctionId);

        (,,,,,,uint256 _highestBid, address _highestBidder,) = auction.getAuction(auctionId);
        assertEq(_highestBid, 1.05 ether);
        assertEq(_highestBidder, bidder2);

        // Bidder1 should have pending withdrawal
        assertEq(auction.pendingWithdrawals(bidder1), 1 ether);
    }

    function test_Bid_RevertTooLow() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        // Try to bid only 1% higher (need 5%)
        vm.prank(bidder2);
        vm.expectRevert(EnglishAuction.BidTooLow.selector);
        auction.bid{value: 1.01 ether}(auctionId);
    }

    function test_Bid_RevertBelowReserve() public {
        bytes32 auctionId = _createAuction(0, 2 ether);

        vm.prank(bidder1);
        vm.expectRevert(EnglishAuction.BidTooLow.selector);
        auction.bid{value: 1 ether}(auctionId);
    }

    function test_Bid_RevertAuctionNotStarted() public {
        bytes32 auctionId = _createAuction(block.timestamp + 1 hours, 0);

        vm.prank(bidder1);
        vm.expectRevert(EnglishAuction.AuctionNotStarted.selector);
        auction.bid{value: 1 ether}(auctionId);
    }

    function test_Bid_RevertAuctionEnded() public {
        bytes32 auctionId = _createAuction(0, 0);

        // Fast forward past end
        vm.warp(block.timestamp + 1 days + 1);

        vm.prank(bidder1);
        vm.expectRevert(EnglishAuction.AuctionEnded.selector);
        auction.bid{value: 1 ether}(auctionId);
    }

    function test_Bid_RevertAuctionDoesNotExist() public {
        bytes32 fakeId = keccak256("fake");

        vm.prank(bidder1);
        vm.expectRevert(EnglishAuction.AuctionDoesNotExist.selector);
        auction.bid{value: 1 ether}(fakeId);
    }

    /*//////////////////////////////////////////////////////////////
                            TIME EXTENSION
    //////////////////////////////////////////////////////////////*/

    function test_Bid_TimeExtension() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        (,,,, uint256 originalEndTime,,,,) = auction.getAuction(auctionId);

        // Warp to 5 minutes before end
        vm.warp(originalEndTime - 5 minutes);

        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        (,,,, uint256 newEndTime,,,,) = auction.getAuction(auctionId);
        
        // Should be extended by 10 minutes from current time
        assertEq(newEndTime, block.timestamp + 10 minutes);
        assertTrue(newEndTime > originalEndTime);
    }

    function test_Bid_NoExtension_NotNearEnd() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        (,,,, uint256 originalEndTime,,,,) = auction.getAuction(auctionId);

        // Bid in the middle (no extension)
        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        (,,,, uint256 newEndTime,,,,) = auction.getAuction(auctionId);
        assertEq(newEndTime, originalEndTime);
    }

    /*//////////////////////////////////////////////////////////////
                            SETTLE
    //////////////////////////////////////////////////////////////*/

    function test_Settle_Success() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        vm.prank(bidder1);
        auction.bid{value: 2 ether}(auctionId);

        uint256 sellerBalanceBefore = seller.balance;

        // Fast forward past end
        vm.warp(block.timestamp + 1 days + 1);

        auction.settle(auctionId);

        // NFT should be with winner
        assertEq(nft.ownerOf(tokenId), bidder1);
        
        // Seller should receive payment
        assertEq(seller.balance, sellerBalanceBefore + 2 ether);

        // Auction should be settled
        (,,,,,,,,bool _settled) = auction.getAuction(auctionId);
        assertTrue(_settled);
    }

    function test_Settle_NoBids() public {
        bytes32 auctionId = _createAuction(0, 0);

        // Fast forward past end
        vm.warp(block.timestamp + 1 days + 1);

        auction.settle(auctionId);

        // NFT should be returned to seller
        assertEq(nft.ownerOf(tokenId), seller);
    }

    function test_Settle_ReserveNotMet() public {
        bytes32 auctionId = _createAuction(0, 10 ether);

        // Bid below reserve (this should fail, but let's test with a modified scenario)
        // Actually first bid must meet reserve, so let's test by having a bid then
        // imagine reserve was higher - we'll test the refund logic differently
        
        // For this test, create auction with high reserve
        vm.startPrank(seller);
        tokenId = nft.mint(seller);
        nft.approve(address(auction), tokenId);
        bytes32 auctionId2 = auction.createAuction(
            address(nft),
            tokenId,
            0,
            1 days,
            10 ether
        );
        vm.stopPrank();

        // No bids can be placed below reserve, so auction ends with no bids
        vm.warp(block.timestamp + 1 days + 1);
        auction.settle(auctionId2);

        // NFT returned to seller
        assertEq(nft.ownerOf(tokenId), seller);
    }

    function test_Settle_RevertNotEnded() public {
        bytes32 auctionId = _createAuction(0, 0);

        vm.expectRevert(EnglishAuction.AuctionNotEnded.selector);
        auction.settle(auctionId);
    }

    function test_Settle_RevertAlreadySettled() public {
        bytes32 auctionId = _createAuction(0, 0);

        vm.warp(block.timestamp + 1 days + 1);
        auction.settle(auctionId);

        vm.expectRevert(EnglishAuction.AuctionDoesNotExist.selector);
        auction.settle(auctionId);
    }

    /*//////////////////////////////////////////////////////////////
                            CANCEL
    //////////////////////////////////////////////////////////////*/

    function test_Cancel() public {
        bytes32 auctionId = _createAuction(0, 0);

        vm.prank(seller);
        auction.cancel(auctionId);

        // NFT returned to seller
        assertEq(nft.ownerOf(tokenId), seller);

        // Auction marked as settled
        (,,,,,,,,bool _settled) = auction.getAuction(auctionId);
        assertTrue(_settled);
    }

    function test_Cancel_RevertNotSeller() public {
        bytes32 auctionId = _createAuction(0, 0);

        vm.prank(bidder1);
        vm.expectRevert(EnglishAuction.NotSeller.selector);
        auction.cancel(auctionId);
    }

    function test_Cancel_RevertHasBids() public {
        bytes32 auctionId = _createAuction(0, 0);

        vm.prank(bidder1);
        auction.bid{value: 0.01 ether}(auctionId);

        vm.prank(seller);
        vm.expectRevert(EnglishAuction.BidTooLow.selector);
        auction.cancel(auctionId);
    }

    /*//////////////////////////////////////////////////////////////
                            WITHDRAW
    //////////////////////////////////////////////////////////////*/

    function test_Withdraw() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        // Bidder1 bids
        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        // Bidder2 outbids
        vm.prank(bidder2);
        auction.bid{value: 1.5 ether}(auctionId);

        uint256 balanceBefore = bidder1.balance;

        // Bidder1 withdraws
        vm.prank(bidder1);
        auction.withdraw();

        assertEq(bidder1.balance, balanceBefore + 1 ether);
        assertEq(auction.pendingWithdrawals(bidder1), 0);
    }

    function test_Withdraw_RevertNothingToWithdraw() public {
        vm.prank(bidder1);
        vm.expectRevert(EnglishAuction.NothingToWithdraw.selector);
        auction.withdraw();
    }

    function test_Withdraw_Multiple() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        // Multiple outbids
        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        vm.prank(bidder2);
        auction.bid{value: 1.5 ether}(auctionId);

        vm.prank(bidder1);
        auction.bid{value: 2 ether}(auctionId);

        // Bidder2 was outbid once
        assertEq(auction.pendingWithdrawals(bidder2), 1.5 ether);
        
        // Bidder1 was outbid once (first bid refunded when outbid)
        assertEq(auction.pendingWithdrawals(bidder1), 1 ether);
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    function test_IsActive() public {
        bytes32 auctionId = _createAuction(0, 0);

        assertTrue(auction.isActive(auctionId));

        // End the auction
        vm.warp(block.timestamp + 1 days + 1);
        assertFalse(auction.isActive(auctionId));
    }

    function test_IsActive_FutureStart() public {
        bytes32 auctionId = _createAuction(block.timestamp + 1 hours, 0);

        assertFalse(auction.isActive(auctionId));

        vm.warp(block.timestamp + 1 hours);
        assertTrue(auction.isActive(auctionId));
    }

    function test_GetMinBid_NoReserve() public {
        bytes32 auctionId = _createAuction(0, 0);

        // No bids yet, no reserve -> minimum is MIN_BID_INCREMENT_ABS
        assertEq(auction.getMinBid(auctionId), 0.01 ether);
    }

    function test_GetMinBid_WithReserve() public {
        bytes32 auctionId = _createAuction(0, 5 ether);

        // No bids yet -> minimum is reserve
        assertEq(auction.getMinBid(auctionId), 5 ether);
    }

    function test_GetMinBid_AfterBid() public {
        bytes32 auctionId = _createAuction(0, 1 ether);

        vm.prank(bidder1);
        auction.bid{value: 1 ether}(auctionId);

        // 5% of 1 ether = 0.05 ether
        // So min bid = 1.05 ether
        assertEq(auction.getMinBid(auctionId), 1.05 ether);
    }

    function test_GetMinBid_SmallBid() public {
        bytes32 auctionId = _createAuction(0, 0);

        vm.prank(bidder1);
        auction.bid{value: 0.01 ether}(auctionId);

        // 5% of 0.01 = 0.0005, but MIN_BID_INCREMENT_ABS = 0.01
        // So min bid = 0.01 + 0.01 = 0.02 ether
        assertEq(auction.getMinBid(auctionId), 0.02 ether);
    }

    function test_TimeRemaining() public {
        bytes32 auctionId = _createAuction(0, 0);

        assertEq(auction.timeRemaining(auctionId), 1 days);

        vm.warp(block.timestamp + 12 hours);
        assertEq(auction.timeRemaining(auctionId), 12 hours);

        vm.warp(block.timestamp + 1 days);
        assertEq(auction.timeRemaining(auctionId), 0);
    }

    /*//////////////////////////////////////////////////////////////
                            HELPERS
    //////////////////////////////////////////////////////////////*/

    function _createAuction(uint256 startTime, uint256 reservePrice) internal returns (bytes32) {
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);
        bytes32 auctionId = auction.createAuction(
            address(nft),
            tokenId,
            startTime,
            1 days,
            reservePrice
        );
        vm.stopPrank();
        return auctionId;
    }
}
