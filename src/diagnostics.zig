//! Shared diagnostics: spans plus the stderr diagnostic block format
//! (detail STDERR.md). One diagnostic is reported per compile failure
//! in this implementation; the holder carries it across tiers.
const std = @import("std");
const source_mod = @import("core/source.zig");

pub const Diag = struct {
    kind: []const u8 = "SyntaxError",
    code: []const u8 = "E0001",
    message: []const u8 = "",
    line: u32 = 1,
    col: u32 = 1,
    source_name: []const u8 = "",
};

pub const CompileError = error{KoCompile};

pub const Holder = struct {
    diag: ?Diag = null,
    source_text: []const u8 = "",

    pub fn set(self: *Holder, kind: []const u8, code: []const u8, message: []const u8, line: u32, col: u32, source_name: []const u8) CompileError {
        self.diag = .{ .kind = kind, .code = code, .message = message, .line = line, .col = col, .source_name = source_name };
        return error.KoCompile;
    }

    pub fn setSyn(self: *Holder, message: []const u8, line: u32, col: u32, source_name: []const u8) CompileError {
        return self.set("SyntaxError", "E0001", message, line, col, source_name);
    }
};

pub fn formatDiag(writer: *std.Io.Writer, holder: *const Holder) !void {
    const d = holder.diag orelse return;
    try writer.print("{s} [{s}] {s}:{d}:{d}\n", .{ d.kind, d.code, d.source_name, d.line, d.col });
    try writer.print("  = {s}\n", .{d.message});
    const lt = source_mod.lineText(holder.source_text, d.line);
    if (lt.len > 0) {
        try writer.print("  | {s}\n", .{lt});
        try writer.print("  | ", .{});
        var c: u32 = 1;
        while (c < d.col) : (c += 1) try writer.writeAll(" ");
        try writer.writeAll("^\n");
    }
}

pub fn printHolder(io: std.Io, holder: *const Holder) void {
    var buf: [8192]u8 = undefined;
    var w = std.Io.File.stderr().writer(io, &buf);
    formatDiag(&w.interface, holder) catch {};
    w.interface.flush() catch {};
}

pub fn exitCodeForDiag(holder: *const Holder) u8 {
    const d = holder.diag orelse return 2;
    if (std.mem.startsWith(u8, d.code, "E2")) return 1;
    return 2;
}
