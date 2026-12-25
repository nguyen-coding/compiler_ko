const std = @import("std");

// force rebuild cache invalidation 2026-12-25

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    const exe = b.addExecutable(.{
        .name = "ko",
        .root_module = root_module,
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the compiler");
    run_step.dependOn(&run_cmd.step);

    const src_module = b.createModule(.{
        .root_source_file = b.path("src/testing_imports.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    const test_files = [_][]const u8{
        "testing/test_value.zig",
        "testing/test_frontend.zig",
        "testing/test_ir.zig",
        "testing/test_harness.zig",
        "testing/test_cli.zig",
        "testing/test_modules.zig",
    };
    const test_step = b.step("test", "Run all tests");
    const ir_test_step = b.step("test-ir", "Run IR tests only");
    for (test_files) |file| {
        const test_root = b.createModule(.{
            .root_source_file = b.path(file),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "src", .module = src_module }},
        });
        const test_exe = b.addTest(.{ .root_module = test_root });
        const test_run = b.addRunArtifact(test_exe);
        test_run.step.dependOn(b.getInstallStep());
        test_step.dependOn(&test_run.step);
        if (std.mem.eql(u8, file, "testing/test_ir.zig")) ir_test_step.dependOn(&test_run.step);
    }
}
