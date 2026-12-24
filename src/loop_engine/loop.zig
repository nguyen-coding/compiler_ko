//! Loop optimization pass over IR (inventory form).
const std = @import("std");
const ir = @import("../ir/ir.zig");

pub fn optimize(module: *ir.Module) usize {
    var count: usize = 0;
    for (module.instrs.items) |ins| {
        if (std.mem.eql(u8, ins.op, "for_loop") or std.mem.eql(u8, ins.op, "while_loop")) count += 1;
    }
    module.optimized_loops = count;
    return count;
}
