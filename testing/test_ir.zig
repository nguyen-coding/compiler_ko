//! IR CFG / dominance / phi tests (middleware tier).
const std = @import("std");
const src = @import("src");
const dominance = src.ir_dominance;
const cfg = src.ir_cfg;

fn parseProg(alloc: std.mem.Allocator, source: []const u8) !*src.ast.Program {
    var holder = src.diagnostics.Holder{ .source_text = source };
    const toks = try src.lexer.tokenize(alloc, "test.ko", source, &holder);
    const p = try alloc.create(src.ast.Program);
    p.* = try src.parser.parse(alloc, toks, "test.ko", &holder);
    return p;
}

fn mainCfg(cfgs: []cfg.FuncCfg) *cfg.FuncCfg {
    for (cfgs) |*c| {
        if (c.owner == null) return c;
    }
    unreachable;
}

fn blockWithStmt(c: *const cfg.FuncCfg, kind: src.ast.StmtKind) ?u32 {
    for (c.blocks) |blk| {
        for (blk.stmts.items) |s| {
            if (s.kind == kind) return blk.id;
        }
    }
    return null;
}

fn findPhi(c: *const cfg.FuncCfg, var_name: []const u8, block: u32) ?*const cfg.Phi {
    for (c.phis) |*p| {
        if (p.block == block and std.mem.eql(u8, p.var_name, var_name)) return p;
    }
    return null;
}

test "straight line cfg has one block and no phis" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source =
        "[\n" ++
        " int(1)~x\n" ++
        " <printf>^(\"hi\\n\")\n" ++
        "]\n";
    const prog = try parseProg(alloc, source);
    const cfgs = try dominance.buildAll(alloc, prog);
    const c = mainCfg(cfgs);
    try std.testing.expectEqual(@as(usize, 1), c.blocks.len);
    try std.testing.expectEqual(@as(i64, 0), c.idom[c.entry]);
    try std.testing.expectEqual(@as(usize, 0), c.phis.len);
}

test "if diamond inserts phi at merge" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source =
        "[\n" ++
        " int(1)~x\n" ++
        " <if>(x > 0) [ <now>(2)>x ] <else> [ <now>(3)>x ]\n" ++
        " <printf>^(\"{x}\\n\")\n" ++
        "]\n";
    const prog = try parseProg(alloc, source);
    const cfgs = try dominance.buildAll(alloc, prog);
    const c = mainCfg(cfgs);
    const merge = blockWithStmt(c, .printf_stmt) orelse return error.TestExpectedEqual;
    const phi = findPhi(c, "x", merge) orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(@as(usize, 2), phi.operands.len);
    try std.testing.expect(phi.operands[0].def != null);
    try std.testing.expect(phi.operands[1].def != null);
    try std.testing.expect(phi.operands[0].def.?.block != phi.operands[1].def.?.block);
    try std.testing.expect(dominance.dominates(c.idom, c.entry, merge));
    try std.testing.expectEqual(@as(i64, @intCast(c.entry)), c.idom[merge]);
    for (phi.operands) |op| {
        try std.testing.expect(dominance.dominates(c.idom, c.entry, op.def.?.block));
    }
}

test "while loop header gets phis for loop-carried variables" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source =
        "[\n" ++
        " int(0)~i\n" ++
        " int(10)~s\n" ++
        " @loop(i < 3) { <for.f.while>@also [ <now>(s + i)>s <now>(i + 1)>i ] }\n" ++
        " <printf>^(\"{s}\\n\")\n" ++
        "]\n";
    const prog = try parseProg(alloc, source);
    const cfgs = try dominance.buildAll(alloc, prog);
    const c = mainCfg(cfgs);
    var header: ?u32 = null;
    for (c.blocks) |blk| {
        if (blk.cond != null and blk.loop_var.len == 0) header = blk.id;
    }
    const h = header orelse return error.TestExpectedEqual;
    try std.testing.expect(findPhi(c, "s", h) != null);
    try std.testing.expect(findPhi(c, "i", h) != null);
    const exit_block = blockWithStmt(c, .printf_stmt) orelse return error.TestExpectedEqual;
    try std.testing.expect(dominance.dominates(c.idom, h, exit_block));
    try std.testing.expectEqual(@as(i64, @intCast(h)), c.idom[exit_block]);
}

test "for loop variable gets a header phi" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source =
        "[\n" ++
        " int(0)~acc\n" ++
        " <for>(~i=1&=3) [ <now>(acc + i)>acc ]\n" ++
        " <printf>^(\"{acc}\\n\")\n" ++
        "]\n";
    const prog = try parseProg(alloc, source);
    const cfgs = try dominance.buildAll(alloc, prog);
    const c = mainCfg(cfgs);
    var header: ?u32 = null;
    for (c.blocks) |blk| {
        if (std.mem.eql(u8, blk.loop_var, "i")) header = blk.id;
    }
    const h = header orelse return error.TestExpectedEqual;
    try std.testing.expect(findPhi(c, "i", h) != null);
    try std.testing.expect(findPhi(c, "acc", h) != null);
}
