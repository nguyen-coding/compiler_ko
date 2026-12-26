//! CLI surface tests (help/version/completion/usage errors).
const std = @import("std");
const builtin = @import("builtin");
const src = @import("src");

fn koExe() []const u8 {
    return if (builtin.os.tag == .windows) "zig-out/bin/ko.exe" else "zig-out/bin/ko";
}

const CliResult = struct { exit_code: u8, stdout: []u8, stderr: []u8 };

fn runCli(alloc: std.mem.Allocator, io: std.Io, args: []const []const u8) !CliResult {
    var env_map = try src.env.globalMap(alloc, std.testing.io);
    defer env_map.deinit();
    const res = try std.process.run(alloc, io, .{ .argv = args, .environ_map = &env_map });
    const code: u8 = switch (res.term) {
        .exited => |c| c,
        else => 3,
    };
    return .{ .exit_code = code, .stdout = res.stdout, .stderr = res.stderr };
}

test "help and version" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const help = try runCli(alloc, std.testing.io, &.{ koExe(), "--help" });
    try std.testing.expectEqual(@as(u8, 0), help.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, help.stdout, "ko module install") != null);
    const ver = try runCli(alloc, std.testing.io, &.{ koExe(), "--version" });
    try std.testing.expectEqual(@as(u8, 0), ver.exit_code);
    try std.testing.expect(std.mem.startsWith(u8, ver.stdout, "ko "));
    try std.testing.expect(std.mem.startsWith(u8, ver.stdout, "ko 0.1.0"));
}

test "version is unified on 0.1.0" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const ver = try runCli(alloc, std.testing.io, &.{ koExe(), "--version" });
    try std.testing.expectEqual(@as(u8, 0), ver.exit_code);
    try std.testing.expect(std.mem.startsWith(u8, ver.stdout, "ko 0.1.0\n"));
}

test "no args and unknown flags are usage errors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const none_res = try runCli(alloc, std.testing.io, &.{koExe()});
    try std.testing.expectEqual(@as(u8, 1), none_res.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, none_res.stderr, "UsageError [E2001]") != null);
    try std.testing.expect(std.mem.indexOf(u8, none_res.stderr, "= no command specified") != null);
    const bogus = try runCli(alloc, std.testing.io, &.{ koExe(), "--bogus" });
    try std.testing.expectEqual(@as(u8, 1), bogus.exit_code);
}

test "shell completion scripts" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const bash = try runCli(alloc, std.testing.io, &.{ koExe(), "--generate-completion", "bash" });
    try std.testing.expectEqual(@as(u8, 0), bash.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, bash.stdout, "compgen") != null);
    try std.testing.expect(std.mem.indexOf(u8, bash.stdout, "module") != null);
    const zsh = try runCli(alloc, std.testing.io, &.{ koExe(), "--generate-completion", "zsh" });
    try std.testing.expectEqual(@as(u8, 0), zsh.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, zsh.stdout, "compdef") != null);
    try std.testing.expect(std.mem.indexOf(u8, zsh.stdout, "module") != null);
    const fish = try runCli(alloc, std.testing.io, &.{ koExe(), "--generate-completion", "fish" });
    try std.testing.expectEqual(@as(u8, 0), fish.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, fish.stdout, "complete -c ko") != null);
    try std.testing.expect(std.mem.indexOf(u8, fish.stdout, "install") != null);
    const bad = try runCli(alloc, std.testing.io, &.{ koExe(), "--generate-completion", "tcsh" });
    try std.testing.expectEqual(@as(u8, 1), bad.exit_code);
}

test "repl exits cleanly on empty stdin" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    // std.process.run ignores stdin -> REPL reads EOF immediately and prints bye.
    const res = try runCli(alloc, std.testing.io, &.{ koExe(), "repl" });
    try std.testing.expectEqual(@as(u8, 0), res.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, res.stdout, "ko repl") != null);
    try std.testing.expect(std.mem.indexOf(u8, res.stdout, "bye") != null);
}

test "ko build produces standalone executable that runs without ko" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const ext = if (builtin.os.tag == .windows) ".exe" else "";
    const dest = "build/simple" ++ ext;
    std.Io.Dir.cwd().deleteFile(std.testing.io, dest) catch {};

    const build_res = try runCli(alloc, std.testing.io, &.{ koExe(), "build", "examples/simple.ko" });
    try std.testing.expectEqual(@as(u8, 0), build_res.exit_code);
    try std.testing.expect(std.mem.indexOf(u8, build_res.stdout, "Built standalone: build/simple") != null);

    // Standalone artifact runs embedded program without ko present.
    const exe = if (builtin.os.tag == .windows) "build/simple.exe" else "build/simple";
    const run_res = try std.process.run(alloc, std.testing.io, .{
        .argv = &.{ exe },
        .environ_map = null,
    });
    const code: u8 = switch (run_res.term) {
        .exited => |c| c,
        else => 3,
    };
    try std.testing.expectEqual(@as(u8, 0), code);
    try std.testing.expect(std.mem.indexOf(u8, run_res.stdout, "Hello World") != null);

    std.Io.Dir.cwd().deleteFile(std.testing.io, dest) catch {};
}

test "module install offline from local dir" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var env_map = try src.env.globalMap(alloc, std.testing.io);
    defer env_map.deinit();
    try env_map.put("KO_MODULE_LOCAL_DIR", "local_modules");
    const res = try std.process.run(alloc, std.testing.io, .{
        .argv = &.{ koExe(), "module", "install", "mymod" },
        .environ_map = &env_map,
    });
    const code: u8 = switch (res.term) {
        .exited => |c| c,
        else => 3,
    };
    try std.testing.expectEqual(@as(u8, 0), code);
    try std.testing.expect(std.mem.indexOf(u8, res.stdout, "Installed mymod v1.2.3") != null);
    std.Io.Dir.cwd().deleteTree(std.testing.io, ".ko/modules/mymod") catch {};
}
