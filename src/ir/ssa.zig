//! Expression-level SSA lowering: each expression tree is linearized
//! into a sequence of three-address instructions with single-assignment
//! temporaries. Control flow inside expressions arrives only through
//! && / %% (short-circuit), lowered to logic instructions whose right
//! operand stays anchored on the source node so backends evaluate it
//! conditionally; the backend consumes SSA sequences for the
//! operator/literal/load/index/slice/len/convert/logic subset.
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");

pub const Op = enum {
    const_int,
    const_freal,
    const_bool,
    const_string,
    const_none,
    const_null,
    load_var,
    neg,
    binary,
    index,
    dict_index,
    slice,
    len,
    convert,
    logic,
    ext,
};

pub const Instr = struct {
    op: Op,
    dst: u32,
    lhs: u32 = 0,
    rhs: u32 = 0,
    extra: u32 = 0,
    int_val: i64 = 0,
    freal_val: f64 = 0,
    bool_val: bool = false,
    str_val: []const u8 = "",
    name: []const u8 = "",
    expr: ?*ast.Expr = null,
    base_expr: ?*ast.Expr = null,
    line: u32 = 1,
};

pub const Seq = struct {
    instrs: []Instr,
    result: u32,
};

pub const SeqMap = std.AutoHashMap(*ast.Expr, Seq);

const Builder = struct {
    alloc: std.mem.Allocator,
    world: *tc.World,
    seqs: *SeqMap,
    generics: *const std.StringHashMap(void),
    instrs: std.ArrayList(Instr) = .empty,
    next_id: u32 = 0,

    fn newId(self: *Builder) u32 {
        self.next_id += 1;
        return self.next_id;
    }

    fn emit(self: *Builder, ins: Instr) u32 {
        self.instrs.append(self.alloc, ins) catch {};
        return ins.dst;
    }

    fn store(self: *Builder, expr: *ast.Expr, result: u32, start_len: usize) void {
        const slice = self.alloc.dupe(Instr, self.instrs.items[start_len..]) catch return;
        self.seqs.put(expr, .{ .instrs = slice, .result = result }) catch {};
    }

    fn process(self: *Builder, expr: *ast.Expr) u32 {
        const start_len = self.instrs.items.len;
        const result = self.processInner(expr);
        self.store(expr, result, start_len);
        return result;
    }

    fn processInner(self: *Builder, expr: *ast.Expr) u32 {
        switch (expr.kind) {
            .int_lit => return self.emit(.{ .op = .const_int, .dst = self.newId(), .int_val = expr.int_val, .line = expr.line }),
            .freal_lit => return self.emit(.{ .op = .const_freal, .dst = self.newId(), .freal_val = expr.freal_val, .line = expr.line }),
            .bool_lit => return self.emit(.{ .op = .const_bool, .dst = self.newId(), .bool_val = expr.bool_val, .line = expr.line }),
            .string_lit => return self.emit(.{ .op = .const_string, .dst = self.newId(), .str_val = expr.str_val, .line = expr.line }),
            .none_lit => return self.emit(.{ .op = .const_none, .dst = self.newId(), .line = expr.line }),
            .null_lit => return self.emit(.{ .op = .const_null, .dst = self.newId(), .line = expr.line }),
            .ident => return self.emit(.{ .op = .load_var, .dst = self.newId(), .name = expr.name, .line = expr.line }),
            .unary_neg => {
                const a = self.process(expr.lhs.?);
                return self.emit(.{ .op = .neg, .dst = self.newId(), .lhs = a, .line = expr.line });
            },
            .binary => {
                if (std.mem.eql(u8, expr.name, "&&") or std.mem.eql(u8, expr.name, "%%")) {
                    // Short-circuit: only the left operand is lowered into
                    // this sequence. The right operand stays anchored on
                    // the node (expr) and backends evaluate it conditionally.
                    const a = self.process(expr.lhs.?);
                    return self.emit(.{ .op = .logic, .dst = self.newId(), .lhs = a, .name = expr.name, .expr = expr, .line = expr.line });
                }
                const a = self.process(expr.lhs.?);
                const b = self.process(expr.rhs.?);
                return self.emit(.{ .op = .binary, .dst = self.newId(), .lhs = a, .rhs = b, .name = expr.name, .line = expr.line });
            },
            .index, .dict_index => {
                const a = self.process(expr.lhs.?);
                const b = self.process(expr.rhs.?);
                return self.emit(.{ .op = if (expr.kind == .index) .index else .dict_index, .dst = self.newId(), .lhs = a, .rhs = b, .line = expr.line });
            },
            .slice => {
                // Lvalue bases (ident/member/index) are not lowered into
                // temps: the emitter resolves them through lvalueValue so
                // the view shares the original backing cells (LIST.md),
                // instead of sharing with a cloned copy from readVar.
                const lvalue_base = switch (expr.lhs.?.kind) {
                    .ident, .member, .index, .dict_index => true,
                    else => false,
                };
                const base_id: u32 = if (lvalue_base) 0 else self.process(expr.lhs.?);
                var parts: [3]u32 = .{ 0, 0, 0 };
                for (0..3) |i| {
                    if (i < expr.args.len and expr.args[i].kind != .null_lit) {
                        parts[i] = self.process(expr.args[i]);
                    }
                }
                return self.emit(.{ .op = .slice, .dst = self.newId(), .lhs = base_id, .rhs = parts[0], .extra = parts[1] | (parts[2] << 16), .base_expr = if (lvalue_base) expr.lhs.? else null, .line = expr.line });
            },
            .len_op => {
                const a = self.process(expr.lhs.?);
                return self.emit(.{ .op = .len, .dst = self.newId(), .lhs = a, .line = expr.line });
            },
            .convert => {
                if (self.generics.contains(expr.name)) {
                    return self.emit(.{ .op = .ext, .dst = self.newId(), .expr = expr, .line = expr.line });
                }
                const a = self.process(expr.lhs.?);
                return self.emit(.{ .op = .convert, .dst = self.newId(), .lhs = a, .name = expr.name, .line = expr.line });
            },
            else => return self.emit(.{ .op = .ext, .dst = self.newId(), .expr = expr, .line = expr.line }),
        }
    }
};

/// Lower one expression tree into the shared sequence map (idempotent
/// per node: existing entries are reused by the caller via the map).
pub fn lowerExprInto(world: *tc.World, seqs: *SeqMap, expr: *ast.Expr, generics: *const std.StringHashMap(void)) void {
    if (seqs.contains(expr)) return;
    var builder = Builder{ .alloc = world.alloc, .world = world, .seqs = seqs, .generics = generics };
    _ = builder.process(expr);
}
