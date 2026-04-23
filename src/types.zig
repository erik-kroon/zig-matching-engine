const std = @import("std");

pub const MatchingError = error{
    InvalidPrice,
    InvalidQuantity,
};

pub const Side = enum {
    buy,
    sell,

    pub fn opposite(self: Side) Side {
        return switch (self) {
            .buy => .sell,
            .sell => .buy,
        };
    }

    pub fn label(self: Side) []const u8 {
        return switch (self) {
            .buy => "BUY",
            .sell => "SELL",
        };
    }
};

pub const Price = struct {
    pub const scale: u64 = 100_000;

    ticks: u64,

    pub fn fromFloat(value: f64) MatchingError!Price {
        if (!std.math.isFinite(value) or value <= 0.0) return error.InvalidPrice;

        const scaled = @round(value * @as(f64, @floatFromInt(scale)));
        return .{ .ticks = @as(u64, @intFromFloat(scaled)) };
    }

    pub fn toFloat(self: Price) f64 {
        return @as(f64, @floatFromInt(self.ticks)) / @as(f64, @floatFromInt(scale));
    }
};

pub const Quantity = struct {
    pub const scale: u64 = 100_000;

    units: u64,

    pub fn fromFloat(value: f64) MatchingError!Quantity {
        if (!std.math.isFinite(value) or value <= 0.0) return error.InvalidQuantity;

        const scaled = @round(value * @as(f64, @floatFromInt(scale)));
        return .{ .units = @as(u64, @intFromFloat(scaled)) };
    }

    pub fn toFloat(self: Quantity) f64 {
        return @as(f64, @floatFromInt(self.units)) / @as(f64, @floatFromInt(scale));
    }

    pub fn isZero(self: Quantity) bool {
        return self.units == 0;
    }
};

pub const Trade = struct {
    bid_order_id: u64,
    ask_order_id: u64,
    price: Price,
    quantity: Quantity,
};
