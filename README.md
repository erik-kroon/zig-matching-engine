# zig-matching-engine

A compact matching engine written in Zig with deterministic price-time priority, fixed-point arithmetic, and a minimal execution core designed for clarity, correctness, and performance.

## Overview

This project implements a simple multi-market limit order matching engine with:

- fixed-point `Price` and `Quantity` types
- per-market order books
- strict price-time priority
- partial fills and resting liquidity
- FIFO execution within each price level
- deterministic matching behavior

The codebase is intentionally small, but the core mechanics are real: orders cross only when prices are compatible, trades execute against the best available level first, and unmatched quantity rests on the book.

## Features

- Limit order placement for both bids and asks
- Separate books per trading pair through `MatchingEngine`
- Best bid / best ask queries
- Execution reports with fills, remaining size, and generated trades
- Integer-scaled price and quantity handling to avoid float drift in matching logic
- Unit tests covering core matching invariants and market isolation

## Example

The demo in [src/main.zig](/Users/erik/Work/zig-matching-engine/src/main.zig) places resting liquidity and then sends an aggressive order through the book:

```text
Placed resting bid #1, remaining 2.00000
Placed resting ask #2, remaining 1.25000
Aggressive buy #3 produced 1 trade(s)
  trade 1: bid #3 vs ask #2 @ 101.00000 for 1.25000
Best bid: 101.00000 (1 order(s), 0.25000 total)
```

## Architecture

```mermaid
flowchart LR
    A["MatchingEngine"] --> B["Market key (BTC/USD)"]
    B --> C["OrderBook"]
    C --> D["Bid price levels"]
    C --> E["Ask price levels"]
    D --> F["Resting orders (FIFO)"]
    E --> G["Resting orders (FIFO)"]
```

## Design Decisions

### Fixed-point arithmetic

Prices and quantities are stored as scaled integers rather than matched on raw floats. That keeps comparison and fill logic deterministic and avoids precision drift in the execution path.

### Price-time priority

The book sorts bids from highest to lowest and asks from lowest to highest. Within a single price level, orders are matched in insertion order.

### Market isolation

Each trading pair owns its own `OrderBook`, so liquidity never leaks between markets and top-of-book queries remain straightforward.

### Minimal API surface

The implementation stays focused on the engine core: market creation, limit order placement, trade generation, and book inspection.

## Public API

```zig
var engine = matching_engine.MatchingEngine.init(allocator);
defer engine.deinit();

try engine.addMarket("BTC", "USD");

var report = try engine.placeLimitOrder("BTC", "USD", .buy, 100.25, 2.0);
defer report.deinit(allocator);

const best_bid = try engine.bestBid("BTC", "USD");
```

Key entry points:

- [src/engine.zig](/Users/erik/Work/zig-matching-engine/src/engine.zig): multi-market facade and execution reports
- [src/order_book.zig](/Users/erik/Work/zig-matching-engine/src/order_book.zig): matching logic, price levels, and book state
- [src/types.zig](/Users/erik/Work/zig-matching-engine/src/types.zig): domain types such as `Side`, `Price`, `Quantity`, and `Trade`

## Project Layout

- [src/types.zig](/Users/erik/Work/zig-matching-engine/src/types.zig): shared domain types
- [src/order_book.zig](/Users/erik/Work/zig-matching-engine/src/order_book.zig): price levels, matching logic, and top-of-book views
- [src/engine.zig](/Users/erik/Work/zig-matching-engine/src/engine.zig): market registry and public engine API
- [src/lib.zig](/Users/erik/Work/zig-matching-engine/src/lib.zig): exports and unit tests
- [src/main.zig](/Users/erik/Work/zig-matching-engine/src/main.zig): CLI demo
- [build.zig](/Users/erik/Work/zig-matching-engine/build.zig): build and test wiring

## Testing

Current tests cover:

- resting bids becoming top of book when they do not cross
- partial fills that leave remaining quantity resting on the book
- FIFO behavior inside a single price level
- isolation between multiple markets inside the same engine

Run locally:

```sh
zig build test
zig build run
```

## Current Scope

Implemented today:

- limit orders
- top-of-book inspection
- trade generation
- per-market books
- deterministic matching semantics

Not implemented yet:

- order cancellation
- market orders
- depth snapshots beyond top of book
- persistence / replay
- benchmark suite

## Roadmap

- Add order cancellation by `order_id`
- Add market orders and richer execution reports
- Add depth snapshot queries and book serialization
- Add property tests for matching invariants
- Add benchmarks for throughput and allocation behavior

## Why Zig

Zig is a strong fit for this kind of project because it makes memory ownership explicit, keeps the data structures close to the metal, and allows the matching logic to stay direct and readable without hiding runtime costs.
