//! Module Store REST client and local store scanning.
//! Default base https://ko-lang.ai.studio (env KO_MODULE_STORE_URL overrides).
//! Local store: <cwd>/.ko/modules/<name>/module.json (legacy src/modules also scanned).
const std = @import("std");
const env_mod = @import("../core/env.zig");

pub const Manifest = struct {
    name: []const u8,
    version: []const u8 = "0.0.0",
    language: []const u8 = "zig",
    dir_path: []const u8 = "",
};

pub const NetworkError = error{NetworkFailed};

pub fn baseUrl(alloc: std.mem.Allocator, io: std.Io) []const u8 {
    var map = env_mod.globalMap(alloc, io) catch return "https://ko-lang.ai.studio";
    defer map.deinit();
    if (map.get("KO_MODULE_STORE_URL")) |v| {
        if (v.len > 0) return alloc.dupe(u8, v) catch return "https://ko-lang.ai.studio";
    }
    return "https://ko-lang.ai.studio";
}

pub fn cwdAlloc(alloc: std.mem.Allocator, io: std.Io) ![]const u8 {
    return std.process.currentPathAlloc(io, alloc);
}

pub fn storeRoot(alloc: std.mem.Allocator, io: std.Io) ![]const u8 {
    const cwd = try cwdAlloc(alloc, io);
    return std.fmt.allocPrint(alloc, "{s}/.ko/modules", .{cwd});
}

fn readManifestAt(alloc: std.mem.Allocator, io: std.Io, dir_path: []const u8) ?Manifest {
    const path = std.fmt.allocPrint(alloc, "{s}/module.json", .{dir_path}) catch return null;
    const content = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 * 1024)) catch return null;
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, content, .{}) catch return null;
    defer parsed.deinit();
    const obj = parsed.value.object;
    const name_v = obj.get("name") orelse return null;
    if (name_v != .string) return null;
    const ver_v = obj.get("version");
    const lang_v = obj.get("language");
    return .{
        .name = name_v.string,
        .version = if (ver_v != null and ver_v.? == .string) ver_v.?.string else "0.0.0",
        .language = if (lang_v != null and lang_v.? == .string) lang_v.?.string else "zig",
        .dir_path = dir_path,
    };
}

pub fn findManifest(alloc: std.mem.Allocator, io: std.Io, name: []const u8) ?Manifest {
    const root = storeRoot(alloc, io) catch return null;
    const cand = std.fmt.allocPrint(alloc, "{s}/{s}", .{ root, name }) catch return null;
    if (readManifestAt(alloc, io, cand)) |m| return m;
    const legacy = std.fmt.allocPrint(alloc, "src/modules/{s}", .{name}) catch return null;
    return readManifestAt(alloc, io, legacy);
}

pub fn scanManifests(alloc: std.mem.Allocator, io: std.Io) []Manifest {
    var out: std.ArrayList(Manifest) = .empty;
    const roots = [_][]const u8{ storeRootOrEmpty(alloc, io), "src/modules" };
    for (roots) |root| {
        if (root.len == 0) continue;
        var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var iter = dir.iterate();
        while (iter.next(io) catch null) |entry| {
            if (entry.kind != .directory) continue;
            const full = std.fmt.allocPrint(alloc, "{s}/{s}", .{ root, entry.name }) catch continue;
            if (readManifestAt(alloc, io, full)) |m| {
                out.append(alloc, m) catch continue;
            }
        }
    }
    return out.toOwnedSlice(alloc) catch &.{} ;
}

fn storeRootOrEmpty(alloc: std.mem.Allocator, io: std.Io) []const u8 {
    return storeRoot(alloc, io) catch "";
}

fn fetchUrl(alloc: std.mem.Allocator, io: std.Io, url: []const u8) NetworkError![]u8 {
    var client = std.http.Client{ .allocator = alloc, .io = io };
    defer client.deinit();
    var bw = std.Io.Writer.Allocating.init(alloc);
    const res = client.fetch(.{
        .location = .{ .url = url },
        .response_writer = &bw.writer,
    }) catch return error.NetworkFailed;
    if (@intFromEnum(res.status) < 200 or @intFromEnum(res.status) >= 300) return error.NetworkFailed;
    return bw.toOwnedSlice() catch return error.NetworkFailed;
}

pub fn fetchList(alloc: std.mem.Allocator, io: std.Io) NetworkError![]u8 {
    const url = std.fmt.allocPrint(alloc, "{s}/api/module", .{baseUrl(alloc, io)}) catch return error.NetworkFailed;
    return fetchUrl(alloc, io, url);
}

pub fn fetchDetail(alloc: std.mem.Allocator, io: std.Io, name: []const u8) NetworkError![]u8 {
    const url = std.fmt.allocPrint(alloc, "{s}/api/module/{s}", .{ baseUrl(alloc, io), name }) catch return error.NetworkFailed;
    return fetchUrl(alloc, io, url);
}
