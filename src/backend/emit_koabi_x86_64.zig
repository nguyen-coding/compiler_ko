//! x86_64 KO-ABI native emitter (vertical slice).
//! Lowers a supported subset of the SSA instruction stream directly
//! to x86_64 assembly (Intel syntax) that calls the embedded C runtime
//! shim through the KO-ABI C calling convention: KoValueC is a 24-byte
//! struct passed by pointer, integer arguments follow the MS x64 ABI
//! with 32-byte shadow space and 16-byte stack alignment at calls.
//! Unsupported constructs fail loudly so the caller can fall back (or
//! report in forced mode) instead of silently miscompiling.
const std = @import("std");
const builtin = @import("builtin");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const ssa = @import("../ir/ssa.zig");
const diag_mod = @import("../diagnostics.zig");

pub const BuildResult = struct {
    exe_path: []const u8,
    cache_dir: []const u8,
};

const shim_src =
    "#include <stdio.h>\n" ++
    "#include <stdint.h>\n" ++
    "#include <stdlib.h>\n" ++
    "#ifdef _WIN32\n" ++
    "#include <io.h>\n" ++
    "#include <fcntl.h>\n" ++
    "#endif\n" ++
    "static void ko_rt_binary_stdout(void) { static int done = 0; if (done) return; done = 1;\n" ++
    "#ifdef _WIN32\n" ++
    " _setmode(_fileno(stdout), _O_BINARY); _setmode(_fileno(stderr), _O_BINARY);\n" ++
    "#endif\n" ++
    "}\n" ++
    "typedef struct { uint32_t tag; uint32_t _pad; union { int64_t i64; double f64; const unsigned char* ptr; } as; uint64_t len; } KoValueC;\n" ++
    "int ko_abi_version(void) { return 1; }\n" ++
    "void ko_rt_print_str(const char* p, size_t n) { ko_rt_binary_stdout(); if (n) fwrite(p, 1, n, stdout); }\n" ++
    "int ko_rt_print_value(const KoValueC* v) { ko_rt_binary_stdout(); if (!v) return 18; if (v->tag == 2) { printf(\"%lld\", (long long)v->as.i64); return 0; } if (v->tag == 4) { printf(v->as.i64 ? \"True\" : \"False\"); return 0; } if (v->tag == 6 || v->tag == 7) { if (v->len) fwrite(v->as.ptr, 1, (size_t)v->len, stdout); return 0; } return 1; }\n" ++
    "int ko_rt_add(KoValueC* out, const KoValueC* a, const KoValueC* b) { if (!out || !a || !b) return 18; if (a->tag != 2 || b->tag != 2) return 1; __int128 r = (__int128)a->as.i64 + (__int128)b->as.i64; if (r > INT64_MAX || r < INT64_MIN) return 8; out->tag = 2; out->_pad = 0; out->as.i64 = (int64_t)r; out->len = 0; return 0; }\n" ++
    "void ko_rt_fail_divzero(void) { ko_rt_binary_stdout(); fflush(stdout); fprintf(stderr, \"DivideByZeroError: division by zero\\n\"); exit(3); }\n";

const Emitter = struct {
    alloc: std.mem.Allocator,
    holder: *diag_mod.Holder,
    source_name: []const u8,
    seqs: *ssa.SeqMap,
    vars: std.StringHashMap(usize),
    var_types: std.StringHashMap([]const u8),
    label_counter: usize = 0,
    var_count: usize = 0,
    max_dst: u32 = 0,
    frame: usize = 0,
    str_counter: usize = 0,

    fn unsupported(self: *Emitter, reason: []const u8, line: u32) diag_mod.CompileError {
        const msg = std.fmt.allocPrint(self.alloc, "unsupported construct for KO-ABI x86_64 emitter: {s}", .{reason}) catch "unsupported construct for KO-ABI x86_64 emitter";
        return self.holder.set("BuildFailed", "E2007", msg, line, 1, self.source_name);
    }

    fn slotOff(self: *Emitter, index: usize) usize {
        return self.frame - 32 - index * 8;
    }

    fn appendFmt(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, comptime fmt: []const u8, args: anytype) diag_mod.CompileError!void {
        const text = std.fmt.allocPrint(alloc, fmt, args) catch return error.KoCompile;
        buf.appendSlice(alloc, text) catch return error.KoCompile;
    }
};

fn collectVars(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => {
                if (!stmt.ir_needs_convert or !(std.mem.eql(u8, stmt.ir_declared_type, "int") or std.mem.eql(u8, stmt.ir_declared_type, "booling"))) return em.unsupported("only int(...)/booling(...) declarations are in the KO-ABI subset", stmt.line);
                if (em.vars.contains(stmt.name)) return em.unsupported("duplicate variable", stmt.line);
                const slot = em.var_count;
                em.vars.put(stmt.name, slot) catch return error.KoCompile;
                em.var_types.put(stmt.name, stmt.ir_declared_type) catch return error.KoCompile;
                em.var_count += 1;
            },
            .if_stmt => {
                for (stmt.branches) |branch| try collectVars(em, branch.body);
            },
            else => {},
        }
    }
}

fn validateStmtsKO(em: *Emitter, stmts: []*ast.Stmt) diag_mod.CompileError!void {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .var_decl => {
                const init = stmt.init orelse return em.unsupported("missing initializer", stmt.line);
                const inner = if (init.kind == .convert) (init.lhs orelse return em.unsupported("missing initializer", stmt.line)) else init;
                _ = try validateExprSeq(em, inner);
            },
            .now_stmt => {
                const target = stmt.target orelse return em.unsupported("now without target", stmt.line);
                if (target.kind != .ident or !em.vars.contains(target.name)) return em.unsupported("now target is not a declared int/booling variable", stmt.line);
                _ = try validateExprSeq(em, stmt.init.?);
            },
            .printf_stmt => {
                const init = stmt.init orelse return em.unsupported("printf without argument", stmt.line);
                if (init.kind != .string_lit) return em.unsupported("printf requires a string literal template in the KO-ABI subset", stmt.line);
                for (stmt.segments) |seg| {
                    if (seg.expr) |se| {
                        if (se.kind != .ident or !em.vars.contains(se.name)) return em.unsupported("printf interpolation must be a declared int/booling variable in the KO-ABI subset", se.line);
                    }
                }
            },
            .return_stmt => {
                if (stmt.init) |e| _ = try validateExprSeq(em, e);
            },
            .if_stmt => {
                for (stmt.branches) |branch| {
                    if (branch.cond) |cond| _ = try validateExprSeq(em, cond);
                    try validateStmtsKO(em, branch.body);
                }
            },
            else => return em.unsupported("statement kind outside KO-ABI subset", stmt.line),
        }
    }
}

fn emitStmtsKO(em: *Emitter, stmts: []*ast.Stmt, code: *std.ArrayList(u8), data: *std.ArrayList(u8), kov_off: usize, stopped: *bool) diag_mod.CompileError!void {
    const alloc = em.alloc;
    for (stmts) |stmt| {
        if (stopped.*) return;
        switch (stmt.kind) {
            .var_decl => {
                const init = stmt.init.?;
                const inner = if (init.kind == .convert) init.lhs.? else init;
                try emitExpr(em, code, inner);
                const slot = em.vars.get(stmt.name).?;
                const src_off = em.slotOff(em.var_count + @as(usize, (try validateExprSeq(em, inner)).result) - 1);
                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot) });
            },
            .now_stmt => {
                try emitExpr(em, code, stmt.init.?);
                const slot = em.vars.get(stmt.target.?.name).?;
                const src_off = em.slotOff(em.var_count + @as(usize, (try validateExprSeq(em, stmt.init.?)).result) - 1);
                try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ src_off, em.slotOff(slot) });
            },
            .printf_stmt => {
                for (stmt.segments) |seg| {
                    if (seg.expr) |se| {
                        const slot = em.vars.get(se.name).?;
                        const tag: u32 = if (std.mem.eql(u8, em.var_types.get(se.name).?, "booling")) 4 else 2;
                        try Emitter.appendFmt(code, alloc, " mov dword ptr [rbp-{d}], {d}\n mov dword ptr [rbp-{d}+4], 0\n mov rax, [rbp-{d}]\n mov [rbp-{d}+8], rax\n mov qword ptr [rbp-{d}+16], 0\n lea rcx, [rbp-{d}]\n call ko_rt_print_value\n", .{ kov_off, tag, kov_off, em.slotOff(slot), kov_off, kov_off, kov_off });
                    } else {
                        const bytes = unescapeRaw(alloc, seg.text);
                        if (bytes.len == 0) continue;
                        const label = std.fmt.allocPrint(alloc, "Lstr{d}", .{em.str_counter}) catch return error.KoCompile;
                        em.str_counter += 1;
                        try Emitter.appendFmt(code, alloc, " lea rcx, [rip + {s}]\n mov edx, {d}\n call ko_rt_print_str\n", .{ label, bytes.len });
                        data.appendSlice(alloc, label) catch return error.KoCompile;
                        data.appendSlice(alloc, ": .ascii \"") catch return error.KoCompile;
                        asmEscape(data, alloc, bytes);
                        data.appendSlice(alloc, "\"\n") catch return error.KoCompile;
                    }
                }
            },
            .return_stmt => {
                if (stmt.init) |e| {
                    try emitExpr(em, code, e);
                    const src_off = em.slotOff(em.var_count + @as(usize, (try validateExprSeq(em, e)).result) - 1);
                    try Emitter.appendFmt(code, alloc, " mov eax, [rbp-{d}]\n jmp Lexit\n", .{src_off});
                } else {
                    code.appendSlice(alloc, " xor eax, eax\n jmp Lexit\n") catch return error.KoCompile;
                }
                stopped.* = true;
            },
            .if_stmt => {
                em.label_counter += 1;
                const id = em.label_counter;
                const end_label = std.fmt.allocPrint(alloc, "Lendif{d}", .{id}) catch return error.KoCompile;
                for (stmt.branches, 0..) |branch, bi| {
                    if (branch.cond) |cond| {
                        try emitExpr(em, code, cond);
                        const src_off = em.slotOff(em.var_count + @as(usize, (try validateExprSeq(em, cond)).result) - 1);
                        const next_label = std.fmt.allocPrint(alloc, "Lnext{d}_{d}", .{ id, bi }) catch return error.KoCompile;
                        try Emitter.appendFmt(code, alloc, " mov rax, [rbp-{d}]\n test rax, rax\n je {s}\n", .{ src_off, next_label });
                        var bstopped = false;
                        try emitStmtsKO(em, branch.body, code, data, kov_off, &bstopped);
                        try Emitter.appendFmt(code, alloc, " jmp {s}\n{s}:\n", .{ end_label, next_label });
                    } else {
                        var bstopped = false;
                        try emitStmtsKO(em, branch.body, code, data, kov_off, &bstopped);
                    }
                }
                try Emitter.appendFmt(code, alloc, "{s}:\n", .{end_label});
            },
            else => return em.unsupported("statement kind outside KO-ABI subset", stmt.line),
        }
    }
}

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

fn validateExprSeq(em: *Emitter, expr: *ast.Expr) diag_mod.CompileError!ssa.Seq {
    const seq = em.seqs.get(expr) orelse return em.unsupported("missing SSA sequence", expr.line);
    for (seq.instrs) |ins| {
        if (ins.dst > em.max_dst) em.max_dst = ins.dst;
        switch (ins.op) {
            .const_int, .const_bool, .neg => {},
            .logic => {
                const rhs = ins.expr.?.rhs orelse return em.unsupported("logic without right operand", ins.line);
                _ = try validateExprSeq(em, rhs);
            },
            .load_var => {
                if (!em.vars.contains(ins.name)) return em.unsupported("load of undeclared or non-int variable", ins.line);
            },
            .binary => {
                const ok = std.mem.eql(u8, ins.name, "+") or std.mem.eql(u8, ins.name, "-") or std.mem.eql(u8, ins.name, "*") or std.mem.eql(u8, ins.name, "/") or std.mem.eql(u8, ins.name, "%") or std.mem.eql(u8, ins.name, "<") or std.mem.eql(u8, ins.name, ">") or std.mem.eql(u8, ins.name, "<=") or std.mem.eql(u8, ins.name, ">=") or std.mem.eql(u8, ins.name, "==") or std.mem.eql(u8, ins.name, "!=");
                if (!ok) return em.unsupported("binary operator outside KO-ABI subset", ins.line);
            },
            else => return em.unsupported("expression operator outside KO-ABI subset", ins.line),
        }
    }
    return seq;
}

fn emitExpr(em: *Emitter, buf: *std.ArrayList(u8), expr: *ast.Expr) diag_mod.CompileError!void {
    const seq = try validateExprSeq(em, expr);
    for (seq.instrs) |ins| {
        const dst_off = em.slotOff(em.var_count + @as(usize, ins.dst) - 1);
        switch (ins.op) {
            .const_int => try Emitter.appendFmt(buf, em.alloc, " movabs rax, {d}\n mov [rbp-{d}], rax\n", .{ ins.int_val, dst_off }),
            .const_bool => try Emitter.appendFmt(buf, em.alloc, " mov rax, {d}\n mov [rbp-{d}], rax\n", .{ @as(u32, if (ins.bool_val) 1 else 0), dst_off }),
            .load_var => {
                const vi = em.vars.get(ins.name).?;
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov [rbp-{d}], rax\n", .{ em.slotOff(vi), dst_off });
            },
            .neg => try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n neg rax\n mov [rbp-{d}], rax\n", .{ em.slotOff(em.var_count + @as(usize, ins.lhs) - 1), dst_off }),
            .binary => {
                const loff = em.slotOff(em.var_count + @as(usize, ins.lhs) - 1);
                const roff = em.slotOff(em.var_count + @as(usize, ins.rhs) - 1);
                if (std.mem.eql(u8, ins.name, "+")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n add rax, [rbp-{d}]\n", .{ loff, roff });
                } else if (std.mem.eql(u8, ins.name, "-")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n sub rax, [rbp-{d}]\n", .{ loff, roff });
                } else if (std.mem.eql(u8, ins.name, "*")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n imul rax, [rbp-{d}]\n", .{ loff, roff });
                } else if (std.mem.eql(u8, ins.name, "/")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n test rcx, rcx\n je Ldiv0\n cqo\n idiv rcx\n", .{ loff, roff });
                } else if (std.mem.eql(u8, ins.name, "%")) {
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n mov rcx, [rbp-{d}]\n test rcx, rcx\n je Ldiv0\n cqo\n idiv rcx\n mov rax, rdx\n", .{ loff, roff });
                } else {
                    const cc: []const u8 = blkcmp: {
                        if (std.mem.eql(u8, ins.name, "<")) break :blkcmp "setl";
                        if (std.mem.eql(u8, ins.name, ">")) break :blkcmp "setg";
                        if (std.mem.eql(u8, ins.name, "<=")) break :blkcmp "setle";
                        if (std.mem.eql(u8, ins.name, ">=")) break :blkcmp "setge";
                        if (std.mem.eql(u8, ins.name, "==")) break :blkcmp "sete";
                        break :blkcmp "setne";
                    };
                    try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n cmp rax, [rbp-{d}]\n {s} al\n movzx rax, al\n", .{ loff, roff, cc });
                }
                try Emitter.appendFmt(buf, em.alloc, " mov [rbp-{d}], rax\n", .{dst_off});
            },
            .logic => {
                const rhs_expr = ins.expr.?.rhs.?;
                const is_and = std.mem.eql(u8, ins.name, "&&");
                em.label_counter += 1;
                const short_label = std.fmt.allocPrint(em.alloc, "Llogic{d}", .{em.label_counter}) catch return error.KoCompile;
                const end_label = std.fmt.allocPrint(em.alloc, "LlogicEnd{d}", .{em.label_counter}) catch return error.KoCompile;
                const loff = em.slotOff(em.var_count + @as(usize, ins.lhs) - 1);
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n test rax, rax\n", .{loff});
                if (is_and) {
                    try Emitter.appendFmt(buf, em.alloc, " je {s}\n", .{short_label});
                } else {
                    try Emitter.appendFmt(buf, em.alloc, " jne {s}\n", .{short_label});
                }
                try emitExpr(em, buf, rhs_expr);
                const roff = em.slotOff(em.var_count + @as(usize, (try validateExprSeq(em, rhs_expr)).result) - 1);
                try Emitter.appendFmt(buf, em.alloc, " mov rax, [rbp-{d}]\n test rax, rax\n setne al\n movzx rax, al\n mov [rbp-{d}], rax\n jmp {s}\n{s}: mov qword ptr [rbp-{d}], {d}\n{s}:\n", .{ roff, dst_off, end_label, short_label, dst_off, if (is_and) @as(u32, 0) else 1, end_label });
            },
            else => return em.unsupported("expression operator outside KO-ABI subset", ins.line),
        }
    }
}

fn decSlot(em: *Emitter, index: usize) usize {
    return em.slotOff(index);
}

pub fn emitKoabi(alloc: std.mem.Allocator, io: std.Io, prog: *ast.Program, world: *tc.World, seqs: *ssa.SeqMap, holder: *diag_mod.Holder, source_name: []const u8) diag_mod.CompileError!BuildResult {
    _ = world;
    var em = Emitter{ .alloc = alloc, .holder = holder, .source_name = source_name, .seqs = seqs, .vars = std.StringHashMap(usize).init(alloc), .var_types = std.StringHashMap([]const u8).init(alloc) };
    if (prog.imports.len > 0 or prog.funcs.len > 0 or prog.classes.len > 0 or prog.global_catches.len > 0) {
        return em.unsupported("imports/functions/classes/global catches are outside the KO-ABI subset", 1);
    }
    const body = prog.effectiveMainBody();
    // Pass 1: collect int/booling variables (including if-branch bodies).
    try collectVars(&em, body);
    // Validate all statements and measure max SSA temp (recursive).
    try validateStmtsKO(&em, body);
    const total_needed = 32 + (em.var_count + @as(usize, em.max_dst)) * 8 + 24;
    em.frame = (total_needed + 15) / 16 * 16;
    const kov_off = em.slotOff(em.var_count + @as(usize, em.max_dst));
    // Pass 2: emit assembly.
    var code: std.ArrayList(u8) = .empty;
    var data: std.ArrayList(u8) = .empty;
    code.appendSlice(alloc, ".intel_syntax noprefix\n.text\n.globl main\nmain:\n push rbp\n mov rbp, rsp\n") catch return error.KoCompile;
    try Emitter.appendFmt(&code, alloc, " sub rsp, {d}\n", .{em.frame});
    var stopped = false;
    try emitStmtsKO(&em, body, &code, &data, kov_off, &stopped);
    code.appendSlice(alloc, " xor eax, eax\nLexit:\n leave\n ret\nLdiv0:\n call ko_rt_fail_divzero\n int3\n") catch return error.KoCompile;
    code.appendSlice(alloc, ".section .rdata\n") catch return error.KoCompile;
    code.appendSlice(alloc, data.items) catch return error.KoCompile;
    // Cache dir + compile steps.
    var hash: u64 = 1469598103934665603;
    const seed_text = "koabi-v1";
    for (seed_text) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    for (code.items) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    for (shim_src) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    const hash_text = std.fmt.allocPrint(alloc, "{x:0>16}", .{hash}) catch return error.KoCompile;
    const cwd = std.process.currentPathAlloc(io, alloc) catch return error.KoCompile;
    const cache_rel = std.fmt.allocPrint(alloc, ".ko_cache/{s}-koabi", .{hash_text}) catch return error.KoCompile;
    const cache_abs = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cwd, cache_rel }) catch return error.KoCompile;
    var cache_dir = std.Io.Dir.cwd().createDirPathOpen(io, cache_rel, .{}) catch {
        holder.set("BuildFailed", "E2007", "cannot create KO-ABI cache directory", 1, 1, source_name) catch {};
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
        w.interface.writeAll(shim_src) catch return error.KoCompile;
        w.interface.flush() catch return error.KoCompile;
    }
    const exe_name: []const u8 = if (builtin.os.tag == .windows) "prog.exe" else "prog";
    const exe_path = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cache_abs, exe_name }) catch return error.KoCompile;
    cache_dir.access(io, exe_name, .{}) catch {
        var env_map = std.process.Environ.createMap(.{ .block = std.process.Environ.Block.global }, alloc) catch {
            holder.set("BuildFailed", "E2007", "cannot read process environment", 1, 1, source_name) catch {};
            return error.KoCompile;
        };
        defer env_map.deinit();
        const main_s = std.fmt.allocPrint(alloc, "{s}/main.s", .{cache_abs}) catch return error.KoCompile;
        const shim_c = std.fmt.allocPrint(alloc, "{s}/ko_shim.c", .{cache_abs}) catch return error.KoCompile;
        const main_o = std.fmt.allocPrint(alloc, "{s}/main.o", .{cache_abs}) catch return error.KoCompile;
        const shim_o = std.fmt.allocPrint(alloc, "{s}/ko_shim.o", .{cache_abs}) catch return error.KoCompile;
        const steps = [_][]const []const u8{
            &.{ "zig", "cc", "-c", main_s, "-o", main_o },
            &.{ "zig", "cc", "-c", shim_c, "-o", shim_o },
            &.{ "zig", "cc", main_o, shim_o, "-o", exe_path },
        };
        for (steps) |argv| {
            const res = std.process.run(alloc, io, .{ .argv = argv, .environ_map = &env_map }) catch {
                holder.set("BuildFailed", "E2007", "failed to run zig cc for KO-ABI emitter", 1, 1, source_name) catch {};
                return error.KoCompile;
            };
            const ok = switch (res.term) {
                .exited => |c| c == 0,
                else => false,
            };
            if (!ok) {
                const excerpt_len = @min(res.stderr.len, 1500);
                const msg = std.fmt.allocPrint(alloc, "KO-ABI native build failed: {s}", .{res.stderr[0..excerpt_len]}) catch "KO-ABI native build failed";
                holder.set("BuildFailed", "E2007", msg, 1, 1, source_name) catch {};
                return error.KoCompile;
            }
        }
    };
    return .{ .exe_path = exe_path, .cache_dir = cache_abs };
}
