//! Source text holder and line/column helpers shared by all tiers.
const std = @import("std");

pub const Source = struct {
    name: []const u8,
    text: []const u8,
};

pub fn lineText(text: []const u8, line_1based: u32) []const u8 {
    if (line_1based == 0) return "";
    var cur: u32 = 1;
    var start: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (cur == line_1based and start == i and i > 0 and text[i - 1] == '\n') start = i;
        if (text[i] == '\n') {
            if (cur == line_1based) return text[start..i];
            cur += 1;
            start = i + 1;
            if (cur == line_1based and i + 1 >= text.len) return "";
        }
    }
    if (line_1based == cur) return text[start..];
    return "";
}

pub const LineCol = struct { line: u32, col: u32 };

pub fn lineColAt(text: []const u8, offset: u32) LineCol {
    var line: u32 = 1;
    var col: u32 = 1;
    var i: usize = 0;
    const target: usize = offset;
    while (i < text.len and i < target) : (i += 1) {
        if (text[i] == '\n') {
            line += 1;
            col = 1;
        } else {
            col += 1;
        }
    }
    return .{ .line = line, .col = col };
}
