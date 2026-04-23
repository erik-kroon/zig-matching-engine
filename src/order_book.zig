const std = @import("std");
const types = @import("types.zig");

pub const Side = types.Side;
pub const Price = types.Price;
pub const Quantity = types.Quantity;
pub const Trade = types.Trade;

pub const RestingOrder = struct {
    id: u64,
    quantity: Quantity,
};

pub const PriceLevel = struct {
    price: Price,
    orders: std.ArrayListUnmanaged(RestingOrder) = .empty,

    pub fn deinit(self: *PriceLevel, allocator: std.mem.Allocator) void {
        self.orders.deinit(allocator);
        self.* = undefined;
    }
};

pub const MatchResult = struct {
    trades: std.ArrayListUnmanaged(Trade) = .empty,
    resting_order_id: ?u64 = null,
    filled: Quantity = .{ .units = 0 },
    remaining: Quantity = .{ .units = 0 },

    pub fn deinit(self: *MatchResult, allocator: std.mem.Allocator) void {
        self.trades.deinit(allocator);
        self.* = undefined;
    }
};

pub const OrderBook = struct {
    allocator: std.mem.Allocator,
    bids: std.ArrayListUnmanaged(PriceLevel) = .empty,
    asks: std.ArrayListUnmanaged(PriceLevel) = .empty,

    pub fn init(allocator: std.mem.Allocator) OrderBook {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *OrderBook) void {
        for (self.bids.items) |*level| level.deinit(self.allocator);
        for (self.asks.items) |*level| level.deinit(self.allocator);
        self.bids.deinit(self.allocator);
        self.asks.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn bestBid(self: *const OrderBook) ?PriceLevelView {
        if (self.bids.items.len == 0) return null;
        return PriceLevelView.fromLevel(self.bids.items[0]);
    }

    pub fn bestAsk(self: *const OrderBook) ?PriceLevelView {
        if (self.asks.items.len == 0) return null;
        return PriceLevelView.fromLevel(self.asks.items[0]);
    }

    pub fn placeLimitOrder(
        self: *OrderBook,
        side: Side,
        price: Price,
        quantity: Quantity,
        order_id: u64,
    ) !MatchResult {
        var result = MatchResult{
            .remaining = quantity,
        };
        errdefer result.deinit(self.allocator);

        switch (side) {
            .buy => try self.matchBuy(order_id, price, &result),
            .sell => try self.matchSell(order_id, price, &result),
        }

        result.filled = .{ .units = quantity.units - result.remaining.units };

        if (!result.remaining.isZero()) {
            try self.addRestingOrder(side, price, result.remaining, order_id);
            result.resting_order_id = order_id;
        }

        return result;
    }

    fn matchBuy(self: *OrderBook, bid_order_id: u64, limit_price: Price, result: *MatchResult) !void {
        while (!result.remaining.isZero() and self.asks.items.len > 0) {
            if (self.asks.items[0].price.ticks > limit_price.ticks) break;

            while (!result.remaining.isZero() and self.asks.items[0].orders.items.len > 0) {
                const resting_order = &self.asks.items[0].orders.items[0];
                const matched_units = @min(result.remaining.units, resting_order.quantity.units);

                try result.trades.append(self.allocator, .{
                    .bid_order_id = bid_order_id,
                    .ask_order_id = resting_order.id,
                    .price = self.asks.items[0].price,
                    .quantity = .{ .units = matched_units },
                });

                result.remaining.units -= matched_units;
                resting_order.quantity.units -= matched_units;

                if (resting_order.quantity.isZero()) {
                    _ = self.asks.items[0].orders.orderedRemove(0);
                }
            }

            if (self.asks.items[0].orders.items.len == 0) {
                var empty_level = self.asks.orderedRemove(0);
                empty_level.deinit(self.allocator);
            }
        }
    }

    fn matchSell(self: *OrderBook, ask_order_id: u64, limit_price: Price, result: *MatchResult) !void {
        while (!result.remaining.isZero() and self.bids.items.len > 0) {
            if (self.bids.items[0].price.ticks < limit_price.ticks) break;

            while (!result.remaining.isZero() and self.bids.items[0].orders.items.len > 0) {
                const resting_order = &self.bids.items[0].orders.items[0];
                const matched_units = @min(result.remaining.units, resting_order.quantity.units);

                try result.trades.append(self.allocator, .{
                    .bid_order_id = resting_order.id,
                    .ask_order_id = ask_order_id,
                    .price = self.bids.items[0].price,
                    .quantity = .{ .units = matched_units },
                });

                result.remaining.units -= matched_units;
                resting_order.quantity.units -= matched_units;

                if (resting_order.quantity.isZero()) {
                    _ = self.bids.items[0].orders.orderedRemove(0);
                }
            }

            if (self.bids.items[0].orders.items.len == 0) {
                var empty_level = self.bids.orderedRemove(0);
                empty_level.deinit(self.allocator);
            }
        }
    }

    fn addRestingOrder(
        self: *OrderBook,
        side: Side,
        price: Price,
        quantity: Quantity,
        order_id: u64,
    ) !void {
        var levels = switch (side) {
            .buy => &self.bids,
            .sell => &self.asks,
        };

        if (findLevelIndex(levels.items, price)) |index| {
            try levels.items[index].orders.append(self.allocator, .{
                .id = order_id,
                .quantity = quantity,
            });
            return;
        }

        var new_level = PriceLevel{ .price = price };
        errdefer new_level.deinit(self.allocator);

        try new_level.orders.append(self.allocator, .{
            .id = order_id,
            .quantity = quantity,
        });

        try levels.insert(self.allocator, insertionIndex(levels.items, price, side), new_level);
    }

    fn findLevelIndex(levels: []const PriceLevel, price: Price) ?usize {
        for (levels, 0..) |level, index| {
            if (level.price.ticks == price.ticks) return index;
        }
        return null;
    }

    fn insertionIndex(levels: []const PriceLevel, price: Price, side: Side) usize {
        for (levels, 0..) |level, index| {
            switch (side) {
                .buy => if (price.ticks > level.price.ticks) return index,
                .sell => if (price.ticks < level.price.ticks) return index,
            }
        }
        return levels.len;
    }
};

pub const PriceLevelView = struct {
    price: Price,
    order_count: usize,
    total_quantity: Quantity,

    fn fromLevel(level: PriceLevel) PriceLevelView {
        var total_units: u64 = 0;
        for (level.orders.items) |order| total_units += order.quantity.units;

        return .{
            .price = level.price,
            .order_count = level.orders.items.len,
            .total_quantity = .{ .units = total_units },
        };
    }
};
