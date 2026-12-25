//! IR verification: every instruction must carry a known opcode.
const std = @import("std");
const ir = @import("ir.zig");

const known_ops = [_][]const u8{
    "import", "func_decl", "class_decl", "var_decl", "instance_decl", "expr_stmt",
    "now_assign", "print", "printf", "input", "memory_dete", "return", "branch",
    "for_loop", "while_loop", "catch_handler", "replace_assign",
};

pub fn verify(module: *const ir.Module) bool {
    for (module.instrs.items) |ins| {
        var ok = false;
        for (known_ops) |op| {
            if (std.mem.eql(u8, ins.op, op)) {
                ok = true;
                break;
            }
        }
        if (!ok) return false;
    }
    for (module.cfgs) |c| {
        for (c.blocks) |blk| {
            for (blk.succs.items) |s| {
                if (s >= c.blocks.len) return false;
                var found = false;
                for (c.blocks[s].preds.items) |p| {
                    if (p == blk.id) {
                        found = true;
                        break;
                    }
                }
                if (!found) return false;
            }
        }
    }
    return true;
}
