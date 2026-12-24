//! Compile-time import resolution: builtins plus local store manifests.
//! Native shared-library loading for installed modules is intentionally
//! left empty in this build (see loader.zig); an import of an installed
//! module resolves its manifest here and fails at call time in runtime.
const std = @import("std");
const store = @import("module_store.zig");

pub const builtin_modules = [_][]const u8{ "Random", "Os", "Website" };

pub fn isBuiltin(name: []const u8) bool {
    for (builtin_modules) |b| {
        if (std.mem.eql(u8, b, name)) return true;
    }
    return false;
}

pub fn resolveImport(alloc: std.mem.Allocator, io: std.Io, module_name: []const u8) bool {
    if (isBuiltin(module_name)) return true;
    return store.findManifest(alloc, io, module_name) != null;
}
