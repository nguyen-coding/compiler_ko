//! Standalone artifact footer (detail STANDALONE.md):
//! [native binary][source payload][u64 LE payload length][u64 LE magic]
const std = @import("std");

pub const footer_magic: u64 = 0x4B4F5F5341414E44;
pub const footer_size: usize = 16;

pub const Footer = struct {
    source: []u8,
};

pub const FooterError = error{ CorruptFooter, IoFailed };

pub fn appendFooter(io: std.Io, exe_path: []const u8, source: []const u8) FooterError!void {
    var file = std.Io.Dir.cwd().openFile(io, exe_path, .{ .mode = .read_write }) catch return error.IoFailed;
    defer file.close(io);
    const len = file.length(io) catch return error.IoFailed;
    file.writePositionalAll(io, source, len) catch return error.IoFailed;
    var tail: [16]u8 = undefined;
    std.mem.writeInt(u64, tail[0..8], @intCast(source.len), .little);
    std.mem.writeInt(u64, tail[8..16], footer_magic, .little);
    file.writePositionalAll(io, &tail, len + source.len) catch return error.IoFailed;
}

/// Returns null when the executable carries no footer. Returns
/// error.CorruptFooter when the magic is present but the payload
/// length is zero or larger than the file.
pub fn readFooter(alloc: std.mem.Allocator, io: std.Io, exe_path: []const u8) FooterError!?Footer {
    const data = std.Io.Dir.cwd().readFileAlloc(io, exe_path, alloc, .limited(512 * 1024 * 1024)) catch return error.IoFailed;
    if (data.len < footer_size) return null;
    const magic = std.mem.readInt(u64, data[data.len - 8 ..][0..8], .little);
    if (magic != footer_magic) return null;
    const payload_len = std.mem.readInt(u64, data[data.len - 16 ..][0..8], .little);
    if (payload_len == 0 or payload_len > data.len - footer_size) return error.CorruptFooter;
    const start = data.len - footer_size - @as(usize, @intCast(payload_len));
    return Footer{ .source = data[start .. data.len - footer_size] };
}
