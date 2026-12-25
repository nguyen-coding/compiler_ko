//! Control-flow graph construction over statement lists.
//!
//! Blocks are maximal straight-line statement sequences. Structured
//! constructs split blocks: an if-chain evaluates each branch condition
//! in the block that held the if statement and every branch body ends
//! in the shared merge block; loop headers carry the loop variable
//! definition (for) or the condition (while) and have edges to the body
//! entry, back from every body exit, and out to the loop exit block.
const std = @import("std");
const ast = @import("../frontend/ast.zig");

pub const PHI_DEF_INDEX: u32 = std.math.maxInt(u32);
pub const LOOP_DEF_INDEX: u32 = std.math.maxInt(u32) - 1;

pub const DefSite = struct {
    block: u32,
    stmt_index: u32,
};

pub const PhiOperand = struct {
    pred: u32,
    def: ?DefSite,
};

pub const Phi = struct {
    var_name: []const u8,
    block: u32,
    operands: []PhiOperand = &.{},
};

pub const Block = struct {
    id: u32,
    stmts: std.ArrayList(*ast.Stmt) = .empty,
    succs: std.ArrayList(u32) = .empty,
    preds: std.ArrayList(u32) = .empty,
    cond: ?*ast.Expr = null,
    loop_var: []const u8 = "",
};

pub const FuncCfg = struct {
    owner: ?*ast.Stmt = null,
    blocks: []Block = &.{},
    entry: u32 = 0,
    idom: []i64 = &.{},
    dom_frontier: [][]u32 = &.{},
    phis: []Phi = &.{},
};

pub const DefRecord = struct {
    var_name: []const u8,
    stmt_index: u32,
};

const Builder = struct {
    alloc: std.mem.Allocator,
    blocks: std.ArrayList(Block) = .empty,

    fn newBlock(self: *Builder) u32 {
        const id: u32 = @intCast(self.blocks.items.len);
        self.blocks.append(self.alloc, .{ .id = id }) catch {};
        return id;
    }

    fn containsId(list: []u32, v: u32) bool {
        for (list) |x| {
            if (x == v) return true;
        }
        return false;
    }

    fn addEdge(self: *Builder, from: u32, to: u32) void {
        if (!containsId(self.blocks.items[from].succs.items, to)) {
            self.blocks.items[from].succs.append(self.alloc, to) catch {};
            self.blocks.items[to].preds.append(self.alloc, from) catch {};
        }
    }

    fn addStmt(self: *Builder, block: u32, stmt: *ast.Stmt) void {
        self.blocks.items[block].stmts.append(self.alloc, stmt) catch {};
    }

    fn buildList(self: *Builder, stmts: []*ast.Stmt, entry: u32) u32 {
        var cur = entry;
        for (stmts) |stmt| {
            switch (stmt.kind) {
                .if_stmt => {
                    const merge = self.newBlock();
                    const cond_block = cur;
                    for (stmt.branches) |branch| {
                        const bentry = self.newBlock();
                        self.blocks.items[bentry].cond = branch.cond;
                        self.addEdge(cond_block, bentry);
                        const bexit = self.buildList(branch.body, bentry);
                        self.addEdge(bexit, merge);
                    }
                    cur = merge;
                },
                .for_stmt => {
                    const header = self.newBlock();
                    self.addEdge(cur, header);
                    self.blocks.items[header].loop_var = stmt.loop_var;
                    const bentry = self.newBlock();
                    self.addEdge(header, bentry);
                    const bexit = self.buildList(stmt.body, bentry);
                    self.addEdge(bexit, header);
                    const exit_block = self.newBlock();
                    self.addEdge(header, exit_block);
                    cur = exit_block;
                },
                .while_stmt => {
                    const header = self.newBlock();
                    self.addEdge(cur, header);
                    self.blocks.items[header].cond = stmt.init;
                    const bentry = self.newBlock();
                    self.addEdge(header, bentry);
                    const bexit = self.buildList(stmt.body, bentry);
                    self.addEdge(bexit, header);
                    const exit_block = self.newBlock();
                    self.addEdge(header, exit_block);
                    cur = exit_block;
                },
                .return_stmt => {
                    self.addStmt(cur, stmt);
                    cur = self.newBlock();
                },
                .catch_stmt => {
                    cur = self.buildList(stmt.body, cur);
                },
                .main_block => {
                    cur = self.buildList(stmt.body, cur);
                },
                .func_decl, .class_decl, .import_decl => {},
                else => self.addStmt(cur, stmt),
            }
        }
        return cur;
    }
};

pub fn buildForBody(alloc: std.mem.Allocator, owner: ?*ast.Stmt, body: []*ast.Stmt) FuncCfg {
    var b = Builder{ .alloc = alloc };
    const entry = b.newBlock();
    _ = b.buildList(body, entry);
    const blocks = b.blocks.toOwnedSlice(alloc) catch return .{ .owner = owner };
    return .{ .owner = owner, .blocks = blocks, .entry = entry };
}

pub fn defNameOfStmt(stmt: *ast.Stmt) ?[]const u8 {
    return switch (stmt.kind) {
        .var_decl, .instance_decl => stmt.name,
        .now_stmt => blk: {
            const target = stmt.target orelse break :blk null;
            if (target.kind == .ident) break :blk target.name;
            break :blk null;
        },
        .input_stmt => if (stmt.input_form == 1) null else stmt.name,
        else => null,
    };
}

pub fn blockDefs(alloc: std.mem.Allocator, block: *const Block, out: *std.ArrayList(DefRecord)) void {
    if (block.loop_var.len > 0) {
        out.append(alloc, .{ .var_name = block.loop_var, .stmt_index = LOOP_DEF_INDEX }) catch {};
    }
    for (block.stmts.items, 0..) |stmt, i| {
        if (defNameOfStmt(stmt)) |name| {
            out.append(alloc, .{ .var_name = name, .stmt_index = @intCast(i) }) catch {};
        }
    }
}
