//! Dominance analysis and phi insertion over the CFG.
//!
//! Computes immediate dominators with the standard iterative
//! intersection algorithm, dominance frontiers with the runner method,
//! then inserts phi nodes by iterated dominance frontier (Cytron et
//! al.) and resolves their operands from per-block reaching
//! definitions (phi definitions count at block starts).
const std = @import("std");
const ast = @import("../frontend/ast.zig");
const cfg = @import("cfg.zig");

fn reachableBlocks(alloc: std.mem.Allocator, blocks: []cfg.Block, entry: u32) []bool {
    const reach = alloc.alloc(bool, blocks.len) catch return &.{};
    for (reach) |*r| r.* = false;
    var stack: std.ArrayList(u32) = .empty;
    if (entry < blocks.len) {
        reach[entry] = true;
        stack.append(alloc, entry) catch {};
    }
    while (stack.items.len > 0) {
        const b = stack.pop().?;
        for (blocks[b].succs.items) |s| {
            if (!reach[s]) {
                reach[s] = true;
                stack.append(alloc, s) catch {};
            }
        }
    }
    return reach;
}

fn depthOf(idom: []const i64, start: u32) usize {
    var depth: usize = 0;
    var cur: i64 = @intCast(start);
    while (cur >= 0) {
        const nxt = idom[@intCast(cur)];
        if (nxt == cur) break;
        cur = nxt;
        depth += 1;
        if (depth > idom.len + 2) break;
    }
    return depth;
}

fn intersect(idom: []const i64, a_in: u32, b_in: u32) u32 {
    var a: u32 = a_in;
    var b: u32 = b_in;
    while (a != b) {
        while (depthOf(idom, a) > depthOf(idom, b)) a = @intCast(idom[a]);
        while (depthOf(idom, b) > depthOf(idom, a)) b = @intCast(idom[b]);
        if (a != b) {
            a = @intCast(idom[a]);
            b = @intCast(idom[b]);
        }
    }
    return a;
}

pub fn computeIdom(alloc: std.mem.Allocator, blocks: []cfg.Block, entry: u32) []i64 {
    const n = blocks.len;
    const idom = alloc.alloc(i64, n) catch return &.{};
    for (idom) |*d| d.* = -1;
    if (n == 0 or entry >= n) return idom;
    const reach = reachableBlocks(alloc, blocks, entry);
    const processed = alloc.alloc(bool, n) catch return idom;
    for (processed) |*p| p.* = false;
    idom[entry] = @intCast(entry);
    processed[entry] = true;
    var changed = true;
    while (changed) {
        changed = false;
        for (blocks, 0..) |blk, bi| {
            if (bi == entry or !reach[bi]) continue;
            var new_idom: i64 = -1;
            for (blk.preds.items) |p| {
                if (!processed[p]) continue;
                if (new_idom < 0) {
                    new_idom = @intCast(p);
                } else {
                    new_idom = @intCast(intersect(idom, @intCast(p), @intCast(new_idom)));
                }
            }
            if (new_idom < 0) continue;
            if (idom[bi] != new_idom) {
                idom[bi] = new_idom;
                changed = true;
            }
            processed[bi] = true;
        }
    }
    return idom;
}

pub fn dominates(idom: []const i64, a: u32, b: u32) bool {
    if (b >= idom.len or a >= idom.len) return false;
    var cur: i64 = @intCast(b);
    while (cur >= 0) {
        if (cur == @as(i64, @intCast(a))) return true;
        const nxt = idom[@intCast(cur)];
        if (nxt == cur) break;
        cur = nxt;
    }
    return false;
}

fn computeFrontier(alloc: std.mem.Allocator, c: *cfg.FuncCfg) [][]u32 {
    const lists = alloc.alloc(std.ArrayList(u32), c.blocks.len) catch return &.{};
    for (lists) |*l| l.* = .empty;
    for (c.blocks, 0..) |blk, bi| {
        _ = blk;
        if (c.idom[bi] < 0) continue;
        for (c.blocks[bi].preds.items) |p| {
            if (c.idom[p] < 0) continue;
            var runner: i64 = @intCast(p);
            const stop: i64 = c.idom[bi];
            var guard: usize = 0;
            while (runner != stop and runner >= 0 and guard <= c.blocks.len + 1) : (guard += 1) {
                var found = false;
                for (lists[@intCast(runner)].items) |x| {
                    if (x == bi) {
                        found = true;
                        break;
                    }
                }
                if (!found) lists[@intCast(runner)].append(alloc, @intCast(bi)) catch {};
                runner = c.idom[@intCast(runner)];
            }
        }
    }
    const out = alloc.alloc([]u32, c.blocks.len) catch return &.{};
    for (lists, 0..) |*l, i| {
        out[i] = l.toOwnedSlice(alloc) catch &.{};
    }
    return out;
}

const WorkItem = struct { var_name: []const u8, block: u32 };

fn hasPhi(phis: []const cfg.Phi, var_name: []const u8, block: u32) bool {
    for (phis) |p| {
        if (p.block == block and std.mem.eql(u8, p.var_name, var_name)) return true;
    }
    return false;
}

fn mapsEqual(a: *const std.StringHashMap(cfg.DefSite), b: *const std.StringHashMap(cfg.DefSite)) bool {
    if (a.count() != b.count()) return false;
    var it = a.iterator();
    while (it.next()) |kv| {
        const bv = b.get(kv.key_ptr.*) orelse return false;
        if (bv.block != kv.value_ptr.block or bv.stmt_index != kv.value_ptr.stmt_index) return false;
    }
    return true;
}

fn insertPhis(alloc: std.mem.Allocator, c: *cfg.FuncCfg) void {
    // Definition blocks per variable.
    var def_blocks = std.StringHashMap(std.ArrayList(u32)).init(alloc);
    const per_block_defs = alloc.alloc([]cfg.DefRecord, c.blocks.len) catch return;
    for (c.blocks, 0..) |*blk, bi| {
        var recs: std.ArrayList(cfg.DefRecord) = .empty;
        cfg.blockDefs(alloc, blk, &recs);
        per_block_defs[bi] = recs.toOwnedSlice(alloc) catch &.{};
        for (per_block_defs[bi]) |rec| {
            const entry = def_blocks.getOrPut(rec.var_name) catch continue;
            if (!entry.found_existing) entry.value_ptr.* = .empty;
            var seen = false;
            for (entry.value_ptr.items) |x| {
                if (x == bi) {
                    seen = true;
                    break;
                }
            }
            if (!seen) entry.value_ptr.append(alloc, @intCast(bi)) catch {};
        }
    }
    // Iterated dominance frontier placement.
    var phis: std.ArrayList(cfg.Phi) = .empty;
    var worklist: std.ArrayList(WorkItem) = .empty;
    var def_it = def_blocks.iterator();
    while (def_it.next()) |kv| {
        for (kv.value_ptr.items) |b| {
            worklist.append(alloc, .{ .var_name = kv.key_ptr.*, .block = b }) catch {};
        }
    }
    while (worklist.items.len > 0) {
        const item = worklist.pop().?;
        for (c.dom_frontier[item.block]) |y| {
            if (hasPhi(phis.items, item.var_name, y)) continue;
            phis.append(alloc, .{ .var_name = item.var_name, .block = y }) catch {};
            worklist.append(alloc, .{ .var_name = item.var_name, .block = y }) catch {};
        }
    }
    // Reaching definitions with phis as definitions at block starts.
    const n = c.blocks.len;
    const outs = alloc.alloc(std.StringHashMap(cfg.DefSite), n) catch return;
    for (outs) |*m| m.* = std.StringHashMap(cfg.DefSite).init(alloc);
    var changed = true;
    while (changed) {
        changed = false;
        for (c.blocks, 0..) |blk, bi| {
            var out = std.StringHashMap(cfg.DefSite).init(alloc);
            for (blk.preds.items) |p| {
                var pit = outs[p].iterator();
                while (pit.next()) |kv| {
                    out.put(kv.key_ptr.*, kv.value_ptr.*) catch {};
                }
            }
            for (phis.items) |phi| {
                if (phi.block == bi) {
                    out.put(phi.var_name, .{ .block = @intCast(bi), .stmt_index = cfg.PHI_DEF_INDEX }) catch {};
                }
            }
            for (per_block_defs[bi]) |rec| {
                out.put(rec.var_name, .{ .block = @intCast(bi), .stmt_index = rec.stmt_index }) catch {};
            }
            if (!mapsEqual(&out, &outs[bi])) {
                outs[bi] = out;
                changed = true;
            }
        }
    }
    // Fill operands from predecessor OUT maps.
    for (phis.items) |*phi| {
        const ops = alloc.alloc(cfg.PhiOperand, c.blocks[phi.block].preds.items.len) catch continue;
        for (c.blocks[phi.block].preds.items, 0..) |p, pi| {
            ops[pi] = .{ .pred = p, .def = outs[p].get(phi.var_name) };
        }
        phi.operands = ops;
    }
    c.phis = phis.toOwnedSlice(alloc) catch &.{};
}

fn analyze(alloc: std.mem.Allocator, c: *cfg.FuncCfg) void {
    c.idom = computeIdom(alloc, c.blocks, c.entry);
    c.dom_frontier = computeFrontier(alloc, c);
    insertPhis(alloc, c);
}

pub fn buildAll(alloc: std.mem.Allocator, prog: *ast.Program) ![]cfg.FuncCfg {
    var list: std.ArrayList(cfg.FuncCfg) = .empty;
    var main_cfg = cfg.buildForBody(alloc, null, prog.effectiveMainBody());
    analyze(alloc, &main_cfg);
    try list.append(alloc, main_cfg);
    for (prog.funcs) |f| {
        var fc = cfg.buildForBody(alloc, f, f.body);
        analyze(alloc, &fc);
        try list.append(alloc, fc);
    }
    for (prog.classes) |cl| {
        for (cl.methods) |m| {
            var fc = cfg.buildForBody(alloc, m, m.body);
            analyze(alloc, &fc);
            try list.append(alloc, fc);
        }
    }
    return list.toOwnedSlice(alloc);
}
