//! Pipeline driver: verify -> loop optimization -> verify again.
const std = @import("std");
const ir = @import("ir.zig");
const lowering = @import("lowering.zig");
const verify = @import("verify.zig");
const dominance = @import("dominance.zig");
const loop_engine = @import("../loop_engine/loop.zig");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const diag_mod = @import("../diagnostics.zig");

pub const PipelineError = error{VerifyFailed};

pub fn runPipeline(alloc: std.mem.Allocator, prog: *ast.Program, world: *tc.World, holder: *diag_mod.Holder) PipelineError!ir.Module {
    var module = lowering.lower(alloc, prog, world);
    if (!verify.verify(&module)) {
        holder.set("RuntimeError", "E1015", "IR verification failed", 1, 1, "") catch {};
        return error.VerifyFailed;
    }
    module.cfgs = dominance.buildAll(alloc, prog) catch {
        holder.set("RuntimeError", "E1015", "IR dominance construction failed", 1, 1, "") catch {};
        return error.VerifyFailed;
    };
    _ = loop_engine.optimize(&module);
    if (!verify.verify(&module)) {
        holder.set("RuntimeError", "E1015", "IR verification failed after optimization", 1, 1, "") catch {};
        return error.VerifyFailed;
    }
    return module;
}
