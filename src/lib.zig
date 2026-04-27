const std = @import("std");

pub const types = @import("types.zig");
pub const order_book = @import("order_book.zig");
pub const engine = @import("engine.zig");

pub const MatchingEngine = engine.MatchingEngine;
pub const Side = types.Side;
pub const Price = types.Price;
pub const Quantity = types.Quantity;
pub const Trade = types.Trade;
pub const OrderBook = order_book.OrderBook;
pub const SideBook = order_book.SideBook;
pub const MarketId = engine.MarketId;
pub const ExecutionReport = engine.ExecutionReport;
pub const MatchResult = ExecutionReport;

test "side book orders bids descending and asks ascending" {
    var bids = SideBook.init(.buy);
    defer bids.deinit(std.testing.allocator);

    try bids.addRestingOrder(std.testing.allocator, try Price.fromFloat(10.0), try Quantity.fromFloat(1.0), 1);
    try bids.addRestingOrder(std.testing.allocator, try Price.fromFloat(12.0), try Quantity.fromFloat(1.0), 2);
    try bids.addRestingOrder(std.testing.allocator, try Price.fromFloat(11.0), try Quantity.fromFloat(1.0), 3);

    const best_bid = bids.best() orelse unreachable;
    try std.testing.expectApproxEqAbs(@as(f64, 12.0), best_bid.price.toFloat(), 0.00001);

    var asks = SideBook.init(.sell);
    defer asks.deinit(std.testing.allocator);

    try asks.addRestingOrder(std.testing.allocator, try Price.fromFloat(10.0), try Quantity.fromFloat(1.0), 4);
    try asks.addRestingOrder(std.testing.allocator, try Price.fromFloat(12.0), try Quantity.fromFloat(1.0), 5);
    try asks.addRestingOrder(std.testing.allocator, try Price.fromFloat(11.0), try Quantity.fromFloat(1.0), 6);

    const best_ask = asks.best() orelse unreachable;
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), best_ask.price.toFloat(), 0.00001);
}

test "side book crossing rules are side-aware" {
    var bids = SideBook.init(.buy);
    defer bids.deinit(std.testing.allocator);

    try bids.addRestingOrder(std.testing.allocator, try Price.fromFloat(10.0), try Quantity.fromFloat(1.0), 1);
    try std.testing.expect(bids.bestPriceCrossesLimit(try Price.fromFloat(9.5)));
    try std.testing.expect(bids.bestPriceCrossesLimit(try Price.fromFloat(10.0)));
    try std.testing.expect(!bids.bestPriceCrossesLimit(try Price.fromFloat(10.5)));

    var asks = SideBook.init(.sell);
    defer asks.deinit(std.testing.allocator);

    try asks.addRestingOrder(std.testing.allocator, try Price.fromFloat(10.0), try Quantity.fromFloat(1.0), 2);
    try std.testing.expect(!asks.bestPriceCrossesLimit(try Price.fromFloat(9.5)));
    try std.testing.expect(asks.bestPriceCrossesLimit(try Price.fromFloat(10.0)));
    try std.testing.expect(asks.bestPriceCrossesLimit(try Price.fromFloat(10.5)));
}

test "resting bid becomes best bid when there is no crossing liquidity" {
    var book = OrderBook.init(std.testing.allocator);
    defer book.deinit();

    var report = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(10.25),
        try Quantity.fromFloat(2.0),
        1,
    );
    defer report.deinit();

    try std.testing.expectEqual(@as(u64, 1), report.order_id);
    try std.testing.expectEqual(@as(usize, 0), report.trades.items.len);
    try std.testing.expectEqual(@as(?u64, 1), report.resting_order_id);
    try std.testing.expectEqual(@as(u64, 200_000), report.remaining.units);

    const best_bid = book.bestBid() orelse unreachable;
    try std.testing.expectApproxEqAbs(@as(f64, 10.25), best_bid.price.toFloat(), 0.00001);
    try std.testing.expectEqual(@as(usize, 1), best_bid.order_count);
}

test "incoming sell matches the top bid and leaves the remainder on the book" {
    var book = OrderBook.init(std.testing.allocator);
    defer book.deinit();

    var resting_report = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(101.0),
        try Quantity.fromFloat(3.0),
        10,
    );
    defer resting_report.deinit();

    var aggressing_report = try book.placeLimitOrder(
        .sell,
        try Price.fromFloat(100.0),
        try Quantity.fromFloat(5.0),
        11,
    );
    defer aggressing_report.deinit();

    try std.testing.expectEqual(@as(usize, 1), aggressing_report.trades.items.len);
    try std.testing.expectEqual(@as(u64, 300_000), aggressing_report.filled.units);
    try std.testing.expectEqual(@as(u64, 200_000), aggressing_report.remaining.units);
    try std.testing.expectEqual(@as(?u64, 11), aggressing_report.resting_order_id);

    const best_ask = book.bestAsk() orelse unreachable;
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), best_ask.price.toFloat(), 0.00001);
    try std.testing.expectEqual(@as(u64, 200_000), best_ask.total_quantity.units);
}

test "fifo priority is preserved within a price level" {
    var book = OrderBook.init(std.testing.allocator);
    defer book.deinit();

    var first = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(50.0),
        try Quantity.fromFloat(1.0),
        21,
    );
    defer first.deinit();

    var second = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(50.0),
        try Quantity.fromFloat(1.5),
        22,
    );
    defer second.deinit();

    var sell = try book.placeLimitOrder(
        .sell,
        try Price.fromFloat(49.5),
        try Quantity.fromFloat(2.0),
        23,
    );
    defer sell.deinit();

    try std.testing.expectEqual(@as(usize, 2), sell.trades.items.len);
    try std.testing.expectEqual(@as(u64, 21), sell.trades.items[0].bid_order_id);
    try std.testing.expectEqual(@as(u64, 100_000), sell.trades.items[0].quantity.units);
    try std.testing.expectEqual(@as(u64, 22), sell.trades.items[1].bid_order_id);
    try std.testing.expectEqual(@as(u64, 100_000), sell.trades.items[1].quantity.units);

    const best_bid = book.bestBid() orelse unreachable;
    try std.testing.expectEqual(@as(u64, 50_000), best_bid.total_quantity.units);
    try std.testing.expectEqual(@as(usize, 1), best_bid.order_count);
}

test "fifo priority is preserved after filled prefix compaction" {
    var book = OrderBook.init(std.testing.allocator);
    defer book.deinit();

    var first = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(10.0),
        try Quantity.fromFloat(1.0),
        31,
    );
    defer first.deinit();

    var second = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(10.0),
        try Quantity.fromFloat(1.0),
        32,
    );
    defer second.deinit();

    var third = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(10.0),
        try Quantity.fromFloat(1.0),
        33,
    );
    defer third.deinit();

    var first_sell = try book.placeLimitOrder(
        .sell,
        try Price.fromFloat(9.5),
        try Quantity.fromFloat(2.0),
        34,
    );
    defer first_sell.deinit();

    try std.testing.expectEqual(@as(usize, 2), first_sell.trades.items.len);
    try std.testing.expectEqual(@as(u64, 31), first_sell.trades.items[0].bid_order_id);
    try std.testing.expectEqual(@as(u64, 32), first_sell.trades.items[1].bid_order_id);

    var fourth = try book.placeLimitOrder(
        .buy,
        try Price.fromFloat(10.0),
        try Quantity.fromFloat(1.0),
        35,
    );
    defer fourth.deinit();

    var second_sell = try book.placeLimitOrder(
        .sell,
        try Price.fromFloat(9.5),
        try Quantity.fromFloat(2.0),
        36,
    );
    defer second_sell.deinit();

    try std.testing.expectEqual(@as(usize, 2), second_sell.trades.items.len);
    try std.testing.expectEqual(@as(u64, 33), second_sell.trades.items[0].bid_order_id);
    try std.testing.expectEqual(@as(u64, 35), second_sell.trades.items[1].bid_order_id);
    try std.testing.expectEqual(@as(?order_book.PriceLevelView, null), book.bestBid());
}

test "markets stay isolated inside the matching engine" {
    var matching_engine = MatchingEngine.init(std.testing.allocator);
    defer matching_engine.deinit();

    const btc_usd = MarketId.init("BTC", "USD");
    const eth_usd = MarketId.init("ETH", "USD");

    try matching_engine.addMarket(btc_usd);
    try matching_engine.addMarket(eth_usd);

    var btc_report = try matching_engine.placeLimitOrder(btc_usd, .buy, 10.0, 1.0);
    defer btc_report.deinit();

    var eth_report = try matching_engine.placeLimitOrder(eth_usd, .sell, 20.0, 2.0);
    defer eth_report.deinit();

    try std.testing.expectEqual(@as(u64, 1), btc_report.order_id);
    try std.testing.expectEqual(@as(u64, 2), eth_report.order_id);
    try std.testing.expectEqual(@as(?u64, 1), btc_report.resting_order_id);
    try std.testing.expectEqual(@as(?u64, 2), eth_report.resting_order_id);

    const btc_bid = (try matching_engine.bestBid(btc_usd)) orelse unreachable;
    try std.testing.expectApproxEqAbs(@as(f64, 10.0), btc_bid.price.toFloat(), 0.00001);

    const eth_ask = (try matching_engine.bestAsk(eth_usd)) orelse unreachable;
    try std.testing.expectApproxEqAbs(@as(f64, 20.0), eth_ask.price.toFloat(), 0.00001);

    try std.testing.expectEqual(@as(?order_book.PriceLevelView, null), try matching_engine.bestAsk(btc_usd));
    try std.testing.expectEqual(@as(?order_book.PriceLevelView, null), try matching_engine.bestBid(eth_usd));
}
