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
    first_active_order: usize = 0,

    pub fn deinit(self: *PriceLevel, allocator: std.mem.Allocator) void {
        self.orders.deinit(allocator);
        self.* = undefined;
    }

    fn appendOrder(self: *PriceLevel, allocator: std.mem.Allocator, order: RestingOrder) !void {
        if (self.first_active_order > 0 and self.first_active_order >= self.activeOrderCount()) {
            self.compactFilledPrefix();
        }

        try self.orders.append(allocator, order);
    }

    fn firstOrder(self: *PriceLevel) *RestingOrder {
        std.debug.assert(!self.isEmpty());
        return &self.orders.items[self.first_active_order];
    }

    fn removeFirstOrder(self: *PriceLevel) void {
        std.debug.assert(!self.isEmpty());
        self.first_active_order += 1;
    }

    fn isEmpty(self: *const PriceLevel) bool {
        return self.activeOrderCount() == 0;
    }

    fn activeOrderCount(self: *const PriceLevel) usize {
        return self.orders.items.len - self.first_active_order;
    }

    fn activeOrders(self: *const PriceLevel) []const RestingOrder {
        return self.orders.items[self.first_active_order..];
    }

    fn compactFilledPrefix(self: *PriceLevel) void {
        const active_orders = self.orders.items[self.first_active_order..];
        std.mem.copyForwards(RestingOrder, self.orders.items[0..active_orders.len], active_orders);
        self.orders.shrinkRetainingCapacity(active_orders.len);
        self.first_active_order = 0;
    }
};

pub const ExecutionReport = struct {
    allocator: std.mem.Allocator,
    order_id: u64,
    trades: std.ArrayListUnmanaged(Trade) = .empty,
    resting_order_id: ?u64 = null,
    filled: Quantity = .{ .units = 0 },
    remaining: Quantity = .{ .units = 0 },

    fn init(allocator: std.mem.Allocator, order_id: u64, quantity: Quantity) ExecutionReport {
        return .{
            .allocator = allocator,
            .order_id = order_id,
            .remaining = quantity,
        };
    }

    pub fn deinit(self: *ExecutionReport) void {
        self.trades.deinit(self.allocator);
        self.* = undefined;
    }

    fn appendTrade(self: *ExecutionReport, trade: Trade) !void {
        try self.trades.append(self.allocator, trade);
        self.remaining.units -= trade.quantity.units;
    }

    fn finish(self: *ExecutionReport, requested_quantity: Quantity) void {
        self.filled = .{ .units = requested_quantity.units - self.remaining.units };
    }
};

pub const MatchResult = ExecutionReport;

pub const SideBook = struct {
    side: Side,
    levels: std.ArrayListUnmanaged(PriceLevel) = .empty,

    pub fn init(side: Side) SideBook {
        return .{ .side = side };
    }

    pub fn deinit(self: *SideBook, allocator: std.mem.Allocator) void {
        for (self.levels.items) |*level| level.deinit(allocator);
        self.levels.deinit(allocator);
        self.* = undefined;
    }

    pub fn best(self: *const SideBook) ?PriceLevelView {
        if (self.levels.items.len == 0) return null;
        return PriceLevelView.fromLevel(self.levels.items[0]);
    }

    pub fn bestPriceCrossesLimit(self: *const SideBook, limit_price: Price) bool {
        if (self.levels.items.len == 0) return false;

        const best_price = self.levels.items[0].price;
        return switch (self.side) {
            .buy => best_price.ticks >= limit_price.ticks,
            .sell => best_price.ticks <= limit_price.ticks,
        };
    }

    fn bestLevel(self: *SideBook) *PriceLevel {
        std.debug.assert(self.levels.items.len > 0);
        return &self.levels.items[0];
    }

    fn removeBestLevelIfEmpty(self: *SideBook, allocator: std.mem.Allocator) void {
        if (self.levels.items.len == 0 or !self.levels.items[0].isEmpty()) return;

        var empty_level = self.levels.orderedRemove(0);
        empty_level.deinit(allocator);
    }

    pub fn addRestingOrder(
        self: *SideBook,
        allocator: std.mem.Allocator,
        price: Price,
        quantity: Quantity,
        order_id: u64,
    ) !void {
        const search = self.levelSearch(price);
        if (search.found) {
            try self.levels.items[search.index].appendOrder(allocator, .{
                .id = order_id,
                .quantity = quantity,
            });
            return;
        }

        var new_level = PriceLevel{ .price = price };
        errdefer new_level.deinit(allocator);

        try new_level.appendOrder(allocator, .{
            .id = order_id,
            .quantity = quantity,
        });

        try self.levels.insert(allocator, search.index, new_level);
    }

    const LevelSearch = struct {
        index: usize,
        found: bool,
    };

    fn levelSearch(self: *const SideBook, price: Price) LevelSearch {
        var low: usize = 0;
        var high = self.levels.items.len;

        while (low < high) {
            const middle = low + (high - low) / 2;
            const current_ticks = self.levels.items[middle].price.ticks;
            const current_sorts_before_price = switch (self.side) {
                .buy => current_ticks > price.ticks,
                .sell => current_ticks < price.ticks,
            };

            if (current_sorts_before_price) {
                low = middle + 1;
            } else {
                high = middle;
            }
        }

        return .{
            .index = low,
            .found = low < self.levels.items.len and self.levels.items[low].price.ticks == price.ticks,
        };
    }
};

pub const OrderBook = struct {
    allocator: std.mem.Allocator,
    bids: SideBook = SideBook.init(.buy),
    asks: SideBook = SideBook.init(.sell),

    pub fn init(allocator: std.mem.Allocator) OrderBook {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *OrderBook) void {
        self.bids.deinit(self.allocator);
        self.asks.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn bestBid(self: *const OrderBook) ?PriceLevelView {
        return self.bids.best();
    }

    pub fn bestAsk(self: *const OrderBook) ?PriceLevelView {
        return self.asks.best();
    }

    pub fn placeLimitOrder(
        self: *OrderBook,
        side: Side,
        price: Price,
        quantity: Quantity,
        order_id: u64,
    ) !ExecutionReport {
        var result = ExecutionReport.init(self.allocator, order_id, quantity);
        errdefer result.deinit();

        try self.matchIncoming(side, order_id, price, &result);

        result.finish(quantity);

        if (!result.remaining.isZero()) {
            try self.addRestingOrder(side, price, result.remaining, order_id);
            result.resting_order_id = order_id;
        }

        return result;
    }

    fn matchIncoming(self: *OrderBook, side: Side, order_id: u64, limit_price: Price, result: *ExecutionReport) !void {
        var resting_book = self.restingBookFor(side);

        while (!result.remaining.isZero() and resting_book.bestPriceCrossesLimit(limit_price)) {
            var level = resting_book.bestLevel();
            while (!result.remaining.isZero() and !level.isEmpty()) {
                const resting_order = level.firstOrder();
                const matched_units = @min(result.remaining.units, resting_order.quantity.units);

                try result.appendTrade(tradeFromMatch(
                    side,
                    order_id,
                    resting_order.id,
                    level.price,
                    .{ .units = matched_units },
                ));

                resting_order.quantity.units -= matched_units;

                if (resting_order.quantity.isZero()) {
                    level.removeFirstOrder();
                }
            }

            resting_book.removeBestLevelIfEmpty(self.allocator);
        }
    }

    fn restingBookFor(self: *OrderBook, incoming_side: Side) *SideBook {
        return switch (incoming_side) {
            .buy => &self.asks,
            .sell => &self.bids,
        };
    }

    fn bookFor(self: *OrderBook, side: Side) *SideBook {
        return switch (side) {
            .buy => &self.bids,
            .sell => &self.asks,
        };
    }

    fn tradeFromMatch(
        incoming_side: Side,
        incoming_order_id: u64,
        resting_order_id: u64,
        price: Price,
        quantity: Quantity,
    ) Trade {
        return switch (incoming_side) {
            .buy => .{
                .bid_order_id = incoming_order_id,
                .ask_order_id = resting_order_id,
                .price = price,
                .quantity = quantity,
            },
            .sell => .{
                .bid_order_id = resting_order_id,
                .ask_order_id = incoming_order_id,
                .price = price,
                .quantity = quantity,
            },
        };
    }

    fn addRestingOrder(
        self: *OrderBook,
        side: Side,
        price: Price,
        quantity: Quantity,
        order_id: u64,
    ) !void {
        try self.bookFor(side).addRestingOrder(self.allocator, price, quantity, order_id);
    }
};

pub const PriceLevelView = struct {
    price: Price,
    order_count: usize,
    total_quantity: Quantity,

    fn fromLevel(level: PriceLevel) PriceLevelView {
        var total_units: u64 = 0;
        for (level.activeOrders()) |order| total_units += order.quantity.units;

        return .{
            .price = level.price,
            .order_count = level.activeOrderCount(),
            .total_quantity = .{ .units = total_units },
        };
    }
};
