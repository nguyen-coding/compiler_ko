//! Process environment access that works on both Windows and POSIX.
//!
//! Zig 0.17 split Environ.Block: Windows uses GlobalBlock{ .global }
//! (reads the PEB), while POSIX uses PosixBlock{ .slice } built from the
//! libc `environ` array. `Block.global` therefore does not compile on
//! Linux. globalMap hides that comptime branch in one place.
const std = @import("std");
const builtin = @import("builtin");

pub fn globalMap(alloc: std.mem.Allocator) std.process.Environ.CreateMapError!std.process.Environ.Map {
    if (comptime std.process.Environ.Block == std.process.Environ.GlobalBlock) {
        return std.process.Environ.createMap(.{ .block = .global }, alloc);
    }
    if (comptime builtin.os.tag == .wasi or builtin.os.tag == .emscripten) {
        // WASI/emscripten with libc: environ comes from std.c.
        const c_env = std.c.environ;
        var count: usize = 0;
        while (c_env[count] != null) count += 1;
        const slice: [:null]const ?[*:0]const u8 = @ptrCast(c_env[0..count :null]);
        return std.process.Environ.createMap(.{ .block = .{ .slice = slice } }, alloc);
    }
    // POSIX (linux, macos, BSDs): read the libc environ array.
    const c_env = std.c.environ;
    var count: usize = 0;
    while (c_env[count] != null) count += 1;
    const slice: [:null]const ?[*:0]const u8 = @ptrCast(c_env[0..count :null]);
    return std.process.Environ.createMap(.{ .block = .{ .slice = slice } }, alloc);
}
