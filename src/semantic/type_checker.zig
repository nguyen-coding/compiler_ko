//! Static type inference and generic validation helpers.
//! Inference is intentionally conservative: unknown (dynamic) types
//! never produce false conflicts; generic bounds and conflicts are
//! checked only when a concrete type is inferred (or expected).
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const diag_mod = @import("../diagnostics.zig");

pub const FuncInfo = struct {
    stmt: *ast.Stmt,
    mangled: []const u8,
    display: []const u8,
    class_name: ?[]const u8,
    is_method: bool = false,
};

pub const ClassInfo = struct {
    stmt: *ast.Stmt,
    name: []const u8,
};

pub const World = struct {
    alloc: std.mem.Allocator,
    holder: *diag_mod.Holder,
    source_name: []const u8,
    imports: std.StringHashMap([]const u8),
    funcs: std.ArrayList(*FuncInfo) = .empty,
    byName: std.StringHashMap(*FuncInfo),
    byMethod: std.StringHashMap(*FuncInfo),
    byStmt: std.AutoHashMap(*ast.Stmt, *FuncInfo),
    classes: std.StringHashMap(*ClassInfo),
    return_cache: std.StringHashMap(?[]const u8),
    return_busy: std.StringHashMap(void),
    counter: u64 = 0,

    pub fn fail(self: *World, msg: []const u8, line: u32) diag_mod.CompileError {
        return self.holder.set("SyntaxError", "E0001", msg, line, 1, self.source_name);
    }
};

pub const Env = struct {
    alloc: std.mem.Allocator,
    scopes: std.ArrayList(std.StringHashMap(?[]const u8)) = .empty,

    pub fn push(self: *Env) void {
        self.scopes.append(self.alloc, std.StringHashMap(?[]const u8).init(self.alloc)) catch {};
    }

    pub fn pop(self: *Env) void {
        if (self.scopes.items.len > 0) _ = self.scopes.pop();
    }

    pub fn put(self: *Env, name: []const u8, type_name: ?[]const u8) void {
        if (self.scopes.items.len == 0) self.push();
        self.scopes.items[self.scopes.items.len - 1].put(name, type_name) catch {};
    }

    pub fn get(self: *const Env, name: []const u8) ?[]const u8 {
        var i: usize = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].get(name)) |v| return v;
        }
        return null;
    }

    pub fn hasCurrent(self: *const Env, name: []const u8) bool {
        if (self.scopes.items.len == 0) return false;
        return self.scopes.items[self.scopes.items.len - 1].contains(name);
    }

    pub fn removeCurrent(self: *Env, name: []const u8) void {
        if (self.scopes.items.len == 0) return;
        _ = self.scopes.items[self.scopes.items.len - 1].remove(name);
    }

    pub fn has(self: *const Env, name: []const u8) bool {
        var i: usize = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].contains(name)) return true;
        }
        return false;
    }
};

pub fn isGenericOf(info: *const FuncInfo, type_name: []const u8) bool {
    if (type_name.len == 0) return false;
    for (info.stmt.generic_params) |gp| {
        if (std.mem.eql(u8, gp.name, type_name)) return true;
    }
    return false;
}

pub fn sameType(a: []const u8, b: []const u8) bool {
    if (std.mem.eql(u8, a, b)) return true;
    const a_list = std.mem.eql(u8, a, "list") or std.mem.eql(u8, a, "tuple");
    const b_list = std.mem.eql(u8, b, "list") or std.mem.eql(u8, b, "tuple");
    return a_list and b_list;
}

pub fn isScalarType(t: []const u8) bool {
    return std.mem.eql(u8, t, "int") or std.mem.eql(u8, t, "freal") or std.mem.eql(u8, t, "booling") or
        std.mem.eql(u8, t, "byte") or std.mem.eql(u8, t, "string") or std.mem.eql(u8, t, "bytes");
}

pub fn boundOk(world: *World, bound: []const u8, t: []const u8) bool {
    if (bound.len == 0) return true;
    if (std.mem.eql(u8, bound, "scalar")) return isScalarType(t);
    if (std.mem.eql(u8, bound, "container")) {
        return std.mem.eql(u8, t, "list") or std.mem.eql(u8, t, "tuple") or std.mem.eql(u8, t, "dict") or world.classes.contains(t);
    }
    var it = std.mem.splitScalar(u8, bound, '|');
    while (it.next()) |part| {
        if (sameType(part, t)) return true;
    }
    return false;
}

pub fn validateBound(world: *World, bound: []const u8, line: u32) diag_mod.CompileError!void {
    if (bound.len == 0) return;
    if (std.mem.eql(u8, bound, "scalar") or std.mem.eql(u8, bound, "container")) return;
    var it = std.mem.splitScalar(u8, bound, '|');
    while (it.next()) |part| {
        if (part.len == 0) return world.fail("empty bound in @girc", line);
        if (ast.isPrimitiveType(part)) continue;
        if (std.mem.eql(u8, part, "list") or std.mem.eql(u8, part, "tuple") or std.mem.eql(u8, part, "dict")) continue;
        return world.fail("unknown type in @girc bound", line);
    }
}

pub fn fieldType(world: *World, classInfo: *ClassInfo, field_name: []const u8) ?[]const u8 {
    _ = world;
    for (classInfo.stmt.fields) |f| {
        if (!std.mem.eql(u8, f.name, field_name)) continue;
        const init = f.init orelse return null;
        if (init.kind == .convert) {
            if (init.lhs != null and init.lhs.?.kind == .slice) return "list";
            return init.name;
        }
        if (init.kind == .list_lit) return "list";
        if (init.kind == .dict_lit) return "dict";
        if (init.kind == .none_lit) return "none";
        return null;
    }
    return null;
}

pub fn classOfExpr(world: *World, env: *const Env, expr: *ast.Expr, generics: *const std.StringHashMap(void)) ?[]const u8 {
    const t = inferType(world, env, expr, generics) orelse return null;
    if (world.classes.contains(t)) return t;
    return null;
}

pub fn returnTypeOf(world: *World, info: *FuncInfo) ?[]const u8 {
    if (world.return_cache.contains(info.mangled)) {
        return world.return_cache.get(info.mangled).?;
    }
    if (world.return_busy.contains(info.mangled)) return null;
    world.return_busy.put(info.mangled, {}) catch {};
    defer _ = world.return_busy.remove(info.mangled);
    var env = Env{ .alloc = world.alloc };
    env.push();
    if (info.class_name) |cn| {
        if (world.classes.get(cn)) |ci| {
            for (ci.stmt.fields) |f| env.put(f.name, fieldType(world, ci, f.name));
        }
    }
    for (info.stmt.params) |p| {
        if (p.type_name.len == 0 or isGenericOf(info, p.type_name)) {
            env.put(p.name, null);
        } else {
            env.put(p.name, p.type_name);
        }
    }
    var generics = std.StringHashMap(void).init(world.alloc);
    for (info.stmt.generic_params) |gp| generics.put(gp.name, {}) catch {};
    const result = findReturnType(world, &env, &generics, info.stmt.body);
    env.pop();
    world.return_cache.put(info.mangled, result) catch {};
    return result;
}

fn findReturnType(world: *World, env: *Env, generics: *const std.StringHashMap(void), stmts: []*ast.Stmt) ?[]const u8 {
    for (stmts) |stmt| {
        switch (stmt.kind) {
            .return_stmt => {
                if (stmt.init) |e| {
                    if (inferType(world, env, e, generics)) |t| return t;
                }
            },
            .if_stmt => {
                for (stmt.branches) |br| {
                    env.push();
                    const r = findReturnType(world, env, generics, br.body);
                    env.pop();
                    if (r != null) return r;
                }
            },
            .for_stmt, .while_stmt, .catch_stmt => {
                env.push();
                const r = findReturnType(world, env, generics, stmt.body);
                env.pop();
                if (r != null) return r;
            },
            .var_decl => {
                if (stmt.init) |init| {
                    const dt: ?[]const u8 = if (init.kind == .convert and !(init.lhs != null and init.lhs.?.kind == .slice) and !generics.contains(init.name)) init.name else inferType(world, env, init, generics);
                    env.put(stmt.name, dt);
                } else {
                    env.put(stmt.name, null);
                }
            },
            else => {},
        }
    }
    return null;
}

pub fn inferType(world: *World, env: *const Env, expr: *ast.Expr, generics: *const std.StringHashMap(void)) ?[]const u8 {
    return switch (expr.kind) {
        .int_lit => "int",
        .freal_lit => "freal",
        .string_lit => "string",
        .bool_lit => "booling",
        .none_lit => "none",
        .null_lit => null,
        .dict_lit => "dict",
        .list_lit => "list",
        .slice => "list",
        .func_ref => "function",
        .ident => env.get(expr.name),
        .convert => blk: {
            if (generics.contains(expr.name)) break :blk if (expr.lhs) |l| inferType(world, env, l, generics) else null;
            if (expr.lhs != null and expr.lhs.?.kind == .slice) break :blk "list";
            break :blk expr.name;
        },
        .member => blk: {
            const lhs = expr.lhs orelse break :blk null;
            const cls = classOfExpr(world, env, lhs, generics) orelse break :blk null;
            const ci = world.classes.get(cls) orelse break :blk null;
            break :blk fieldType(world, ci, expr.name);
        },
        .index, .dict_index => null,
        .call_user => blk: {
            if (generics.contains(expr.name)) {
                if (expr.args.len > 0) break :blk inferType(world, env, expr.args[0], generics);
                break :blk null;
            }
            const info = world.byName.get(expr.name) orelse break :blk null;
            break :blk returnTypeOf(world, info);
        },
        .call_method => blk: {
            const lhs = expr.lhs orelse break :blk null;
            const cls = classOfExpr(world, env, lhs, generics) orelse break :blk null;
            const key = std.fmt.allocPrint(world.alloc, "{s}.{s}", .{ cls, expr.name }) catch break :blk null;
            const info = world.byMethod.get(key) orelse break :blk null;
            break :blk returnTypeOf(world, info);
        },
        .type_call => "string",
        .len_op => "int",
        .encode_op => "bytes",
        .memory_op => "int",
        .enone_op => "none",
        .module_call => blk: {
            const mod = world.imports.get(expr.name) orelse break :blk null;
            if (std.mem.eql(u8, mod, "Random")) break :blk "int";
            if (std.mem.eql(u8, mod, "Os")) {
                if (std.mem.eql(u8, expr.str_val, "write")) break :blk "int";
                if (std.mem.eql(u8, expr.str_val, "exists")) break :blk "booling";
                break :blk "string";
            }
            if (std.mem.eql(u8, mod, "Website")) break :blk "string";
            break :blk null;
        },
        .binary => blk: {
            const op = expr.name;
            if (std.mem.eql(u8, op, "==") or std.mem.eql(u8, op, "!=") or std.mem.eql(u8, op, "<") or std.mem.eql(u8, op, ">") or
                std.mem.eql(u8, op, "<=") or std.mem.eql(u8, op, ">=") or std.mem.eql(u8, op, "&&") or std.mem.eql(u8, op, "%%"))
            {
                break :blk "booling";
            }
            const lt = if (expr.lhs) |l| inferType(world, env, l, generics) else null;
            const rt = if (expr.rhs) |r| inferType(world, env, r, generics) else null;
            if (lt) |l| {
                if (rt == null or sameType(l, rt.?)) break :blk l;
                break :blk null;
            }
            break :blk rt;
        },
        .unary_neg => blk: {
            const lhs = expr.lhs orelse break :blk null;
            const t = inferType(world, env, lhs, generics) orelse break :blk null;
            if (std.mem.eql(u8, t, "int") or std.mem.eql(u8, t, "freal")) break :blk t;
            break :blk null;
        },
        .dict_pair => null,
    };
}

pub fn checkGenericCall(world: *World, env: *Env, generics: *const std.StringHashMap(void), call: *ast.Expr, expected: ?[]const u8) diag_mod.CompileError!void {
    var info: ?*FuncInfo = null;
    if (call.kind == .call_user) {
        if (generics.contains(call.name)) return;
        info = world.byName.get(call.name) orelse return;
    } else if (call.kind == .call_method) {
        const lhs = call.lhs orelse return;
        const cls = classOfExpr(world, env, lhs, generics) orelse return;
        const key = std.fmt.allocPrint(world.alloc, "{s}.{s}", .{ cls, call.name }) catch return;
        info = world.byMethod.get(key) orelse return;
    } else {
        return;
    }
    const inf = info.?;
    if (inf.stmt.generic_params.len == 0) return;

    var binds = std.StringHashMap(?[]const u8).init(world.alloc);
    for (inf.stmt.generic_params) |gp| binds.put(gp.name, null) catch {};
    const n = @min(inf.stmt.params.len, call.args.len);
    for (0..n) |i| {
        const param = inf.stmt.params[i];
        if (!isGenericOf(inf, param.type_name)) continue;
        const arg = call.args[i];
        const arg_type: ?[]const u8 = if (param.is_ref and arg.kind == .ident) env.get(arg.name) else inferType(world, env, arg, generics);
        if (arg_type) |at| {
            const cur = binds.get(param.type_name).?;
            if (cur) |ct| {
                if (!sameType(ct, at)) return world.fail("generic inference conflict for type parameter", call.line);
            } else {
                binds.put(param.type_name, at) catch {};
            }
        }
    }
    if (expected) |exp| {
        var determining: ?[]const u8 = null;
        search: for (inf.stmt.body) |s| {
            if (s.kind == .return_stmt and s.init != null and s.init.?.kind == .ident) {
                for (inf.stmt.params) |p| {
                    if (std.mem.eql(u8, p.name, s.init.?.name) and isGenericOf(inf, p.type_name)) {
                        determining = p.type_name;
                        break :search;
                    }
                }
            }
        }
        if (determining) |dt| {
            if (binds.get(dt).?) |bt| {
                if (!sameType(bt, exp)) return world.fail("generic inference conflict with expected type", call.line);
            }
        } else if (returnTypeOf(world, inf)) |rt| {
            if (!sameType(rt, exp)) return world.fail("generic return type does not match expected type", call.line);
        }
    }
    for (inf.stmt.generic_params) |gp| {
        var bound_type = binds.get(gp.name).?;
        if (bound_type == null) {
            if (expected) |exp| {
                bound_type = exp;
                binds.put(gp.name, exp) catch {};
            } else {
                var appears = false;
                for (inf.stmt.params) |p| {
                    if (std.mem.eql(u8, p.type_name, gp.name)) appears = true;
                }
                if (!appears) return world.fail("cannot infer generic type parameter", call.line);
            }
        }
        if (bound_type) |bt| {
            if (!boundOk(world, gp.bound, bt)) return world.fail("generic type violates its bound", call.line);
        }
    }
}
