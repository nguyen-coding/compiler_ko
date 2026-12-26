//! Module install/list/search/plugins pipeline (detail INSTALL.md).
const std = @import("std");
const builtin = @import("builtin");
const store = @import("module_store.zig");
const env_mod = @import("../core/env.zig");

fn eprint(io: std.Io, comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    var w = std.Io.File.stderr().writer(io, &buf);
    w.interface.print(fmt, args) catch {};
    w.interface.flush() catch {};
}

pub fn validModuleName(name: []const u8) bool {
    if (name.len == 0 or name.len > 64) return false;
    for (name) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '-';
        if (!ok) return false;
    }
    return true;
}

fn collectZips(alloc: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, rel_prefix: []const u8, out: *std.ArrayList([]const u8)) void {
    var iter = dir.iterate();
    while (iter.next(io) catch null) |entry| {
        const rel = if (rel_prefix.len == 0) std.fmt.allocPrint(alloc, "{s}", .{entry.name}) catch continue else std.fmt.allocPrint(alloc, "{s}/{s}", .{ rel_prefix, entry.name }) catch continue;
        if (entry.kind == .directory) {
            var sub = dir.openDir(io, entry.name, .{ .iterate = true }) catch continue;
            defer sub.close(io);
            collectZips(alloc, io, sub, rel, out);
        } else if (entry.kind == .file and std.mem.endsWith(u8, entry.name, ".zip")) {
            out.append(alloc, rel) catch {};
        }
    }
}

fn copyTree(alloc: std.mem.Allocator, io: std.Io, src_dir: std.Io.Dir, dst_dir: std.Io.Dir) bool {
    var iter = src_dir.iterate();
    while (iter.next(io) catch null) |entry| {
        if (std.mem.eql(u8, entry.name, "__MACOSX")) continue;
        if (entry.kind == .directory) {
            dst_dir.createDir(io, entry.name, .default_dir) catch {};
            var sub_src = src_dir.openDir(io, entry.name, .{ .iterate = true }) catch continue;
            defer sub_src.close(io);
            var sub_dst = dst_dir.openDir(io, entry.name, .{ .iterate = true }) catch continue;
            defer sub_dst.close(io);
            if (!copyTree(alloc, io, sub_src, sub_dst)) return false;
        } else if (entry.kind == .file) {
            const data = src_dir.readFileAlloc(io, entry.name, alloc, .limited(256 * 1024 * 1024)) catch return false;
            var f = dst_dir.createFile(io, entry.name, .{ .truncate = true }) catch return false;
            defer f.close(io);
            var buf: [8192]u8 = undefined;
            var w = f.writer(io, &buf);
            w.interface.writeAll(data) catch return false;
            w.interface.flush() catch return false;
        }
    }
    return true;
}

pub fn installLibrary(alloc: std.mem.Allocator, io: std.Io, name: []const u8) u8 {
    if (!validModuleName(name)) {
        eprint(io, "InvalidLibraryName [E2004]: invalid library name '{s}'\n", .{name});
        return 1;
    }
    var env_map = env_mod.globalMap(alloc, io) catch return 1;
    defer env_map.deinit();
    const local_dir = env_map.get("KO_MODULE_LOCAL_DIR");

    var github_link: []const u8 = undefined;
    var repo_rel: []const u8 = undefined;
    if (local_dir) |ld| {
        // Offline mode: install from local directory {KO_MODULE_LOCAL_DIR}/<name>/
        // which must contain exactly one .zip package (no network/clone).
        repo_rel = std.fmt.allocPrint(alloc, "{s}/{s}", .{ ld, name }) catch return 1;
    } else {
        const detail_json = store.fetchDetail(alloc, io, name) catch {
            eprint(io, "NetworkError [E2006]: cannot query Module Store for '{s}'\n", .{name});
            return 1;
        };
        var parsed = std.json.parseFromSlice(std.json.Value, alloc, detail_json, .{}) catch {
            eprint(io, "ModuleInstallFailed [E2005]: invalid Module Store response\n", .{});
            return 1;
        };
        defer parsed.deinit();
        const detail = parsed.value.object.get("detail") orelse {
            eprint(io, "ModuleInstallFailed [E2005]: Module Store response has no detail\n", .{});
            return 1;
        };
        const link_v = detail.object.get("githubLink") orelse {
            eprint(io, "ModuleInstallFailed [E2005]: Module Store response has no githubLink\n", .{});
            return 1;
        };
        if (link_v != .string) {
            eprint(io, "ModuleInstallFailed [E2005]: invalid githubLink in Module Store response\n", .{});
            return 1;
        }
        github_link = link_v.string;
    }

    var stamp: u64 = 1469598103934665603;
    for (name) |b| {
        stamp ^= b;
        stamp *%= 1099511628211;
    }
    const temp_rel = std.fmt.allocPrint(alloc, ".ko_temp_{d}", .{stamp}) catch return 1;
    var cleaned = false;
    defer if (!cleaned) std.Io.Dir.cwd().deleteTree(io, temp_rel) catch {};
    std.Io.Dir.cwd().createDir(io, temp_rel, .default_dir) catch {};
    if (local_dir) |_| {
        // Offline mode: repo_rel already points at the local module dir.
    } else {
        const repo_rel_online = std.fmt.allocPrint(alloc, "{s}/repo", .{temp_rel}) catch return 1;
        const clone_res = std.process.run(alloc, io, .{
            .argv = &.{ "git", "clone", "--depth", "1", github_link, repo_rel_online },
            .environ_map = null,
        }) catch {
            eprint(io, "ModuleInstallFailed [E2005]: git clone failed\n", .{});
            return 1;
        };
        const clone_ok = switch (clone_res.term) {
            .exited => |code| code == 0,
            else => false,
        };
        if (!clone_ok) {
            eprint(io, "ModuleInstallFailed [E2005]: git clone failed for '{s}'\n", .{name});
            return 1;
        }
        repo_rel = repo_rel_online;
    }

    var repo_dir = std.Io.Dir.cwd().openDir(io, repo_rel, .{ .iterate = true }) catch {
        eprint(io, "ModuleInstallFailed [E2005]: cannot open repository '{s}'\n", .{repo_rel});
        return 1;
    };
    defer repo_dir.close(io);
    var zips: std.ArrayList([]const u8) = .empty;
    collectZips(alloc, io, repo_dir, "", &zips);
    if (zips.items.len != 1) {
        if (zips.items.len == 0) {
            eprint(io, "ModuleInstallFailed [E2005]: repository contains no .zip package\n", .{});
        } else {
            eprint(io, "ModuleInstallFailed [E2005]: repository contains multiple .zip packages\n", .{});
        }
        return 1;
    }
    const zip_rel = std.fmt.allocPrint(alloc, "{s}/{s}", .{ repo_rel, zips.items[0] }) catch return 1;

    {
        var zip_file = std.Io.Dir.cwd().openFile(io, zip_rel, .{}) catch {
            eprint(io, "ModuleInstallFailed [E2005]: cannot open package zip\n", .{});
            return 1;
        };
        defer zip_file.close(io);
        const rbuf = alloc.alloc(u8, 8192) catch return 1;
        var reader = zip_file.reader(io, rbuf);
        var zip_iter = std.zip.Iterator.init(&reader) catch {
            eprint(io, "ModuleInstallFailed [E2005]: cannot read package zip\n", .{});
            return 1;
        };
        var any_regular_file = false;
        while (zip_iter.next() catch null) |entry| {
            var fname_buf: [4096]u8 = undefined;
            const fname = entry.getFilename(&reader, &fname_buf, .{}) catch continue;
            if (!std.mem.endsWith(u8, fname, "/") and std.mem.indexOf(u8, fname, "__MACOSX") == null) any_regular_file = true;
            var bad = fname.len > 0 and (fname[0] == '/' or fname[0] == '\\');
            if (fname.len >= 2 and fname[1] == ':') bad = true;
            var seg_start: usize = 0;
            var seg_i: usize = 0;
            while (seg_i <= fname.len) {
                if (seg_i == fname.len or fname[seg_i] == '/' or fname[seg_i] == '\\') {
                    if (std.mem.eql(u8, fname[seg_start..seg_i], "..")) bad = true;
                    seg_start = seg_i + 1;
                }
                seg_i += 1;
            }
            if (bad) {
                eprint(io, "ModuleInstallFailed [E2005]: unsafe zip entry '{s}'\n", .{fname});
                return 1;
            }
        }
        if (!any_regular_file) {
            eprint(io, "ModuleInstallFailed [E2005]: package contains no regular files\n", .{});
            return 1;
        }
    }
    const extracted_rel = std.fmt.allocPrint(alloc, "{s}/extracted", .{temp_rel}) catch return 1;
    std.Io.Dir.cwd().createDir(io, extracted_rel, .default_dir) catch return 1;
    {
        var zip_file = std.Io.Dir.cwd().openFile(io, zip_rel, .{}) catch return 1;
        defer zip_file.close(io);
        const rbuf = alloc.alloc(u8, 8192) catch return 1;
        var reader = zip_file.reader(io, rbuf);
        var dest_dir = std.Io.Dir.cwd().openDir(io, extracted_rel, .{}) catch return 1;
        defer dest_dir.close(io);
        std.zip.extract(dest_dir, &reader, .{}) catch {
            eprint(io, "ModuleInstallFailed [E2005]: failed to extract package zip\n", .{});
            return 1;
        };
    }

    const manifest_path = std.fmt.allocPrint(alloc, "{s}/module.json", .{extracted_rel}) catch return 1;
    const manifest_json = std.Io.Dir.cwd().readFileAlloc(io, manifest_path, alloc, .limited(64 * 1024)) catch {
        eprint(io, "ModuleInstallFailed [E2005]: package has no module.json\n", .{});
        return 1;
    };
    var mparsed = std.json.parseFromSlice(std.json.Value, alloc, manifest_json, .{}) catch {
        eprint(io, "ModuleInstallFailed [E2005]: invalid module.json\n", .{});
        return 1;
    };
    defer mparsed.deinit();
    const mobj = mparsed.value.object;
    const mname = mobj.get("name") orelse {
        eprint(io, "ModuleInstallFailed [E2005]: module.json missing name\n", .{});
        return 1;
    };
    const mver = mobj.get("version") orelse {
        eprint(io, "ModuleInstallFailed [E2005]: module.json missing version\n", .{});
        return 1;
    };
    const mlang = mobj.get("language") orelse {
        eprint(io, "ModuleInstallFailed [E2005]: module.json missing language\n", .{});
        return 1;
    };
    if (mname != .string or mver != .string or mlang != .string) {
        eprint(io, "ModuleInstallFailed [E2005]: invalid module.json fields\n", .{});
        return 1;
    }
    if (!validModuleName(mname.string)) {
        eprint(io, "ModuleInstallFailed [E2005]: invalid module name in module.json\n", .{});
        return 1;
    }
    if (!std.mem.eql(u8, mlang.string, "zig")) {
        eprint(io, "ModuleInstallFailed [E2005]: unsupported module language '{s}'\n", .{mlang.string});
        return 1;
    }
    const entry_name: []const u8 = blk: {
        if (mobj.get("entry")) |ev| {
            if (ev == .string) break :blk ev.string;
        }
        break :blk std.fmt.allocPrint(alloc, "{s}.zig", .{mname.string}) catch "module.zig";
    };
    {
        var bad_entry = std.mem.startsWith(u8, entry_name, "/") or std.mem.startsWith(u8, entry_name, "\\") or (entry_name.len >= 2 and entry_name[1] == ':');
        var seg_start2: usize = 0;
        var seg_i2: usize = 0;
        while (seg_i2 <= entry_name.len) {
            if (seg_i2 == entry_name.len or entry_name[seg_i2] == '/' or entry_name[seg_i2] == '\\') {
                if (std.mem.eql(u8, entry_name[seg_start2..seg_i2], "..")) bad_entry = true;
                seg_start2 = seg_i2 + 1;
            }
            seg_i2 += 1;
        }
        if (bad_entry) {
            eprint(io, "ModuleInstallFailed [E2005]: invalid entry path in module.json\n", .{});
            return 1;
        }
    }
    const entry_rel = std.fmt.allocPrint(alloc, "{s}/{s}", .{ extracted_rel, entry_name }) catch return 1;
    var entry_exists = true;
    std.Io.Dir.cwd().access(io, entry_rel, .{}) catch {
        entry_exists = false;
    };
    if (!entry_exists) {
        eprint(io, "ModuleInstallFailed [E2005]: module entry '{s}' not found (native modules are empty in this build)\n", .{entry_name});
        return 1;
    }
    const cwd = store.cwdAlloc(alloc, io) catch return 1;
    const entry_abs = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cwd, entry_rel }) catch return 1;
    const lib_name = if (builtin.os.tag == .windows)
        std.fmt.allocPrint(alloc, "{s}.dll", .{mname.string}) catch return 1
    else
        std.fmt.allocPrint(alloc, "lib{s}.so", .{mname.string}) catch return 1;
    const lib_rel = std.fmt.allocPrint(alloc, "{s}/{s}", .{ temp_rel, lib_name }) catch return 1;
    const lib_abs = std.fmt.allocPrint(alloc, "{s}/{s}", .{ cwd, lib_rel }) catch return 1;
    const emit_arg = std.fmt.allocPrint(alloc, "-femit-bin={s}", .{lib_abs}) catch return 1;
    const build_res = std.process.run(alloc, io, .{
        .argv = &.{ "zig", "build-lib", entry_abs, "-dynamic", emit_arg },
        .environ_map = &env_map,
    }) catch |err| {
        eprint(io, "ModuleInstallFailed [E2005]: module build failed to spawn: {s}\n", .{@errorName(err)});
        return 1;
    };
    const build_ok = switch (build_res.term) {
        .exited => |code| code == 0,
        else => false,
    };
    if (!build_ok) {
        eprint(io, "ModuleInstallFailed [E2005]: module build failed for '{s}'\n", .{name});
        return 1;
    }

    const dest_rel2 = std.fmt.allocPrint(alloc, ".ko/modules/{s}", .{mname.string}) catch return 1;
    std.Io.Dir.cwd().createDirPath(io, ".ko/modules") catch {
        eprint(io, "ModuleInstallFailed [E2005]: cannot create local module store\n", .{});
        return 1;
    };
    std.Io.Dir.cwd().deleteTree(io, dest_rel2) catch {};
    std.Io.Dir.cwd().createDirPath(io, dest_rel2) catch {
        eprint(io, "ModuleInstallFailed [E2005]: cannot register module in local store\n", .{});
        return 1;
    };
    var src_dir = std.Io.Dir.cwd().openDir(io, extracted_rel, .{ .iterate = true }) catch return 1;
    defer src_dir.close(io);
    var dst_dir = std.Io.Dir.cwd().openDir(io, dest_rel2, .{ .iterate = true }) catch return 1;
    defer dst_dir.close(io);
    if (!copyTree(alloc, io, src_dir, dst_dir)) {
        eprint(io, "ModuleInstallFailed [E2005]: failed to copy module into local store\n", .{});
        return 1;
    }
    if (std.Io.Dir.cwd().readFileAlloc(io, lib_rel, alloc, .limited(256 * 1024 * 1024))) |lib_data| {
        var lf = dst_dir.createFile(io, lib_name, .{ .truncate = true }) catch return 1;
        defer lf.close(io);
        var buf: [8192]u8 = undefined;
        var w = lf.writer(io, &buf);
        w.interface.writeAll(lib_data) catch {};
        w.interface.flush() catch {};
    } else |_| {}

    std.Io.Dir.cwd().deleteTree(io, temp_rel) catch {};
    cleaned = true;
    var obuf: [1024]u8 = undefined;
    var ow = std.Io.File.stdout().writer(io, &obuf);
    ow.interface.print("Installed {s} v{s}\n", .{ mname.string, mver.string }) catch {};
    ow.interface.flush() catch {};
    return 0;
}

pub fn listModules(alloc: std.mem.Allocator, io: std.Io, writer: *std.Io.Writer) u8 {
    const manifests = store.scanManifests(alloc, io);
    for (manifests) |m| {
        writer.print("{s} v{s} [{s}]\n", .{ m.name, m.version, m.language }) catch {};
    }
    return 0;
}

fn writeJsonString(writer: *std.Io.Writer, s: []const u8) !void {
    try writer.writeAll("\"");
    for (s) |ch| {
        switch (ch) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            '\n' => try writer.writeAll("\\n"),
            '\r' => try writer.writeAll("\\r"),
            '\t' => try writer.writeAll("\\t"),
            0x00...0x08, 0x0B...0x0C, 0x0E...0x1F => try writer.print("\\u{x:0>4}", .{ch}),
            else => try writer.writeByte(ch),
        }
    }
    try writer.writeAll("\"");
}

fn writeJsonValue(writer: *std.Io.Writer, value: std.json.Value) !void {
    switch (value) {
        .null => try writer.writeAll("null"),
        .bool => |b| try writer.writeAll(if (b) "true" else "false"),
        .integer => |i| try writer.print("{d}", .{i}),
        .float => |f| try writer.print("{d}", .{f}),
        .number_string => |s| try writer.writeAll(s),
        .string => |s| try writeJsonString(writer, s),
        .array => |arr| {
            try writer.writeAll("[");
            for (arr.items, 0..) |el, i| {
                if (i > 0) try writer.writeAll(",");
                try writeJsonValue(writer, el);
            }
            try writer.writeAll("]");
        },
        .object => |obj| {
            try writer.writeAll("{");
            var it = obj.iterator();
            var first = true;
            while (it.next()) |entry| {
                if (!first) try writer.writeAll(",");
                first = false;
                try writeJsonString(writer, entry.key_ptr.*);
                try writer.writeAll(":");
                try writeJsonValue(writer, entry.value_ptr.*);
            }
            try writer.writeAll("}");
        },
    }
}

pub fn searchLibraries(alloc: std.mem.Allocator, io: std.Io, query: []const u8, writer: *std.Io.Writer) u8 {
    const body = store.fetchList(alloc, io) catch {
        eprint(io, "NetworkError [E2006]: cannot query Module Store\n", .{});
        return 1;
    };
    var parsed = std.json.parseFromSlice(std.json.Value, alloc, body, .{}) catch {
        eprint(io, "NetworkError [E2006]: invalid Module Store response\n", .{});
        return 1;
    };
    defer parsed.deinit();
    if (parsed.value != .array) {
        writer.writeAll("[]\n") catch {};
        return 0;
    }
    var needle_buf: [256]u8 = undefined;
    const needle: []const u8 = if (query.len <= needle_buf.len) blk: {
        for (query, 0..) |ch, i| needle_buf[i] = std.ascii.toLower(ch);
        break :blk needle_buf[0..query.len];
    } else query;
    writer.writeAll("[") catch {};
    var first = true;
    for (parsed.value.array.items) |el| {
        if (el != .object) continue;
        const nv = el.object.get("name") orelse continue;
        if (nv != .string) continue;
        var hay_buf: [256]u8 = undefined;
        const hay: []const u8 = if (nv.string.len <= hay_buf.len) blk: {
            for (nv.string, 0..) |ch, i| hay_buf[i] = std.ascii.toLower(ch);
            break :blk hay_buf[0..nv.string.len];
        } else nv.string;
        if (query.len <= 256 and std.mem.indexOf(u8, hay, needle) == null) continue;
        if (!first) writer.writeAll(",") catch {};
        first = false;
        writeJsonValue(writer, el) catch {};
    }
    writer.writeAll("]\n") catch {};
    return 0;
}

pub fn listPlugins(alloc: std.mem.Allocator, io: std.Io, writer: *std.Io.Writer) u8 {
    const dirs = [_][]const u8{ "libs", ".ko/plugins" };
    for (dirs) |d| {
        var dir = std.Io.Dir.cwd().openDir(io, d, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var iter = dir.iterate();
        while (iter.next(io) catch null) |entry| {
            writer.print("{s}/{s}\n", .{ d, entry.name }) catch {};
        }
    }
    const home: []const u8 = blk: {
        var map = env_mod.globalMap(alloc, io) catch break :blk "";
        defer map.deinit();
        if (map.get("HOME")) |v| break :blk alloc.dupe(u8, v) catch "";
        if (map.get("USERPROFILE")) |v| break :blk alloc.dupe(u8, v) catch "";
        break :blk "";
    };
    if (home.len > 0) {
        const hp = std.fmt.allocPrint(alloc, "{s}/.ko/plugins", .{home}) catch "";
        if (hp.len > 0) {
            var dir = std.Io.Dir.cwd().openDir(io, hp, .{ .iterate = true }) catch return 0;
            defer dir.close(io);
            var iter = dir.iterate();
            while (iter.next(io) catch null) |entry| {
                writer.print("{s}/{s}\n", .{ hp, entry.name }) catch {};
            }
        }
    }
    return 0;
}
