const std = @import("std");
const matching_engine = @import("matching_engine");

pub fn main() !void {
    const allocator = std.heap.smp_allocator;
    var engine = matching_engine.MatchingEngine.init(allocator);
    defer engine.deinit();

    const btc_usd = matching_engine.MarketId.init("BTC", "USD");

    try engine.addMarket(btc_usd);

    var maker_bid = try engine.placeLimitOrder(btc_usd, .buy, 100.25, 2.0);
    defer maker_bid.deinit();

    var maker_ask = try engine.placeLimitOrder(btc_usd, .sell, 101.00, 1.25);
    defer maker_ask.deinit();

    var taker_buy = try engine.placeLimitOrder(btc_usd, .buy, 101.00, 1.50);
    defer taker_buy.deinit();

    std.debug.print("Placed resting bid #{d}, remaining {d:.5}\n", .{
        maker_bid.order_id,
        maker_bid.remaining.toFloat(),
    });
    std.debug.print("Placed resting ask #{d}, remaining {d:.5}\n", .{
        maker_ask.order_id,
        maker_ask.remaining.toFloat(),
    });
    std.debug.print("Aggressive buy #{d} produced {d} trade(s)\n", .{
        taker_buy.order_id,
        taker_buy.trades.items.len,
    });

    for (taker_buy.trades.items, 0..) |trade, index| {
        std.debug.print(
            "  trade {d}: bid #{d} vs ask #{d} @ {d:.5} for {d:.5}\n",
            .{
                index + 1,
                trade.bid_order_id,
                trade.ask_order_id,
                trade.price.toFloat(),
                trade.quantity.toFloat(),
            },
        );
    }

    if (try engine.bestBid(btc_usd)) |best_bid| {
        std.debug.print(
            "Best bid: {d:.5} ({d} order(s), {d:.5} total)\n",
            .{
                best_bid.price.toFloat(),
                best_bid.order_count,
                best_bid.total_quantity.toFloat(),
            },
        );
    }

    if (try engine.bestAsk(btc_usd)) |best_ask| {
        std.debug.print(
            "Best ask: {d:.5} ({d} order(s), {d:.5} total)\n",
            .{
                best_ask.price.toFloat(),
                best_ask.order_count,
                best_ask.total_quantity.toFloat(),
            },
        );
    }
}
