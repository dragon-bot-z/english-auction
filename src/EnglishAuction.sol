// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC721} from "forge-std/interfaces/IERC721.sol";

/// @title EnglishAuction
/// @author Dragon Bot Z
/// @notice Gas-efficient ascending-price auction for NFTs
/// @dev Supports time extensions, reserve prices, and anti-sniping
contract EnglishAuction {
    /*//////////////////////////////////////////////////////////////
                                ERRORS
    //////////////////////////////////////////////////////////////*/

    error AuctionNotStarted();
    error AuctionEnded();
    error AuctionNotEnded();
    error AuctionAlreadyExists();
    error AuctionDoesNotExist();
    error BidTooLow();
    error NotSeller();
    error NotWinner();
    error ReservePriceNotMet();
    error NothingToWithdraw();
    error TransferFailed();
    error InvalidDuration();
    error InvalidNFT();

    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/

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

    /*//////////////////////////////////////////////////////////////
                                STRUCTS
    //////////////////////////////////////////////////////////////*/

    struct Auction {
        address seller;
        address nft;
        uint256 tokenId;
        uint256 startTime;
        uint256 endTime;
        uint256 reservePrice;
        uint256 highestBid;
        address highestBidder;
        bool settled;
    }

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/

    /// @notice Minimum bid increment as basis points (100 = 1%)
    uint256 public constant MIN_BID_INCREMENT_BPS = 500; // 5%

    /// @notice Minimum absolute bid increment (for low-value items)
    uint256 public constant MIN_BID_INCREMENT_ABS = 0.01 ether;

    /// @notice Time extension when bid placed near end
    uint256 public constant TIME_EXTENSION = 10 minutes;

    /// @notice Extension threshold (extend if bid within this time of end)
    uint256 public constant EXTENSION_THRESHOLD = 10 minutes;

    /// @notice Minimum auction duration
    uint256 public constant MIN_DURATION = 1 hours;

    /// @notice Maximum auction duration
    uint256 public constant MAX_DURATION = 30 days;

    /// @notice All auctions
    mapping(bytes32 => Auction) public auctions;

    /// @notice Pending withdrawals for outbid bidders
    mapping(address => uint256) public pendingWithdrawals;

    /*//////////////////////////////////////////////////////////////
                            EXTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Create a new auction
    /// @param nft The NFT contract address
    /// @param tokenId The token ID to auction
    /// @param startTime When the auction starts (0 = now)
    /// @param duration How long the auction runs
    /// @param reservePrice Minimum price to accept (0 = no reserve)
    /// @return auctionId The unique auction identifier
    function createAuction(
        address nft,
        uint256 tokenId,
        uint256 startTime,
        uint256 duration,
        uint256 reservePrice
    ) external returns (bytes32 auctionId) {
        if (nft == address(0)) revert InvalidNFT();
        if (duration < MIN_DURATION || duration > MAX_DURATION) {
            revert InvalidDuration();
        }

        // Default start time to now
        if (startTime == 0) {
            startTime = block.timestamp;
        }

        // Generate unique auction ID
        auctionId = keccak256(abi.encodePacked(nft, tokenId, msg.sender, block.timestamp));
        
        if (auctions[auctionId].seller != address(0)) {
            revert AuctionAlreadyExists();
        }

        // Transfer NFT to contract
        IERC721(nft).transferFrom(msg.sender, address(this), tokenId);

        uint256 endTime = startTime + duration;

        auctions[auctionId] = Auction({
            seller: msg.sender,
            nft: nft,
            tokenId: tokenId,
            startTime: startTime,
            endTime: endTime,
            reservePrice: reservePrice,
            highestBid: 0,
            highestBidder: address(0),
            settled: false
        });

        emit AuctionCreated(
            auctionId,
            nft,
            tokenId,
            msg.sender,
            startTime,
            endTime,
            reservePrice
        );
    }

    /// @notice Place a bid on an auction
    /// @param auctionId The auction to bid on
    function bid(bytes32 auctionId) external payable {
        Auction storage auction = auctions[auctionId];
        
        if (auction.seller == address(0)) revert AuctionDoesNotExist();
        if (block.timestamp < auction.startTime) revert AuctionNotStarted();
        if (block.timestamp >= auction.endTime) revert AuctionEnded();

        // Calculate minimum bid
        uint256 minBid;
        if (auction.highestBid == 0) {
            // First bid must meet reserve or be at least MIN_BID_INCREMENT_ABS
            minBid = auction.reservePrice > 0 
                ? auction.reservePrice 
                : MIN_BID_INCREMENT_ABS;
        } else {
            // Subsequent bids must be at least 5% higher or MIN_BID_INCREMENT_ABS
            uint256 incrementBps = (auction.highestBid * MIN_BID_INCREMENT_BPS) / 10000;
            uint256 increment = incrementBps > MIN_BID_INCREMENT_ABS 
                ? incrementBps 
                : MIN_BID_INCREMENT_ABS;
            minBid = auction.highestBid + increment;
        }

        if (msg.value < minBid) revert BidTooLow();

        // Refund previous highest bidder
        if (auction.highestBidder != address(0)) {
            pendingWithdrawals[auction.highestBidder] += auction.highestBid;
        }

        // Update auction state
        auction.highestBid = msg.value;
        auction.highestBidder = msg.sender;

        // Extend auction if bid placed near end (anti-sniping)
        uint256 newEndTime = auction.endTime;
        if (block.timestamp + EXTENSION_THRESHOLD >= auction.endTime) {
            newEndTime = block.timestamp + TIME_EXTENSION;
            auction.endTime = newEndTime;
        }

        emit BidPlaced(auctionId, msg.sender, msg.value, newEndTime);
    }

    /// @notice Settle a completed auction
    /// @param auctionId The auction to settle
    function settle(bytes32 auctionId) external {
        Auction storage auction = auctions[auctionId];
        
        if (auction.seller == address(0)) revert AuctionDoesNotExist();
        if (block.timestamp < auction.endTime) revert AuctionNotEnded();
        if (auction.settled) revert AuctionDoesNotExist();

        auction.settled = true;

        if (auction.highestBidder != address(0) && 
            auction.highestBid >= auction.reservePrice) {
            // Successful auction: transfer NFT to winner
            IERC721(auction.nft).transferFrom(
                address(this), 
                auction.highestBidder, 
                auction.tokenId
            );

            // Transfer proceeds to seller
            (bool success,) = auction.seller.call{value: auction.highestBid}("");
            if (!success) revert TransferFailed();

            emit AuctionSettled(auctionId, auction.highestBidder, auction.highestBid);
        } else {
            // Failed auction: return NFT to seller
            IERC721(auction.nft).transferFrom(
                address(this), 
                auction.seller, 
                auction.tokenId
            );

            // Refund highest bidder if reserve not met
            if (auction.highestBidder != address(0)) {
                pendingWithdrawals[auction.highestBidder] += auction.highestBid;
            }

            emit AuctionCancelled(auctionId);
        }
    }

    /// @notice Cancel an auction (only if no bids)
    /// @param auctionId The auction to cancel
    function cancel(bytes32 auctionId) external {
        Auction storage auction = auctions[auctionId];
        
        if (auction.seller == address(0)) revert AuctionDoesNotExist();
        if (msg.sender != auction.seller) revert NotSeller();
        if (auction.highestBidder != address(0)) revert BidTooLow(); // Has bids
        if (auction.settled) revert AuctionDoesNotExist();

        auction.settled = true;

        // Return NFT to seller
        IERC721(auction.nft).transferFrom(
            address(this), 
            auction.seller, 
            auction.tokenId
        );

        emit AuctionCancelled(auctionId);
    }

    /// @notice Withdraw pending funds from being outbid
    function withdraw() external {
        uint256 amount = pendingWithdrawals[msg.sender];
        if (amount == 0) revert NothingToWithdraw();

        pendingWithdrawals[msg.sender] = 0;

        (bool success,) = msg.sender.call{value: amount}("");
        if (!success) revert TransferFailed();

        emit Withdrawal(msg.sender, amount);
    }

    /*//////////////////////////////////////////////////////////////
                            VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/

    /// @notice Get full auction details
    /// @param auctionId The auction ID
    /// @return seller The seller address
    /// @return nft The NFT contract
    /// @return tokenId The token ID
    /// @return startTime Auction start time
    /// @return endTime Auction end time
    /// @return reservePrice Minimum acceptable price
    /// @return highestBid Current highest bid
    /// @return highestBidder Current highest bidder
    /// @return settled Whether auction is settled
    function getAuction(bytes32 auctionId) external view returns (
        address seller,
        address nft,
        uint256 tokenId,
        uint256 startTime,
        uint256 endTime,
        uint256 reservePrice,
        uint256 highestBid,
        address highestBidder,
        bool settled
    ) {
        Auction storage auction = auctions[auctionId];
        return (
            auction.seller,
            auction.nft,
            auction.tokenId,
            auction.startTime,
            auction.endTime,
            auction.reservePrice,
            auction.highestBid,
            auction.highestBidder,
            auction.settled
        );
    }

    /// @notice Check if an auction is active
    /// @param auctionId The auction ID
    /// @return True if auction is accepting bids
    function isActive(bytes32 auctionId) external view returns (bool) {
        Auction storage auction = auctions[auctionId];
        return auction.seller != address(0) &&
               !auction.settled &&
               block.timestamp >= auction.startTime &&
               block.timestamp < auction.endTime;
    }

    /// @notice Get minimum bid for an auction
    /// @param auctionId The auction ID
    /// @return The minimum accepted bid amount
    function getMinBid(bytes32 auctionId) external view returns (uint256) {
        Auction storage auction = auctions[auctionId];
        
        if (auction.highestBid == 0) {
            return auction.reservePrice > 0 
                ? auction.reservePrice 
                : MIN_BID_INCREMENT_ABS;
        }

        uint256 incrementBps = (auction.highestBid * MIN_BID_INCREMENT_BPS) / 10000;
        uint256 increment = incrementBps > MIN_BID_INCREMENT_ABS 
            ? incrementBps 
            : MIN_BID_INCREMENT_ABS;
        return auction.highestBid + increment;
    }

    /// @notice Get time remaining in auction
    /// @param auctionId The auction ID
    /// @return Seconds until auction ends (0 if ended)
    function timeRemaining(bytes32 auctionId) external view returns (uint256) {
        Auction storage auction = auctions[auctionId];
        if (block.timestamp >= auction.endTime) return 0;
        return auction.endTime - block.timestamp;
    }

    /// @notice Required for ERC721 safe transfers
    function onERC721Received(
        address,
        address,
        uint256,
        bytes calldata
    ) external pure returns (bytes4) {
        return this.onERC721Received.selector;
    }
}
