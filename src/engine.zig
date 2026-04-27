const std = @import("std");
const book = @import("order_book.zig");
const types = @import("types.zig");

pub const Side = types.Side;
pub const Price = types.Price;
pub const Quantity = types.Quantity;
pub const Trade = types.Trade;
pub const OrderBook = book.OrderBook;
pub const ExecutionReport = book.ExecutionReport;
pub const MatchResult = ExecutionReport;
pub const PriceLevelView = book.PriceLevelView;

pub const MarketId = struct {
    base: []const u8,
    quote: []const u8,

    pub fn init(base: []const u8, quote: []const u8) MarketId {
        return .{
            .base = base,
            .quote = quote,
        };
    }

    pub fn allocCanonicalName(self: MarketId, allocator: std.mem.Allocator) std.mem.Allocator.Error![]u8 {
        const key = try allocator.alloc(u8, self.canonicalNameLen());
        errdefer allocator.free(key);

        writeCanonicalPart(key[0..self.base.len], self.base);
        key[self.base.len] = '/';
        writeCanonicalPart(key[self.base.len + 1 ..], self.quote);

        return key;
    }

    fn canonicalNameLen(self: MarketId) usize {
        return self.base.len + 1 + self.quote.len;
    }

    fn hashCanonical(self: MarketId) u64 {
        var hasher = std.hash.Wyhash.init(0);
        hashCanonicalPart(&hasher, self.base);
        hasher.update("/");
        hashCanonicalPart(&hasher, self.quote);
        return hasher.final();
    }

    fn eqlCanonicalName(self: MarketId, canonical_name: []const u8) bool {
        if (canonical_name.len != self.canonicalNameLen()) return false;
        if (canonical_name[self.base.len] != '/') return false;

        return std.ascii.eqlIgnoreCase(canonical_name[0..self.base.len], self.base) and
            std.ascii.eqlIgnoreCase(canonical_name[self.base.len + 1 ..], self.quote);
    }

    fn writeCanonicalPart(destination: []u8, source: []const u8) void {
        std.debug.assert(destination.len == source.len);
        for (source, 0..) |byte, index| {
            destination[index] = std.ascii.toUpper(byte);
        }
    }

    fn hashCanonicalPart(hasher: *std.hash.Wyhash, source: []const u8) void {
        var buffer: [64]u8 = undefined;
        var remaining = source;

        while (remaining.len > 0) {
            const chunk_len = @min(buffer.len, remaining.len);
            writeCanonicalPart(buffer[0..chunk_len], remaining[0..chunk_len]);
            hasher.update(buffer[0..chunk_len]);
            remaining = remaining[chunk_len..];
        }
    }
};

pub const EngineError = error{
    MarketAlreadyExists,
    UnknownMarket,
} || types.MatchingError || std.mem.Allocator.Error;

pub const MatchingEngine = struct {
    allocator: std.mem.Allocator,
    markets: MarketDirectory,
    next_order_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) MatchingEngine {
        return .{
            .allocator = allocator,
            .markets = MarketDirectory.init(allocator),
        };
    }

    pub fn deinit(self: *MatchingEngine) void {
        self.markets.deinit();
        self.* = undefined;
    }

    pub fn addMarket(self: *MatchingEngine, market: MarketId) EngineError!void {
        try self.markets.add(market);
    }

    pub fn placeLimitOrder(
        self: *MatchingEngine,
        market: MarketId,
        side: Side,
        price: f64,
        quantity: f64,
    ) EngineError!ExecutionReport {
        const order_book = try self.markets.lookup(market);
        const order_id = self.next_order_id;
        self.next_order_id += 1;

        return try order_book.placeLimitOrder(
            side,
            try Price.fromFloat(price),
            try Quantity.fromFloat(quantity),
            order_id,
        );
    }

    pub fn bestBid(self: *MatchingEngine, market: MarketId) EngineError!?PriceLevelView {
        const order_book = try self.markets.lookup(market);
        return order_book.bestBid();
    }

    pub fn bestAsk(self: *MatchingEngine, market: MarketId) EngineError!?PriceLevelView {
        const order_book = try self.markets.lookup(market);
        return order_book.bestAsk();
    }
};

const MarketDirectory = struct {
    allocator: std.mem.Allocator,
    books: std.StringHashMapUnmanaged(OrderBook) = .empty,

    fn init(allocator: std.mem.Allocator) MarketDirectory {
        return .{ .allocator = allocator };
    }

    fn deinit(self: *MarketDirectory) void {
        var iterator = self.books.iterator();
        while (iterator.next()) |entry| {
            self.allocator.free(entry.key_ptr.*);
            entry.value_ptr.deinit();
        }
        self.books.deinit(self.allocator);
        self.* = undefined;
    }

    fn add(self: *MarketDirectory, market: MarketId) EngineError!void {
        if (self.books.containsAdapted(market, MarketLookupContext{})) return error.MarketAlreadyExists;

        const canonical_name = try market.allocCanonicalName(self.allocator);
        errdefer self.allocator.free(canonical_name);

        try self.books.put(self.allocator, canonical_name, OrderBook.init(self.allocator));
    }

    fn lookup(self: *MarketDirectory, market: MarketId) EngineError!*OrderBook {
        return self.books.getPtrAdapted(market, MarketLookupContext{}) orelse error.UnknownMarket;
    }
};

const MarketLookupContext = struct {
    pub fn hash(_: MarketLookupContext, market: MarketId) u64 {
        return market.hashCanonical();
    }

    pub fn eql(_: MarketLookupContext, market: MarketId, canonical_name: []const u8) bool {
        return market.eqlCanonicalName(canonical_name);
    }
};

test "market identity uses canonical names" {
    const market = MarketId.init("btc", "usd");

    const canonical_name = try market.allocCanonicalName(std.testing.allocator);
    defer std.testing.allocator.free(canonical_name);

    try std.testing.expectEqualStrings("BTC/USD", canonical_name);
    try std.testing.expect(market.eqlCanonicalName("BTC/USD"));
}

test "market directory canonicalizes duplicate lookup" {
    var matching_engine = MatchingEngine.init(std.testing.allocator);
    defer matching_engine.deinit();

    try matching_engine.addMarket(MarketId.init("BTC", "USD"));
    try std.testing.expectError(error.MarketAlreadyExists, matching_engine.addMarket(MarketId.init("btc", "usd")));
}

test "unknown market lookup does not allocate" {
    var failing_allocator = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    var matching_engine = MatchingEngine.init(failing_allocator.allocator());
    defer matching_engine.deinit();

    try std.testing.expectError(error.UnknownMarket, matching_engine.bestBid(MarketId.init("BTC", "USD")));
}
