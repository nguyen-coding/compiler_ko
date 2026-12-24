//! Loop emission hook used by the backend facade.
const ir = @import("../ir/ir.zig");
const loop_mod = @import("loop.zig");

pub fn emitLoops(module: *ir.Module) usize {
    return loop_mod.optimize(module);
}
