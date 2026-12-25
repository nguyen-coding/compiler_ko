//! Minimal IR module used by the lowering/verify/pass pipeline stage.
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const ssa = @import("ssa.zig");
const cfg = @import("cfg.zig");

pub const Instr = struct {
    op: []const u8,
    text: []const u8 = "",
    line: u32 = 0,
    stmt: ?*ast.Stmt = null,
    expr: ?*ast.Expr = null,
};

pub const Module = struct {
    name: []const u8 = "ko_program",
    instrs: std.ArrayList(Instr) = .empty,
    optimized_loops: usize = 0,
    ssa_seqs: ssa.SeqMap = undefined,
    cfgs: []cfg.FuncCfg = &.{},

    pub fn add(self: *Module, alloc: std.mem.Allocator, op: []const u8, text: []const u8, line: u32) void {
        self.instrs.append(alloc, .{ .op = op, .text = text, .line = line }) catch {};
    }

    pub fn dump(self: *const Module, writer: *std.Io.Writer) !void {
        try writer.print("module {s} ({d} instrs, {d} optimized loops)\n", .{ self.name, self.instrs.items.len, self.optimized_loops });
        for (self.instrs.items) |ins| {
            try writer.print("  {s} {s} ; line {d}\n", .{ ins.op, ins.text, ins.line });
        }
    }
};
