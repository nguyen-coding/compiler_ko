//! Name/scope registration and the generic-aware tree walk between
//! parsing and lowering (SPEC XVI stages 3-4).
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const diag_mod = @import("../diagnostics.zig");
const tc = @import("type_checker.zig");
const import_mod = @import("../import_subsystem/import.zig");

pub const World = tc.World;
pub const FuncInfo = tc.FuncInfo;
pub const ClassInfo = tc.ClassInfo;
pub const Resolved = World;

const Resolver = struct {
    world: *World,
    prog: *ast.Program,
    env: tc.Env,
    generics: std.StringHashMap(void),

    fn fail(self: *Resolver, kind: []const u8, code: []const u8, msg: []const u8, line: u32) diag_mod.CompileError {
        return self.world.holder.set(kind, code, msg, line, 1, self.world.source_name);
    }

    fn registerFunc(self: *Resolver, stmt: *ast.Stmt, class_name: ?[]const u8) diag_mod.CompileError!*FuncInfo {
        const w = self.world;
        w.counter += 1;
        const prefix: []const u8 = if (class_name != null) "ko_mth" else "ko_fn";
        const mangled = std.fmt.allocPrint(w.alloc, "{s}_{d}", .{ prefix, w.counter }) catch return self.fail("SyntaxError", "E0001", "out of memory", stmt.line);
        const info = w.alloc.create(FuncInfo) catch return self.fail("SyntaxError", "E0001", "out of memory", stmt.line);
        info.* = .{
            .stmt = stmt,
            .mangled = mangled,
            .display = stmt.name,
            .class_name = class_name,
            .is_method = class_name != null,
        };
        w.funcs.append(w.alloc, info) catch return self.fail("SyntaxError", "E0001", "out of memory", stmt.line);
        w.byStmt.put(stmt, info) catch {};
        if (class_name) |cn| {
            const key = std.fmt.allocPrint(w.alloc, "{s}.{s}", .{ cn, stmt.name }) catch return self.fail("SyntaxError", "E0001", "out of memory", stmt.line);
            w.byMethod.put(key, info) catch {};
        } else {
            w.byName.put(stmt.name, info) catch {};
        }
        return info;
    }

    fn collectFuncs(self: *Resolver, stmts: []*ast.Stmt) diag_mod.CompileError!void {
        for (stmts) |stmt| {
            switch (stmt.kind) {
                .func_decl => {
                    _ = try self.registerFunc(stmt, null);
                    try self.collectFuncs(stmt.body);
                },
                .if_stmt => {
                    for (stmt.branches) |br| try self.collectFuncs(br.body);
                },
                .for_stmt, .while_stmt, .catch_stmt => try self.collectFuncs(stmt.body),
                else => {},
            }
        }
    }

    fn walkFunction(self: *Resolver, info: *FuncInfo) diag_mod.CompileError!void {
        const saved = self.generics;
        var gen = std.StringHashMap(void).init(self.world.alloc);
        for (info.stmt.generic_params) |gp| gen.put(gp.name, {}) catch {};
        self.generics = gen;
        defer self.generics = saved;
        self.env.push();
        defer self.env.pop();
        if (info.class_name) |cn| {
            if (self.world.classes.get(cn)) |ci| {
                for (ci.stmt.fields) |f| self.env.put(f.name, tc.fieldType(self.world, ci, f.name));
            }
        }
        self.env.push();
        defer self.env.pop();
        for (info.stmt.params) |p| {
            if (self.env.hasCurrent(p.name)) {
                return self.fail("SyntaxError", "E0001", "duplicate parameter name", info.stmt.line);
            }
            if (p.type_name.len == 0 or tc.isGenericOf(info, p.type_name)) {
                self.env.put(p.name, null);
            } else {
                self.env.put(p.name, p.type_name);
            }
        }
        try self.walkStmtListCurrent(info.stmt.body);
    }

    fn walkStmtListScoped(self: *Resolver, stmts: []*ast.Stmt) diag_mod.CompileError!void {
        self.env.push();
        defer self.env.pop();
        try self.walkStmtListCurrent(stmts);
    }

    fn walkStmtListCurrent(self: *Resolver, stmts: []*ast.Stmt) diag_mod.CompileError!void {
        for (stmts) |stmt| try self.walkStmt(stmt);
    }

    fn declTypeOf(self: *Resolver, init: *ast.Expr) ?[]const u8 {
        if (init.kind == .convert) {
            if (init.lhs != null and init.lhs.?.kind == .slice) return "list";
            if (self.generics.contains(init.name)) return tc.inferType(self.world, &self.env, init.lhs.?, &self.generics);
            return init.name;
        }
        return tc.inferType(self.world, &self.env, init, &self.generics);
    }

    fn walkStmt(self: *Resolver, stmt: *ast.Stmt) diag_mod.CompileError!void {
        switch (stmt.kind) {
            .var_decl => {
                if (self.env.hasCurrent(stmt.name)) {
                    return self.fail("SyntaxError", "E0001", "duplicate declaration in the same scope", stmt.line);
                }
                if (stmt.init) |init| {
                    if (init.kind == .convert and init.lhs != null) {
                        const expected: ?[]const u8 = if (self.generics.contains(init.name)) null else init.name;
                        try self.walkExpr(init.lhs.?, expected);
                    } else {
                        try self.walkExpr(init, null);
                    }
                    self.env.put(stmt.name, self.declTypeOf(init));
                } else {
                    self.env.put(stmt.name, null);
                }
            },
            .instance_decl => {
                if (self.env.hasCurrent(stmt.name)) {
                    return self.fail("SyntaxError", "E0001", "duplicate declaration in the same scope", stmt.line);
                }
                self.env.put(stmt.name, stmt.type_name);
            },
            .func_decl => {
                self.env.put(stmt.name, "function");
            },
            .class_decl => {
                return self.fail("SyntaxError", "E0001", "class declaration is only allowed at top level", stmt.line);
            },
            .import_decl => {
                return self.fail("SyntaxError", "E0001", "@import is only allowed at top level", stmt.line);
            },
            .main_block => {},
            .expr_stmt => {
                if (stmt.init) |e| try self.walkExpr(e, null);
            },
            .now_stmt => {
                const expected: ?[]const u8 = blk: {
                    if (stmt.target) |t| {
                        if (t.kind == .ident) break :blk self.env.get(t.name);
                    }
                    break :blk null;
                };
                if (stmt.init) |e| try self.walkExpr(e, expected);
                if (stmt.target) |t| try self.walkExpr(t, null);
            },
            .print_stmt => {
                if (stmt.init) |e| try self.walkExpr(e, null);
            },
            .printf_stmt => {
                if (stmt.init) |e| try self.walkExpr(e, null);
                for (stmt.segments) |seg| {
                    if (seg.expr) |e| try self.walkExpr(e, null);
                }
            },
            .input_stmt => {
                if (stmt.input_form == 3) self.env.put(stmt.name, stmt.type_name);
            },
            .memory_dete => {
                if (stmt.target) |t| {
                    try self.walkExpr(t, null);
                    if (t.kind == .ident) self.env.removeCurrent(t.name);
                }
            },
            .return_stmt => {
                if (stmt.init) |e| try self.walkExpr(e, null);
            },
            .if_stmt => {
                for (stmt.branches) |br| {
                    if (br.cond) |c| try self.walkExpr(c, null);
                    try self.walkStmtListScoped(br.body);
                }
            },
            .for_stmt => {
                if (stmt.start_expr) |e| try self.walkExpr(e, null);
                if (stmt.step_expr) |e| try self.walkExpr(e, null);
                if (stmt.end_expr) |e| try self.walkExpr(e, null);
                self.env.push();
                defer self.env.pop();
                self.env.put(stmt.loop_var, "int");
                try self.walkStmtListScoped(stmt.body);
            },
            .while_stmt => {
                if (stmt.init) |e| try self.walkExpr(e, null);
                try self.walkStmtListScoped(stmt.body);
            },
            .catch_stmt => {
                self.env.push();
                defer self.env.pop();
                self.env.put("error", "error");
                try self.walkStmtListCurrent(stmt.body);
            },
            .replace_assign => {
                const expected: ?[]const u8 = blk: {
                    if (stmt.target) |t| {
                        if (t.kind == .ident) break :blk self.env.get(t.name);
                    }
                    break :blk null;
                };
                if (stmt.init) |e| try self.walkExpr(e, expected);
                if (stmt.target) |t| {
                    try self.walkExpr(t, null);
                    if (t.kind == .ident and stmt.init != null) {
                        self.env.put(t.name, tc.inferType(self.world, &self.env, stmt.init.?, &self.generics));
                    }
                }
            },
        }
    }

    fn walkExpr(self: *Resolver, expr: *ast.Expr, expected: ?[]const u8) diag_mod.CompileError!void {
        switch (expr.kind) {
            .binary => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
                if (expr.rhs) |r| try self.walkExpr(r, null);
            },
            .unary_neg, .type_call, .len_op, .encode_op, .memory_op, .enone_op => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
            },
            .convert => {
                const exp: ?[]const u8 = if (self.generics.contains(expr.name)) null else expr.name;
                if (expr.lhs) |l| try self.walkExpr(l, exp);
            },
            .index, .dict_index => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
                if (expr.rhs) |r| try self.walkExpr(r, null);
            },
            .slice => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
                for (expr.args) |a| try self.walkExpr(a, null);
            },
            .member => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
            },
            .list_lit => {
                for (expr.args) |a| try self.walkExpr(a, null);
            },
            .dict_lit => {
                for (expr.args) |a| try self.walkExpr(a, null);
            },
            .dict_pair => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
                if (expr.rhs) |r| try self.walkExpr(r, null);
            },
            .call_user => {
                for (expr.args) |a| try self.walkExpr(a, null);
                try tc.checkGenericCall(self.world, &self.env, &self.generics, expr, expected);
            },
            .call_method => {
                if (expr.lhs) |l| try self.walkExpr(l, null);
                for (expr.args) |a| try self.walkExpr(a, null);
                try tc.checkGenericCall(self.world, &self.env, &self.generics, expr, expected);
            },
            .module_call => {
                if (!self.world.imports.contains(expr.name)) {
                    return self.fail("NameError", "E1002", "module alias is not imported", expr.line);
                }
                for (expr.args) |a| try self.walkExpr(a, null);
            },
            else => {},
        }
    }
};

pub fn resolve(alloc: std.mem.Allocator, io: std.Io, prog: *ast.Program, holder: *diag_mod.Holder, source_name: []const u8) diag_mod.CompileError!*World {
    const world = alloc.create(World) catch return error.KoCompile;
    world.* = .{
        .alloc = alloc,
        .holder = holder,
        .source_name = source_name,
        .imports = std.StringHashMap([]const u8).init(alloc),
        .byName = std.StringHashMap(*FuncInfo).init(alloc),
        .byMethod = std.StringHashMap(*FuncInfo).init(alloc),
        .byStmt = std.AutoHashMap(*ast.Stmt, *FuncInfo).init(alloc),
        .classes = std.StringHashMap(*ClassInfo).init(alloc),
        .return_cache = std.StringHashMap(?[]const u8).init(alloc),
        .return_busy = std.StringHashMap(void).init(alloc),
    };
    var r = Resolver{
        .world = world,
        .prog = prog,
        .env = .{ .alloc = alloc },
        .generics = std.StringHashMap(void).init(alloc),
    };

    // Imports.
    for (prog.imports) |imp| {
        if (world.imports.contains(imp.name)) {
            return r.fail("TypeError", "E1001", "duplicate import alias", imp.line);
        }
        world.imports.put(imp.name, imp.type_name) catch {};
        if (!import_mod.resolveImport(alloc, io, imp.type_name)) {
            const msg = std.fmt.allocPrint(alloc, "module '{s}' not found; run: ko module install {s}", .{ imp.type_name, imp.type_name }) catch "module not found";
            return r.fail("ImportError", "E1018", msg, imp.line);
        }
    }

    // Classes.
    for (prog.classes) |cls| {
        if (world.classes.contains(cls.name)) {
            return r.fail("SyntaxError", "E0001", "duplicate class declaration", cls.line);
        }
        const ci = alloc.create(ClassInfo) catch return error.KoCompile;
        ci.* = .{ .stmt = cls, .name = cls.name };
        world.classes.put(cls.name, ci) catch {};
    }

    // Functions: top-level, methods, nested.
    var seen_funcs = std.StringHashMap(void).init(alloc);
    for (prog.funcs) |f| {
        if (seen_funcs.contains(f.name)) {
            return r.fail("SyntaxError", "E0001", "duplicate function declaration", f.line);
        }
        seen_funcs.put(f.name, {}) catch {};
        _ = try r.registerFunc(f, null);
        try r.collectFuncs(f.body);
    }
    for (prog.classes) |cls| {
        for (cls.methods) |m| {
            _ = try r.registerFunc(m, cls.name);
            try r.collectFuncs(m.body);
        }
    }
    try r.collectFuncs(prog.effectiveMainBody());
    for (prog.global_catches) |c| try r.collectFuncs(c.body);

    // Generic bound formats.
    for (world.funcs.items) |info| {
        for (info.stmt.generic_params) |gp| {
            try tc.validateBound(world, gp.bound, info.stmt.line);
        }
    }

    // Walk bodies for generic-call validation and nested-decl checks.
    for (world.funcs.items) |info| {
        try r.walkFunction(info);
    }
    for (prog.classes) |cls| {
        for (cls.fields) |f| {
            if (f.init) |e| {
                r.env.push();
                defer r.env.pop();
                try r.walkExpr(e, null);
            }
        }
    }
    try r.walkStmtListScoped(prog.effectiveMainBody());
    for (prog.global_catches) |c| {
        r.env.push();
        defer r.env.pop();
        r.env.put("error", "error");
        try r.walkStmtListCurrent(c.body);
    }
    return world;
}
