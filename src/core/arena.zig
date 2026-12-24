//! Arena/GPA ownership helpers (SPEC IV.7.2): one arena for the whole
//! parse/compile phase, released in bulk; no per-node frees.
const std = @import("std");

pub fn makeArena(backing: std.mem.Allocator) std.heap.ArenaAllocator {
    return std.heap.ArenaAllocator.init(backing);
}

pub fn arenaAlloc(arena: *std.heap.ArenaAllocator) std.mem.Allocator {
    return arena.allocator();
}
