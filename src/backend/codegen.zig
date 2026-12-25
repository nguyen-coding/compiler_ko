//! Backend facade: select the target emitter, write the generated
//! Zig source plus the embedded runtime into a cache directory, link
//! it with zig build-exe into a native binary, and run it.
const std = @import("std");
const builtin = @import("builtin");
const ast = @import("../frontend/ast.zig");
const tc = @import("../semantic/type_checker.zig");
const diag_mod = @import("../diagnostics.zig");
const emit_x86_64 = @import("emit_x86_64.zig");
const emit_aarch64 = @import("emit_aarch64.zig");
const koabi = @import("emit_koabi_x86_64.zig");
const koabi_aarch64 = @import("emit_koabi_aarch64.zig");
const ssa_ir = @import("../ir/ssa.zig");
const env_mod = @import("../core/env.zig");

pub const Mode = emit_x86_64.Mode;
pub const Options = emit_x86_64.Options;

const runtime_src = @embedFile("../runtime/gen_runtime.zig");
const value_src = @embedFile("../core/value.zig");
const backend_version = "ko-backend-v1";

pub fn generateSource(alloc: std.mem.Allocator, prog: *ast.Program, world: *tc.World, holder: *diag_mod.Holder, opts: Options) diag_mod.CompileError![]const u8 {
    if (comptime builtin.cpu.arch == .aarch64) {
        return emit_aarch64.generate(alloc, prog, world, holder, opts);
    }
    return emit_x86_64.generate(alloc, prog, world, holder, opts);
}

pub const BuildResult = struct {
    exe_path: []const u8,
    cache_dir: []const u8,
};

fn fnvHash(data: []const u8, seed: u64) u64 {
    var hash = seed;
    for (data) |byte| {
        hash ^= byte;
        hash *%= 1099511628211;
    }
    return hash;
}

fn writeTextFile(dir: std.Io.Dir, io: std.Io, alloc: std.mem.Allocator, rel_path: []const u8, text: []const u8) diag_mod.CompileError!void {
    _ = alloc;
    var file = dir.createFile(io, rel_path, .{ .truncate = true }) catch return error.KoCompile;
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var w = file.writer(io, &buf);
    w.interface.writeAll(text) catch return error.KoCompile;
    w.interface.flush() catch return error.KoCompile;
}

pub fn emitNative(alloc: std.mem.Allocator, io: std.Io, generated_source: []const u8, holder: *diag_mod.Holder) diag_mod.CompileError!BuildResult {
    var hash: u64 = 1469598103934665603;
    hash = fnvHash(backend_version, hash);
    hash = fnvHash(runtime_src, hash);
    hash = fnvHash(value_src, hash);
    hash = fnvHash(generated_source, hash);
    const hash_text = std.fmt.allocPrint(alloc, "{x:0>16}", .{hash}) catch return error.KoCompile;
    const cwd = std.process.currentPathAlloc(io, alloc) catch return error.KoCompile;
    const cache_rel = std.fmt.allocPrint(alloc, ".ko_cache/{s}", .{hash_text}) catch return error.KoCompile;
    const cache_abs = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cwd, cache_rel }) catch return error.KoCompile;

    var cache_dir = std.Io.Dir.cwd().createDirPathOpen(io, cache_rel, .{}) catch {
        holder.set("BuildFailed", "E2007", "cannot create backend cache directory", 1, 1, "") catch {};
        return error.KoCompile;
    };
    defer cache_dir.close(io);
    cache_dir.createDirPath(io, "src/runtime") catch {};
    cache_dir.createDirPath(io, "src/core") catch {};
    try writeTextFile(cache_dir, io, alloc, "main.zig", generated_source);
    try writeTextFile(cache_dir, io, alloc, "src/runtime/gen_runtime.zig", runtime_src);
    try writeTextFile(cache_dir, io, alloc, "src/core/value.zig", value_src);

    const exe_name: []const u8 = if (builtin.os.tag == .windows) "prog.exe" else "prog";
    const exe_path = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cache_abs, exe_name }) catch return error.KoCompile;
    cache_dir.access(io, exe_name, .{}) catch {
        const main_path = std.fmt.allocPrint(alloc, "{s}/main.zig", .{cache_abs}) catch return error.KoCompile;
        const emit_arg = std.fmt.allocPrint(alloc, "-femit-bin={s}", .{exe_path}) catch return error.KoCompile;
        var env_map = env_mod.globalMap(alloc, io) catch {
            holder.set("BuildFailed", "E2007", "cannot read process environment", 1, 1, "") catch {};
            return error.KoCompile;
        };
        defer env_map.deinit();
        const zig_path = env_mod.resolveOnPath(alloc, io, &env_map, "zig");
        const run_res = std.process.run(alloc, io, .{
            .argv = &.{ zig_path, "build-exe", main_path, emit_arg, "-lc" },
            .environ_map = &env_map,
        }) catch |err| {
            const emsg = std.fmt.allocPrint(alloc, "failed to run zig build-exe for the generated program: {t} (zig={s})", .{ err, zig_path }) catch "failed to run zig build-exe";
            holder.set("BuildFailed", "E2007", emsg, 1, 1, "") catch {};
            return error.KoCompile;
        };
        const ok = switch (run_res.term) {
            .exited => |code| code == 0,
            else => false,
        };
        if (!ok) {
            const excerpt_len = @min(run_res.stderr.len, 1500);
            const msg = std.fmt.allocPrint(alloc, "native build failed: {s}", .{run_res.stderr[0..excerpt_len]}) catch "native build failed";
            holder.set("BuildFailed", "E2007", msg, 1, 1, "") catch {};
            return error.KoCompile;
        }
    };
    return .{ .exe_path = exe_path, .cache_dir = cache_abs };
}

pub const buildNative = emitNative;

/// Selects the KO-ABI x86_64 emitter when KO_BACKEND=koabi is set in the
/// environment; otherwise the Zig-source transpile path. The KO-ABI
/// path rejects programs outside its documented subset instead of
/// silently falling back when explicitly requested.
pub fn emitNativeProgram(alloc: std.mem.Allocator, io: std.Io, generated_source: []const u8, holder: *diag_mod.Holder, prog: *ast.Program, world: *tc.World, ssa_seqs: *ssa_ir.SeqMap, source_name: []const u8) diag_mod.CompileError!BuildResult {
    const use_koabi = blk: {
        var env_map = env_mod.globalMap(alloc, io) catch break :blk false;
        defer env_map.deinit();
        const v = env_map.get("KO_BACKEND") orelse break :blk false;
        break :blk std.mem.eql(u8, v, "koabi") or std.mem.eql(u8, v, "koabi-aarch64");
    };
    if (use_koabi) {
        const is_aarch64 = blk2: {
            var env_map2 = env_mod.globalMap(alloc, io) catch break :blk2 false;
            defer env_map2.deinit();
            const v2 = env_map2.get("KO_BACKEND") orelse break :blk2 false;
            break :blk2 std.mem.eql(u8, v2, "koabi-aarch64");
        };
        if (is_aarch64) {
            const r = koabi_aarch64.emitKoabiAarch64(alloc, io, prog, world, ssa_seqs, holder, source_name) catch return error.KoCompile;
            return .{ .exe_path = r.exe_path, .cache_dir = r.cache_dir };
        }
        const r = koabi.emitKoabi(alloc, io, prog, world, ssa_seqs, holder, source_name) catch return error.KoCompile;
        return .{ .exe_path = r.exe_path, .cache_dir = r.cache_dir };
    }
    return emitNative(alloc, io, generated_source, holder);
}

/// Runs a compiled program with inherited stdin; stdout/stderr are
/// captured through temp files and forwarded to our own streams.
/// repl_state_path is passed as argv[1] in REPL mode (null otherwise).
pub fn runNativeProgram(alloc: std.mem.Allocator, io: std.Io, exe_path: []const u8, repl_state_path: ?[]const u8) u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    argv.append(alloc, exe_path) catch return 3;
    if (repl_state_path) |sp| argv.append(alloc, sp) catch return 3;
    var env_map = env_mod.globalMap(alloc, io) catch return 3;
    defer env_map.deinit();
    const is_tty = std.Io.File.stdout().isTty(io) catch false;
    if (is_tty) {
        var child = std.process.spawn(io, .{
            .argv = argv.items,
            .environ_map = &env_map,
        }) catch return 3;
        const term = child.wait(io) catch return 3;
        return switch (term) {
            .exited => |code| code,
            else => 3,
        };
    }
    const cwd_dir = std.Io.Dir.cwd();
    var hash: u64 = 1469598103934665603;
    for (exe_path) |b| {
        hash ^= b;
        hash *%= 1099511628211;
    }
    const suffix = std.fmt.allocPrint(alloc, "{x:0>8}", .{@as(u32, @intCast(hash & 0xFFFFFFFF))}) catch return 3;
    const out_rel = std.fmt.allocPrint(alloc, ".ko_cache/run_stdout_{s}.tmp", .{suffix}) catch return 3;
    const err_rel = std.fmt.allocPrint(alloc, ".ko_cache/run_stderr_{s}.tmp", .{suffix}) catch return 3;
    var out_file = cwd_dir.createFile(io, out_rel, .{ .truncate = true }) catch return 3;
    defer out_file.close(io);
    var err_file = cwd_dir.createFile(io, err_rel, .{ .truncate = true }) catch return 3;
    defer err_file.close(io);
    var child = std.process.spawn(io, .{
        .argv = argv.items,
        .environ_map = &env_map,
        .stdout = .{ .file = out_file },
        .stderr = .{ .file = err_file },
    }) catch return 3;
    const term = child.wait(io) catch return 3;
    if (cwd_dir.readFileAlloc(io, out_rel, alloc, .limited(1024 * 1024 * 1024))) |data| {
        var wbuf: [8192]u8 = undefined;
        var w = std.Io.File.stdout().writer(io, &wbuf);
        w.interface.writeAll(data) catch {};
        w.interface.flush() catch {};
    } else |_| {}
    if (cwd_dir.readFileAlloc(io, err_rel, alloc, .limited(1024 * 1024 * 1024))) |data| {
        var wbuf: [8192]u8 = undefined;
        var w = std.Io.File.stderr().writer(io, &wbuf);
        w.interface.writeAll(data) catch {};
        w.interface.flush() catch {};
    } else |_| {}
    return switch (term) {
        .exited => |code| code,
        else => 3,
    };
}
