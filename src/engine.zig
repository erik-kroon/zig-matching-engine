const std = @import("std");
const book = @import("order_book.zig");
const types = @import("types.zig");

pub const Side = types.Side;
pub const Price = types.Price;
pub const Quantity = types.Quantity;
pub const Trade = types.Trade;
pub const OrderBook = book.OrderBook;
pub const MatchResult = book.MatchResult;
pub const PriceLevelView = book.PriceLevelView;

pub const EngineError = error{
    MarketAlreadyExists,
    UnknownMarket,
} || types.MatchingError || std.mem.Allocator.Error;

pub const ExecutionReport = struct {
    order_id: u64,
    trades: std.ArrayListUnmanaged(Trade) = .empty,
    resting_order_id: ?u64 = null,
    filled: Quantity = .{ .units = 0 },
    remaining: Quantity = .{ .units = 0 },

    pub fn deinit(self: *ExecutionReport, allocator: std.mem.Allocator) void {
        self.trades.deinit(allocator);
        self.* = undefined;
    }
};

pub const MatchingEngine = struct {
    allocator: std.mem.Allocator,
    markets: std.StringHashMapUnmanaged(OrderBook) = .empty,
    next_order_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) MatchingEngine {
        return .{
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *MatchingEngine) void {
        var iterator = self.markets.iterator();
        while (iterator.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            entry.value_ptr.deinit();
        }
        self.markets.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addMarket(self: *MatchingEngine, base: []const u8, quote: []const u8) EngineError!void {
        const key = try self.marketKey(base, quote);
        errdefer self.allocator.free(key);

        if (self.markets.contains(key)) return error.MarketAlreadyExists;

        try self.markets.put(self.allocator, key, OrderBook.init(self.allocator));
    }

    pub fn placeLimitOrder(
        self: *MatchingEngine,
        base: []const u8,
        quote: []const u8,
        side: Side,
        price: f64,
        quantity: f64,
    ) EngineError!ExecutionReport {
        const key = try self.marketKey(base, quote);
        defer self.allocator.free(key);

        const market = self.markets.getPtr(key) orelse return error.UnknownMarket;
        const order_id = self.next_order_id;
        self.next_order_id += 1;

        const result = try market.placeLimitOrder(
            side,
            try Price.fromFloat(price),
            try Quantity.fromFloat(quantity),
            order_id,
        );

        return .{
            .order_id = order_id,
            .trades = result.trades,
            .resting_order_id = result.resting_order_id,
            .filled = result.filled,
            .remaining = result.remaining,
        };
    }

    pub fn bestBid(self: *MatchingEngine, base: []const u8, quote: []const u8) EngineError!?PriceLevelView {
        const key = try self.marketKey(base, quote);
        defer self.allocator.free(key);

        const market = self.markets.getPtr(key) orelse return error.UnknownMarket;
        return market.bestBid();
    }

    pub fn bestAsk(self: *MatchingEngine, base: []const u8, quote: []const u8) EngineError!?PriceLevelView {
        const key = try self.marketKey(base, quote);
        defer self.allocator.free(key);

        const market = self.markets.getPtr(key) orelse return error.UnknownMarket;
        return market.bestAsk();
    }

    fn marketKey(self: *MatchingEngine, base: []const u8, quote: []const u8) std.mem.Allocator.Error![]u8 {
        return std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ base, quote });
    }
};
