//! Process environment access that works on both Windows and POSIX.
//!
//! Zig 0.17 split Environ.Block: Windows uses GlobalBlock{ .global }
//! (reads the PEB), while POSIX uses PosixBlock{ .slice } built from the
//! libc `environ` array. `Block.global` therefore does not compile on
//! Linux.
//!
//! Runtime subtlety: with Zig's own _start on glibc targets,
//! __libc_start_main never runs, so the libc `environ` variable stays
//! empty even though the process was started with a full environment.
//! That silently drops PATH and breaks child-process lookups (e.g.
//! spawning `zig`), which is what CI caught. On Linux we therefore
//! fall back to /proc/self/environ when `environ` is null/empty.
const std = @import("std");
const builtin = @import("builtin");

const CreateMapError = std.process.Environ.CreateMapError;
const Map = std.process.Environ.Map;

fn mapFromCEnviron(alloc: std.mem.Allocator, c_env: [*:null]?[*:0]const u8) ?CreateMapError!Map {
    if (@intFromPtr(c_env) == 0) return null;
    var count: usize = 0;
    while (c_env[count] != null) count += 1;
    if (count == 0) return null;
    const slice: [:null]const ?[*:0]const u8 = c_env[0..count :null];
    return std.process.Environ.createMap(.{ .block = .{ .slice = slice } }, alloc);
}

fn mapFromProcSelfEnviron(alloc: std.mem.Allocator, io: std.Io) !Map {
    const data = std.Io.Dir.openFileAbsolute(io, "/proc/self/environ", .{}) catch return Map.init(alloc);
    defer data.close(io);
    var rbuf: [8192]u8 = undefined;
    var reader = data.reader(io, &rbuf);
    const raw = reader.interface.readAllocAll(alloc, 4 * 1024 * 1024) catch return Map.init(alloc);
    defer alloc.free(raw);
    var growing = std.ArrayList(u8).empty;
    defer growing.deinit(alloc);
    try growing.appendSlice(alloc, raw);
    var entries = std.ArrayList([*:0]const u8).empty;
    defer entries.deinit(alloc);
    var start: usize = 0;
    while (start < growing.items.len) {
        var end = start;
        while (end < growing.items.len and growing.items[end] != 0) end += 1;
        if (end > start) {
            const entry: [*:0]const u8 = @ptrCast(growing.items[start..end].ptr);
            try entries.append(alloc, entry);
        }
        start = end + 1;
    }
    var map = Map.init(alloc);
    errdefer map.deinit();
    try map.putPosixBlock(.{ .slice = entries.items });
    return map;
}

pub fn globalMap(alloc: std.mem.Allocator, io: std.Io) CreateMapError!Map {
    if (comptime std.process.Environ.Block == std.process.Environ.GlobalBlock) {
        return std.process.Environ.createMap(.{ .block = .global }, alloc);
    }
    const c_env: [*:null]?[*:0]const u8 = @ptrCast(std.c.environ);
    if (mapFromCEnviron(alloc, c_env)) |res| return res;
    if (comptime builtin.os.tag == .linux) {
        return mapFromProcSelfEnviron(alloc, io) catch Map.init(alloc);
    }
    // Other POSIX targets without an initialized libc environ: return
    // an empty map rather than failing hard.
    return Map.init(alloc);
}
