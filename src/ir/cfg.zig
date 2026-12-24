//! Basic control-flow summary over the IR inventory.
const std = @import("std");
const ir = @import("ir.zig");

pub const CfgInfo = struct {
    blocks: usize,
    edges: usize,
};

pub fn analyze(module: *const ir.Module) CfgInfo {
    var blocks: usize = 1;
    for (module.instrs.items) |ins| {
        if (std.mem.eql(u8, ins.op, "branch") or std.mem.eql(u8, ins.op, "for_loop") or std.mem.eql(u8, ins.op, "while_loop") or std.mem.eql(u8, ins.op, "catch_handler")) {
            blocks += 1;
        }
    }
    return .{ .blocks = blocks, .edges = blocks };
}
