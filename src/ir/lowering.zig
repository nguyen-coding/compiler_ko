//! AST -> IR lowering (inventory form): one IR instruction per
//! statement node, in execution order.
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const ir = @import("ir.zig");

pub fn lower(alloc: std.mem.Allocator, prog: *ast.Program) ir.Module {
    var module = ir.Module{ .instrs = .empty };
    for (prog.imports) |imp| module.add(alloc, "import", imp.type_name, imp.line);
    for (prog.funcs) |f| lowerFunc(alloc, &module, f);
    for (prog.classes) |c| {
        module.add(alloc, "class_decl", c.name, c.line);
        for (c.methods) |m| lowerFunc(alloc, &module, m);
    }
    lowerStmts(alloc, &module, prog.effectiveMainBody());
    return module;
}

fn lowerFunc(alloc: std.mem.Allocator, module: *ir.Module, f: *ast.Stmt) void {
    module.add(alloc, "func_decl", f.name, f.line);
    lowerStmts(alloc, module, f.body);
}

fn lowerStmts(alloc: std.mem.Allocator, module: *ir.Module, stmts: []*ast.Stmt) void {
    for (stmts) |s| lowerStmt(alloc, module, s);
}

fn lowerStmt(alloc: std.mem.Allocator, module: *ir.Module, s: *ast.Stmt) void {
    switch (s.kind) {
        .var_decl => module.add(alloc, "var_decl", s.name, s.line),
        .instance_decl => module.add(alloc, "instance_decl", s.type_name, s.line),
        .func_decl => lowerFunc(alloc, module, s),
        .class_decl => module.add(alloc, "class_decl", s.name, s.line),
        .import_decl => module.add(alloc, "import", s.type_name, s.line),
        .main_block => lowerStmts(alloc, module, s.body),
        .expr_stmt => module.add(alloc, "expr_stmt", "", s.line),
        .now_stmt => module.add(alloc, "now_assign", "", s.line),
        .print_stmt => module.add(alloc, "print", s.suffix, s.line),
        .printf_stmt => module.add(alloc, "printf", "", s.line),
        .input_stmt => module.add(alloc, "input", s.name, s.line),
        .memory_dete => module.add(alloc, "memory_dete", "", s.line),
        .return_stmt => module.add(alloc, "return", "", s.line),
        .if_stmt => {
            for (s.branches) |br| {
                module.add(alloc, "branch", "", br.line);
                lowerStmts(alloc, module, br.body);
            }
        },
        .for_stmt => {
            module.add(alloc, "for_loop", s.loop_var, s.line);
            lowerStmts(alloc, module, s.body);
        },
        .while_stmt => {
            module.add(alloc, "while_loop", "", s.line);
            lowerStmts(alloc, module, s.body);
        },
        .catch_stmt => {
            module.add(alloc, "catch_handler", s.name, s.line);
            lowerStmts(alloc, module, s.body);
        },
        .replace_assign => module.add(alloc, "replace_assign", "", s.line),
    }
}
