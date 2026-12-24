//! Dominance summary (single-entry inventory form).
const ir = @import("ir.zig");

pub const DominanceInfo = struct {
    entry_dominates_all: bool = true,
};

pub fn analyze(module: *const ir.Module) DominanceInfo {
    _ = module;
    return .{};
}
