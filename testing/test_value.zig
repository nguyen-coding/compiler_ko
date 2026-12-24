//! Unit tests for the unified value algebra (core/value.zig).
const std = @import("std");
const v = @import("src").value;

fn makeFail() v.FailInfo {
    return .{};
}

test "int arithmetic with truncating division and signed remainder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const seven: v.KoValue = .{ .int = 7 };
    const two: v.KoValue = .{ .int = 2 };
    const neg_seven: v.KoValue = .{ .int = -7 };
    try std.testing.expectEqual(@as(i64, 3), (try v.divValues(alloc, &hc, &fail, 1, seven, two)).int);
    try std.testing.expectEqual(@as(i64, -3), (try v.divValues(alloc, &hc, &fail, 1, neg_seven, two)).int);
    try std.testing.expectEqual(@as(i64, -1), (try v.remValues(alloc, &hc, &fail, 1, neg_seven, two)).int);
    try std.testing.expectEqual(@as(i64, 1), (try v.remValues(alloc, &hc, &fail, 1, seven, .{ .int = -2 })).int);
    try std.testing.expectEqual(@as(i64, 9), (try v.addValues(alloc, &hc, &fail, 1, seven, two)).int);
    try std.testing.expectEqual(@as(i64, 14), (try v.mulValues(alloc, &hc, &fail, 1, seven, two)).int);
}

test "int overflow and divide by zero are runtime errors with names" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const maxv: v.KoValue = .{ .int = std.math.maxInt(i64) };
    const one: v.KoValue = .{ .int = 1 };
    try std.testing.expectError(error.KoRuntime, v.addValues(alloc, &hc, &fail, 1, maxv, one));
    try std.testing.expectEqualStrings("OverflowError", fail.type_name);
    try std.testing.expectError(error.KoRuntime, v.divValues(alloc, &hc, &fail, 1, one, .{ .int = 0 }));
    try std.testing.expectEqualStrings("DivideByZeroError", fail.type_name);
}

test "strict typing rejects int/freal mixing and freal remainder" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const i: v.KoValue = .{ .int = 1 };
    const f: v.KoValue = .{ .freal = 1.5 };
    try std.testing.expectError(error.KoRuntime, v.addValues(alloc, &hc, &fail, 1, i, f));
    try std.testing.expectEqualStrings("TypeError", fail.type_name);
    try std.testing.expectError(error.KoRuntime, v.remValues(alloc, &hc, &fail, 1, f, f));
    try std.testing.expectEqualStrings("TypeError", fail.type_name);
    const half = try v.divValues(alloc, &hc, &fail, 1, .{ .freal = 7.0 }, .{ .freal = 2.0 });
    try std.testing.expectEqual(@as(f64, 3.5), half.freal);
}

test "string concat, ordering and byte overflow checks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const a: v.KoValue = .{ .string = "Phong" };
    const b: v.KoValue = .{ .string = "!" };
    const joined = try v.addValues(alloc, &hc, &fail, 1, a, b);
    try std.testing.expectEqualStrings("Phong!", joined.string);
    try std.testing.expect(try v.lessThan(&fail, 1, a, .{ .string = "Q" }));
    const x: v.KoValue = .{ .byte = 200 };
    const y: v.KoValue = .{ .byte = 100 };
    try std.testing.expectError(error.KoRuntime, v.addValues(alloc, &hc, &fail, 1, x, y));
    try std.testing.expectEqualStrings("OverflowError", fail.type_name);
}

test "list equality, concat and slice view sharing" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const l1 = try v.makeList(alloc, &hc, .tuple, &.{ .{ .int = 1 }, .{ .int = 2 } });
    const elems = [_]v.KoValue{ .{ .int = 1 }, .{ .int = 2 } };
    const l1b = try v.makeList(alloc, &hc, .list, &elems);
    try std.testing.expect(try v.equalsValues(alloc, &hc, &fail, 1, l1, l1b));
    const joined = try v.addValues(alloc, &hc, &fail, 1, l1, l1b);
    try std.testing.expectEqual(@as(usize, 4), joined.list.len());
    const slice = try v.makeSlice(alloc, &fail, 1, l1, 0, 1, null);
    try std.testing.expectEqual(@as(usize, 1), slice.list.len());
    slice.list.cellAt(0).value = .{ .int = 99 };
    try std.testing.expectEqual(@as(i64, 99), l1.list.cellAt(0).value.int);
}

test "dict equality ignores insertion order and missing key is KeyError" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const d1 = try v.makeDict(alloc, &hc, &fail, 1, &.{ .{ .int = 1 }, .{ .int = 2 } }, &.{ .{ .string = "a" }, .{ .string = "b" } });
    const d2 = try v.makeDict(alloc, &hc, &fail, 1, &.{ .{ .int = 2 }, .{ .int = 1 } }, &.{ .{ .string = "b" }, .{ .string = "a" } });
    try std.testing.expect(try v.equalsValues(alloc, &hc, &fail, 1, d1, d2));
    try std.testing.expectError(error.KoRuntime, v.indexRead(alloc, &hc, &fail, 1, d1, .{ .int = 9 }));
    try std.testing.expectEqualStrings("KeyError", fail.type_name);
    const got = try v.indexRead(alloc, &hc, &fail, 1, d1, .{ .int = 2 });
    try std.testing.expectEqualStrings("b", got.string);
}

test "bytes conversion sizes and range errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var hc: u64 = 0;
    var fail = makeFail();
    const buf = try v.convertValue(alloc, &hc, &fail, 1, .{ .int = 4 }, "bytes", false);
    try std.testing.expectEqual(@as(usize, 4), buf.bytes.len);
    try std.testing.expectError(error.KoRuntime, v.convertValue(alloc, &hc, &fail, 1, .{ .int = -1 }, "bytes", false));
    try std.testing.expectEqualStrings("RangeError", fail.type_name);
    const from_str = try v.convertValue(alloc, &hc, &fail, 1, .{ .string = "AB" }, "bytes", false);
    try std.testing.expectEqual(@as(usize, 2), from_str.bytes.len);
    const byte_v = try v.convertValue(alloc, &hc, &fail, 1, .{ .string = "A" }, "byte", false);
    try std.testing.expectEqual(@as(u8, 65), byte_v.byte);
}

test "truthiness table" {
    var fail = makeFail();
    try std.testing.expect(!try v.toBool(&fail, 1, .{ .int = 0 }));
    try std.testing.expect(try v.toBool(&fail, 1, .{ .int = -3 }));
    try std.testing.expect(!try v.toBool(&fail, 1, .{ .string = "" }));
    try std.testing.expect(!try v.toBool(&fail, 1, .none));
    try std.testing.expect(!try v.toBool(&fail, 1, .null_val));
}
