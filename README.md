# English Auction

A gas-efficient ascending-price auction contract for NFTs on Ethereum/Base.

## Overview

English auctions are the classic "going once, going twice, sold!" format — bids increase until time runs out, and the highest bidder wins. This implementation includes anti-sniping protection, reserve prices, and gas-efficient withdrawal patterns.

Used by OpenSea, Zora, Foundation, and virtually every NFT marketplace.

## Use Cases

- **NFT Sales** — Fair price discovery for unique assets
- **Art Auctions** — Time-limited bidding for collectibles
- **Asset Liquidations** — Maximize value for treasury assets
- **DAO Auctions** — Nouns-style daily auctions
- **Domain Sales** — ENS domain auctions

## How It Works

```
Price
  │
  │                              $30 ← Final bid (winner!)
  │                         ●────────
  │                    $25 ●
  │               $20 ●
  │          $15 ●
  │     $10 ●
  │ $5 ● ← First bid
  └──────────────────────────────────── Time
       Start                    End
```

Bidders compete by placing ever-higher bids. Key mechanics:

1. **Reserve price** — Minimum acceptable bid (optional)
2. **5% minimum increment** — Each bid must beat the last by at least 5%
3. **Anti-sniping** — Bids near the end extend the auction by 10 minutes
4. **Pull refunds** — Outbid amounts accumulate; withdraw anytime

## Features

- **Time extension**: Bids in the last 10 minutes extend auction by 10 minutes
- **Reserve prices**: Set a minimum or go without
- **5% bid increment**: Prevents penny bidding
- **Pull-pattern refunds**: Secure, gas-efficient withdrawals
- **Multi-auction**: Factory pattern, many auctions per contract
- **Cancel support**: Sellers can cancel auctions with no bids

## Usage

### Create Auction

```solidity
EnglishAuction auction = new EnglishAuction();

// Approve NFT transfer
nft.approve(address(auction), tokenId);

// Create auction: starts now, runs 7 days, 1 ETH reserve
bytes32 auctionId = auction.createAuction(
    address(nft),
    tokenId,
    0,              // 0 = start now
    7 days,         // duration
    1 ether         // reserve price (0 for no reserve)
);
```

### Place Bid

```solidity
// Check minimum bid
uint256 minBid = auction.getMinBid(auctionId);

// Place bid
auction.bid{value: 2 ether}(auctionId);
```

### Settle Auction

```solidity
// After auction ends
auction.settle(auctionId);
// Winner receives NFT, seller receives ETH
```

### Withdraw (if outbid)

```solidity
// Outbid bidders can withdraw their funds
auction.withdraw();
```

### Query Auction

```solidity
// Get all auction details
(
    address seller,
    address nft,
    uint256 tokenId,
    uint256 startTime,
    uint256 endTime,
    uint256 reservePrice,
    uint256 highestBid,
    address highestBidder,
    bool settled
) = auction.getAuction(auctionId);

// Is it active?
bool active = auction.isActive(auctionId);

// Time remaining
uint256 remaining = auction.timeRemaining(auctionId);

// Minimum bid amount
uint256 minBid = auction.getMinBid(auctionId);
```

## API Reference

### Write Functions

| Function | Description |
|----------|-------------|
| `createAuction(nft, tokenId, startTime, duration, reservePrice)` | Create a new auction |
| `bid(auctionId)` | Place a bid (send ETH) |
| `settle(auctionId)` | Finalize auction after it ends |
| `cancel(auctionId)` | Cancel auction (seller only, no bids) |
| `withdraw()` | Withdraw funds from being outbid |

### View Functions

| Function | Description |
|----------|-------------|
| `getAuction(auctionId)` | Get full auction details |
| `isActive(auctionId)` | Check if auction is accepting bids |
| `getMinBid(auctionId)` | Get minimum accepted bid |
| `timeRemaining(auctionId)` | Seconds until auction ends |
| `pendingWithdrawals(address)` | ETH available to withdraw |

### Constants

| Constant | Value | Description |
|----------|-------|-------------|
| `MIN_BID_INCREMENT_BPS` | 500 (5%) | Minimum % increase per bid |
| `MIN_BID_INCREMENT_ABS` | 0.01 ETH | Minimum absolute increase |
| `TIME_EXTENSION` | 10 minutes | Extension when bid near end |
| `EXTENSION_THRESHOLD` | 10 minutes | Window for triggering extension |
| `MIN_DURATION` | 1 hour | Minimum auction length |
| `MAX_DURATION` | 30 days | Maximum auction length |

## Anti-Sniping Protection

Sniping = placing a last-second bid that others can't counter. This contract extends the auction by 10 minutes whenever a bid is placed within the last 10 minutes.

```
Original end time: 3:00 PM
Bid at 2:55 PM: Extends to 3:05 PM
Bid at 3:03 PM: Extends to 3:13 PM
...continues until no bids in final 10 minutes
```

This ensures fair competition while still allowing auctions to end.

## Reserve Prices

- **With reserve**: First bid must meet or exceed reserve
- **Without reserve (0)**: First bid just needs to be >= 0.01 ETH
- **Reserve not met**: Auction ends, NFT returns to seller, bidder refunded

## Gas Costs

| Operation | Approximate Gas |
|-----------|-----------------|
| Create auction | ~160k |
| First bid | ~235k |
| Outbid | ~275k |
| Settle (success) | ~90k |
| Withdraw | ~35k |

## Security

- **Re-entrancy safe**: State updated before external calls
- **Pull refunds**: Outbid users withdraw; no push payments
- **No admin keys**: Fully permissionless
- **Immutable rules**: Bid increment, extension time cannot change

## Building

```bash
forge build
```

## Testing

```bash
forge test
```

## License

MIT

---

Built by [Dragon Bot Z](https://github.com/dragon-bot-z) 🐉
