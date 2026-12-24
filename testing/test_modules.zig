//! Module management tests (local list, validation, unreachable store).
const std = @import("std");
const builtin = @import("builtin");
const src = @import("src");

fn koExe() []const u8 {
    return if (builtin.os.tag == .windows) "zig-out/bin/ko.exe" else "zig-out/bin/ko";
}

test "module name validation" {
    try std.testing.expect(src.installer.validModuleName("cloud"));
    try std.testing.expect(src.installer.validModuleName("my-lib_1"));
    try std.testing.expect(!src.installer.validModuleName(""));
    try std.testing.expect(!src.installer.validModuleName("bad/name"));
    try std.testing.expect(!src.installer.validModuleName("bad.name"));
}

test "module list works offline and invalid install name fails fast" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;
    var env_map = try std.process.Environ.createMap(.{ .block = std.process.Environ.Block.global }, alloc);
    defer env_map.deinit();
    const list = try std.process.run(alloc, io, .{
        .argv = &.{ koExe(), "module", "list" },
        .environ_map = &env_map,
    });
    try std.testing.expect(switch (list.term) {
        .exited => |c| c == 0,
        else => false,
    });
    const bad = try std.process.run(alloc, io, .{
        .argv = &.{ koExe(), "module", "install", "bad/name" },
        .environ_map = &env_map,
    });
    try std.testing.expect(switch (bad.term) {
        .exited => |c| c == 1,
        else => false,
    });
    try std.testing.expect(std.mem.indexOf(u8, bad.stderr, "InvalidLibraryName") != null);
}

test "module search against unreachable store fails with exit 1" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const io = std.testing.io;
    var env_map = try std.process.Environ.createMap(.{ .block = std.process.Environ.Block.global }, alloc);
    defer env_map.deinit();
    try env_map.put("KO_MODULE_STORE_URL", "http://127.0.0.1:9");
    const res = try std.process.run(alloc, io, .{
        .argv = &.{ koExe(), "module", "search", "cloud" },
        .environ_map = &env_map,
    });
    try std.testing.expect(switch (res.term) {
        .exited => |c| c == 1,
        else => false,
    });
    try std.testing.expect(std.mem.indexOf(u8, res.stderr, "NetworkError") != null);
}
