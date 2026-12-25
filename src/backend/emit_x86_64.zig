//! Zig-source native emitter (host target plug-in point).
//! The backend lowers the resolved AST to a Zig program that uses the
//! runtime library from src/runtime/gen_runtime.zig, then links it
//! with zig build-exe into a standalone native binary. Per-target
//! machine emitters (emit_x86_64 / emit_aarch64) plug in at this file.
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const diag_mod = @import("../diagnostics.zig");
const rt = @import("../runtime/gen_runtime.zig");
const ir_lowering = @import("../ir/lowering.zig");
const ssa_ir = @import("../ir/ssa.zig");

pub const Mode = enum { run, repl };

pub const Options = struct {
    source_name: []const u8,
    mode: Mode = .run,
    repl_state: []const rt.ReplVar = &.{},
    main_body_override: ?[]*ast.Stmt = null,
    global_catches_override: ?[]*ast.Stmt = null,
    ssa_seqs: ?*ssa_ir.SeqMap = null,
};

const BlockHelper = struct {
    name: []const u8,
    stmts: []*ast.Stmt,
};

pub const Gen = struct {
    alloc: std.mem.Allocator,
    out: std.ArrayList(u8) = .empty,
    world: *tc.World,
    prog: *ast.Program,
    holder: *diag_mod.Holder,
    source_name: []const u8,
    mode: Mode,
    repl_state: []const rt.ReplVar,
    counter: usize = 0,
    cur_generics: std.StringHashMap(void),
    cur_func: ?*tc.FuncInfo = null,
    main_body_override: ?[]*ast.Stmt = null,
    global_catches_override: ?[]*ast.Stmt = null,
    block_helpers: std.ArrayList(BlockHelper) = .empty,
    helper_depth: usize = 0,
    ssa_seqs: ?*ssa_ir.SeqMap = null,

    fn err(self: *Gen, msg: []const u8, line: u32) diag_mod.CompileError {
        return self.holder.setSyn(msg, line, 1, self.source_name);
    }

    fn emit(self: *Gen, text: []const u8) diag_mod.CompileError!void {
        self.out.appendSlice(self.alloc, text) catch return self.err("out of memory in codegen", 1);
    }

    fn emitFmt(self: *Gen, comptime fmt: []const u8, args: anytype) diag_mod.CompileError!void {
        const text = std.fmt.allocPrint(self.alloc, fmt, args) catch return self.err("out of memory in codegen", 1);
        try self.emit(text);
        try self.emit("\n");
    }

    fn zigStr(self: *Gen, s: []const u8) diag_mod.CompileError![]u8 {
        var out: std.ArrayList(u8) = .empty;
        out.append(self.alloc, '"') catch return self.err("out of memory", 1);
        for (s) |ch| {
            switch (ch) {
                '"' => out.appendSlice(self.alloc, "\\\"") catch return self.err("out of memory", 1),
                '\\' => out.appendSlice(self.alloc, "\\\\") catch return self.err("out of memory", 1),
                '\n' => out.appendSlice(self.alloc, "\\n") catch return self.err("out of memory", 1),
                '\r' => out.appendSlice(self.alloc, "\\r") catch return self.err("out of memory", 1),
                '\t' => out.appendSlice(self.alloc, "\\t") catch return self.err("out of memory", 1),
                0x20...0x21, 0x23...0x5B, 0x5D...0x7E => out.append(self.alloc, ch) catch return self.err("out of memory", 1),
                else => {
                    const esc = std.fmt.allocPrint(self.alloc, "\\x{x:0>2}", .{ch}) catch return self.err("out of memory", 1);
                    out.appendSlice(self.alloc, esc) catch return self.err("out of memory", 1);
                },
            }
        }
        out.append(self.alloc, '"') catch return self.err("out of memory", 1);
        return out.toOwnedSlice(self.alloc) catch return self.err("out of memory", 1);
    }

    fn isGeneric(self: *Gen, type_name: []const u8) bool {
        return self.cur_generics.contains(type_name);
    }

    fn nextId(self: *Gen) usize {
        self.counter += 1;
        return self.counter;
    }

    fn blkLabel(self: *Gen) diag_mod.CompileError![]const u8 {
        return std.fmt.allocPrint(self.alloc, "blk_{d}", .{self.nextId()}) catch return self.err("out of memory", 1);
    }

    fn tmpName(self: *Gen, base: []const u8) diag_mod.CompileError![]const u8 {
        return std.fmt.allocPrint(self.alloc, "{s}_{d}", .{ base, self.nextId() }) catch return self.err("out of memory", 1);
    }

    fn emitScopeEnter(self: *Gen) diag_mod.CompileError![]const u8 {
        const name = std.fmt.allocPrint(self.alloc, "prev_scope_{d}", .{self.nextId()}) catch return self.err("out of memory", 1);
        try self.emitFmt("const {s} = ctx.current;", .{name});
        return name;
    }

    fn emitScopePush(self: *Gen, name: []const u8, parent_code: []const u8) diag_mod.CompileError!void {
        try self.emitFmt("_ = try ctx.pushScope({s});", .{parent_code});
        try self.emitFmt("defer ctx.popScope({s});", .{name});
        try self.emit("errdefer ctx.err_active = true;");
    }

    fn hasPlainFuncs(self: *Gen) bool {
        for (self.world.funcs.items) |info| {
            if (!info.is_method) return true;
        }
        return false;
    }

    fn hasMethods(self: *Gen) bool {
        for (self.world.funcs.items) |info| {
            if (info.is_method) return true;
        }
        return false;
    }

    pub fn generateAll(self: *Gen) diag_mod.CompileError!void {
        try self.emit("const std = @import(\"std\");\n");
        try self.emit("const rt = @import(\"src/runtime/gen_runtime.zig\");\n\n");
        try self.emitRegisterGlobals();
        if (self.mode == .repl) {
            try self.emitReplChunk();
        } else {
            try self.emitMain();
        }
        for (self.world.funcs.items) |info| {
            try self.emitFunction(info);
        }
        var hi: usize = 0;
        while (hi < self.block_helpers.items.len) : (hi += 1) {
            const helper = self.block_helpers.items[hi];
            try self.emitHelper(helper);
        }
        try self.emitDispatchers();
        try self.emitPubMain();
    }

    fn emitRegisterGlobals(self: *Gen) diag_mod.CompileError!void {
        try self.emit("fn registerGlobals(ctx: *rt.Ctx) rt.KoError!void {\n");
        if (self.world.imports.count() == 0 and !self.hasPlainFuncs()) try self.emit("    _ = ctx;\n");
        var import_it = self.world.imports.iterator();
        while (import_it.next()) |entry| {
            try self.emitFmt("    try ctx.bindModule({s}, {s});", .{ try self.zigStr(entry.key_ptr.*), try self.zigStr(entry.value_ptr.*) });
        }
        for (self.world.funcs.items) |info| {
            if (info.is_method) continue;
            try self.emitRegisterOne(info);
        }
        try self.emit("}\n\n");
    }

    fn emitRegisterOne(self: *Gen, info: *tc.FuncInfo) diag_mod.CompileError!void {
        try self.emit("    {\n");
        try self.emitFmt("        const fv = try ctx.alloc.create(rt.FuncVal);", .{});
        try self.emitFmt("        fv.* = .{{ .name = {s}, .display = {s}, .self_inst = null, .closure = ctx.global }};", .{ try self.zigStr(info.mangled), try self.zigStr(info.display) });
        try self.emitFmt("        _ = try ctx.declare({s}, rt.KoValue{{ .function = fv }}, null);", .{try self.zigStr(info.display)});
        try self.emit("    }\n");
    }

    fn emitMain(self: *Gen) diag_mod.CompileError!void {
        try self.emit("fn ko_main(ctx: *rt.Ctx) rt.KoError!rt.KoValue {\n");
        const scope_name = try self.emitScopeEnter();
        try self.emitScopePush(scope_name, "ctx.global");
        const body = try self.combinedBody();
        try self.genStmtsWithCatch(body);
        try self.emit("        // check NullUnassigned at program end\n");
        try self.emit("        {\n");
        try self.emit("            var it = ctx.current.vars.iterator();\n");
        try self.emit("            while (it.next()) |entry| {\n");
        try self.emit("                const cell = entry.value_ptr.*;\n");
        try self.emit("                if (cell.alive and cell.value.isNull()) {\n");
        try self.emit("                    var ebuf: [1024]u8 = undefined;\n");
        try self.emit("                    var ew = std.Io.File.stderr().writer(ctx.io, &ebuf);\n");
        try self.emit("                    ew.interface.writeAll(\"NullUnassigned [E1016] at \") catch {};\n");
        try self.emit("                    ew.interface.writeAll(ctx.source_name) catch {};\n");
try self.emit("                    ew.interface.writeAll(\": variable '\") catch {};\n");
        try self.emit("                    ew.interface.writeAll(entry.key_ptr.*) catch {};\n");
        try self.emit("                    ew.interface.writeAll(\"' is still null at program end\\n\") catch {};\n");
        try self.emit("                    ew.interface.flush() catch {};\n");
        try self.emit("                    std.process.exit(3);\n");
        try self.emit("                }\n");
        try self.emit("            }\n");
        try self.emit("        }\n");
        try self.emit("    return rt.KoValue.null_val;\n");
        try self.emit("}\n\n");
    }

    fn effectiveBody(self: *Gen) []*ast.Stmt {
        if (self.main_body_override) |b| return b;
        return self.prog.effectiveMainBody();
    }

    fn effectiveCatches(self: *Gen) []*ast.Stmt {
        if (self.global_catches_override) |c| return c;
        return self.prog.global_catches;
    }

    fn combinedBody(self: *Gen) diag_mod.CompileError![]*ast.Stmt {
        const body = self.effectiveBody();
        const catches = self.effectiveCatches();
        if (catches.len == 0) return body;
        const out = self.alloc.alloc(*ast.Stmt, body.len + catches.len) catch return self.err("out of memory", 1);
        @memcpy(out[0..body.len], body);
        @memcpy(out[body.len..], catches);
        return out;
    }

    fn emitReplChunk(self: *Gen) diag_mod.CompileError!void {
        try self.emit("fn ko_repl_chunk(ctx: *rt.Ctx) rt.KoError!rt.KoValue {\n");
        const body = try self.combinedBody();
        try self.genStmtsWithCatch(body);
        try self.emit("    return rt.KoValue.null_val;\n");
        try self.emit("}\n\n");
    }

    fn emitFunction(self: *Gen, info: *tc.FuncInfo) diag_mod.CompileError!void {
        const stmt = info.stmt;
        try self.emitFmt("fn {s}(ctx: *rt.Ctx, self_inst: ?*rt.Instance, closure: ?*rt.Scope, args: []const rt.KoValue, refs: []const ?*rt.Cell) rt.KoError!rt.KoValue {{", .{info.mangled});
        const scope_name = try self.emitScopeEnter();
        try self.emitFmt("    ctx.enterCall({s});", .{try self.zigStr(info.display)});
        try self.emit("    defer ctx.exitCall();\n");
        try self.emitScopePush(scope_name, "closure orelse ctx.global");
        try self.emit("    if (self_inst) |inst| try rt.snapshotInstanceFields(ctx, inst);\n");
        var has_ref_param = false;
        for (stmt.params) |param| {
            if (param.is_ref) has_ref_param = true;
        }
        if (!has_ref_param) try self.emit("    _ = refs;\n");
        try self.emitFmt("    if (args.len != {d}) return ctx.setFail({d}, \"ArgumentError\", \"argument count mismatch\");", .{ stmt.params.len, stmt.line });
        const saved_generics = self.cur_generics;
        var gen_map = std.StringHashMap(void).init(self.alloc);
        for (stmt.generic_params) |gp| gen_map.put(gp.name, {}) catch {};
        self.cur_generics = gen_map;
        const saved_func = self.cur_func;
        self.cur_func = info;
        defer {
            self.cur_generics = saved_generics;
            self.cur_func = saved_func;
        }
        for (stmt.params, 0..) |param, i| {
            if (param.is_ref) {
                try self.emitFmt("    if (refs[{d}]) |ref_cell| try ctx.declareCell({s}, ref_cell) else return ctx.setFail({d}, \"TypeError\", \"reference argument must be an lvalue\");", .{ i, try self.zigStr(param.name), stmt.line });
            } else if (param.type_name.len > 0 and !self.isGeneric(param.type_name)) {
                try self.emitFmt("    _ = try ctx.declare({s}, try ctx.convert({d}, try ctx.cloneWrap(args[{d}]), {s}, false), {s});", .{ try self.zigStr(param.name), stmt.line, i, try self.zigStr(param.type_name), try self.zigStr(param.type_name) });
            } else {
                try self.emitFmt("    _ = try ctx.declare({s}, try ctx.cloneWrap(args[{d}]), null);", .{ try self.zigStr(param.name), i });
            }
        }
        try self.genStmtsWithCatch(stmt.body);
        if (!lastAlwaysReturns(stmt.body))
        try self.emit("    return rt.KoValue.null_val;\n");
        try self.emit("}\n\n");
    }

    fn emitDispatchers(self: *Gen) diag_mod.CompileError!void {
        try self.emit("fn ko_call_dispatch(ctx: *rt.Ctx, line: i64, name: []const u8, self_inst: ?*rt.Instance, closure: ?*rt.Scope, args: []const rt.KoValue, refs: []const ?*rt.Cell) rt.KoError!rt.KoValue {\n");
        if (self.world.funcs.items.len == 0) try self.emit("    _ = .{ ctx, line, name, self_inst, closure, args, refs };\n");
        for (self.world.funcs.items) |info| {
            try self.emitFmt("    if (std.mem.eql(u8, name, {s})) return {s}(ctx, self_inst, closure, args, refs);", .{ try self.zigStr(info.mangled), info.mangled });
        }
        try self.emit("    return ctx.setFail(line, \"CallError\", \"function not found\");\n");
        try self.emit("}\n\n");
        try self.emit("fn ko_call_method_dispatch(ctx: *rt.Ctx, line: i64, class_name: []const u8, method_name: []const u8, inst: *rt.Instance, args: []const rt.KoValue, refs: []const ?*rt.Cell) rt.KoError!rt.KoValue {\n");
        if (!self.hasMethods()) try self.emit("    _ = .{ ctx, line, class_name, method_name, inst, args, refs };\n");
        for (self.world.funcs.items) |info| {
            if (!info.is_method) continue;
            try self.emitFmt("    if (std.mem.eql(u8, class_name, {s}) and std.mem.eql(u8, method_name, {s})) return {s}(ctx, inst, ctx.global, args, refs);", .{ try self.zigStr(info.class_name.?), try self.zigStr(info.display), info.mangled });
        }
        try self.emit("    return ctx.setFail(line, \"MemberError\", \"method not found on instance\");\n");
        try self.emit("}\n\n");
    }

    fn emitPubMain(self: *Gen) diag_mod.CompileError!void {
        const buf_len: usize = if (self.mode == .repl) 1 else 4096;
        try self.emit("pub fn main(init: std.process.Init) void {\n");
        if (self.mode != .repl) try self.emit("    _ = init;\n");
        try self.emit("    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);\n");
        try self.emit("    defer arena.deinit();\n");
        try self.emit("    const alloc = arena.allocator();\n");
        try self.emit("    var threaded = std.Io.Threaded.init(alloc, .{});\n");
        try self.emit("    defer threaded.deinit();\n");
        try self.emit("    const io = threaded.io();\n");
        try self.emitFmt("    var ctx = rt.Ctx.init(alloc, io, {s}, {d});", .{ try self.zigStr(self.source_name), buf_len });
        try self.emit("    rt.checkStandaloneFooter(&ctx);");
        if (self.mode == .repl) {
                    try self.emit("    var args_it = std.process.Args.Iterator.initAllocator(init.minimal.args, alloc) catch unreachable;\n");
        try self.emit("    defer args_it.deinit();\n");
        try self.emit("    _ = args_it.next();\n");
        try self.emit("    const state_path: []const u8 = if (args_it.next()) |a| a else \"\";\n");
            try self.emit("    const res = runReplProgram(&ctx, state_path);\n");
        } else {
            try self.emit("    const res = runProgram(&ctx);\n");
        }
        try self.emit("    if (res) |_| {} else |_| { reportError(&ctx); }\n");
        try self.emit("    ctx.flushOut() catch {};\n");
        try self.emit("    std.process.exit(exitCodeOf(&ctx, res));\n");
        try self.emit("}\n\n");
        if (self.mode == .repl) {
            try self.emitReplRunner();
        } else {
            try self.emit("fn runProgram(ctx: *rt.Ctx) rt.KoError!void {\n");
            try self.emit("    try registerGlobals(ctx);\n");
            try self.emit("    _ = try ko_main(ctx);\n");
            try self.emit("    try ctx.flushOut();\n");
            try self.emit("}\n\n");
        }
        try self.emit("fn reportError(ctx: *rt.Ctx) void {\n");
        try self.emit("    var ebuf: [2048]u8 = undefined;\n");
        try self.emit("    var ew = std.Io.File.stderr().writer(ctx.io, &ebuf);\n");
        try self.emit("    ew.interface.print(\"{s}: {s} at line {d} ({s})\\n\", .{ ctx.fail.type_name, ctx.fail.code, ctx.fail.line, ctx.source_name }) catch {};\n");
        try self.emit("    ew.interface.flush() catch {};\n");
        try self.emit("}\n\n");
        try self.emit("fn exitCodeOf(ctx: *rt.Ctx, res: rt.KoError!void) u8 {\n");
        try self.emit("    if (res) |_| return 0 else |_| {}\n");
        try self.emit("    return ctx.exitCodeForCurrentError();\n");
        try self.emit("}\n\n");
    }

    fn emitReplRunner(self: *Gen) diag_mod.CompileError!void {
        try self.emit("fn runReplProgram(ctx: *rt.Ctx, state_path: []const u8) rt.KoError!void {\n");
        try self.emit("    try registerGlobals(ctx);\n");
        try self.emit("    const repl_scope = try ctx.pushScope(ctx.global);\n");
        for (self.repl_state) |rv| {
            const vcode = try self.stateValueCode(rv.value);
            const dt_code: []const u8 = if (rv.declared_type) |dt| try self.zigStr(dt) else "null";
            if (rv.value == .function) {
                const fv = rv.value.function;
                try self.emit("    {\n");
                try self.emit("        const fv = try ctx.alloc.create(rt.FuncVal);\n");
                try self.emitFmt("        fv.* = .{{ .name = {s}, .display = {s}, .self_inst = null, .closure = ctx.current }};", .{ try self.zigStr(fv.name), try self.zigStr(fv.display) });
                try self.emitFmt("        _ = try ctx.declare({s}, rt.KoValue{{ .function = fv }}, {s});", .{ try self.zigStr(rv.name), dt_code });
                try self.emit("    }\n");
            } else {
                try self.emitFmt("    _ = try ctx.declare({s}, {s}, {s});", .{ try self.zigStr(rv.name), vcode, dt_code });
            }
        }
        try self.emit("    const chunk_res = ko_repl_chunk(ctx);\n");
        try self.emit("    if (state_path.len > 0) writeReplStateFile(ctx, repl_scope, state_path) catch {};\n");
        try self.emit("    ctx.current = ctx.global;\n");
        try self.emit("    _ = try chunk_res;\n");
        try self.emit("    try ctx.flushOut();\n");
        try self.emit("}\n\n");
        try self.emit("fn writeReplStateFile(ctx: *rt.Ctx, scope: *rt.Scope, path: []const u8) !void {\n");
        try self.emit("    var file = try std.Io.Dir.cwd().createFile(ctx.io, path, .{ .truncate = true });\n");
        try self.emit("    defer file.close(ctx.io);\n");
        try self.emit("    var buf: [4096]u8 = undefined;\n");
        try self.emit("    var w = file.writer(ctx.io, &buf);\n");
        try self.emit("    try rt.writeReplState(ctx, scope, &w.interface);\n");
        try self.emit("    try w.interface.flush();\n");
        try self.emit("}\n\n");
    }

    fn stateValueCode(self: *Gen, value: rt.KoValue) diag_mod.CompileError![]const u8 {
        return switch (value) {
            .null_val => "rt.KoValue.null_val",
            .none => "rt.KoValue.none",
            .int => |x| std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .int = {d} }}", .{x}) catch return self.err("out of memory", 1),
            .freal => |x| blk: {
                if (std.math.isInf(x)) break :blk if (x > 0) "rt.KoValue{ .freal = std.math.inf(f64) }" else "rt.KoValue{ .freal = -std.math.inf(f64) }";
                if (std.math.isNan(x)) break :blk "rt.KoValue{ .freal = std.math.nan(f64) }";
                break :blk std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .freal = @as(f64, {d}) }}", .{x}) catch return self.err("out of memory", 1);
            },
            .booling => |b| if (b) "rt.KoValue{ .booling = true }" else "rt.KoValue{ .booling = false }",
            .byte => |b| std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .byte = {d} }}", .{b}) catch return self.err("out of memory", 1),
            .string => |s| std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .string = {s} }}", .{try self.zigStr(s)}) catch return self.err("out of memory", 1),
            .bytes => |bb| std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .bytes = {s} }}", .{try self.zigStr(bb)}) catch return self.err("out of memory", 1),
            .list => |l| blk: {
                var elems = std.ArrayList([]const u8).empty;
                for (0..l.len()) |i| {
                    const part = try self.stateValueCode(l.cellAt(i).value);
                    elems.append(self.alloc, part) catch return self.err("out of memory", 1);
                }
                const joined = std.mem.join(self.alloc, ", ", elems.items) catch return self.err("out of memory", 1);
                const tuple_flag: []const u8 = if (l.kind == .tuple) "true" else "false";
                break :blk std.fmt.allocPrint(self.alloc, "try ctx.makeListW({s}, &[_]rt.KoValue{{ {s} }})", .{ tuple_flag, joined }) catch return self.err("out of memory", 1);
            },
            .dict => |d| blk: {
                var keys = std.ArrayList([]const u8).empty;
                var vals = std.ArrayList([]const u8).empty;
                for (d.keys.items, 0..) |k, i| {
                    keys.append(self.alloc, try self.stateValueCode(k)) catch return self.err("out of memory", 1);
                    vals.append(self.alloc, try self.stateValueCode(d.vals.items[i].value)) catch return self.err("out of memory", 1);
                }
                const kj = std.mem.join(self.alloc, ", ", keys.items) catch return self.err("out of memory", 1);
                const vj = std.mem.join(self.alloc, ", ", vals.items) catch return self.err("out of memory", 1);
                break :blk std.fmt.allocPrint(self.alloc, "try ctx.makeDictW(0, &[_]rt.KoValue{{ {s} }}, &[_]rt.KoValue{{ {s} }})", .{ kj, vj }) catch return self.err("out of memory", 1);
            },
            .class => |inst| blk: {
                var names = std.ArrayList([]const u8).empty;
                var types = std.ArrayList([]const u8).empty;
                var vals = std.ArrayList([]const u8).empty;
                for (inst.field_order.items) |fname| {
                    const cell = inst.fields.get(fname) orelse continue;
                    names.append(self.alloc, try self.zigStr(fname)) catch return self.err("out of memory", 1);
                    const dt: []const u8 = if (cell.declared_type) |dt2| try self.zigStr(dt2) else "null";
                    types.append(self.alloc, dt) catch return self.err("out of memory", 1);
                    vals.append(self.alloc, try self.stateValueCode(cell.value)) catch return self.err("out of memory", 1);
                }
                const nj = std.mem.join(self.alloc, ", ", names.items) catch return self.err("out of memory", 1);
                const tj = std.mem.join(self.alloc, ", ", types.items) catch return self.err("out of memory", 1);
                const vj = std.mem.join(self.alloc, ", ", vals.items) catch return self.err("out of memory", 1);
                break :blk std.fmt.allocPrint(self.alloc, "try ctx.makeInstance(0, {s}, &[_][]const u8{{ {s} }}, &[_]?[]const u8{{ {s} }}, &[_]rt.KoValue{{ {s} }})", .{ try self.zigStr(inst.class_name), nj, tj, vj }) catch return self.err("out of memory", 1);
            },
            .function => |f| std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .function = blk: {{ const fv2 = try ctx.alloc.create(rt.FuncVal); fv2.* = .{{ .name = {s}, .display = {s}, .self_inst = null, .closure = ctx.current }}; break :blk fv2; }} }}", .{ try self.zigStr(f.name), try self.zigStr(f.display) }) catch return self.err("out of memory", 1),
            .error_obj => |e| std.fmt.allocPrint(self.alloc, "rt.KoValue{{ .error_obj = blk: {{ const ei = try ctx.alloc.create(rt.ErrorInfo); ei.* = .{{ .type_name = {s}, .code = {s}, .line = {d} }}; break :blk ei; }} }}", .{ try self.zigStr(e.type_name), try self.zigStr(e.code), e.line }) catch return self.err("out of memory", 1),
        };
    }

    fn genStmtsWithCatch(self: *Gen, stmts: []*ast.Stmt) diag_mod.CompileError!void {
        var segments: std.ArrayList([]*ast.Stmt) = .empty;
        var catches: std.ArrayList(*ast.Stmt) = .empty;
        var seg: std.ArrayList(*ast.Stmt) = .empty;
        const instrs = ir_lowering.lowerStmtList(self.alloc, stmts);
        for (instrs) |instr| {
            const stmt = instr.stmt.?;
            if (stmt.kind == .catch_stmt) {
                segments.append(self.alloc, seg.items) catch return self.err("out of memory", stmt.line);
                seg = .empty;
                catches.append(self.alloc, stmt) catch return self.err("out of memory", stmt.line);
            } else {
                seg.append(self.alloc, stmt) catch return self.err("out of memory", stmt.line);
            }
        }
        segments.append(self.alloc, seg.items) catch return self.err("out of memory", 1);
        if (catches.items.len == 0) {
            for (segments.items[0]) |stmt| try self.genStmt(stmt);
            return;
        }
        var any_nonempty = false;
        for (segments.items) |segment| {
            if (segment.len > 0) any_nonempty = true;
        }
        if (!any_nonempty) return;
        const handled_name = try self.tmpName("handled_catch");
        try self.emitFmt("var {s}: i64 = -1;", .{handled_name});
        for (segments.items, 0..) |segment, si| {
            if (segment.len == 0) continue;
            const id = self.nextId();
            const helper_name = std.fmt.allocPrint(self.alloc, "ko_blk_{d}", .{id}) catch return self.err("out of memory", 1);
            self.block_helpers.append(self.alloc, .{ .name = helper_name, .stmts = segment }) catch return self.err("out of memory", 1);
            try self.emitFmt("if ({s} < {d}) {{", .{ handled_name, si });
            const remaining = catches.items[si..];
            if (remaining.len == 0) {
                try self.emitFmt("const blk_res_{d} = {s}(ctx) catch |e| {{", .{ id, helper_name });
                try self.emit("    ctx.err_active = true;\n");
                try self.emit("    return e;\n");
            } else {
                try self.emitFmt("const blk_res_{d} = {s}(ctx) catch |e| blk_handler_{d}: {{", .{ id, helper_name, id });
                try self.emit("    ctx.err_active = true;\n");
                try self.emit("    const err_val = try rt.makeErrorValue(ctx);\n");
                for (remaining, 0..) |catch_stmt, li| {
                    const gi = si + li;
                    if (li == 0) {
                        try self.emitFmt("    if (ctx.errorMatches({s})) {{", .{try self.zigStr(catch_stmt.name)});
                    } else {
                        try self.emitFmt("    else if (ctx.errorMatches({s})) {{", .{try self.zigStr(catch_stmt.name)});
                    }
                    try self.emit("        ctx.clearError();\n");
                    try self.emit("        {\n");
                    const scope_name = try self.emitScopeEnter();
                    try self.emitScopePush(scope_name, scope_name);
                    try self.emit("            _ = try ctx.declare(\"error\", err_val, null);\n");
                    try self.genStmtsWithCatch(catch_stmt.body);
                    try self.emit("        }\n");
                    try self.emitFmt("        {s} = {d};", .{ handled_name, gi });
                    try self.emitFmt("        break :blk_handler_{d} rt.BlockResult{{ .returned = false, .value = rt.KoValue.null_val }};", .{id});
                    try self.emit("    }\n");
                }
                try self.emit("    else { return e; }\n");
            }
            try self.emit("};\n");
            if (self.helper_depth > 0) {
                try self.emitFmt("if (blk_res_{d}.returned) return rt.BlockResult{{ .returned = true, .value = blk_res_{d}.value }};", .{ id, id });
            } else {
                try self.emitFmt("if (blk_res_{d}.returned) return blk_res_{d}.value;", .{ id, id });
            }
            try self.emit("}\n");
        }
    }

    fn lastAlwaysReturns(stmts: []*ast.Stmt) bool {
        if (stmts.len == 0) return false;
        const last = stmts[stmts.len - 1];
        if (last.kind == .return_stmt) return true;
        if (last.kind == .if_stmt) {
            if (last.branches.len == 0) return false;
            var has_else = false;
            for (last.branches) |br| {
                if (br.cond == null) has_else = true;
                if (!lastAlwaysReturns(br.body)) return false;
            }
            return has_else;
        }
        return false;
    }

    fn emitHelper(self: *Gen, helper: BlockHelper) diag_mod.CompileError!void {
        try self.emitFmt("fn {s}(ctx: *rt.Ctx) rt.KoError!rt.BlockResult {{", .{helper.name});
        self.helper_depth += 1;
        defer self.helper_depth -= 1;
        try self.genStmtsWithCatch(helper.stmts);
        const last_is_return = lastAlwaysReturns(helper.stmts);
        if (!last_is_return)
        try self.emit("    return rt.BlockResult{ .returned = false, .value = rt.KoValue.null_val };\n");
        try self.emit("}\n\n");
    }

    fn genScopedStmts(self: *Gen, stmts: []*ast.Stmt) diag_mod.CompileError!void {
        try self.emit("{\n");
        const scope_name = try self.emitScopeEnter();
        try self.emitScopePush(scope_name, scope_name);
        try self.genStmtsWithCatch(stmts);
        try self.emit("}\n");
    }

    const VarValue = struct { val: []const u8, declared: []const u8 };

    fn genVarValue(self: *Gen, stmt: *ast.Stmt) diag_mod.CompileError!VarValue {
        const init = stmt.init orelse return .{ .val = "rt.KoValue.null_val", .declared = "null" };
        if (stmt.ir_needs_convert and init.kind == .convert and init.lhs != null) {
            const val = std.fmt.allocPrint(self.alloc, "try ctx.convert({d}, {s}, {s}, false)", .{ stmt.line, try self.genExpr(init.lhs.?), try self.zigStr(stmt.ir_declared_type) }) catch return self.err("out of memory", stmt.line);
            return .{ .val = val, .declared = try self.zigStr(stmt.ir_declared_type) };
        }
        if (init.kind == .convert and init.lhs != null) {
            // Lowering decided no conversion (slice or generic type): evaluate inner.
            return .{ .val = try self.genExpr(init.lhs.?), .declared = "null" };
        }
        return .{ .val = try self.genExpr(init), .declared = "null" };
    }

    fn genStmt(self: *Gen, stmt: *ast.Stmt) diag_mod.CompileError!void {
        switch (stmt.kind) {
            .var_decl => {
                const vv = try self.genVarValue(stmt);
                try self.emitFmt("_ = try ctx.declare({s}, {s}, {s});", .{ try self.zigStr(stmt.name), vv.val, vv.declared });
            },
            .instance_decl => {
                if (!stmt.ir_class_exists) {
                    try self.emitFmt("return ctx.setFail({d}, \"NameError\", \"class not found\");", .{stmt.line});
                    return;
                }
                const class_info = self.world.classes.get(stmt.type_name).?;
                const id = self.nextId();
                var names = std.ArrayList([]const u8).empty;
                var types = std.ArrayList([]const u8).empty;
                var vals = std.ArrayList([]const u8).empty;
                for (class_info.stmt.fields) |field| {
                    names.append(self.alloc, try self.zigStr(field.name)) catch return self.err("out of memory", field.line);
                    const vv = try self.genVarValue(field);
                    types.append(self.alloc, vv.declared) catch return self.err("out of memory", field.line);
                    vals.append(self.alloc, vv.val) catch return self.err("out of memory", field.line);
                }
                const nj = std.mem.join(self.alloc, ", ", names.items) catch return self.err("out of memory", stmt.line);
                const tj = std.mem.join(self.alloc, ", ", types.items) catch return self.err("out of memory", stmt.line);
                const vj = std.mem.join(self.alloc, ", ", vals.items) catch return self.err("out of memory", stmt.line);
                try self.emitFmt("const inst_names_{d} = [_][]const u8{{ {s} }};", .{ id, nj });
                try self.emitFmt("const inst_types_{d} = [_]?[]const u8{{ {s} }};", .{ id, tj });
                try self.emitFmt("const inst_vals_{d} = [_]rt.KoValue{{ {s} }};", .{ id, vj });
                try self.emitFmt("const inst_val_{d} = try ctx.makeInstance({d}, {s}, &inst_names_{d}, &inst_types_{d}, &inst_vals_{d});", .{ id, stmt.line, try self.zigStr(stmt.type_name), id, id, id });
                try self.emitFmt("_ = try ctx.declare({s}, inst_val_{d}, {s});", .{ try self.zigStr(stmt.name), id, try self.zigStr(stmt.type_name) });
            },
            .func_decl => {
                const info = self.world.byStmt.get(stmt) orelse return self.err("internal: unregistered function", stmt.line);
                try self.emit("{\n");
                try self.emit("    const fv = try ctx.alloc.create(rt.FuncVal);\n");
                try self.emitFmt("    fv.* = .{{ .name = {s}, .display = {s}, .self_inst = null, .closure = ctx.current }};", .{ try self.zigStr(info.mangled), try self.zigStr(info.display) });
                try self.emitFmt("    _ = try ctx.declare({s}, rt.KoValue{{ .function = fv }}, null);", .{try self.zigStr(info.display)});
                try self.emit("}\n");
            },
            .class_decl, .import_decl, .main_block, .catch_stmt => {},
            .expr_stmt => {
                if (stmt.init) |e| {
                    const code = try self.genExpr(e);
                    try self.emitFmt("_ = {s};", .{code});
                }
            },
            .now_stmt => {
                const target = stmt.target orelse return self.err("now without target", stmt.line);
                const cell_code = try self.lvalueCell(target, true);
                try self.emit("{");
                try self.emitFmt("const cell_now = {s};", .{cell_code});
                try self.emitFmt("try ctx.nowCheckCell({d}, cell_now);", .{stmt.line});
                const val_code = try self.genExpr(stmt.init.?);
                try self.emitFmt("const val_now = {s};", .{val_code});
                try self.emitFmt("try ctx.nowWrite({d}, cell_now, val_now);", .{stmt.line});
                try self.emit("}");
            },
            .print_stmt => {
                try self.emit("{");
                try self.emit("    var stage = rt.Stage.init(ctx);");
                const init = stmt.init orelse return self.err("print without value", stmt.line);
                var base_name: []const u8 = "pv";
                if (init.kind == .string_lit) {
                    const unicode_ok = std.mem.indexOfScalar(u8, stmt.suffix, 'u') != null;
                    try self.emitFmt("    const pv = rt.KoValue{{ .string = try rt.unescapeOrFail(ctx, {d}, {s}, {}) }};", .{ stmt.line, try self.zigStr(init.str_val), unicode_ok });
                } else {
                    try self.emitFmt("    const pv = {s};", .{try self.genExpr(init)});
                }
                if (stmt.type_name.len > 0) {
                    try self.emitFmt("    const pv_cast = try ctx.convert({d}, pv, {s}, false);", .{ stmt.line, try self.zigStr(stmt.type_name) });
                    base_name = "pv_cast";
                }
                try self.emitFmt("    try stage.addFormatted({d}, {s}, rt.FormatSpec{{}});", .{ stmt.line, base_name });
                for (stmt.suffix) |ch| {
                    const bytes = [_]u8{ch};
                    _ = bytes;
                    const lit: []const u8 = switch (ch) {
                        'n' => "\n",
                        'r' => "\r",
                        't' => "\t",
                        else => "",
                    };
                    if (lit.len > 0) {
                        const one = [_]u8{switch (ch) {
                            'n' => 0x0A,
                            'r' => 0x0D,
                            else => 0x09,
                        }};
                        try self.emitFmt("    try stage.addStr({s});", .{try self.zigStr(&one)});
                    }
                }
                try self.emit("    try stage.commit();");
                try self.emit("}");
            },
            .printf_stmt => {
                try self.emit("{");
                try self.emit("    var stage = rt.Stage.init(ctx);");
                const init = stmt.init orelse return self.err("printf without argument", stmt.line);
                if (init.kind == .string_lit and stmt.segments.len > 0) {
                    for (stmt.segments) |seg| {
                        if (seg.expr) |se| {
                            const code = try self.genExpr(se);
                            try self.emitFmt("    try stage.addFormatted({d}, {s}, rt.parseFormatSpec({s}));", .{ se.line, code, try self.zigStr(seg.spec) });
                        } else {
                            try self.emitFmt("    try stage.addTemplateText({d}, {s});", .{ stmt.line, try self.zigStr(seg.text) });
                        }
                    }
                } else {
                    const code = try self.genExpr(init);
                    try self.emitFmt("    try stage.addFormatted({d}, {s}, rt.FormatSpec{{}});", .{ stmt.line, code });
                }
                try self.emit("    try stage.commit();");
                try self.emit("}");
            },
            .input_stmt => {
                switch (stmt.input_form) {
                    1 => try self.emitFmt("try rt.inputPromptOnly(ctx, {d}, {s});", .{ stmt.line, try self.zigStr(stmt.prompt) }),
                    2 => try self.emitFmt("try rt.inputIntoVar(ctx, {d}, {s});", .{ stmt.line, try self.zigStr(stmt.name) }),
                    4 => try self.emitFmt("try rt.inputPromptIntoVar(ctx, {d}, {s}, {s});", .{ stmt.line, try self.zigStr(stmt.prompt), try self.zigStr(stmt.name) }),
                    3 => {
                        try self.emit("{");
                        try self.emitFmt("const parsed_v = try rt.inputWithPrompt(ctx, {d}, {s}, {s});", .{ stmt.line, try self.zigStr(stmt.prompt), try self.zigStr(stmt.type_name) });
                        try self.emitFmt("_ = try ctx.declare({s}, parsed_v, {s});", .{ try self.zigStr(stmt.name), try self.zigStr(stmt.type_name) });
                        try self.emit("}");
                    },
                    else => return self.err("invalid input statement", stmt.line),
                }
            },
            .memory_dete => {
                const target = stmt.target orelse return self.err("dete without target", stmt.line);
                switch (target.kind) {
                    .ident => try self.emitFmt("try ctx.deteVar({d}, {s});", .{ stmt.line, try self.zigStr(target.name) }),
                    .member => {
                        const parent = try self.lvalueValue(target.lhs.?);
                        try self.emitFmt("try ctx.deteMember({d}, {s}, {s});", .{ stmt.line, parent, try self.zigStr(target.name) });
                    },
                    .index, .dict_index => {
                        const parent = try self.lvalueValue(target.lhs.?);
                        const key = try self.genExpr(target.rhs.?);
                        try self.emitFmt("try ctx.deteIndex({d}, {s}, {s});", .{ stmt.line, parent, key });
                    },
                    .slice => return self.err("cannot delete a slice view with dete", stmt.line),
                    else => return self.err("invalid dete target", stmt.line),
                }
            },
            .return_stmt => {
                const code = if (stmt.init) |e| try self.genExpr(e) else "rt.KoValue.null_val";
                if (self.helper_depth > 0) {
                    try self.emitFmt("return rt.BlockResult{{ .returned = true, .value = {s} }};", .{code});
                } else {
                    try self.emitFmt("return {s};", .{code});
                }
            },
            .if_stmt => {
                for (stmt.branches, 0..) |branch, bi| {
                    if (branch.cond) |cond| {
                        const code = try self.genExpr(cond);
                        if (bi == 0) {
                            try self.emitFmt("if (try ctx.truthy({d}, {s})) {{", .{ branch.line, code });
                        } else {
                            try self.emitFmt("else if (try ctx.truthy({d}, {s})) {{", .{ branch.line, code });
                        }
                    } else {
                        try self.emit("else {");
                    }
                    const scope_name = try self.emitScopeEnter();
                    try self.emitScopePush(scope_name, scope_name);
                    try self.genStmtsWithCatch(branch.body);
                    try self.emit("}");
                }
            },
            .for_stmt => {
                const start_name = try self.tmpName("for_start");
                const step_name = try self.tmpName("for_step");
                const end_name = try self.tmpName("for_end");
                const cur_name = try self.tmpName("for_cur");
                const curi_name = try self.tmpName("for_curi");
                const cont_name = try self.tmpName("for_cont");
                const after_name = try self.tmpName("for_after");
                const afteri_name = try self.tmpName("for_afteri");
                const next_name = try self.tmpName("for_next");
                try self.emit("{");
                const start_code = try self.genExpr(stmt.start_expr.?);
                const step_code: []const u8 = if (stmt.step_expr) |se| try self.genExpr(se) else "rt.KoValue{ .int = 1 }";
                const end_code = try self.genExpr(stmt.end_expr.?);
                try self.emitFmt("const {s} = try rt.expectInt(ctx, {d}, {s});", .{ start_name, stmt.line, start_code });
                try self.emitFmt("const {s} = try rt.expectInt(ctx, {d}, {s});", .{ step_name, stmt.line, step_code });
                try self.emitFmt("const {s} = try rt.expectInt(ctx, {d}, {s});", .{ end_name, stmt.line, end_code });
                try self.emitFmt("if ({s} == 0) return ctx.setFail({d}, \"LoopError\", \"for loop step is zero\");", .{ step_name, stmt.line });
                const scope_name = try self.emitScopeEnter();
                try self.emitScopePush(scope_name, scope_name);
                try self.emitFmt("_ = try ctx.declare({s}, rt.KoValue{{ .int = {s} }}, \"int\");", .{ try self.zigStr(stmt.loop_var), start_name });
                try self.emit("while (true) {");
                try self.emitFmt("const {s} = (try ctx.rootCell({d}, {s})).value;", .{ cur_name, stmt.line, try self.zigStr(stmt.loop_var) });
                try self.emitFmt("const {s} = try rt.expectInt(ctx, {d}, {s});", .{ curi_name, stmt.line, cur_name });
                try self.emitFmt("const {s} = if ({s} > 0) {s} <= {s} else {s} >= {s};", .{ cont_name, step_name, curi_name, end_name, curi_name, end_name });
                try self.emitFmt("if (!{s}) break;", .{cont_name});
                try self.genScopedStmts(stmt.body);
                try self.emitFmt("const {s} = (try ctx.rootCell({d}, {s})).value;", .{ after_name, stmt.line, try self.zigStr(stmt.loop_var) });
                try self.emitFmt("const {s} = try rt.expectInt(ctx, {d}, {s});", .{ afteri_name, stmt.line, after_name });
                try self.emitFmt("const {s} = try ctx.opAdd({d}, rt.KoValue{{ .int = {s} }}, rt.KoValue{{ .int = {s} }});", .{ next_name, stmt.line, afteri_name, step_name });
                try self.emitFmt("try ctx.nowWrite({d}, try ctx.rootCell({d}, {s}), {s});", .{ stmt.line, stmt.line, try self.zigStr(stmt.loop_var), next_name });
                try self.emit("}");
                try self.emit("}");
            },
            .while_stmt => {
                const code = try self.genExpr(stmt.init.?);
                try self.emitFmt("while (try ctx.truthy({d}, {s})) {{", .{ stmt.line, code });
                try self.genScopedStmts(stmt.body);
                try self.emit("}");
            },
            .replace_assign => {
                const target = stmt.target orelse return self.err("replace without target", stmt.line);
                const val_code = try self.genExpr(stmt.init.?);
                if (target.kind == .ident) {
                    try self.emit("{");
                    try self.emitFmt("const repl_v = {s};", .{val_code});
                    try self.emitFmt("try ctx.replaceVar({d}, {s}, repl_v);", .{ stmt.line, try self.zigStr(target.name) });
                    try self.emit("}");
                } else {
                    switch (target.kind) {
                        .member => {
                            const parent = try self.lvalueValue(target.lhs.?);
                            try self.emit("{");
                            try self.emitFmt("const repl_v = {s};", .{val_code});
                            try self.emitFmt("try ctx.replaceMember({d}, {s}, {s}, repl_v);", .{ stmt.line, parent, try self.zigStr(target.name) });
                            try self.emit("}");
                        },
                        .index, .dict_index => {
                            const parent = try self.lvalueValue(target.lhs.?);
                            const key = try self.genExpr(target.rhs.?);
                            try self.emit("{");
                            try self.emitFmt("const repl_v = {s};", .{val_code});
                            try self.emitFmt("try ctx.replaceIndex({d}, {s}, {s}, repl_v);", .{ stmt.line, parent, key });
                            try self.emit("}");
                        },
                        .slice => return self.err("cannot replace a slice view with &=", stmt.line),
                        else => return self.err("invalid replace target", stmt.line),
                    }
                }
            },
        }
    }

    fn joinCodes(self: *Gen, items: []const []const u8) diag_mod.CompileError![]u8 {
        var out: std.ArrayList(u8) = .empty;
        for (items, 0..) |item, i| {
            if (i > 0) out.appendSlice(self.alloc, ", ") catch return self.err("out of memory", 1);
            out.appendSlice(self.alloc, item) catch return self.err("out of memory", 1);
        }
        return out.toOwnedSlice(self.alloc) catch return self.err("out of memory", 1);
    }

    fn lvalueCell(self: *Gen, expr: *ast.Expr, create_final: bool) diag_mod.CompileError![]const u8 {
        return switch (expr.kind) {
            .ident => std.fmt.allocPrint(self.alloc, "try ctx.rootCell({d}, {s})", .{ expr.line, try self.zigStr(expr.name) }) catch return self.err("out of memory", expr.line),
            .member => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                break :blk std.fmt.allocPrint(self.alloc, "try ctx.memberCell({d}, {s}, {s})", .{ expr.line, parent, try self.zigStr(expr.name) }) catch return self.err("out of memory", expr.line);
            },
            .index => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                const key = try self.genExpr(expr.rhs.?);
                break :blk std.fmt.allocPrint(self.alloc, "try ctx.indexCell({d}, {s}, {s}, false)", .{ expr.line, parent, key }) catch return self.err("out of memory", expr.line);
            },
            .dict_index => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                const key = try self.genExpr(expr.rhs.?);
                const create_txt: []const u8 = if (create_final) "true" else "false";
                break :blk std.fmt.allocPrint(self.alloc, "try ctx.indexCell({d}, {s}, {s}, {s})", .{ expr.line, parent, key, create_txt }) catch return self.err("out of memory", expr.line);
            },
            else => return self.err("invalid assignment target", expr.line),
        };
    }

    fn lvalueValue(self: *Gen, expr: *ast.Expr) diag_mod.CompileError![]const u8 {
        return switch (expr.kind) {
            .ident => std.fmt.allocPrint(self.alloc, "(try ctx.rootCell({d}, {s})).value", .{ expr.line, try self.zigStr(expr.name) }) catch return self.err("out of memory", expr.line),
            .member => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                break :blk std.fmt.allocPrint(self.alloc, "(try ctx.memberCell({d}, {s}, {s})).value", .{ expr.line, parent, try self.zigStr(expr.name) }) catch return self.err("out of memory", expr.line);
            },
            .index, .dict_index => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                const key = try self.genExpr(expr.rhs.?);
                break :blk std.fmt.allocPrint(self.alloc, "(try ctx.indexCell({d}, {s}, {s}, false)).value", .{ expr.line, parent, key }) catch return self.err("out of memory", expr.line);
            },
            else => self.genExpr(expr),
        };
    }

    fn genExprViaSSA(self: *Gen, seq: ssa_ir.Seq) diag_mod.CompileError!?[]const u8 {
        for (seq.instrs) |ins| {
            if (ins.dst == seq.result and ins.op == .ext) return null;
        }
        const alloc = self.alloc;
        const lbl = try self.blkLabel();
        var names: std.ArrayList([]const u8) = .empty;
        var body: std.ArrayList(u8) = .empty;
        const head = std.fmt.allocPrint(alloc, "({s}: {{", .{lbl}) catch return self.err("out of memory", 1);
        body.appendSlice(alloc, head) catch return self.err("out of memory", 1);
        for (seq.instrs) |ins| {
            while (names.items.len <= ins.dst) names.append(alloc, "") catch return self.err("out of memory", ins.line);
            const tmp = try self.tmpName("ssav");
            names.items[ins.dst] = tmp;
            const piece: []const u8 = switch (ins.op) {
                .const_int => std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .int = {d} }};", .{ tmp, ins.int_val }) catch return self.err("out of memory", ins.line),
                .const_freal => blkf: {
                    if (std.math.isInf(ins.freal_val)) break :blkf std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .freal = {s}std.math.inf(f64) }};", .{ tmp, if (ins.freal_val > 0) "" else "-" }) catch return self.err("out of memory", ins.line);
                    if (std.math.isNan(ins.freal_val)) break :blkf std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .freal = std.math.nan(f64) }};", .{tmp}) catch return self.err("out of memory", ins.line);
                    break :blkf std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .freal = @as(f64, {d}) }};", .{ tmp, ins.freal_val }) catch return self.err("out of memory", ins.line);
                },
                .const_bool => std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .booling = {} }};", .{ tmp, ins.bool_val }) catch return self.err("out of memory", ins.line),
                .const_string => std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .string = try rt.unescapeOrFail(ctx, {d}, {s}, true) }};", .{ tmp, ins.line, try self.zigStr(ins.str_val) }) catch return self.err("out of memory", ins.line),
                .const_none => std.fmt.allocPrint(alloc, " const {s} = rt.KoValue.none;", .{tmp}) catch return self.err("out of memory", ins.line),
                .const_null => std.fmt.allocPrint(alloc, " const {s} = rt.KoValue.null_val;", .{tmp}) catch return self.err("out of memory", ins.line),
                .load_var => std.fmt.allocPrint(alloc, " const {s} = try ctx.readVar({d}, {s});", .{ tmp, ins.line, try self.zigStr(ins.name) }) catch return self.err("out of memory", ins.line),
                .neg => std.fmt.allocPrint(alloc, " const {s} = try ctx.opNeg({d}, {s});", .{ tmp, ins.line, names.items[ins.lhs] }) catch return self.err("out of memory", ins.line),
                .binary => blkbin: {
                    if (std.mem.eql(u8, ins.name, "==") or std.mem.eql(u8, ins.name, "!=")) {
                        const neg_txt: []const u8 = if (std.mem.eql(u8, ins.name, "!=")) "true" else "false";
                        break :blkbin std.fmt.allocPrint(alloc, " const {s} = rt.KoValue{{ .booling = try ctx.opEquals({d}, {s}, {s}, {s}) }};", .{ tmp, ins.line, names.items[ins.lhs], names.items[ins.rhs], neg_txt }) catch return self.err("out of memory", ins.line);
                    }
                    const method: []const u8 = blk2: {
                        if (std.mem.eql(u8, ins.name, "+")) break :blk2 "opAdd";
                        if (std.mem.eql(u8, ins.name, "-")) break :blk2 "opSub";
                        if (std.mem.eql(u8, ins.name, "*")) break :blk2 "opMul";
                        if (std.mem.eql(u8, ins.name, "/")) break :blk2 "opDiv";
                        if (std.mem.eql(u8, ins.name, "%")) break :blk2 "opRem";
                        if (std.mem.eql(u8, ins.name, "<")) break :blk2 "opLess";
                        if (std.mem.eql(u8, ins.name, ">")) break :blk2 "opGreater";
                        if (std.mem.eql(u8, ins.name, "<=")) break :blk2 "opLessEq";
                        if (std.mem.eql(u8, ins.name, ">=")) break :blk2 "opGreaterEq";
                        break :blk2 "";
                    };
                    if (method.len == 0) return self.err("unsupported SSA binary operator", ins.line);
                    break :blkbin std.fmt.allocPrint(alloc, " const {s} = try ctx.{s}({d}, {s}, {s});", .{ tmp, method, ins.line, names.items[ins.lhs], names.items[ins.rhs] }) catch return self.err("out of memory", ins.line);
                },
                .index, .dict_index => std.fmt.allocPrint(alloc, " const {s} = try ctx.indexReadW({d}, {s}, {s});", .{ tmp, ins.line, names.items[ins.lhs], names.items[ins.rhs] }) catch return self.err("out of memory", ins.line),
                .slice => blk: {
                    const start_id: u32 = ins.rhs;
                    const end_id: u32 = @intCast(ins.extra & 0xFFFF);
                    const step_id: u32 = @intCast(ins.extra >> 16);
                    const start_code: []const u8 = if (start_id == 0) "null" else names.items[start_id];
                    const end_code: []const u8 = if (end_id == 0) "null" else names.items[end_id];
                    const step_code: []const u8 = if (step_id == 0) "null" else names.items[step_id];
                    const base_code: []const u8 = if (ins.base_expr) |be| try self.lvalueValue(be) else names.items[ins.lhs];
                    break :blk std.fmt.allocPrint(alloc, " const {s} = try ctx.makeSliceW({d}, {s}, {s}, {s}, {s});", .{ tmp, ins.line, base_code, start_code, end_code, step_code }) catch return self.err("out of memory", ins.line);
                },
                .len => std.fmt.allocPrint(alloc, " const {s} = try ctx.lenOfW({d}, {s});", .{ tmp, ins.line, names.items[ins.lhs] }) catch return self.err("out of memory", ins.line),
                .convert => std.fmt.allocPrint(alloc, " const {s} = try ctx.convert({d}, {s}, {s}, false);", .{ tmp, ins.line, names.items[ins.lhs], try self.zigStr(ins.name) }) catch return self.err("out of memory", ins.line),
                .logic => blklog: {
                    const lbl2 = try self.blkLabel();
                    const rv_name = try self.tmpName("rhs_b");
                    const rhs_expr = ins.expr.?.rhs.?;
                    const is_and = std.mem.eql(u8, ins.name, "&&");
                    const cond_txt: []const u8 = if (is_and) "!" else "";
                    const short_txt: []const u8 = if (is_and) "false" else "true";
                    break :blklog std.fmt.allocPrint(alloc, " const {s} = ({s}: {{ if ({s}try ctx.truthy({d}, {s})) break :{s} rt.KoValue{{ .booling = {s} }}; const {s} = {s}; break :{s} rt.KoValue{{ .booling = try ctx.truthy({d}, {s}) }}; }});", .{ tmp, lbl2, cond_txt, ins.line, names.items[ins.lhs], lbl2, short_txt, rv_name, try self.genExpr(rhs_expr), lbl2, rhs_expr.line, rv_name }) catch return self.err("out of memory", ins.line);
                },
                .ext => std.fmt.allocPrint(alloc, " const {s} = {s};", .{ tmp, try self.genExpr(ins.expr.?) }) catch return self.err("out of memory", ins.line),
            };
            body.appendSlice(alloc, piece) catch return self.err("out of memory", ins.line);
        }
        const tail = std.fmt.allocPrint(alloc, " break :{s} {s}; }})", .{ lbl, names.items[seq.result] }) catch return self.err("out of memory", 1);
        body.appendSlice(alloc, tail) catch return self.err("out of memory", 1);
        return body.toOwnedSlice(alloc) catch return self.err("out of memory", 1);
    }

    fn genExpr(self: *Gen, expr: *ast.Expr) diag_mod.CompileError![]const u8 {
        const alloc = self.alloc;
        if (self.ssa_seqs) |seqs| {
            if (seqs.get(expr)) |seq| {
                if (try self.genExprViaSSA(seq)) |code| return code;
            }
        }
        return switch (expr.kind) {
            .int_lit => std.fmt.allocPrint(alloc, "rt.KoValue{{ .int = {d} }}", .{expr.int_val}) catch return self.err("out of memory", expr.line),
            .freal_lit => blk: {
                if (std.math.isInf(expr.freal_val)) break :blk if (expr.freal_val > 0) "rt.KoValue{ .freal = std.math.inf(f64) }" else "rt.KoValue{ .freal = -std.math.inf(f64) }";
                if (std.math.isNan(expr.freal_val)) break :blk "rt.KoValue{ .freal = std.math.nan(f64) }";
                break :blk std.fmt.allocPrint(alloc, "rt.KoValue{{ .freal = @as(f64, {d}) }}", .{expr.freal_val}) catch return self.err("out of memory", expr.line);
            },
            .string_lit => std.fmt.allocPrint(alloc, "rt.KoValue{{ .string = try rt.unescapeOrFail(ctx, {d}, {s}, true) }}", .{ expr.line, try self.zigStr(expr.str_val) }) catch return self.err("out of memory", expr.line),
            .bool_lit => if (expr.bool_val) "rt.KoValue{ .booling = true }" else "rt.KoValue{ .booling = false }",
            .none_lit => "rt.KoValue.none",
            .null_lit => "rt.KoValue.null_val",
            .ident, .func_ref => std.fmt.allocPrint(alloc, "try ctx.readVar({d}, {s})", .{ expr.line, try self.zigStr(expr.name) }) catch return self.err("out of memory", expr.line),
            .list_lit => blk: {
                var codes: std.ArrayList([]const u8) = .empty;
                for (expr.args) |a| codes.append(self.alloc, try self.genExpr(a)) catch return self.err("out of memory", a.line);
                const joined = try self.joinCodes(codes.items);
                break :blk std.fmt.allocPrint(alloc, "try ctx.makeListW(true, &[_]rt.KoValue{{ {s} }})", .{joined}) catch return self.err("out of memory", expr.line);
            },
            .dict_lit => blk: {
                var keys: std.ArrayList([]const u8) = .empty;
                var vals: std.ArrayList([]const u8) = .empty;
                var i: usize = 0;
                while (i + 1 < expr.args.len) : (i += 2) {
                    keys.append(self.alloc, try self.genExpr(expr.args[i])) catch return self.err("out of memory", expr.line);
                    vals.append(self.alloc, try self.genExpr(expr.args[i + 1])) catch return self.err("out of memory", expr.line);
                }
                const kj = try self.joinCodes(keys.items);
                const vj = try self.joinCodes(vals.items);
                break :blk std.fmt.allocPrint(alloc, "try ctx.makeDictW({d}, &[_]rt.KoValue{{ {s} }}, &[_]rt.KoValue{{ {s} }})", .{ expr.line, kj, vj }) catch return self.err("out of memory", expr.line);
            },
            .dict_pair => return self.err("dict pair outside dict literal", expr.line),
            .index, .dict_index => blk: {
                const base = try self.genExpr(expr.lhs.?);
                const key = try self.genExpr(expr.rhs.?);
                break :blk std.fmt.allocPrint(alloc, "try ctx.indexReadW({d}, {s}, {s})", .{ expr.line, base, key }) catch return self.err("out of memory", expr.line);
            },
            .slice => blk: {
                const base = try self.lvalueValue(expr.lhs.?);
                var parts: [3][]const u8 = undefined;
                for (0..3) |i| {
                    if (i < expr.args.len and expr.args[i].kind != .null_lit) {
                        parts[i] = try self.genExpr(expr.args[i]);
                    } else {
                        parts[i] = "null";
                    }
                }
                break :blk std.fmt.allocPrint(alloc, "try ctx.makeSliceW({d}, {s}, {s}, {s}, {s})", .{ expr.line, base, parts[0], parts[1], parts[2] }) catch return self.err("out of memory", expr.line);
            },
            .member => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                break :blk std.fmt.allocPrint(alloc, "try ctx.memberRead({d}, {s}, {s})", .{ expr.line, parent, try self.zigStr(expr.name) }) catch return self.err("out of memory", expr.line);
            },
            .call_user => blk: {
                if (self.isGeneric(expr.name)) {
                    if (expr.args.len == 0) return self.err("generic call without arguments", expr.line);
                    break :blk try self.genExpr(expr.args[0]);
                }
                var arg_codes: std.ArrayList([]const u8) = .empty;
                var ref_codes: std.ArrayList([]const u8) = .empty;
                for (expr.args) |a| {
                    arg_codes.append(self.alloc, try self.genExpr(a)) catch return self.err("out of memory", a.line);
                    if (ast.isLvalueKind(a.kind)) {
                        ref_codes.append(self.alloc, try self.lvalueCell(a, false)) catch return self.err("out of memory", a.line);
                    } else {
                        ref_codes.append(self.alloc, "null") catch return self.err("out of memory", a.line);
                    }
                }
                const aj = try self.joinCodes(arg_codes.items);
                const rj = try self.joinCodes(ref_codes.items);
                const lbl = try self.blkLabel();
                const arity_code: []const u8 = blk_arity: {
                    if (expr.static_arity < 0) break :blk_arity "";
                    break :blk_arity std.fmt.allocPrint(self.alloc, "if ({d} != {d}) return ctx.setFail({d}, \"ArgumentError\", \"argument count mismatch\"); ", .{ expr.args.len, expr.static_arity, expr.line }) catch "";
                };
                const fvn = try self.tmpName("fv");
                const fnvn = try self.tmpName("fnval");
                const can = try self.tmpName("cargs");
                const crn = try self.tmpName("crefs");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ {s}const {s} = try ctx.readVar({d}, {s}); const {s} = if ({s} == .function) {s}.function else return ctx.setFail({d}, \"CallError\", \"value is not callable\"); const {s} = [_]rt.KoValue{{ {s} }}; const {s} = [_]?*rt.Cell{{ {s} }}; break :{s} try ko_call_dispatch(ctx, {d}, {s}.name, {s}.self_inst, if ({s}.closure) |cc| @ptrCast(@alignCast(cc)) else ctx.global, {s}[0..], {s}[0..]); }})", .{ lbl, arity_code, fvn, expr.line, try self.zigStr(expr.name), fnvn, fvn, fvn, expr.line, can, aj, crn, rj, lbl, expr.line, fnvn, fnvn, fnvn, can, crn }) catch return self.err("out of memory", expr.line);
            },
            .call_method => blk: {
                const parent = try self.lvalueValue(expr.lhs.?);
                var arg_codes: std.ArrayList([]const u8) = .empty;
                var ref_codes: std.ArrayList([]const u8) = .empty;
                for (expr.args) |a| {
                    arg_codes.append(self.alloc, try self.genExpr(a)) catch return self.err("out of memory", a.line);
                    if (ast.isLvalueKind(a.kind)) {
                        ref_codes.append(self.alloc, try self.lvalueCell(a, false)) catch return self.err("out of memory", a.line);
                    } else {
                        ref_codes.append(self.alloc, "null") catch return self.err("out of memory", a.line);
                    }
                }
                const aj = try self.joinCodes(arg_codes.items);
                const rj = try self.joinCodes(ref_codes.items);
                const lbl = try self.blkLabel();
                const ivn = try self.tmpName("inst_v");
                const ipn = try self.tmpName("inst_ptr");
                const can = try self.tmpName("cargs");
                const crn = try self.tmpName("crefs");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; const {s} = if ({s} == .class) {s}.class else return ctx.setFail({d}, \"CallError\", \"cannot call method on non-instance\"); const {s} = [_]rt.KoValue{{ {s} }}; const {s} = [_]?*rt.Cell{{ {s} }}; break :{s} try ko_call_method_dispatch(ctx, {d}, {s}.class_name, {s}, {s}, {s}[0..], {s}[0..]); }})", .{ lbl, ivn, parent, ipn, ivn, ivn, expr.line, can, aj, crn, rj, lbl, expr.line, ipn, try self.zigStr(expr.name), ipn, can, crn }) catch return self.err("out of memory", expr.line);
            },
            .type_call => std.fmt.allocPrint(alloc, "try rt.typeBuiltin(ctx, {d}, {s})", .{ expr.line, try self.genExpr(expr.lhs.?) }) catch return self.err("out of memory", expr.line),
            .convert => std.fmt.allocPrint(alloc, "try ctx.convert({d}, {s}, {s}, {})", .{ expr.line, try self.genExpr(expr.lhs.?), try self.zigStr(expr.name), self.isGeneric(expr.name) }) catch return self.err("out of memory", expr.line),
            .len_op => std.fmt.allocPrint(alloc, "try ctx.lenOfW({d}, {s})", .{ expr.line, try self.genExpr(expr.lhs.?) }) catch return self.err("out of memory", expr.line),
            .encode_op => std.fmt.allocPrint(alloc, "try rt.encodeValue(ctx, {d}, {s}, {s})", .{ expr.line, try self.zigStr(expr.name), try self.genExpr(expr.lhs.?) }) catch return self.err("out of memory", expr.line),
            .memory_op => blk: {
                const cell = try self.lvalueCell(expr.lhs.?, false);
                const lbl = try self.blkLabel();
                const cmn = try self.tmpName("cell_m");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; break :{s} rt.KoValue{{ .int = {s}.handle }}; }})", .{ lbl, cmn, cell, lbl, cmn }) catch return self.err("out of memory", expr.line);
            },
            .enone_op => blk: {
                const cell = try self.lvalueCell(expr.lhs.?, false);
                const lbl = try self.blkLabel();
                const cen = try self.tmpName("cell_e");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; try ctx.enoneWrite({d}, {s}); break :{s} rt.KoValue.none; }})", .{ lbl, cen, cell, expr.line, cen, lbl }) catch return self.err("out of memory", expr.line);
            },
            .module_call => blk: {
                const module_name = if (expr.resolved_module.len > 0) expr.resolved_module else expr.name;
                var arg_codes: std.ArrayList([]const u8) = .empty;
                for (expr.args) |a| arg_codes.append(self.alloc, try self.genExpr(a)) catch return self.err("out of memory", a.line);
                const aj = try self.joinCodes(arg_codes.items);
                const member_code: []const u8 = if (expr.str_val.len > 0) try self.zigStr(expr.str_val) else "null";
                const lbl = try self.blkLabel();
                const can = try self.tmpName("cargs");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = [_]rt.KoValue{{ {s} }}; break :{s} try rt.callModule(ctx, {d}, {s}, {s}, {s}[0..]); }})", .{ lbl, can, aj, lbl, expr.line, try self.zigStr(module_name), member_code, can }) catch return self.err("out of memory", expr.line);
            },
            .binary => blk: {
                const lhs = expr.lhs.?;
                const rhs = expr.rhs.?;
                if (std.mem.eql(u8, expr.name, "&&")) {
                    const lbl = try self.blkLabel();
                const ln = try self.tmpName("lhs_b");
                const rn = try self.tmpName("rhs_b");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; if (!try ctx.truthy({d}, {s})) break :{s} rt.KoValue{{ .booling = false }}; const {s} = {s}; break :{s} rt.KoValue{{ .booling = try ctx.truthy({d}, {s}) }}; }})", .{ lbl, ln, try self.genExpr(lhs), lhs.line, ln, lbl, rn, try self.genExpr(rhs), lbl, rhs.line, rn }) catch return self.err("out of memory", expr.line);
                }
                if (std.mem.eql(u8, expr.name, "%%")) {
                    const lbl = try self.blkLabel();
                const ln = try self.tmpName("lhs_b");
                const rn = try self.tmpName("rhs_b");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; if (try ctx.truthy({d}, {s})) break :{s} rt.KoValue{{ .booling = true }}; const {s} = {s}; break :{s} rt.KoValue{{ .booling = try ctx.truthy({d}, {s}) }}; }})", .{ lbl, ln, try self.genExpr(lhs), lhs.line, ln, lbl, rn, try self.genExpr(rhs), lbl, rhs.line, rn }) catch return self.err("out of memory", expr.line);
                }
                const method: []const u8 = blk2: {
                    if (std.mem.eql(u8, expr.name, "+")) break :blk2 "opAdd";
                    if (std.mem.eql(u8, expr.name, "-")) break :blk2 "opSub";
                    if (std.mem.eql(u8, expr.name, "*")) break :blk2 "opMul";
                    if (std.mem.eql(u8, expr.name, "/")) break :blk2 "opDiv";
                    if (std.mem.eql(u8, expr.name, "%")) break :blk2 "opRem";
                    if (std.mem.eql(u8, expr.name, "<")) break :blk2 "opLess";
                    if (std.mem.eql(u8, expr.name, ">")) break :blk2 "opGreater";
                    if (std.mem.eql(u8, expr.name, "<=")) break :blk2 "opLessEq";
                    if (std.mem.eql(u8, expr.name, ">=")) break :blk2 "opGreaterEq";
                    break :blk2 "";
                };
                if (method.len > 0) {
                    const lbl = try self.blkLabel();
                const av = try self.tmpName("a_v");
                const bv = try self.tmpName("b_v");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; const {s} = {s}; break :{s} try ctx.{s}({d}, {s}, {s}); }})", .{ lbl, av, try self.genExpr(lhs), bv, try self.genExpr(rhs), lbl, method, expr.line, av, bv }) catch return self.err("out of memory", expr.line);
                }
                if (std.mem.eql(u8, expr.name, "==") or std.mem.eql(u8, expr.name, "!=")) {
                    const neg: []const u8 = if (std.mem.eql(u8, expr.name, "!=")) "true" else "false";
                    const lbl = try self.blkLabel();
                const av = try self.tmpName("a_v");
                const bv = try self.tmpName("b_v");
                break :blk std.fmt.allocPrint(alloc, "({s}: {{ const {s} = {s}; const {s} = {s}; break :{s} rt.KoValue{{ .booling = try ctx.opEquals({d}, {s}, {s}, {s}) }}; }})", .{ lbl, av, try self.genExpr(lhs), bv, try self.genExpr(rhs), lbl, expr.line, av, bv, neg }) catch return self.err("out of memory", expr.line);
                }
                return self.err("unknown binary operator", expr.line);
            },
            .unary_neg => std.fmt.allocPrint(alloc, "try ctx.opNeg({d}, {s})", .{ expr.line, try self.genExpr(expr.lhs.?) }) catch return self.err("out of memory", expr.line),
        };
    }

};

pub fn generate(alloc: std.mem.Allocator, prog: *ast.Program, world: *tc.World, holder: *diag_mod.Holder, opts: Options) diag_mod.CompileError![]const u8 {
    var gen = Gen{
        .alloc = alloc,
        .world = world,
        .prog = prog,
        .holder = holder,
        .source_name = opts.source_name,
        .mode = opts.mode,
        .repl_state = opts.repl_state,
        .cur_generics = std.StringHashMap(void).init(alloc),
        .main_body_override = opts.main_body_override,
        .global_catches_override = opts.global_catches_override,
        .ssa_seqs = opts.ssa_seqs,
    };
    try gen.generateAll();
    return gen.out.toOwnedSlice(alloc) catch return error.KoCompile;
}
