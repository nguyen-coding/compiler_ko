//! AST -> IR lowering: produces the structured instruction stream the
//! backend consumes, and annotates AST nodes with lowering decisions
//! (resolved module names, static arities, declaration conversions,
//! class existence) so emission no longer re-derives them.
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const ssa = @import("ssa.zig");
const ir = @import("ir.zig");

pub fn opNameFor(kind: ast.StmtKind) []const u8 {
    return switch (kind) {
        .var_decl => "var_decl",
        .instance_decl => "instance_decl",
        .func_decl => "func_decl",
        .class_decl => "class_decl",
        .import_decl => "import",
        .main_block => "main_block",
        .expr_stmt => "expr_stmt",
        .now_stmt => "now_assign",
        .print_stmt => "print",
        .printf_stmt => "printf",
        .input_stmt => "input",
        .memory_dete => "memory_dete",
        .return_stmt => "return",
        .if_stmt => "branch",
        .for_stmt => "for_loop",
        .while_stmt => "while_loop",
        .catch_stmt => "catch_handler",
        .replace_assign => "replace_assign",
    };
}

/// Wrap a statement list as IR instructions (one per statement, catch
/// statements included as markers). Annotations are applied by lower().
pub fn lowerStmtList(alloc: std.mem.Allocator, stmts: []*ast.Stmt) []ir.Instr {
    const out = alloc.alloc(ir.Instr, stmts.len) catch return &.{};
    for (stmts, 0..) |stmt, i| {
        out[i] = .{ .op = opNameFor(stmt.kind), .text = stmt.name, .line = stmt.line, .stmt = stmt };
    }
    return out;
}

pub fn lower(alloc: std.mem.Allocator, prog: *ast.Program, world: *tc.World) ir.Module {
    var module = ir.Module{ .instrs = .empty, .ssa_seqs = ssa.SeqMap.init(alloc) };
    annotateProgram(prog, world, &module.ssa_seqs);
    for (prog.imports) |imp| addStmt(alloc, &module, "import", imp.type_name, imp);
    for (prog.funcs) |f| lowerFunc(alloc, &module, f);
    for (prog.classes) |c| {
        addStmt(alloc, &module, "class_decl", c.name, c);
        for (c.methods) |m| lowerFunc(alloc, &module, m);
    }
    lowerStmts(alloc, &module, prog.effectiveMainBody());
    return module;
}

fn addStmt(alloc: std.mem.Allocator, module: *ir.Module, op: []const u8, text: []const u8, stmt: *ast.Stmt) void {
    module.instrs.append(alloc, .{ .op = op, .text = text, .line = stmt.line, .stmt = stmt }) catch {};
}

fn lowerFunc(alloc: std.mem.Allocator, module: *ir.Module, f: *ast.Stmt) void {
    addStmt(alloc, module, "func_decl", f.name, f);
    lowerStmts(alloc, module, f.body);
}

fn lowerStmts(alloc: std.mem.Allocator, module: *ir.Module, stmts: []*ast.Stmt) void {
    for (stmts) |s| lowerStmt(alloc, module, s);
}

fn lowerStmt(alloc: std.mem.Allocator, module: *ir.Module, s: *ast.Stmt) void {
    switch (s.kind) {
        .var_decl => addStmt(alloc, module, "var_decl", s.name, s),
        .instance_decl => addStmt(alloc, module, "instance_decl", s.type_name, s),
        .func_decl => lowerFunc(alloc, module, s),
        .class_decl => addStmt(alloc, module, "class_decl", s.name, s),
        .import_decl => addStmt(alloc, module, "import", s.type_name, s),
        .main_block => lowerStmts(alloc, module, s.body),
        .expr_stmt => addStmt(alloc, module, "expr_stmt", "", s),
        .now_stmt => addStmt(alloc, module, "now_assign", "", s),
        .print_stmt => addStmt(alloc, module, "print", s.suffix, s),
        .printf_stmt => addStmt(alloc, module, "printf", "", s),
        .input_stmt => addStmt(alloc, module, "input", s.name, s),
        .memory_dete => addStmt(alloc, module, "memory_dete", "", s),
        .return_stmt => addStmt(alloc, module, "return", "", s),
        .if_stmt => {
            for (s.branches) |br| {
                addStmt(alloc, module, "branch", "", s);
                lowerStmts(alloc, module, br.body);
            }
        },
        .for_stmt => {
            addStmt(alloc, module, "for_loop", s.loop_var, s);
            lowerStmts(alloc, module, s.body);
        },
        .while_stmt => {
            addStmt(alloc, module, "while_loop", "", s);
            lowerStmts(alloc, module, s.body);
        },
        .catch_stmt => {
            addStmt(alloc, module, "catch_handler", s.name, s);
            lowerStmts(alloc, module, s.body);
        },
        .replace_assign => addStmt(alloc, module, "replace_assign", "", s),
    }
}

// ---------- Annotation walk (lowering decisions consumed by backend) ----------

fn annotateProgram(prog: *ast.Program, world: *tc.World, seqs: *ssa.SeqMap) void {
    var empty_generics = std.StringHashMap(void).init(world.alloc);
    for (prog.funcs) |f| annotateFunc(world, f, &empty_generics, seqs);
    for (prog.classes) |c| {
        for (c.fields) |field| annotateStmt(world, field, &empty_generics, seqs);
        for (c.methods) |m| annotateFunc(world, m, &empty_generics, seqs);
    }
    annotateStmtList(world, prog.effectiveMainBody(), &empty_generics, seqs);
    for (prog.global_catches) |c| annotateStmt(world, c, &empty_generics, seqs);
    _ = &empty_generics;
}

fn annotateFunc(world: *tc.World, stmt: *ast.Stmt, parent_generics: *std.StringHashMap(void), seqs: *ssa.SeqMap) void {
    _ = parent_generics;
    var generics = std.StringHashMap(void).init(world.alloc);
    for (stmt.generic_params) |gp| generics.put(gp.name, {}) catch {};
    annotateStmtList(world, stmt.body, &generics, seqs);
}

fn annotateStmtList(world: *tc.World, stmts: []*ast.Stmt, generics: *std.StringHashMap(void), seqs: *ssa.SeqMap) void {
    for (stmts) |s| annotateStmt(world, s, generics, seqs);
}

fn annotateStmt(world: *tc.World, stmt: *ast.Stmt, generics: *std.StringHashMap(void), seqs: *ssa.SeqMap) void {
    switch (stmt.kind) {
        .var_decl => {
            if (stmt.init) |init| {
                if (init.kind == .convert and init.lhs != null) {
                    if (init.lhs.?.kind == .slice or generics.contains(init.name)) {
                        stmt.ir_declared_type = "";
                        stmt.ir_needs_convert = false;
                    } else {
                        stmt.ir_declared_type = init.name;
                        stmt.ir_needs_convert = true;
                    }
                }
            }
        },
        .instance_decl => {
            stmt.ir_class_exists = world.classes.contains(stmt.type_name);
        },
        .func_decl => annotateFunc(world, stmt, generics, seqs),
        .class_decl => {
            for (stmt.fields) |f| annotateStmt(world, f, generics, seqs);
            for (stmt.methods) |m| annotateFunc(world, m, generics, seqs);
        },
        .if_stmt => {
            for (stmt.branches) |br| {
                if (br.cond) |c| annotateExpr(world, c, generics, seqs);
                annotateStmtList(world, br.body, generics, seqs);
            }
        },
        .for_stmt => {
            if (stmt.start_expr) |e| annotateExpr(world, e, generics, seqs);
            if (stmt.step_expr) |e| annotateExpr(world, e, generics, seqs);
            if (stmt.end_expr) |e| annotateExpr(world, e, generics, seqs);
            annotateStmtList(world, stmt.body, generics, seqs);
        },
        .while_stmt => {
            if (stmt.init) |e| annotateExpr(world, e, generics, seqs);
            annotateStmtList(world, stmt.body, generics, seqs);
        },
        .catch_stmt => annotateStmtList(world, stmt.body, generics, seqs),
        .main_block => annotateStmtList(world, stmt.body, generics, seqs),
        else => {},
    }
    if (stmt.init) |e| annotateExpr(world, e, generics, seqs);
    if (stmt.target) |t| annotateExpr(world, t, generics, seqs);
    if (stmt.start_expr) |e| annotateExpr(world, e, generics, seqs);
    if (stmt.step_expr) |e| annotateExpr(world, e, generics, seqs);
    if (stmt.end_expr) |e| annotateExpr(world, e, generics, seqs);
    for (stmt.segments) |seg| {
        if (seg.expr) |e| annotateExpr(world, e, generics, seqs);
    }
    if (stmt.kind == .if_stmt or stmt.kind == .for_stmt or stmt.kind == .while_stmt or stmt.kind == .catch_stmt) {
        // Bodies already annotated above; avoid double-processing exprs there.
        return;
    }
    if (stmt.body.len > 0 and stmt.kind == .main_block) return;
}

fn annotateExpr(world: *tc.World, expr: *ast.Expr, generics: *std.StringHashMap(void), seqs: *ssa.SeqMap) void {
    if (expr.lhs) |l| annotateExpr(world, l, generics, seqs);
    if (expr.rhs) |r| annotateExpr(world, r, generics, seqs);
    for (expr.args) |a| annotateExpr(world, a, generics, seqs);
    switch (expr.kind) {
        .module_call => {
            expr.resolved_module = world.imports.get(expr.name) orelse expr.name;
        },
        .call_user => {
            if (generics.contains(expr.name)) {
                expr.static_arity = -1;
            } else if (world.byName.get(expr.name)) |info| {
                expr.static_arity = @intCast(info.stmt.params.len);
            }
        },
        else => {},
    }
    ssa.lowerExprInto(world, seqs, expr, generics);
}
