//! Compiler entry point: standalone-footer priority, CLI dispatch,
//! and the shared compile+run pipeline (file / inline / REPL / standalone).
const std = @import("std");
const builtin = @import("builtin");
const cli = @import("cli.zig");
const diag_mod = @import("diagnostics.zig");
const lexer = @import("frontend/lexer.zig");
const parser = @import("frontend/parser.zig");
const ast = @import("frontend/ast.zig");
const resolver = @import("semantic/resolver.zig");
const pass_manager = @import("ir/pass_manager.zig");
const codegen = @import("backend/codegen.zig");
const standalone = @import("backend/standalone.zig");
const installer = @import("import_subsystem/installer.zig");
const rt = @import("runtime/gen_runtime.zig");

pub fn main(init: std.process.Init) void {
    std.process.exit(realMain(init.minimal.args));
}

const CompileOutcome = struct {
    exit_code: u8,
    compiled: bool,
};

fn stderrPrint(io: std.Io, comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    var w = std.Io.File.stderr().writer(io, &buf);
    w.interface.print(fmt, args) catch {};
    w.interface.flush() catch {};
}

fn realMain(args: std.process.Args) u8 {
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const alloc = arena_state.allocator();
    var threaded = std.Io.Threaded.init(alloc, .{});
    defer threaded.deinit();
    const io = threaded.io();

    // Standalone artifacts (and copies of this binary with a footer)
    // run their embedded program before any argv handling.
    if (std.process.executablePathAlloc(io, alloc)) |exe_path| {
        if (standalone.readFooter(alloc, io, exe_path)) |footer| {
            if (footer) |f| return executeSourceText(alloc, io, f.source, "<standalone>");
        } else |foot_err| {
            if (foot_err == error.CorruptFooter) {
                stderrPrint(io, "BuildFailed [E2007]: corrupt standalone footer in '{s}': payload length does not match file size\n  = hint: rebuild the artifact with 'ko build <file.ko>' using the original ko binary\n", .{exe_path});
                return 1;
            }
        }
    } else |_| {}

    var args_list: std.ArrayList([]const u8) = .empty;
    var args_it = std.process.Args.Iterator.initAllocator(args, alloc) catch return 1;
    defer args_it.deinit();
    _ = args_it.next();
    while (args_it.next()) |a| {
        args_list.append(alloc, alloc.dupe(u8, a) catch continue) catch {};
    }
    const cmd = cli.parseArgs(args_list.items);

    var out_buf: [8192]u8 = undefined;
    var out_w = std.Io.File.stdout().writer(io, &out_buf);
    switch (cmd) {
        .help => {
            cli.printHelp(&out_w.interface) catch {};
            out_w.interface.flush() catch {};
            return 0;
        },
        .version => {
            cli.printVersion(&out_w.interface) catch {};
            out_w.interface.flush() catch {};
            return 0;
        },
        .none => {
            var ebuf: [4096]u8 = undefined;
            var ew = std.Io.File.stderr().writer(io, &ebuf);
            cli.printUsage(&ew.interface) catch {};
            ew.interface.writeAll("UsageError [E2001]\n    = no command specified\n    = hint: run 'ko --help' or 'ko run <file.ko>'\n") catch {};
            ew.interface.flush() catch {};
            return 1;
        },
        .usage_error => |msg| {
            stderrPrint(io, "UsageError [E2001]\n    = {s}\n    = hint: check the command syntax\n", .{msg});
            var ebuf: [4096]u8 = undefined;
            var ew = std.Io.File.stderr().writer(io, &ebuf);
            cli.printUsage(&ew.interface) catch {};
            ew.interface.flush() catch {};
            return 1;
        },
        .completion => |shell| {
            const ok = cli.completionScript(shell, &out_w.interface) catch false;
            out_w.interface.flush() catch {};
            if (!ok) {
                stderrPrint(io, "UsageError [E2001]: unsupported shell '{s}'\n", .{shell});
                return 1;
            }
            return 0;
        },
        .run_file => |path| return runFileArg(alloc, io, path, false),
        .run_inline => |arg| return runFileArg(alloc, io, arg, true),
        .repl => return runRepl(alloc, io),
        .build => |path| return buildStandaloneCmd(alloc, io, path),
        .module_install => |name| return installer.installLibrary(alloc, io, name),
        .module_list => {
            const rc = installer.listModules(alloc, io, &out_w.interface);
            out_w.interface.flush() catch {};
            return rc;
        },
        .module_search => |query| {
            const rc = installer.searchLibraries(alloc, io, query, &out_w.interface);
            out_w.interface.flush() catch {};
            return rc;
        },
        .module_plugins => {
            const rc = installer.listPlugins(alloc, io, &out_w.interface);
            out_w.interface.flush() catch {};
            return rc;
        },
    }
}

const FileReadError = error{FileFailed};

fn isAbsolutePath(path: []const u8) bool {
    if (path.len == 0) return false;
    if (path[0] == '/' or path[0] == '\\') return true;
    if (path.len >= 2 and path[1] == ':') return true;
    return false;
}

fn readSourceFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8) FileReadError![]u8 {
    if (isAbsolutePath(path)) {
        var file = std.Io.Dir.openFileAbsolute(io, path, .{}) catch return error.FileFailed;
        defer file.close(io);
        const stat = file.stat(io) catch return error.FileFailed;
        if (stat.size > 10 * 1024 * 1024) return error.FileFailed;
        const rbuf = alloc.alloc(u8, 8192) catch return error.FileFailed;
        var reader = file.reader(io, rbuf);
        return reader.interface.readAllocAll(alloc, @intCast(stat.size)) catch return error.FileFailed;
    }
    return std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(10 * 1024 * 1024)) catch return error.FileFailed;
}

fn fileExists(io: std.Io, path: []const u8) bool {
    if (isAbsolutePath(path)) {
        std.Io.Dir.accessAbsolute(io, path, .{}) catch |err| {
            if (err == error.FileNotFound) return false;
            return false;
        };
        return true;
    }
    std.Io.Dir.cwd().access(io, path, .{}) catch |err| {
        if (err == error.FileNotFound) return false;
        return false;
    };
    return true;
}

fn runFileArg(alloc: std.mem.Allocator, io: std.Io, arg: []const u8, allow_inline: bool) u8 {
    const looks_file = std.mem.endsWith(u8, arg, ".ko") or fileExists(io, arg);
    if (looks_file or !allow_inline) {
        const source = readSourceFile(alloc, io, arg) catch {
            stderrPrint(io, "FileError [E2002]: cannot read file '{s}'\n", .{arg});
            return 1;
        };
        return executeSourceText(alloc, io, source, arg);
    }
    return executeSourceText(alloc, io, arg, "<repl>");
}

fn executeSourceText(alloc: std.mem.Allocator, io: std.Io, source: []const u8, source_name: []const u8) u8 {
    var holder = diag_mod.Holder{ .source_text = source };
    const toks = lexer.tokenize(alloc, source_name, source, &holder) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    var prog = parser.parse(alloc, toks, source_name, &holder) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    const outcome = compileAndRun(alloc, io, &prog, source, source_name, .run, &.{}, null, null, null);
    return outcome.exit_code;
}

fn compileAndRun(alloc: std.mem.Allocator, io: std.Io, prog: *ast.Program, source_text: []const u8, source_name: []const u8, mode: codegen.Mode, repl_state: []const rt.ReplVar, repl_state_path: ?[]const u8, main_override: ?[]*ast.Stmt, catches_override: ?[]*ast.Stmt) CompileOutcome {
    var holder = diag_mod.Holder{ .source_text = source_text };
    const world = resolver.resolve(alloc, io, prog, &holder, source_name) catch {
        diag_mod.printHolder(io, &holder);
        return .{ .exit_code = 2, .compiled = false };
    };
    var ir_module = pass_manager.runPipeline(alloc, prog, world, &holder) catch {
        diag_mod.printHolder(io, &holder);
        return .{ .exit_code = 2, .compiled = false };
    };
    const generated = codegen.generateSource(alloc, prog, world, &holder, .{
        .source_name = source_name,
        .mode = mode,
        .repl_state = repl_state,
        .main_body_override = main_override,
        .global_catches_override = catches_override,
        .ssa_seqs = &ir_module.ssa_seqs,
    }) catch {
        diag_mod.printHolder(io, &holder);
        return .{ .exit_code = 2, .compiled = false };
    };
    const built = codegen.emitNativeProgram(alloc, io, generated, &holder, prog, world, &ir_module.ssa_seqs, source_name) catch {
        diag_mod.printHolder(io, &holder);
        return .{ .exit_code = 1, .compiled = false };
    };
    const rc = codegen.runNativeProgram(alloc, io, built.exe_path, repl_state_path);
    return .{ .exit_code = rc, .compiled = true };
}

fn buildStandaloneCmd(alloc: std.mem.Allocator, io: std.Io, path: []const u8) u8 {
    const source = readSourceFile(alloc, io, path) catch {
        stderrPrint(io, "FileError [E2002]: cannot read file '{s}'\n", .{path});
        return 1;
    };
    var holder = diag_mod.Holder{ .source_text = source };
    const toks = lexer.tokenize(alloc, path, source, &holder) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    var prog = parser.parse(alloc, toks, path, &holder) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    const world = resolver.resolve(alloc, io, &prog, &holder, path) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    var ir_module = pass_manager.runPipeline(alloc, &prog, world, &holder) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    const generated = codegen.generateSource(alloc, &prog, world, &holder, .{ .source_name = path, .mode = .run, .ssa_seqs = &ir_module.ssa_seqs }) catch {
        diag_mod.printHolder(io, &holder);
        return 2;
    };
    const built = codegen.emitNativeProgram(alloc, io, generated, &holder, &prog, world, &ir_module.ssa_seqs, path) catch {
        diag_mod.printHolder(io, &holder);
        return 1;
    };
    const exe_data = blk: {
        var f = std.Io.Dir.openFileAbsolute(io, built.exe_path, .{}) catch {
            stderrPrint(io, "BuildFailed [E2007]: cannot read built executable\n", .{});
            return 1;
        };
        defer f.close(io);
        const stat = f.stat(io) catch return 1;
        const rbuf = alloc.alloc(u8, 8192) catch return 1;
        var reader = f.reader(io, rbuf);
        break :blk reader.interface.readAllocAll(alloc, @intCast(stat.size)) catch return 1;
    };
    // Destination: build/<stem> (+ .exe on Windows so it is runnable).
    var base = path;
    if (std.mem.lastIndexOfAny(u8, base, "/\\")) |idx| base = base[idx + 1 ..];
    if (std.mem.endsWith(u8, base, ".ko")) base = base[0 .. base.len - 3];
    const ext: []const u8 = if (builtin.os.tag == .windows) ".exe" else "";
    const dest_rel = std.fmt.allocPrint(alloc, "build/{s}{s}", .{ base, ext }) catch return 1;
    std.Io.Dir.cwd().createDirPath(io, "build") catch {};
    {
        var f = std.Io.Dir.cwd().createFile(io, dest_rel, .{ .truncate = true }) catch {
            stderrPrint(io, "BuildFailed [E2007]: cannot write standalone artifact '{s}'\n", .{dest_rel});
            return 1;
        };
        defer f.close(io);
        var wbuf: [8192]u8 = undefined;
        var w = f.writer(io, &wbuf);
        w.interface.writeAll(exe_data) catch return 1;
        w.interface.flush() catch return 1;
    }
    standalone.appendFooter(io, dest_rel, source) catch {
        stderrPrint(io, "BuildFailed [E2007]: cannot append standalone footer\n", .{});
        return 1;
    };
    if (builtin.os.tag != .windows) {
        _ = std.process.run(alloc, io, .{ .argv = &.{ "chmod", "+x", dest_rel } }) catch {};
    }
    var obuf: [1024]u8 = undefined;
    var ow = std.Io.File.stdout().writer(io, &obuf);
    ow.interface.print("Built standalone: {s}\n", .{dest_rel}) catch {};
    ow.interface.flush() catch {};
    return 0;
}

fn appendStmts(alloc: std.mem.Allocator, list: []*ast.Stmt, add: []*ast.Stmt) []*ast.Stmt {
    if (add.len == 0) return list;
    const out = alloc.alloc(*ast.Stmt, list.len + add.len) catch return list;
    @memcpy(out[0..list.len], list);
    @memcpy(out[list.len..], add);
    return out;
}

fn trimSpace(s: []const u8) []const u8 {
    var start: usize = 0;
    var end: usize = s.len;
    while (start < end and (s[start] == ' ' or s[start] == '\t' or s[start] == '\r')) start += 1;
    while (end > start and (s[end - 1] == ' ' or s[end - 1] == '\t' or s[end - 1] == '\r')) end -= 1;
    return s[start..end];
}

fn writeOut(io: std.Io, text: []const u8) void {
    var buf: [8192]u8 = undefined;
    var w = std.Io.File.stdout().writer(io, &buf);
    w.interface.writeAll(text) catch {};
    w.interface.flush() catch {};
}

fn blockComplete(text: []const u8) bool {
    var depth_sq: i32 = 0;
    var depth_br: i32 = 0;
    var depth_pa: i32 = 0;
    var quote: u8 = 0;
    var pipe_comment = false;
    var line_comment = false;
    var went_negative = false;
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (line_comment) {
            if (c == '\n') line_comment = false;
            i += 1;
            continue;
        }
        if (pipe_comment) {
            if (c == '|' or c == '\n') pipe_comment = false;
            i += 1;
            continue;
        }
        if (quote != 0) {
            if (c == '\\') {
                i += 2;
                continue;
            }
            if (c == quote) quote = 0;
            i += 1;
            continue;
        }
        switch (c) {
            '"', '\'' => quote = c,
            '|' => pipe_comment = true,
            '#' => line_comment = true,
            '[' => depth_sq += 1,
            ']' => {
                depth_sq -= 1;
                if (depth_sq < 0) went_negative = true;
            },
            '{' => depth_br += 1,
            '}' => {
                depth_br -= 1;
                if (depth_br < 0) went_negative = true;
            },
            '(' => depth_pa += 1,
            ')' => {
                depth_pa -= 1;
                if (depth_pa < 0) went_negative = true;
            },
            else => {},
        }
        i += 1;
    }
    return !went_negative and quote == 0 and !pipe_comment and !line_comment and depth_sq == 0 and depth_br == 0 and depth_pa == 0;
}

fn readReplLine(alloc: std.mem.Allocator, reader: *std.Io.File.Reader) ?[]u8 {
    var buf: std.ArrayList(u8) = .empty;
    while (true) {
        const b = reader.interface.takeByte() catch |e| {
            if (e == error.EndOfStream and buf.items.len == 0) return null;
            break;
        };
        if (b == '\n') {
            if (buf.items.len > 0 and buf.items[buf.items.len - 1] == '\r') _ = buf.pop();
            break;
        }
        buf.append(alloc, b) catch {};
    }
    return buf.toOwnedSlice(alloc) catch null;
}

fn runReplChunk(alloc: std.mem.Allocator, io: std.Io, chunk_text: []const u8, acc_funcs: *[]*ast.Stmt, acc_classes: *[]*ast.Stmt, acc_imports: *[]*ast.Stmt, state_vars: *[]rt.ReplVar, state_rel: []const u8) u8 {
    var holder = diag_mod.Holder{ .source_text = chunk_text };
    const toks = lexer.tokenize(alloc, "<repl>", chunk_text, &holder) catch {
        diag_mod.printHolder(io, &holder);
        stderrPrint(io, "exit code: 2\n", .{});
        return 2;
    };
    var prog = parser.parse(alloc, toks, "<repl>", &holder) catch {
        diag_mod.printHolder(io, &holder);
        stderrPrint(io, "exit code: 2\n", .{});
        return 2;
    };
    if (prog.effectiveMainBody().len == 0 and prog.funcs.len == 0 and prog.classes.len == 0 and prog.imports.len == 0 and prog.global_catches.len == 0) {
        return 0;
    }
    const merged_funcs = appendStmts(alloc, acc_funcs.*, prog.funcs);
    const merged_classes = appendStmts(alloc, acc_classes.*, prog.classes);
    const merged_imports = appendStmts(alloc, acc_imports.*, prog.imports);
    prog.funcs = merged_funcs;
    prog.classes = merged_classes;
    prog.imports = merged_imports;
    const body_override = prog.effectiveMainBody();
    const catches_override = prog.global_catches;
    const outcome = compileAndRun(alloc, io, &prog, chunk_text, "<repl>", .repl, state_vars.*, state_rel, body_override, catches_override);
    if (outcome.compiled) {
        acc_funcs.* = merged_funcs;
        acc_classes.* = merged_classes;
        acc_imports.* = merged_imports;
        if (std.Io.Dir.cwd().readFileAlloc(io, state_rel, alloc, .limited(16 * 1024 * 1024))) |state_text| {
            var tmp_ctx = rt.Ctx.init(alloc, io, "<repl-state>", 1);
            if (rt.readReplState(&tmp_ctx, state_text)) |vars| {
                state_vars.* = vars;
            } else |_| {}
        } else |_| {}
    }
    if (outcome.exit_code != 0) {
        stderrPrint(io, "exit code: {d}\n", .{outcome.exit_code});
    }
    return outcome.exit_code;
}

fn runRepl(alloc: std.mem.Allocator, io: std.Io) u8 {
    var acc_funcs: []*ast.Stmt = &.{};
    var acc_classes: []*ast.Stmt = &.{};
    var acc_imports: []*ast.Stmt = &.{};
    var state_vars: []rt.ReplVar = &.{};
    const state_rel = ".ko_repl_state.txt";
    var onebuf: [1]u8 = undefined;
    var reader = std.Io.File.stdin().reader(io, &onebuf);
    writeOut(io, "ko repl (type 'exit' to quit)\n");
    var chunk: std.ArrayList(u8) = .empty;
    var result: u8 = 0;
    while (true) {
        writeOut(io, if (chunk.items.len == 0) "ko> " else "... ");
        const line = readReplLine(alloc, &reader) orelse {
            if (chunk.items.len > 0 and blockComplete(chunk.items)) {
                const rc = runReplChunk(alloc, io, chunk.items, &acc_funcs, &acc_classes, &acc_imports, &state_vars, state_rel);
                if (rc == 5) result = 5;
            }
            if (result != 5) writeOut(io, "bye\n");
            break;
        };
        const trimmed = trimSpace(line);
        if (chunk.items.len == 0 and (std.mem.eql(u8, trimmed, "exit") or std.mem.eql(u8, trimmed, "quit"))) {
            writeOut(io, "bye\n");
            result = 0;
            break;
        }
        chunk.appendSlice(alloc, line) catch {};
        chunk.append(alloc, '\n') catch {};
        if (!blockComplete(chunk.items)) continue;
        const rc = runReplChunk(alloc, io, chunk.items, &acc_funcs, &acc_classes, &acc_imports, &state_vars, state_rel);
        chunk.clearRetainingCapacity();
        if (rc == 5) {
            result = 5;
            break;
        }
    }
    std.Io.Dir.cwd().deleteFile(io, state_rel) catch {};
    return result;
}

