//! Native module loader plug-in point.
//! Per project direction, native modules are left empty in this build:
//! no shared library is compiled or loaded. The ABI version constant
//! and entry names follow detail ABI.md for future filling.
const std = @import("std");

pub const abi_version: u32 = 1;
pub const version_export = "ko_abi_version";
pub const call_export = "ko_module_call";

pub const LoadError = error{ModuleNotLoaded};

pub fn loadModule(comptime T: type, alloc: std.mem.Allocator, path: []const u8) LoadError!T {
    _ = T;
    _ = alloc;
    _ = path;
    return error.ModuleNotLoaded;
}
