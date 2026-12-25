//! AArch64 KO-ABI native emitter (vertical slice).
//!
//! Lowers a supported subset of the SSA stream to AArch64 assembly
//! (AAPCS64: x0-x7 arguments, x29 frame pointer, x30 link register)
//! calling the same embedded C shim as the x86_64 emitter through
//! KoValueC pointers. Cross-compiles with
//! `zig cc -target aarch64-linux-musl -static`; execution requires an
//! aarch64 host or qemu-user. Unsupported constructs fail loudly.
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const ssa = @import("../ir/ssa.zig");
const diag_mod = @import("../diagnostics.zig");
const koabi_x86 = @import("emit_koabi_x86_64.zig");
const env_mod = @import("../core/env.zig");

pub const BuildResult = struct {
    exe_path: []const u8,
    cache_dir: []const u8,
};

const ValType = enum { int_t, freal_t, booling_t, string_t, bytes_t };

fn typeOfName(name: []const u8) ?ValType {
    if (std.mem.eql(u8, name, "int")) return .int_t;
    if (std.mem.eql(u8, name, "freal")) return .freal_t;
    if (std.mem.eql(u8, name, "booling")) return .booling_t;
    if (std.mem.eql(u8, name, "string")) return .string_t;
    if (std.mem.eql(u8, name, "bytes")) return .bytes_t;
    return null;
}

const Emitter = struct {
    alloc: std.mem.Allocator,
    holder: *diag_mod.Holder,
    source_name: []const u8,
    seqs: *ssa.SeqMap,
    vars: std.StringHashMap(usize),
    var_types: std.StringHashMap(ValType),
    loop_slots: std.AutoHashMap(*ast.Stmt, [2]usize),
    var_count: usize = 0,
    max_dst: u32 = 0,
    locals_bytes: usize = 0,
    str_counter: usize = 0,
    label_counter: usize = 0,

    fn unsupported(self: *Emitter, reason: []const u8, line: u32) diag_mod.CompileError {
        const msg = std.fmt.allocPrint(self.alloc, "unsupported construct for KO-ABI aarch64 emitter: {s}", .{reason}) catch "unsupported construct for KO-ABI aarch64 emitter";
        return self.holder.set("BuildFailed", "E2007", msg, line, 1, self.source_name);
    }

    fn slotOff(self: *Emitter, index: usize) usize {
        return self.locals_bytes - index * 8;
    }

    fn tempSlot(self: *Emitter, dst: u32) usize {
        return self.var_count + (@as(usize, dst) - 1) * 2;
    }

    fn appendFmt(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) diag_mod.CompileError!void {
        const text = std.fmt.allocPrint(alloc, fmt, args) catch return error.KoCompile;
        buf.appendSlice(alloc, text) catch return error.KoCompile;
    }

    fn appendConstInt(self: *Emitter, buf: *std.ArrayList(u8), reg: []const u8, value: u64) diag_mod.CompileError!void {
        try appendFmt(buf, self.alloc, " movz {s}, #{d}\n", .{ reg, value & 0xFFFF });
        try appendFmt(buf, self.alloc, " movk {s}, #{d}, lsl #16\n", .{ reg, (value >> 16) & 0xFFFF });
        try appendFmt(buf, self.alloc, " movk {s}, #{d}, lsl #32\n", .{ reg, (value >> 32) & 0xFFFF });
        try appendFmt(buf, self.alloc, " movk {s}, #{d}, lsl #48\n", .{ reg, (value >> 48) & 0xFFFF });
    }
};

fn unescapeRaw(alloc: std.mem.Allocator, raw: []const u8) []u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (c != '\\') {
            out.append(alloc, c) catch return out.items;
            i += 1;
            continue;
        }
        i += 1;
        if (i >= raw.len) break;
        const e = raw[i];
        i += 1;
        switch (e) {
            'n' => out.append(alloc, '\n') catch return out.items,
            't' => out.append(alloc, '\t') catch return out.items,
            'r' => out.append(alloc, '\r') catch return out.items,
            '\\' => out.append(alloc, '\\') catch return out.items,
            '"' => out.append(alloc, '"') catch return out.items,
            '\'' => out.append(alloc, '\'') catch return out.items,
            '{' => out.append(alloc, '{') catch return out.items,
            '}' => out.append(alloc, '}') catch return out.items,
            '0' => out.append(alloc, 0) catch return out.items,
            'u' => {
                if (i < raw.len and raw[i] == '{') {
                    i += 1;
                    var cp: u32 = 0;
                    while (i < raw.len and raw[i] != '}') {
                        const d = raw[i];
                        const digit: u32 = if (d >= '0' and d <= '9') d - '0' else if (d >= 'a' and d <= 'f') d - 'a' + 10 else if (d >= 'A' and d <= 'F') d - 'A' + 10 else 0;
                        cp = cp * 16 + digit;
                        i += 1;
                    }
                    if (i < raw.len) i += 1;
                    var enc: [4]u8 = undefined;
                    const n = std.unicode.utf8Encode(@intCast(cp), &enc) catch 0;
                    out.appendSlice(alloc, enc[0..n]) catch return out.items;
                } else {
                    out.append(alloc, '\\') catch return out.items;
                    out.append(alloc, 'u') catch return out.items;
                }
            },
            else => out.append(alloc, e) catch return out.items,
        }
    }
    return out.toOwnedSlice(alloc) catch return out.items;
}

fn asmEscape(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, bytes: []const u8) void {
    for (bytes) |b| {
        switch (b) {
            '\n' => buf.appendSlice(alloc, "\n") catch {},
            '\t' => buf.appendSlice(alloc, "\t") catch {},
            '\r' => buf.appendSlice(alloc, "\r") catch {},
            '\\' => buf.appendSlice(alloc, "\\") catch {},
            '"' => buf.appendSlice(alloc, "\"") catch {},
            0x20...0x21, 0x23...0x5B, 0x5D...0x7E => buf.append(alloc, b) catch {},
            else => {
                const esc = std.fmt.allocPrint(alloc, "\\{o:0>3}", .{b}) catch continue;
                buf.appendSlice(alloc, esc) catch {};
            },
        }
    }
}

fn isComparisonOp(name: []const u8) bool {
    return std.mem.eql(u8, name, "<") or std.mem.eql(u8, name, ">") or std.mem.eql(u8, name, "<=") or std.mem.eql(u8, name, ">=") or std.mem.eql(u8, name, "==") or std.mem.eql(u8, name, "!=");
}

fn inferSeqTypes(em: *Emitter, seq: ssa.Seq) diag_mod.CompileError!std.AutoHashMap(u32, ValType) {
    var types = std.AutoHashMap(u32, ValType).init(em.alloc);
    for (seq.instrs) |ins| {
        const t: ValType = switch (ins.op) {
            .const_int => .int_t,
            .const_freal => .freal_t,
            .const_bool => .booling_t,
            .const_string => .string_t,
            .load_var => blk: {
                const vt = em.var_types.get(ins.name) orelse return em.unsupported("load of undeclared variable", ins.line);
                break :blk vt;
            },
            .neg => blk: {
                const lt = types.get(ins.lhs) orelse return em.unsupported("neg of unknown temp", ins.line);
                if (lt != .int_t and lt != .freal_t) return em.unsupported("negation of this type is outside the aarch64 subset", ins.line);
                break :blk lt;
            },
            .binary => blk: {
                const lt = types.get(ins.lhs) orelse return em.unsupported("binary with unknown left temp", ins.line);
                const rt = types.get(ins.rhs) orelse return em.unsupported("binary with unknown right temp", ins.line);
                if (lt != rt) return em.unsupported("mixed-type binary operands are outside the aarch64 subset", ins.line);
                if (lt == .string_t and !std.mem.eql(u8, ins.name, "+") and !isComparisonOp(ins.name)) return em.unsupported("operator on string outside aarch64 subset", ins.line);
                if (lt == .bytes_t and !std.mem.eql(u8, ins.name, "+") and !std.mem.eql(u8, ins.name, "==") and !std.mem.eql(u8, ins.name, "!=")) return em.unsupported("operator on bytes outside aarch64 subset", ins.line);
                if (isComparisonOp(ins.name)) {
                    if (lt == .booling_t and !std.mem.eql(u8, ins.name, "==") and !std.mem.eql(u8, ins.name, "!=")) return em.unsupported("ordering comparison on booling is outside the aarch64 subset", ins.line);
                    break :blk .booling_t;
                }
                if (lt == .booling_t) return em.unsupported("arithmetic on booling is outside the aarch64 subset", ins.line);
                if (std.mem.eql(u8, ins.name, "%") and lt == .freal_t) return em.unsupported("freal remainder is a runtime TypeError, outside the aarch64 subset", ins.line);
                const ok = std.mem.eql(u8, ins.name, "+") or std.mem.eql(u8, ins.name, "-") or std.mem.eql(u8, ins.name, "*") or std.mem.eql(u8, ins.name, "/") or std.mem.eql(u8, ins.name, "%");
                if (!ok) return em.unsupported("binary operator outside aarch64 subset", ins.line);
                break :blk lt;
            },
            .convert => blk: {
                const st = types.get(ins.lhs) orelse return em.unsupported("convert of unknown temp", ins.line);
                if (std.mem.eql(u8, ins.name, "int")) {
                    if (st == .booling_t) return em.unsupported("booling to int conversion is outside the aarch64 subset", ins.line);
                    break :blk .int_t;
                }
                if (std.mem.eql(u8, ins.name, "freal")) {
                    if (st == .booling_t) return em.unsupported("booling to freal conversion is outside the aarch64 subset", ins.line);
                    break :blk .freal_t;
                }
                if (std.mem.eql(u8, ins.name, "string")) {
                    if (st != .string_t) return em.unsupported("non-string to string conversion is outside the aarch64 subset", ins.line);
                    break :blk .string_t;
                }
                if (std.mem.eql(u8, ins.name, "bytes")) {
                    if (st != .string_t and st != .bytes_t) return em.unsupported("conversion to bytes outside the aarch64 subset", ins.line);
                    break :blk .bytes_t;
                }
                if (std.mem.eql(u8, ins.name, "booling")) {
                    if (st != .booling_t) return em.unsupported("non-booling to booling conversion is outside the aarch64 subset", ins.line);
                    break :blk .booling_t;
                }
                return em.unsupported("conversion target outside aarch64 subset", ins.line);
            },
            else => return em.unsupported("expression operator outside aarch64 subset", ins.line),
        };
        types.put(ins.dst, t) catch return error.KoCompile;
    }
    return types;
}

fn validateExprSeq(em: *Emitter, expr: *ast.Expr) diag_mod.CompileError!ssa.Seq {
    const seq = em.seqs.get(expr) orelse return em.unsupported("missing SSA sequence", expr.line);
    for (seq.instrs) |ins| {
        if (ins.dst > em.max_dst) em.max_dst = ins.dst;
    }
    _ = try inferSeqTypes(em, seq);
    return seq;
}

fn emitExpr(em: *Emitter, buf: *std.ArrayList(u8), data: *std.ArrayList(u8), expr: *ast.Expr) diag_mod.CompileError!void {
    const seq = try validateExprSeq(em, expr);
    const types = try inferSeqTypes(em, seq);
    for (seq.instrs) |ins| {
        const dst_off = em.slotOff(em.tempSlot(ins.dst));
        switch (ins.op) {
            .const_int => {
                try em.appendConstInt(buf, "x9", @bitCast(ins.int_val));
                try Emitter.appendFmt(buf, em.alloc, " str x9, [x29, #-{d}]\n", .{dst_off});
            },
            .const_freal => {
                try em.appendConstInt(buf, "x9", @bitCast(ins.freal_val));
                try Emitter.appendFmt(buf, em.alloc, " fmov d0, x9\n str d0, [x29, #-{d}]\n", .{dst_off});
            },
            .const_bool => {
                try Emitter.appendFmt(buf, em.alloc, " mov w9, {d}\n str x9, [x29, #-{d}]\n", .{ @as(u32, if (ins.bool_val) 1 else 0), dst_off });
            },
            .const_string => {
                const bytes = unescapeRaw(em.alloc, ins.str_val);
                const label = std.fmt.allocPrint(em.alloc, "Lstr{d}", .{em.str_counter}) catch return error.KoCompile;
                em.str_counter += 1;
                try Emitter.appendFmt(buf, em.alloc, " adr x0, {s}\n str x0, [x29, #-{d}]\n", .{ label, dst_off });
                try em.appendConstInt(buf, "x1", bytes.len);
                try Emitter.appendFmt(buf, em.alloc, " str x1, [x29, #-{d}]\n", .{em.slotOff(em.tempSlot(ins.dst) + 1)});
                data.appendSlice(em.alloc, label) catch return error.KoCompile;
                data.appendSlice(em.alloc, ": .ascii \"") catch return error.KoCompile;
                asmEscape(data, em.alloc, bytes);
                data.appendSlice(em.alloc, "\"\n") catch return error.KoCompile;
            },
            .load_var => {
                const vi = em.vars.get(ins.name).?;
                const lty = types.get(ins.dst).?;
                try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(vi), dst_off });
                if (lty == .string_t or lty == .bytes_t) {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(vi + 1), em.slotOff(em.tempSlot(ins.dst) + 1) });
                }
            },
            .neg => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                if (types.get(ins.lhs).? == .freal_t) {
                    try Emitter.appendFmt(buf, em.alloc, " ldr d0, [x29, #-{d}]\n fneg d0, d0\n str d0, [x29, #-{d}]\n", .{ loff, dst_off });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n neg x9, x9\n str x9, [x29, #-{d}]\n", .{ loff, dst_off });
                }
            },
            .binary => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                const roff = em.slotOff(em.tempSlot(ins.rhs));
                const lt = types.get(ins.lhs).?;
                if (lt == .string_t or lt == .bytes_t) {
                    if (std.mem.eql(u8, ins.name, "+")) {
                        try Emitter.appendFmt(buf, em.alloc, " sub x0, x29, #{d}\n sub x1, x29, #{d}\n sub x2, x29, #{d}\n bl ko_rt_str_concat\n", .{ loff, roff, dst_off });
                    } else {
                        const cc: []const u8 = blkcmp: {
                            if (std.mem.eql(u8, ins.name, "<")) break :blkcmp "lt";
                            if (std.mem.eql(u8, ins.name, ">")) break :blkcmp "gt";
                            if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp "le";
                            if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp "ge";
                            if (std.mem.eql(u8, ins.name, "==")) break :blkcmp "eq";
                            break :blkcmp "ne";
                        };
                        try Emitter.appendFmt(buf, em.alloc, " sub x0, x29, #{d}\n sub x1, x29, #{d}\n bl ko_rt_str_cmp\n cmp w0, #0\n cset w9, {s}\n str x9, [x29, #-{d}]\n", .{ loff, roff, cc, dst_off });
                    }
                } else if (lt == .freal_t) {
                    if (isComparisonOp(ins.name)) {
                        const cc: []const u8 = blkcmp: {
                            if (std.mem.eql(u8, ins.name, "<")) break :blkcmp "lt";
                            if (std.mem.eql(u8, ins.name, ">")) break :blkcmp "gt";
                            if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp "le";
                            if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp "ge";
                            if (std.mem.eql(u8, ins.name, "==")) break :blkcmp "eq";
                            break :blkcmp "ne";
                        };
                        const nan_val: u32 = if (std.mem.eql(u8, ins.name, "!=")) 1 else 0;
                        try Emitter.appendFmt(buf, em.alloc, " ldr d0, [x29, #-{d}]\n ldr d1, [x29, #-{d}]\n fcmp d0, d1\n cset w9, {s}\n fcmp d0, d0\n cset w10, vs\n cmp w10, #0\n mov w11, {d}\n csel w9, w11, w9, ne\n str x9, [x29, #-{d}]\n", .{ loff, roff, cc, nan_val, dst_off });
                    } else {
                        const mnemonic: []const u8 = blkf: {
                            if (std.mem.eql(u8, ins.name, "+")) break :blkf "fadd";
                            if (std.mem.eql(u8, ins.name, "-")) break :blkf "fsub";
                            if (std.mem.eql(u8, ins.name, "*")) break :blkf "fmul";
                            break :blkf "fdiv";
                        };
                        try Emitter.appendFmt(buf, em.alloc, " ldr d0, [x29, #-{d}]\n ldr d1, [x29, #-{d}]\n {s} d0, d0, d1\n str d0, [x29, #-{d}]\n", .{ loff, roff, mnemonic, dst_off });
                    }
                } else if (isComparisonOp(ins.name)) {
                    const cc: []const u8 = blkcmp2: {
                        if (std.mem.eql(u8, ins.name, "<")) break :blkcmp2 "lt";
                        if (std.mem.eql(u8, ins.name, ">")) break :blkcmp2 "gt";
                        if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp2 "le";
                        if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp2 "ge";
                        if (std.mem.eql(u8, ins.name, "==")) break :blkcmp2 "eq";
                        break :blkcmp2 "ne";
                    };
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n cmp x9, x10\n cset w9, {s}\n str x9, [x29, #-{d}]\n", .{ loff, roff, cc, dst_off });
                } else if (std.mem.eql(u8, ins.name, "+")) {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n add x9, x9, x10\n str x9, [x29, #-{d}]\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "-")) {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n sub x9, x9, x10\n str x9, [x29, #-{d}]\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "*")) {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n mul x9, x9, x10\n str x9, [x29, #-{d}]\n", .{ loff, roff, dst_off });
                } else if (std.mem.eql(u8, ins.name, "/")) {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n cmp x10, #0\n beq Ldiv0\n sdiv x9, x9, x10\n str x9, [x29, #-{d}]\n", .{ loff, roff, dst_off });
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n cmp x10, #0\n beq Ldiv0\n sdiv x11, x9, x10\n msub x9, x11, x10, x9\n str x9, [x29, #-{d}]\n", .{ loff, roff, dst_off });
                }
            },
            .convert => {
                const loff = em.slotOff(em.tempSlot(ins.lhs));
                const st = types.get(ins.lhs).?;
                if (std.mem.eql(u8, ins.name, "freal")) {
                    if (st == .freal_t) {
                        try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ loff, dst_off });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n scvtf d0, x9\n str d0, [x29, #-{d}]\n", .{ loff, dst_off });
                    }
                } else if (std.mem.eql(u8, ins.name, "int")) {
                    if (st == .freal_t) {
                        try Emitter.appendFmt(buf, em.alloc, " ldr d0, [x29, #-{d}]\n fcvtzs x9, d0\n str x9, [x29, #-{d}]\n", .{ loff, dst_off });
                    } else {
                        try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ loff, dst_off });
                    }
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ loff, dst_off });
                    if (st == .string_t or st == .bytes_t) {
                        try Emitter.appendFmt(buf, em.alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(ins.lhs) + 1), em.slotOff(em.tempSlot(ins.dst) + 1) });
                    }
                }
            },
            else => return em.unsupported("expression operator outside aarch64 subset", ins.line),
        }
    }
}

fn collectVars(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => {
                if (!stmt.ir_needs_convert) return em.unsupported("only typed declarations are in the aarch64 subset", stmt.line);
                const ty = typeOfName(stmt.ir_declared_type) orelse return em.unsupported("only int/freal/booling declarations are in the aarch64 subset", stmt.line);
                if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                em.vars.put(stmt.name, em.var_count) catch return error.KoCompile;
                em.var_types.put(stmt.name, ty) catch return error.KoCompile;
                em.var_count += if (ty == .string_t or ty == .bytes_t) @as(usize, 2) else 1;
            },
            .for_stmt => {
                if (em.vars.contains(stmt.loop_var)) return em.unsupported("loop variable shadows an existing variable, outside the aarch64 subset", stmt.line);
                em.vars.put(stmt.loop_var, em.var_count) catch return error.KoCompile;
                em.var_types.put(stmt.loop_var, .int_t) catch return error.KoCompile;
                em.var_count += 1;
                const step_slot = em.var_count;
                em.var_count += 1;
                const end_slot = em.var_count;
                em.var_count += 1;
                em.loop_slots.put(stmt, .{ step_slot, end_slot }) catch return error.KoCompile;
                try collectVars(em, stmt.body);
            },
            .while_stmt => try collectVars(em, stmt.body),
            .if_stmt => {
                for (stmt.branches) |branch| try collectVars(em, branch.body);
            },
            else => {},
        }
    }
}

fn validateStmts(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => {
                const init = stmt.init orelse return em.unsupported("missing initializer", stmt.line);
                const inner = if (init.kind == .convert) (init.lhs orelse return em.unsupported("missing initializer", stmt.line)) else init;
                _ = try validateExprSeq(em, inner);
            },
            .now_stmt => {
                const target = stmt.target orelse return em.unsupported("now without target", stmt.line);
                if (target.kind != .ident or !em.vars.contains(target.name)) return em.unsupported("now target is not a declared variable in the aarch64 subset", stmt.line);
                _ = try validateExprSeq(em, stmt.init.?);
            },
            .printf_stmt => {
                const init = stmt.init orelse return em.unsupported("printf without argument", stmt.line);
                if (init.kind != .string_lit) return em.unsupported("printf requires a string literal template in the aarch64 subset", stmt.line);
                for (stmt.segments) |seg| {
                    if (seg.expr) |se| {
                        if (se.kind != .ident or !em.var_types.contains(se.name)) return em.unsupported("printf interpolation must be a declared int/freal/booling variable in the aarch64 subset", se.line);
                    }
                }
            },
            .return_stmt => {
                if (stmt.init) |e| {
                    const rseq = try validateExprSeq(em, e);
                    const rt2 = (try inferSeqTypes(em, rseq)).get(rseq.result).?;
                    if (rt2 != .int_t) return em.unsupported("return value must be int in the aarch64 subset", stmt.line);
                }
            },
            .if_stmt => {
                for (stmt.branches) |branch| {
                    if (branch.cond) |cond| _ = try validateExprSeq(em, cond);
                    try validateStmts(em, branch.body);
                }
            },
            .while_stmt => {
                _ = try validateExprSeq(em, stmt.init orelse return em.unsupported("while loop without condition", stmt.line));
                try validateStmts(em, stmt.body);
            },
            .for_stmt => {
                const start_seq = try validateExprSeq(em, stmt.start_expr orelse return em.unsupported("for loop without start", stmt.line));
                if ((try inferSeqTypes(em, start_seq)).get(start_seq.result).? != .int_t) return em.unsupported("for loop start must be int in the aarch64 subset", stmt.line);
                if (stmt.step_expr) |se| {
                    const step_seq = try validateExprSeq(em, se);
                    if ((try inferSeqTypes(em, step_seq)).get(step_seq.result).? != .int_t) return em.unsupported("for loop step must be int in the aarch64 subset", stmt.line);
                }
                const end_seq = try validateExprSeq(em, stmt.end_expr orelse return em.unsupported("for loop without end", stmt.line));
                if ((try inferSeqTypes(em, end_seq)).get(end_seq.result).? != .int_t) return em.unsupported("for loop end must be int in the aarch64 subset", stmt.line);
                try validateStmts(em, stmt.body);
            },
            else => return em.unsupported("statement kind outside aarch64 subset", stmt.line),
        }
    }
}

fn kovIndex(em: *Emitter) usize {
    return em.var_count + @as(usize, em.max_dst) * 2;
}

fn emitStmts(em: *Emitter, stmts: []*ast.Stmt, code: *std.ArrayList(u8), data: *std.ArrayList(u8), stopped: *bool) diag_mod.CompileError!void {
    const alloc = em.alloc;
    for (stmts) |stmt| {
        if (stopped.*) return;
        switch (stmt.kind) {
            .var_decl => {
                const init = stmt.init.?;
                const inner = if (init.kind == .convert) init.lhs.? else init;
                try emitExpr(em, code, data, inner);
                const slot = em.vars.get(stmt.name).?;
                const seq = try validateExprSeq(em, inner);
                const src_off = em.slotOff(em.tempSlot(seq.result));
                const declared = em.var_types.get(stmt.name).?;
                const inner_t = (try inferSeqTypes(em, seq)).get(seq.result).?;
                if (inner_t != declared) {
                    if (declared == .freal_t and inner_t == .int_t) {
                        try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n scvtf d0, x9\n str d0, [x29, #-{d}]\n", .{ src_off, em.slotOff(slot) });
                    } else if (declared == .int_t and inner_t == .freal_t) {
                        try Emitter.appendFmt(code, alloc, " ldr d0, [x29, #-{d}]\n fcvtzs x9, d0\n str x9, [x29, #-{d}]\n", .{ src_off, em.slotOff(slot) });
                    } else if (declared == .bytes_t and inner_t == .string_t) {
                        try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ src_off, em.slotOff(slot) });
                        try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(seq.result) + 1), em.slotOff(slot + 1) });
                    } else return em.unsupported("declaration conversion outside aarch64 subset", stmt.line);
                } else {
                    try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ src_off, em.slotOff(slot) });
                    if (declared == .string_t or declared == .bytes_t) {
                        try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(seq.result) + 1), em.slotOff(slot + 1) });
                    }
                }
            },
            .now_stmt => {
                try emitExpr(em, code, data, stmt.init.?);
                const slot = em.vars.get(stmt.target.?.name).?;
                const nseq = try validateExprSeq(em, stmt.init.?);
                const src_off = em.slotOff(em.tempSlot(nseq.result));
                const nt_now = (try inferSeqTypes(em, nseq)).get(nseq.result).?;
                try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ src_off, em.slotOff(slot) });
                if (nt_now == .string_t or nt_now == .bytes_t) {
                    try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(nseq.result) + 1), em.slotOff(slot + 1) });
                }
            },
            .printf_stmt => {
                const kov_idx = kovIndex(em);
                const kov_off = em.slotOff(kov_idx);
                for (stmt.segments) |seg| {
                    if (seg.expr) |se| {
                        const slot = em.vars.get(se.name).?;
                        const vt = em.var_types.get(se.name).?;
                        const tag: u32 = if (vt == .freal_t) 3 else if (vt == .booling_t) 4 else if (vt == .string_t) 6 else if (vt == .bytes_t) 7 else 2;
                        if (vt == .string_t or vt == .bytes_t) {
                            try Emitter.appendFmt(code, alloc, " mov w9, {d}\n str w9, [x29, #-{d}]\n str wzr, [x29, #-{d}]\n ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n sub x0, x29, #{d}\n bl ko_rt_print_value\n", .{ tag, kov_off, kov_off - 4, em.slotOff(slot), kov_off - 8, em.slotOff(slot + 1), kov_off - 16, kov_off });
                        } else if (vt == .freal_t) {
                            try Emitter.appendFmt(code, alloc, " mov w9, {d}\n str w9, [x29, #-{d}]\n str wzr, [x29, #-{d}]\n ldr d0, [x29, #-{d}]\n str d0, [x29, #-{d}]\n str xzr, [x29, #-{d}]\n sub x0, x29, #{d}\n bl ko_rt_print_value\n", .{ tag, kov_off, kov_off - 4, em.slotOff(slot), kov_off - 8, kov_off - 16, kov_off });
                        } else {
                            try Emitter.appendFmt(code, alloc, " mov w9, {d}\n str w9, [x29, #-{d}]\n str wzr, [x29, #-{d}]\n ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n str xzr, [x29, #-{d}]\n sub x0, x29, #{d}\n bl ko_rt_print_value\n", .{ tag, kov_off, kov_off - 4, em.slotOff(slot), kov_off - 8, kov_off - 16, kov_off });
                        }
                    } else {
                        const bytes = unescapeRaw(alloc, seg.text);
                        if (bytes.len == 0) continue;
                        const label = std.fmt.allocPrint(alloc, "Lstr{d}", .{em.str_counter}) catch return error.KoCompile;
                        em.str_counter += 1;
                        try Emitter.appendFmt(code, alloc, " adr x0, {s}\n mov x1, {d}\n bl ko_rt_print_str\n", .{ label, bytes.len });
                        data.appendSlice(alloc, label) catch return error.KoCompile;
                        data.appendSlice(alloc, ": .ascii \"") catch return error.KoCompile;
                        asmEscape(data, alloc, bytes);
                        data.appendSlice(alloc, "\"\n") catch return error.KoCompile;
                    }
                }
            },
            .return_stmt => {
                if (stmt.init) |e| {
                    try emitExpr(em, code, data, e);
                    const rseq = try validateExprSeq(em, e);
                    const src_off = em.slotOff(em.tempSlot(rseq.result));
                    try Emitter.appendFmt(code, alloc, " ldr w0, [x29, #-{d}]\n b Lexit\n", .{src_off});
                } else {
                    try Emitter.appendFmt(code, alloc, " mov w0, #0\n b Lexit\n", .{});
                }
                stopped.* = true;
            },
            .if_stmt => {
                em.label_counter += 1;
                const iid = em.label_counter;
                const end_label = std.fmt.allocPrint(alloc, "Lendif{d}", .{iid}) catch return error.KoCompile;
                for (stmt.branches, 0..) |branch, bi| {
                    if (branch.cond) |cond| {
                        try emitExpr(em, code, data, cond);
                        const cseq = try validateExprSeq(em, cond);
                        const ct = (try inferSeqTypes(em, cseq)).get(cseq.result).?;
                        const next_label = std.fmt.allocPrint(alloc, "Lnext{d}_{d}", .{ iid, bi }) catch return error.KoCompile;
                        if (ct == .freal_t) {
                            try Emitter.appendFmt(code, alloc, " ldr d0, [x29, #-{d}]\n fcmp d0, #0.0\n beq {s}\n", .{ em.slotOff(em.tempSlot(cseq.result)), next_label });
                        } else {
                            try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n cmp x9, #0\n beq {s}\n", .{ em.slotOff(em.tempSlot(cseq.result)), next_label });
                        }
                        var bstopped = false;
                        try emitStmts(em, branch.body, code, data, &bstopped);
                        try Emitter.appendFmt(code, alloc, " b {s}\n{s}:\n", .{ end_label, next_label });
                    } else {
                        var bstopped = false;
                        try emitStmts(em, branch.body, code, data, &bstopped);
                    }
                }
                try Emitter.appendFmt(code, alloc, "{s}:\n", .{end_label});
            },
            .while_stmt => {
                em.label_counter += 1;
                const iid = em.label_counter;
                const head_label = std.fmt.allocPrint(alloc, "Lwhile{d}", .{iid}) catch return error.KoCompile;
                const end_label = std.fmt.allocPrint(alloc, "Lwend{d}", .{iid}) catch return error.KoCompile;
                try Emitter.appendFmt(code, alloc, "{s}:\n", .{head_label});
                try emitExpr(em, code, data, stmt.init.?);
                const wseq = try validateExprSeq(em, stmt.init.?);
                const wt = (try inferSeqTypes(em, wseq)).get(wseq.result).?;
                if (wt == .freal_t) {
                    try Emitter.appendFmt(code, alloc, " ldr d0, [x29, #-{d}]\n fcmp d0, #0.0\n beq {s}\n", .{ em.slotOff(em.tempSlot(wseq.result)), end_label });
                } else {
                    try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n cmp x9, #0\n beq {s}\n", .{ em.slotOff(em.tempSlot(wseq.result)), end_label });
                }
                var bstopped = false;
                try emitStmts(em, stmt.body, code, data, &bstopped);
                try Emitter.appendFmt(code, alloc, " b {s}\n{s}:\n", .{ head_label, end_label });
            },
            .for_stmt => {
                const slots = em.loop_slots.get(stmt).?;
                const step_off = em.slotOff(slots[0]);
                const end_off = em.slotOff(slots[1]);
                const var_off = em.slotOff(em.vars.get(stmt.loop_var).?);
                try emitExpr(em, code, data, stmt.start_expr.?);
                const sseq = try validateExprSeq(em, stmt.start_expr.?);
                try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(sseq.result)), var_off });
                if (stmt.step_expr) |se| {
                    try emitExpr(em, code, data, se);
                    const eseq = try validateExprSeq(em, se);
                    try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(eseq.result)), step_off });
                } else {
                    try Emitter.appendFmt(code, alloc, " mov x9, #1\n str x9, [x29, #-{d}]\n", .{step_off});
                }
                try emitExpr(em, code, data, stmt.end_expr.?);
                const end_seq = try validateExprSeq(em, stmt.end_expr.?);
                try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n str x9, [x29, #-{d}]\n", .{ em.slotOff(em.tempSlot(end_seq.result)), end_off });
                em.label_counter += 1;
                const lid = em.label_counter;
                const loop_label = std.fmt.allocPrint(alloc, "Lloop{d}", .{lid}) catch return error.KoCompile;
                const pos_label = std.fmt.allocPrint(alloc, "Lpos{d}", .{lid}) catch return error.KoCompile;
                const body_label = std.fmt.allocPrint(alloc, "Lbody{d}", .{lid}) catch return error.KoCompile;
                const break_label = std.fmt.allocPrint(alloc, "Lbreak{d}", .{lid}) catch return error.KoCompile;
                try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n cmp x9, #0\n beq Lloopzero\n{s}:\n ldr x9, [x29, #-{d}]\n cmp x9, #0\n b.gt {s}\n ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n cmp x9, x10\n b.lt {s}\n b {s}\n{s}:\n ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n cmp x9, x10\n b.gt {s}\n{s}:\n", .{ step_off, loop_label, step_off, pos_label, var_off, end_off, break_label, body_label, pos_label, var_off, end_off, break_label, body_label });
                var bstopped = false;
                try emitStmts(em, stmt.body, code, data, &bstopped);
                try Emitter.appendFmt(code, alloc, " ldr x9, [x29, #-{d}]\n ldr x10, [x29, #-{d}]\n add x9, x9, x10\n str x9, [x29, #-{d}]\n b {s}\n{s}:\n", .{ var_off, step_off, var_off, loop_label, break_label });
            },
            else => return em.unsupported("statement kind outside aarch64 subset", stmt.line),
        }
    }
}

pub fn emitKoabiAarch64(alloc: std.mem.Allocator, io: std.Io, prog: *ast.Program, world: *tc.World, seqs: *ssa.SeqMap, holder: *diag_mod.Holder, source_name: []const u8) diag_mod.CompileError!BuildResult {
    _ = world;
    var em = Emitter{ .alloc = alloc, .holder = holder, .source_name = source_name, .seqs = seqs, .vars = std.StringHashMap(usize).init(alloc), .var_types = std.StringHashMap(ValType).init(alloc), .loop_slots = std.AutoHashMap(*ast.Stmt, [2]usize).init(alloc) };
    if (prog.imports.len > 0 or prog.funcs.len > 0 or prog.classes.len > 0 or prog.global_catches.len > 0) {
        return em.unsupported("imports/functions/classes/global catches are outside the aarch64 subset", 1);
    }
    const body = prog.effectiveMainBody();
    try collectVars(&em, body);
    try validateStmts(&em, body);
    em.locals_bytes = (em.var_count + @as(usize, em.max_dst) * 2) * 8 + 24;
    const frame_sub = (em.locals_bytes + 15) / 16 * 16 + 8;
    var code: std.ArrayList(u8) = .empty;
    var data: std.ArrayList(u8) = .empty;
    code.appendSlice(alloc, ".text\n.globl main\nmain:\n stp x29, x30, [sp, #-16]!\n mov x29, sp\n") catch return error.KoCompile;
    try Emitter.appendFmt(&code, alloc, " sub sp, sp, #{d}\n", .{frame_sub});
    var stopped = false;
    try emitStmts(&em, body, &code, &data, &stopped);
    code.appendSlice(alloc, " mov w0, #0\nLexit:\n mov sp, x29\n ldp x29, x30, [sp], #16\n ret\nLdiv0:\n bl ko_rt_fail_divzero\n brk #0\nLloopzero:\n bl ko_rt_fail_loopzero\n brk #0\n") catch return error.KoCompile;
    code.appendSlice(alloc, ".section .rodata\n") catch return error.KoCompile;
    code.appendSlice(alloc, data.items) catch return error.KoCompile;
    var hash: u64 = 1469598103934665603;
    const seed_text = "koabi-aarch64-v1";
    for (seed_text) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    for (code.items) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    for (koabi_x86.shim_src) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    const hash_text = std.fmt.allocPrint(alloc, "{x:0>16}", .{hash}) catch return error.KoCompile;
    const cwd = std.process.currentPathAlloc(io, alloc) catch return error.KoCompile;
    const cache_rel = std.fmt.allocPrint(alloc, ".ko_cache/{s}-koabi-aarch64", .{hash_text}) catch return error.KoCompile;
    const cache_abs = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cwd, cache_rel }) catch return error.KoCompile;
    var cache_dir = std.Io.Dir.cwd().createDirPathOpen(io, cache_rel, .{}) catch {
        holder.set("BuildFailed", "E2007", "cannot create aarch64 cache directory", 1, 1, source_name) catch {};
        return error.KoCompile;
    };
    defer cache_dir.close(io);
    {
        var f = cache_dir.createFile(io, "main.s", .{ .truncate = true }) catch return error.KoCompile;
        defer f.close(io);
        var wbuf: [4096]u8 = undefined;
        var w = f.writer(io, &wbuf);
        w.interface.writeAll(code.items) catch return error.KoCompile;
        w.interface.flush() catch return error.KoCompile;
    }
    {
        var f = cache_dir.createFile(io, "ko_shim.c", .{ .truncate = true }) catch return error.KoCompile;
        defer f.close(io);
        var wbuf: [4096]u8 = undefined;
        var w = f.writer(io, &wbuf);
        w.interface.writeAll(koabi_x86.shim_src) catch return error.KoCompile;
        w.interface.flush() catch return error.KoCompile;
    }
    const exe_path = std.fmt.allocPrint(alloc, "{s}/prog", .{cache_abs}) catch return error.KoCompile;
    cache_dir.access(io, "prog", .{}) catch {
        var env_map = env_mod.globalMap(alloc, io) catch {
            holder.set("BuildFailed", "E2007", "cannot read process environment", 1, 1, source_name) catch {};
            return error.KoCompile;
        };
        defer env_map.deinit();
        const main_s = std.fmt.allocPrint(alloc, "{s}/main.s", .{cache_abs}) catch return error.KoCompile;
        const shim_c = std.fmt.allocPrint(alloc, "{s}/ko_shim.c", .{cache_abs}) catch return error.KoCompile;
        const zig_path = env_mod.resolveOnPath(alloc, io, &env_map, "zig");
        const res = std.process.run(alloc, io, .{ .argv = &.{ zig_path, "cc", "-target", "aarch64-linux-musl", "-static", main_s, shim_c, "-o", exe_path }, .environ_map = &env_map }) catch |err| {
            const emsg = std.fmt.allocPrint(alloc, "failed to run zig cc for aarch64 emitter: {t} (zig={s})", .{ err, zig_path }) catch "failed to run zig cc for aarch64 emitter";
            holder.set("BuildFailed", "E2007", emsg, 1, 1, source_name) catch {};
            return error.KoCompile;
        };
        const ok = switch (res.term) {
            .exited => |c| c == 0,
            else => false,
        };
        if (!ok) {
            const excerpt_len = @min(res.stderr.len, 1500);
            const msg = std.fmt.allocPrint(alloc, "AArch64 native build failed: {s}", .{res.stderr[0..excerpt_len]}) catch "AArch64 native build failed";
            holder.set("BuildFailed", "E2007", msg, 1, 1, source_name) catch {};
            return error.KoCompile;
        }
    };
    return .{ .exe_path = exe_path, .cache_dir = cache_abs };
}
