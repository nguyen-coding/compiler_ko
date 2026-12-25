//! Runtime library embedded into generated native programs.
const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const v = @import("../core/value.zig");

pub const KoValue = v.KoValue;
pub const KoError = v.KoError;
pub const FailInfo = v.FailInfo;
pub const Cell = v.Cell;
pub const ListData = v.ListData;
pub const DictData = v.DictData;
pub const Instance = v.Instance;
pub const FuncVal = v.FuncVal;
pub const ErrorInfo = v.ErrorInfo;
pub const value_mod = v;

pub const Scope = struct {
    parent: ?*Scope,
    vars: std.StringHashMap(*Cell),
    order: std.ArrayList([]const u8) = .empty,
    owned: std.ArrayList(*Cell) = .empty,
};

pub const BlockResult = struct {
    returned: bool,
    value: KoValue,
};

pub const FormatSpec = struct {
    fill: u8 = ' ',
    align_: enum { left, right, center, def } = .def,
    width: ?usize = null,
    precision: ?usize = null,
    conv: ?u8 = null,
    alt: bool = false,
};

pub fn tagOf(val: KoValue) KoValue.Tag {
    return switch (val) {
        .null_val => .null_val,
        .none => .none,
        .int => .int,
        .freal => .freal,
        .string => .string,
        .booling => .booling,
        .byte => .byte,
        .bytes => .bytes,
        .list => .list,
        .dict => .dict,
        .class => .class,
        .function => .function,
        .error_obj => .error_obj,
    };
}

pub fn declaredTypeOfValue(value: KoValue) []const u8 {
    if (value == .class) return value.class.class_name;
    return v.typeNameOf(value);
}

pub fn declaredTypeMatches(declared: []const u8, value: KoValue) bool {
    if (std.mem.eql(u8, declared, "tuple") or std.mem.eql(u8, declared, "list")) return value == .list;
    if (std.mem.eql(u8, declared, "class")) return value == .class;
    if (value == .class) return std.mem.eql(u8, declared, value.class.class_name);
    return std.mem.eql(u8, declared, v.typeNameOf(value));
}

pub const Ctx = struct {
    alloc: Allocator,
    io: std.Io,
    fail: FailInfo = .{},
    err_active: bool = false,
    handle_counter: u64 = 0,
    instance_counter: u64 = 0,
    current: *Scope,
    global: *Scope,
    modules: std.StringHashMap([]const u8),
    out: std.ArrayList(u8) = .empty,
    stdin_reader: std.Io.File.Reader,
    stdin_buf: []u8,
    stdout_writer: std.Io.File.Writer,
    stdout_buf: []u8,
    depth: usize = 0,
    source_name: []const u8,
    rand: std.Random.DefaultPrng,
    loaded_libs: std.StringHashMap(*anyopaque),

    pub fn init(alloc: Allocator, io: std.Io, source_name: []const u8, input_buf_len: usize) Ctx {
        const g = alloc.create(Scope) catch @panic("OutOfMemory");
        g.* = .{ .parent = null, .vars = std.StringHashMap(*Cell).init(alloc) };
        const buf = alloc.alloc(u8, input_buf_len) catch @panic("OutOfMemory");
        const out_buf = alloc.alloc(u8, 4096) catch @panic("OutOfMemory");
        var seed_bytes: [8]u8 = undefined;
        const seed = 0x2545F4914F6CDD1D ^ @as(u64, @intCast(@intFromPtr(&seed_bytes)));
        return .{
            .alloc = alloc,
            .io = io,
            .current = g,
            .global = g,
            .modules = std.StringHashMap([]const u8).init(alloc),
            .stdin_reader = std.Io.File.stdin().reader(io, buf),
            .stdin_buf = buf,
            .stdout_writer = std.Io.File.stdout().writer(io, out_buf),
            .stdout_buf = out_buf,
            .source_name = source_name,
            .rand = std.Random.DefaultPrng.init(seed),
            .loaded_libs = std.StringHashMap(*anyopaque).init(alloc),
        };
    }

    pub fn setFail(self: *Ctx, line: i64, type_name: []const u8, code: []const u8) KoError {
        self.fail = .{ .type_name = type_name, .code = code, .line = line };
        self.err_active = true;
        return error.KoRuntime;
    }

    pub fn clearError(self: *Ctx) void {
        self.fail = .{};
        self.err_active = false;
    }

    pub fn errorMatches(self: *Ctx, catch_name: []const u8) bool {
        if (!self.err_active) return false;
        const actual = self.fail.type_name;
        if (std.mem.eql(u8, actual, catch_name)) return true;
        if (std.mem.eql(u8, actual, "NullUnassigned") or std.mem.eql(u8, catch_name, "NullUnassigned")) return false;
        if ((std.mem.eql(u8, actual, "EndOfInput") and std.mem.eql(u8, catch_name, "InputError")) or
            (std.mem.eql(u8, actual, "InputError") and std.mem.eql(u8, catch_name, "EndOfInput"))) return true;
        if ((std.mem.eql(u8, actual, "DivideByZeroError") and std.mem.eql(u8, catch_name, "DivideByZero")) or
            (std.mem.eql(u8, actual, "DivideByZero") and std.mem.eql(u8, catch_name, "DivideByZeroError"))) return true;
        return false;
    }

    pub fn exitCodeForCurrentError(self: *Ctx) u8 {
        if (std.mem.eql(u8, self.fail.type_name, "EndOfInput") or std.mem.eql(u8, self.fail.type_name, "InputError")) return 4;
        if (std.mem.eql(u8, self.fail.type_name, "StackOverflow")) return 5;
        return 3;
    }

    /// Quét toàn cục tại điểm kết thúc chương trình: bất kỳ biến nào còn `null`
    /// (chưa gán và chưa chuyển sang `none`) sẽ phát `NullUnassigned [E1016]`,
    /// thoát mã 3, không bắt được bằng `<catch>`.
    pub fn checkNullUnassigned(ctx: *Ctx) void {
        var it = ctx.global.vars.iterator();
        while (it.next()) |entry| {
            const cell = entry.value_ptr.*;
            if (cell.alive and cell.value.isNull()) {
                var ebuf: [1024]u8 = undefined;
                var ew = std.Io.File.stderr().writer(ctx.io, &ebuf);
                ew.interface.print("NullUnassigned [E1016] at {s}: variable '{s}' is still null at program end\n", .{ ctx.source_name, entry.key_ptr.* }) catch {};
                ew.interface.flush() catch {};
                std.process.exit(3);
            }
        }
    }

    pub fn flushOut(self: *Ctx) KoError!void {
        if (self.out.items.len == 0) return;
        self.stdout_writer.interface.writeAll(self.out.items) catch return self.setFail(0, "IOError", "failed to write to stdout");
        self.stdout_writer.interface.flush() catch return self.setFail(0, "IOError", "failed to write to stdout");
        self.out.clearRetainingCapacity();
    }

    pub fn writeDirect(self: *Ctx, text: []const u8) KoError!void {
        self.out.appendSlice(self.alloc, text) catch return error.OutOfMemory;
        try self.flushOut();
    }

    pub fn pushScope(self: *Ctx, parent: ?*Scope) KoError!*Scope {
        const s = self.alloc.create(Scope) catch return error.OutOfMemory;
        s.* = .{ .parent = parent, .vars = std.StringHashMap(*Cell).init(self.alloc) };
        self.current = s;
        return s;
    }

    pub fn popScope(self: *Ctx, prev: *Scope) void {
        const cur = self.current;
        for (cur.owned.items) |cell| {
            cell.alive = false;
        }
        self.current = prev;
    }

    pub fn declare(self: *Ctx, name: []const u8, value: KoValue, declared_type: ?[]const u8) KoError!*Cell {
        const stored: KoValue = if (value == .class) try v.cloneValue(self.alloc, &self.handle_counter, value) else value;
        const dt: ?[]const u8 = if (declared_type) |d| d else if (stored.isNull() or stored == .none) null else declaredTypeOfValue(stored);
        const cell = try v.makeCell(self.alloc, &self.handle_counter, stored, dt);
        if (self.current.vars.get(name)) |old| {
            old.alive = false;
            self.current.vars.put(name, cell) catch return error.OutOfMemory;
        } else {
            self.current.vars.put(name, cell) catch return error.OutOfMemory;
            self.current.order.append(self.alloc, name) catch return error.OutOfMemory;
        }
        self.current.owned.append(self.alloc, cell) catch return error.OutOfMemory;
        return cell;
    }

    pub fn declareCell(self: *Ctx, name: []const u8, cell: *Cell) KoError!void {
        if (self.current.vars.contains(name)) {
            self.current.vars.put(name, cell) catch return error.OutOfMemory;
        } else {
            self.current.vars.put(name, cell) catch return error.OutOfMemory;
            self.current.order.append(self.alloc, name) catch return error.OutOfMemory;
        }
    }

    fn lookupCellRaw(self: *Ctx, name: []const u8) ?*Cell {
        var scope: ?*Scope = self.current;
        while (scope) |s| {
            if (s.vars.get(name)) |cell| {
                if (cell.alive) return cell;
                return null;
            }
            scope = s.parent;
        }
        return null;
    }

    fn findOwningScope(self: *Ctx, name: []const u8) ?*Scope {
        var scope: ?*Scope = self.current;
        while (scope) |s| {
            if (s.vars.get(name)) |cell| {
                if (cell.alive) return s;
                return null;
            }
            scope = s.parent;
        }
        return null;
    }

    pub fn bindModule(self: *Ctx, alias: []const u8, module_name: []const u8) KoError!void {
        self.modules.put(alias, module_name) catch return error.OutOfMemory;
    }

    pub fn rootCell(self: *Ctx, line: i64, name: []const u8) KoError!*Cell {
        if (self.lookupCellRaw(name)) |cell| return cell;
        if (self.modules.contains(name)) return self.setFail(line, "TypeError", "module binding has no value");
        return self.setFail(line, "NameError", "name not found");
    }

    pub fn readVar(self: *Ctx, line: i64, name: []const u8) KoError!KoValue {
        const cell = try self.rootCell(line, name);
        if (cell.value.isNull()) return self.setFail(line, "TypeError", "variable is null (unassigned)");
        return switch (cell.value) {
            .class, .function => cell.value,
            else => try v.cloneValue(self.alloc, &self.handle_counter, cell.value),
        };
    }

    pub fn replaceVar(self: *Ctx, line: i64, name: []const u8, value: KoValue) KoError!void {
        const cloned = try v.cloneValue(self.alloc, &self.handle_counter, value);
        if (self.findOwningScope(name)) |scope| {
            const old = scope.vars.get(name).?;
            old.alive = false;
            const new_dt: ?[]const u8 = blk: {
                if (old.declared_type) |odt| {
                    if (declaredTypeMatches(odt, cloned)) break :blk odt;
                }
                if (cloned.isNull() or cloned == .none) break :blk old.declared_type;
                break :blk declaredTypeOfValue(cloned);
            };
            const cell = try v.makeCell(self.alloc, &self.handle_counter, cloned, new_dt);
            scope.vars.put(name, cell) catch return error.OutOfMemory;
            scope.owned.append(self.alloc, cell) catch return error.OutOfMemory;
            return;
        }
        if (self.modules.contains(name)) return self.setFail(line, "TypeError", "cannot rebind module binding");
        _ = try self.declare(name, cloned, null);
    }

    pub fn memberCell(self: *Ctx, line: i64, parent: KoValue, field: []const u8) KoError!*Cell {
        if (parent.isNull()) return self.setFail(line, "TypeError", "member access on null value");
        const inst = if (parent == .class) parent.class else return self.setFail(line, "TypeError", "member access on non-instance value");
        if (!inst.alive) return self.setFail(line, "MemberError", "instance has been destroyed");
        return inst.fields.get(field) orelse return self.setFail(line, "MemberError", "member not found on instance");
    }

    pub fn memberRead(self: *Ctx, line: i64, parent: KoValue, field: []const u8) KoError!KoValue {
        const cell = try self.memberCell(line, parent, field);
        if (cell.value.isNull()) return self.setFail(line, "TypeError", "field is null (unassigned)");
        return try v.cloneValue(self.alloc, &self.handle_counter, cell.value);
    }

    pub fn indexCell(self: *Ctx, line: i64, parent: KoValue, index: KoValue, create_dict_entry: bool) KoError!*Cell {
        if (parent.isNull()) return self.setFail(line, "TypeError", "index access on null value");
        if (index.isNull()) return self.setFail(line, "TypeError", "null index");
        return switch (parent) {
            .list => |l| blk: {
                const idx = if (index == .int) index.int else return self.setFail(line, "TypeError", "list index must be int");
                if (idx < 0 or idx >= @as(i64, @intCast(l.len()))) return self.setFail(line, "IndexError", "list index out of range");
                break :blk l.cellAt(@intCast(idx));
            },
            .dict => |d| blk: {
                v.dictKeyTypeOk(&self.fail, line, d, index) catch return self.failFromValue();
                if (v.dictFind(d, index)) |pos| break :blk d.vals.items[pos];
                if (!create_dict_entry) return self.setFail(line, "KeyError", "dict key not found");
                if (d.key_tag == null) d.key_tag = if (index == .int) .int else .string;
                const ck = try v.cloneValue(self.alloc, &self.handle_counter, index);
                const cell = try v.makeCell(self.alloc, &self.handle_counter, .null_val, null);
                d.keys.append(self.alloc, ck) catch return error.OutOfMemory;
                d.vals.append(self.alloc, cell) catch return error.OutOfMemory;
                break :blk cell;
            },
            .string, .bytes => self.setFail(line, "TypeError", "cannot take a cell of a string/bytes element"),
            else => self.setFail(line, "TypeError", "index access not supported for this type"),
        };
    }

    fn failFromValue(self: *Ctx) KoError {
        self.err_active = true;
        return error.KoRuntime;
    }

    pub fn nowCheckCell(self: *Ctx, line: i64, cell: *Cell) KoError!void {
        if (cell.value == .none) return self.setFail(line, "TypeError", "cannot assign to none value");
    }

    pub fn nowWrite(self: *Ctx, line: i64, cell: *Cell, value: KoValue) KoError!void {
        if (cell.value == .none) return self.setFail(line, "TypeError", "cannot assign to none value");
        if (value == .none) return self.setFail(line, "TypeError", "now cannot assign none; use enone");
        if (value.isNull()) return self.setFail(line, "TypeError", "cannot assign null value");
        if (cell.declared_type) |dt| {
            if (!declaredTypeMatches(dt, value)) return self.setFail(line, "TypeError", "assigned value type does not match cell type");
        } else if (cell.value.isNull()) {
            cell.declared_type = declaredTypeOfValue(value);
        }
        cell.value = try v.cloneValue(self.alloc, &self.handle_counter, value);
    }

    pub fn replaceMember(self: *Ctx, line: i64, parent: KoValue, field: []const u8, value: KoValue) KoError!void {
        if (parent.isNull()) return self.setFail(line, "TypeError", "member access on null value");
        const inst = if (parent == .class) parent.class else return self.setFail(line, "TypeError", "member access on non-instance value");
        if (!inst.alive) return self.setFail(line, "MemberError", "instance has been destroyed");
        const old = inst.fields.get(field) orelse return self.setFail(line, "MemberError", "member not found on instance");
        const cloned = try v.cloneValue(self.alloc, &self.handle_counter, value);
        const new_dt: ?[]const u8 = blk: {
            if (old.declared_type) |odt| {
                if (declaredTypeMatches(odt, cloned)) break :blk odt;
            }
            if (cloned.isNull() or cloned == .none) break :blk old.declared_type;
            break :blk declaredTypeOfValue(cloned);
        };
        const cell = try v.makeCell(self.alloc, &self.handle_counter, cloned, new_dt);
        old.alive = false;
        inst.fields.put(field, cell) catch return error.OutOfMemory;
    }

    pub fn replaceIndex(self: *Ctx, line: i64, parent: KoValue, index: KoValue, value: KoValue) KoError!void {
        if (parent.isNull()) return self.setFail(line, "TypeError", "index access on null value");
        if (index.isNull()) return self.setFail(line, "TypeError", "null index");
        return switch (parent) {
            .list => |l| blk: {
                const idx = if (index == .int) index.int else return self.setFail(line, "TypeError", "list index must be int");
                if (idx < 0 or idx >= @as(i64, @intCast(l.len()))) return self.setFail(line, "IndexError", "list index out of range");
                const old = l.cellAt(@intCast(idx));
                const cloned = try v.cloneValue(self.alloc, &self.handle_counter, value);
                const new_dt: ?[]const u8 = dtblk: {
                    if (old.declared_type) |odt| {
                        if (declaredTypeMatches(odt, cloned)) break :dtblk odt;
                    }
                    if (cloned.isNull() or cloned == .none) break :dtblk old.declared_type;
                    break :dtblk declaredTypeOfValue(cloned);
                };
                const cell = try v.makeCell(self.alloc, &self.handle_counter, cloned, new_dt);
                old.alive = false;
                if (l.view_cells) |vc| {
                    vc[@intCast(idx)] = cell;
                } else {
                    l.elems.items[@intCast(idx)] = cell;
                }
                break :blk {};
            },
            .dict => |d| blk: {
                v.dictKeyTypeOk(&self.fail, line, d, index) catch return self.failFromValue();
                const pos = v.dictFind(d, index) orelse return self.setFail(line, "KeyError", "dict key not found");
                const old = d.vals.items[pos];
                const cloned = try v.cloneValue(self.alloc, &self.handle_counter, value);
                const new_dt: ?[]const u8 = dtblk: {
                    if (old.declared_type) |odt| {
                        if (declaredTypeMatches(odt, cloned)) break :dtblk odt;
                    }
                    if (cloned.isNull() or cloned == .none) break :dtblk old.declared_type;
                    break :dtblk declaredTypeOfValue(cloned);
                };
                const cell = try v.makeCell(self.alloc, &self.handle_counter, cloned, new_dt);
                old.alive = false;
                d.vals.items[pos] = cell;
                break :blk {};
            },
            .string, .bytes => self.setFail(line, "TypeError", "cannot replace element of string/bytes"),
            else => self.setFail(line, "TypeError", "index replace not supported for this type"),
        };
    }

    pub fn enoneWrite(self: *Ctx, line: i64, cell: *Cell) KoError!void {
        if (cell.value == .none) return self.setFail(line, "TypeError", "value is already none");
        cell.value = .none;
    }

    pub fn deteVar(self: *Ctx, line: i64, name: []const u8) KoError!void {
        const scope = self.findOwningScope(name) orelse {
            if (self.modules.contains(name)) return self.setFail(line, "TypeError", "cannot delete module binding");
            return self.setFail(line, "NameError", "name not found");
        };
        const cell = scope.vars.get(name) orelse return self.setFail(line, "NameError", "name not found");
        if (cell.value.isNull()) return self.setFail(line, "MemoryError", "cell is null, nothing to free");
        _ = scope.vars.remove(name);
        cell.alive = false;
    }

    pub fn deteIndex(self: *Ctx, line: i64, parent: KoValue, index: KoValue) KoError!void {
        if (parent.isNull()) return self.setFail(line, "TypeError", "index access on null value");
        return switch (parent) {
            .list => |l| blk: {
                const idx = if (index == .int) index.int else return self.setFail(line, "TypeError", "list index must be int");
                if (idx < 0 or idx >= @as(i64, @intCast(l.len()))) return self.setFail(line, "IndexError", "list index out of range");
                const uidx: usize = @intCast(idx);
                const cell = l.cellAt(uidx);
                cell.alive = false;
                const owner: *ListData = if (l.view_cells != null) (l.owner orelse l) else l;
                if (owner.view_cells == null) {
                    for (owner.elems.items, 0..) |oc, oi| {
                        if (oc == cell) {
                            _ = owner.elems.orderedRemove(oi);
                            break;
                        }
                    }
                }
                var views_cleaned: std.ArrayList(*ListData) = .empty;
                for (owner.views.items) |view| views_cleaned.append(self.alloc, view) catch return error.OutOfMemory;
                if (l.view_cells != null) {
                    var already = false;
                    for (views_cleaned.items) |vv| {
                        if (vv == l) already = true;
                    }
                    if (!already) views_cleaned.append(self.alloc, l) catch return error.OutOfMemory;
                }
                for (views_cleaned.items) |view| {
                    if (view.view_cells) |vc| {
                        for (vc, 0..) |c, ci| {
                            if (c == cell) {
                                const new_slice = self.alloc.alloc(*Cell, vc.len - 1) catch return error.OutOfMemory;
                                @memcpy(new_slice[0..ci], vc[0..ci]);
                                @memcpy(new_slice[ci..], vc[ci + 1 ..]);
                                view.view_cells = new_slice;
                                break;
                            }
                        }
                    }
                }
                break :blk {};
            },
            .dict => |d| blk: {
                v.dictKeyTypeOk(&self.fail, line, d, index) catch return self.failFromValue();
                const pos = v.dictFind(d, index) orelse return self.setFail(line, "KeyError", "dict key not found");
                const cell = d.vals.items[pos];
                cell.alive = false;
                _ = d.keys.orderedRemove(pos);
                _ = d.vals.orderedRemove(pos);
                if (d.vals.items.len == 0) d.key_tag = null;
                break :blk {};
            },
            else => self.setFail(line, "TypeError", "delete not supported for this type"),
        };
    }

    pub fn deteMember(self: *Ctx, line: i64, parent: KoValue, field: []const u8) KoError!void {
        const cell = try self.memberCell(line, parent, field);
        const inst = parent.class;
        _ = inst.fields.remove(field);
        for (inst.field_order.items, 0..) |fname, i| {
            if (std.mem.eql(u8, fname, field)) {
                _ = inst.field_order.orderedRemove(i);
                break;
            }
        }
        cell.alive = false;
    }

    pub fn makeInstance(self: *Ctx, line: i64, class_name: []const u8, field_names: []const []const u8, field_types: []const ?[]const u8, field_values: []const KoValue) KoError!KoValue {
        _ = line;
        self.instance_counter += 1;
        const inst = self.alloc.create(Instance) catch return error.OutOfMemory;
        inst.* = .{
            .class_name = class_name,
            .id = self.instance_counter,
            .fields = std.StringHashMap(*Cell).init(self.alloc),
            .alive = true,
        };
        for (field_names, 0..) |fname, i| {
            const dt: ?[]const u8 = if (i < field_types.len) field_types[i] else null;
            const cloned = try v.cloneValue(self.alloc, &self.handle_counter, field_values[i]);
            const cell = try v.makeCell(self.alloc, &self.handle_counter, cloned, dt);
            inst.fields.put(fname, cell) catch return error.OutOfMemory;
            inst.field_order.append(self.alloc, fname) catch return error.OutOfMemory;
        }
        return .{ .class = inst };
    }

    pub fn enterCall(self: *Ctx, display_name: []const u8) void {
        self.depth += 1;
        if (self.depth > 2048) {
            self.flushOut() catch {};
            var ebuf: [1024]u8 = undefined;
            var ew = std.Io.File.stderr().writer(self.io, &ebuf);
            ew.interface.print("StackOverflow [E1021]: recursion limit exceeded ({s})\n", .{self.source_name}) catch {};
            ew.interface.flush() catch {};
            std.process.exit(5);
        }
        self.setProcessTitle(display_name);
    }

    pub fn exitCall(self: *Ctx) void {
        if (self.depth > 0) self.depth -= 1;
        self.setProcessTitle(null);
    }

    fn setProcessTitle(self: *Ctx, func_name: ?[]const u8) void {
        if (comptime builtin.os.tag != .windows) return;
        const title = std.fmt.allocPrint(self.alloc, "{s}:main{s}{s}", .{
            self.source_name,
            if (func_name != null) "-" else "",
            func_name orelse "",
        }) catch return;
        const title_z = self.alloc.dupeSentinel(u8, title, 0) catch return;
        const win = struct {
            extern "kernel32" fn SetConsoleTitleA(title: [*:0]const u8) callconv(.c) c_int;
        };
        _ = win.SetConsoleTitleA(title_z.ptr);
    }

    pub fn opAdd(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        return v.addValues(self.alloc, &self.handle_counter, &self.fail, line, a, b) catch |e| return self.propagate(e);
    }
    pub fn opSub(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        return v.subValues(self.alloc, &self.handle_counter, &self.fail, line, a, b) catch |e| return self.propagate(e);
    }
    pub fn opMul(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        return v.mulValues(self.alloc, &self.handle_counter, &self.fail, line, a, b) catch |e| return self.propagate(e);
    }
    pub fn opDiv(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        return v.divValues(self.alloc, &self.handle_counter, &self.fail, line, a, b) catch |e| return self.propagate(e);
    }
    pub fn opRem(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        return v.remValues(self.alloc, &self.handle_counter, &self.fail, line, a, b) catch |e| return self.propagate(e);
    }
    pub fn opNeg(self: *Ctx, line: i64, a: KoValue) KoError!KoValue {
        return v.negValue(&self.fail, line, a) catch |e| return self.propagate(e);
    }
    pub fn opEquals(self: *Ctx, line: i64, a: KoValue, b: KoValue, negate: bool) KoError!bool {
        const eq = v.equalsValues(self.alloc, &self.handle_counter, &self.fail, line, a, b) catch |e| return self.propagate(e);
        return if (negate) !eq else eq;
    }
    pub fn opLess(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        const r = v.lessThan(&self.fail, line, a, b) catch |e| return self.propagate(e);
        return KoValue{ .booling = r };
    }
    pub fn opGreater(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        const r = v.greaterThan(&self.fail, line, a, b) catch |e| return self.propagate(e);
        return KoValue{ .booling = r };
    }
    pub fn opLessEq(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        const r = v.lessOrEqual(&self.fail, line, a, b) catch |e| return self.propagate(e);
        return KoValue{ .booling = r };
    }
    pub fn opGreaterEq(self: *Ctx, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
        const r = v.greaterOrEqual(&self.fail, line, a, b) catch |e| return self.propagate(e);
        return KoValue{ .booling = r };
    }
    pub fn truthy(self: *Ctx, line: i64, a: KoValue) KoError!bool {
        return v.toBool(&self.fail, line, a) catch |e| return self.propagate(e);
    }
    pub fn cloneWrap(self: *Ctx, a: KoValue) KoError!KoValue {
        return v.cloneValue(self.alloc, &self.handle_counter, a);
    }
    pub fn convert(self: *Ctx, line: i64, a: KoValue, target: []const u8, is_generic: bool) KoError!KoValue {
        return v.convertValue(self.alloc, &self.handle_counter, &self.fail, line, a, target, is_generic) catch |e| return self.propagate(e);
    }
    pub fn indexReadW(self: *Ctx, line: i64, base: KoValue, key: KoValue) KoError!KoValue {
        return v.indexRead(self.alloc, &self.handle_counter, &self.fail, line, base, key) catch |e| return self.propagate(e);
    }
    pub fn lenOfW(self: *Ctx, line: i64, a: KoValue) KoError!KoValue {
        const n = v.lenOf(&self.fail, line, a) catch |e| return self.propagate(e);
        return .{ .int = n };
    }
    pub fn makeListW(self: *Ctx, kind_tuple: bool, elems: []const KoValue) KoError!KoValue {
        return v.makeList(self.alloc, &self.handle_counter, if (kind_tuple) .tuple else .list, elems);
    }
    pub fn makeDictW(self: *Ctx, line: i64, keys: []const KoValue, vals: []const KoValue) KoError!KoValue {
        return v.makeDict(self.alloc, &self.handle_counter, &self.fail, line, keys, vals) catch |e| return self.propagate(e);
    }
    pub fn makeSliceW(self: *Ctx, line: i64, base: KoValue, start: ?KoValue, end: ?KoValue, step: ?KoValue) KoError!KoValue {
        const s = try self.optInt(line, start);
        const e = try self.optInt(line, end);
        const sp = try self.optInt(line, step);
        return v.makeSlice(self.alloc, &self.fail, line, base, s, e, sp) catch |err| return self.propagate(err);
    }

    fn optInt(self: *Ctx, line: i64, item: ?KoValue) KoError!?i64 {
        const val = item orelse return null;
        if (val == .int) return val.int;
        return self.setFail(line, "TypeError", "slice bound must be int");
    }

    fn propagate(self: *Ctx, e: KoError) KoError {
        if (e == error.OutOfMemory) {
            if (std.mem.eql(u8, self.fail.type_name, "RuntimeError") and self.fail.code.len == 0) {
                self.fail = .{ .type_name = "OutOfMemory", .code = "out of memory", .line = self.fail.line };
            }
            self.err_active = true;
            return error.KoRuntime;
        }
        self.err_active = true;
        return e;
    }
};

pub fn checkStandaloneFooter(ctx: *Ctx) void {
    const exe_path = std.process.executablePathAlloc(ctx.io, ctx.alloc) catch return;
    var file = std.Io.Dir.openFileAbsolute(ctx.io, exe_path, .{}) catch return;
    defer file.close(ctx.io);
    const len = file.length(ctx.io) catch return;
    if (len < 16) return;
    var tail: [16]u8 = undefined;
    const nread = file.readPositionalAll(ctx.io, &tail, len - 16) catch return;
    if (nread != 16) return;
    const magic = std.mem.readInt(u64, tail[8..16][0..8], .little);
    if (magic != 0x4B4F5F5341414E44) return;
    const payload_len = std.mem.readInt(u64, tail[0..8][0..8], .little);
    if (payload_len == 0 or payload_len > len - 16) {
        ctx.flushOut() catch {};
        var ebuf: [1024]u8 = undefined;
        var ew = std.Io.File.stderr().writer(ctx.io, &ebuf);
        ew.interface.print("BuildFailed [E2007]: corrupt standalone footer in '{s}': payload length does not match file size\n", .{exe_path}) catch {};
        ew.interface.flush() catch {};
        std.process.exit(1);
    }
}
pub const Stage = struct {
    ctx: *Ctx,
    buf: std.ArrayList(u8) = .empty,

    pub fn init(ctx: *Ctx) Stage {
        return .{ .ctx = ctx };
    }

    pub fn addStr(self: *Stage, text: []const u8) KoError!void {
        self.buf.appendSlice(self.ctx.alloc, text) catch return error.OutOfMemory;
    }

    pub fn addTemplateText(self: *Stage, line: i64, raw: []const u8) KoError!void {
        const un = try unescapeOrFail(self.ctx, line, raw, true);
        try self.addStr(un);
    }

    pub fn addFormatted(self: *Stage, line: i64, value: KoValue, spec: FormatSpec) KoError!void {
        const text = try formatValue(self.ctx, line, value, spec, false);
        try self.addStr(text);
    }

    pub fn commit(self: *Stage) KoError!void {
        self.ctx.out.appendSlice(self.ctx.alloc, self.buf.items) catch return error.OutOfMemory;
        try self.ctx.flushOut();
    }
};

pub fn unescapeOrFail(ctx: *Ctx, line: i64, raw: []const u8, unicode_allowed: bool) KoError![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) {
        const c = raw[i];
        if (c != '\\') {
            out.append(ctx.alloc, c) catch return error.OutOfMemory;
            i += 1;
            continue;
        }
        i += 1;
        if (i >= raw.len) {
            out.append(ctx.alloc, '\\') catch return error.OutOfMemory;
            break;
        }
        const e = raw[i];
        i += 1;
        switch (e) {
            'n' => out.append(ctx.alloc, '\n') catch return error.OutOfMemory,
            't' => out.append(ctx.alloc, '\t') catch return error.OutOfMemory,
            'r' => out.append(ctx.alloc, '\r') catch return error.OutOfMemory,
            '\\' => out.append(ctx.alloc, '\\') catch return error.OutOfMemory,
            '"' => out.append(ctx.alloc, '"') catch return error.OutOfMemory,
            '\'' => out.append(ctx.alloc, '\'') catch return error.OutOfMemory,
            '{' => out.append(ctx.alloc, '{') catch return error.OutOfMemory,
            '}' => out.append(ctx.alloc, '}') catch return error.OutOfMemory,
            '0' => out.append(ctx.alloc, 0) catch return error.OutOfMemory,
            'u' => {
                if (unicode_allowed and i < raw.len and raw[i] == '{') {
                    i += 1;
                    var cp: u32 = 0;
                    var any_digit = false;
                    while (i < raw.len and raw[i] != '}') {
                        const d = raw[i];
                        const digit: u32 = if (d >= '0' and d <= '9') d - '0' else if (d >= 'a' and d <= 'f') d - 'a' + 10 else if (d >= 'A' and d <= 'F') d - 'A' + 10 else {
                            return ctx.setFail(line, "SyntaxError", "invalid unicode escape");
                        };
                        cp = cp * 16 + digit;
                        any_digit = true;
                        i += 1;
                    }
                    if (i < raw.len) i += 1;
                    if (!any_digit or cp > 0x10FFFF) return ctx.setFail(line, "SyntaxError", "invalid unicode escape");
                    var enc_buf: [4]u8 = undefined;
                    const enc_len = std.unicode.utf8Encode(@intCast(cp), &enc_buf) catch return ctx.setFail(line, "SyntaxError", "invalid unicode codepoint");
                    out.appendSlice(ctx.alloc, enc_buf[0..enc_len]) catch return error.OutOfMemory;
                } else {
                    out.append(ctx.alloc, '\\') catch return error.OutOfMemory;
                    out.append(ctx.alloc, 'u') catch return error.OutOfMemory;
                }
            },
            else => {
                return ctx.setFail(line, "SyntaxError", "unknown escape in string");
            },
        }
    }
    return out.toOwnedSlice(ctx.alloc) catch return error.OutOfMemory;
}

pub fn parseFormatSpec(text: []const u8) FormatSpec {
    var spec = FormatSpec{};
    var i: usize = 0;
    if (i < text.len and text[i] == '#') {
        spec.alt = true;
        i += 1;
    }
    var explicit_fill = false;
    if (i + 1 < text.len and (text[i + 1] == '<' or text[i + 1] == '>' or text[i + 1] == '^')) {
        spec.fill = text[i];
        explicit_fill = true;
        i += 1;
    }
    if (i < text.len and (text[i] == '<' or text[i] == '>' or text[i] == '^')) {
        spec.align_ = switch (text[i]) {
            '<' => .left,
            '>' => .right,
            else => .center,
        };
        i += 1;
    }
    if (i < text.len and text[i] == '#') {
        spec.alt = true;
        i += 1;
    }
    var width: ?usize = null;
    var first_width_digit: ?u8 = null;
    while (i < text.len and text[i] >= '0' and text[i] <= '9') {
        if (first_width_digit == null) first_width_digit = text[i];
        width = @min(100000, (width orelse 0) * 10 + (text[i] - '0'));
        i += 1;
    }
    spec.width = width;
    if (!explicit_fill and first_width_digit == '0') spec.fill = '0';
    if (i < text.len and text[i] == '.') {
        i += 1;
        var prec: usize = 0;
        var any_p = false;
        while (i < text.len and text[i] >= '0' and text[i] <= '9') {
            prec = @min(10000, prec * 10 + (text[i] - '0'));
            any_p = true;
            i += 1;
        }
        if (any_p) spec.precision = prec;
    }
    if (i < text.len and text[i] == '#') {
        spec.alt = true;
        i += 1;
    }
    if (i < text.len) spec.conv = text[i];
    return spec;
}

fn isNumericValue(val: KoValue) bool {
    return switch (val) {
        .int, .freal, .byte => true,
        else => false,
    };
}

fn applyWidth(ctx: *Ctx, alloc: Allocator, body: []const u8, value: KoValue, spec: FormatSpec) KoError![]u8 {
    _ = ctx;
    const width = spec.width orelse return alloc.dupe(u8, body) catch return error.OutOfMemory;
    if (body.len >= width) return alloc.dupe(u8, body) catch return error.OutOfMemory;
    const pad = width - body.len;
    const align_: @TypeOf(spec.align_) = if (spec.align_ == .def) (if (isNumericValue(value)) .right else .left) else spec.align_;
    var out: std.ArrayList(u8) = .empty;
    switch (align_) {
        .left => {
            out.appendSlice(alloc, body) catch return error.OutOfMemory;
            out.appendNTimes(alloc, spec.fill, pad) catch return error.OutOfMemory;
        },
        .right => {
            if (spec.fill == '0' and isNumericValue(value) and body.len > 0 and body[0] == '-') {
                out.append(alloc, '-') catch return error.OutOfMemory;
                out.appendNTimes(alloc, '0', pad) catch return error.OutOfMemory;
                out.appendSlice(alloc, body[1..]) catch return error.OutOfMemory;
            } else {
                out.appendNTimes(alloc, spec.fill, pad) catch return error.OutOfMemory;
                out.appendSlice(alloc, body) catch return error.OutOfMemory;
            }
        },
        .center => {
            const left_pad = pad / 2;
            const right_pad = pad - left_pad;
            out.appendNTimes(alloc, spec.fill, left_pad) catch return error.OutOfMemory;
            out.appendSlice(alloc, body) catch return error.OutOfMemory;
            out.appendNTimes(alloc, spec.fill, right_pad) catch return error.OutOfMemory;
        },
        .def => unreachable,
    }
    return out.toOwnedSlice(alloc) catch return error.OutOfMemory;
}

fn formatFrealDefault(alloc: Allocator, x: f64) KoError![]u8 {
    return std.fmt.allocPrint(alloc, "{d}", .{x}) catch return error.OutOfMemory;
}

fn formatFrealFixed(ctx: *Ctx, line: i64, alloc: Allocator, x: f64, precision: usize) KoError![]u8 {
    _ = ctx;
    _ = line;
    if (std.math.isInf(x)) return alloc.dupe(u8, if (x > 0) "inf" else "-inf") catch return error.OutOfMemory;
    if (std.math.isNan(x)) return alloc.dupe(u8, "nan") catch return error.OutOfMemory;
    const prec = @min(precision, 30);
    const negative = std.math.signbit(x);
    const ax = @abs(x);
    var int_part = @floor(ax);
    var frac = ax - int_part;
    var digits: [31]u8 = undefined;
    for (0..prec + 1) |i| {
        frac *= 10;
        const d: u8 = @intFromFloat(@floor(frac));
        digits[i] = @min(d, 9);
        frac -= @floor(frac);
    }
    const extra = digits[prec];
    const sticky = frac > 1e-9;
    var round_up = false;
    if (extra > 5) round_up = true;
    if (extra == 5 and sticky) round_up = true;
    if (extra == 5 and !sticky) {
        const last_kept: u8 = if (prec > 0) digits[prec - 1] else @as(u8, @intFromFloat(@mod(int_part, 10)));
        if (last_kept % 2 == 1) round_up = true;
    }
    if (round_up) {
        var idx: usize = prec;
        var carry = true;
        while (carry and idx > 0) {
            idx -= 1;
            if (digits[idx] == 9) {
                digits[idx] = 0;
            } else {
                digits[idx] += 1;
                carry = false;
            }
        }
        if (carry) int_part += 1;
    }
    var out: std.ArrayList(u8) = .empty;
    if (negative) out.append(alloc, '-') catch return error.OutOfMemory;
    const int_text = std.fmt.allocPrint(alloc, "{d}", .{int_part}) catch return error.OutOfMemory;
    out.appendSlice(alloc, int_text) catch return error.OutOfMemory;
    if (prec > 0) {
        out.append(alloc, '.') catch return error.OutOfMemory;
        for (0..prec) |i| {
            out.append(alloc, '0' + digits[i]) catch return error.OutOfMemory;
        }
    }
    return out.toOwnedSlice(alloc) catch return error.OutOfMemory;
}

fn formatFrealSci(ctx: *Ctx, line: i64, alloc: Allocator, x: f64, precision: ?usize) KoError![]u8 {
    if (std.math.isInf(x)) return alloc.dupe(u8, if (x > 0) "inf" else "-inf") catch return error.OutOfMemory;
    if (std.math.isNan(x)) return alloc.dupe(u8, "nan") catch return error.OutOfMemory;
    if (precision == null) {
        return std.fmt.allocPrint(alloc, "{e}", .{x}) catch return error.OutOfMemory;
    }
    const p = precision.?;
    if (x == 0) {
        var buf: std.ArrayList(u8) = .empty;
        buf.append(alloc, '0') catch return error.OutOfMemory;
        if (p > 0) {
            buf.append(alloc, '.') catch return error.OutOfMemory;
            buf.appendNTimes(alloc, '0', p) catch return error.OutOfMemory;
        }
        buf.appendSlice(alloc, "e0") catch return error.OutOfMemory;
        return buf.toOwnedSlice(alloc) catch return error.OutOfMemory;
    }
    const neg = std.math.signbit(x);
    var mant = @abs(x);
    var exp: i64 = 0;
    while (mant >= 10) {
        mant /= 10;
        exp += 1;
    }
    while (mant < 1) {
        mant *= 10;
        exp -= 1;
    }
    const fixed = try formatFrealFixed(ctx, line, alloc, mant, p);
    var out: std.ArrayList(u8) = .empty;
    if (neg) out.append(alloc, '-') catch return error.OutOfMemory;
    out.appendSlice(alloc, fixed) catch return error.OutOfMemory;
    const exp_text = std.fmt.allocPrint(alloc, "e{d}", .{exp}) catch return error.OutOfMemory;
    out.appendSlice(alloc, exp_text) catch return error.OutOfMemory;
    return out.toOwnedSlice(alloc) catch return error.OutOfMemory;
}

fn hexText(alloc: Allocator, value: u64, upper: bool, min_width: usize) KoError![]u8 {
    const digits = "0123456789abcdef";
    const digits_u = "0123456789ABCDEF";
    var tmp: [16]u8 = undefined;
    var pos: usize = tmp.len;
    var val = value;
    if (val == 0) {
        pos -= 1;
        tmp[pos] = '0';
    }
    while (val > 0) {
        pos -= 1;
        tmp[pos] = (if (upper) digits_u else digits)[@intCast(val % 16)];
        val /= 16;
    }
    while (tmp.len - pos < min_width) {
        pos -= 1;
        tmp[pos] = '0';
    }
    return alloc.dupe(u8, tmp[pos..]) catch return error.OutOfMemory;
}

fn binText(alloc: Allocator, value: u64) KoError![]u8 {
    var tmp: [64]u8 = undefined;
    var pos: usize = tmp.len;
    var val = value;
    if (val == 0) {
        pos -= 1;
        tmp[pos] = '0';
    }
    while (val > 0) {
        pos -= 1;
        tmp[pos] = if (val % 2 == 0) '0' else '1';
        val /= 2;
    }
    return alloc.dupe(u8, tmp[pos..]) catch return error.OutOfMemory;
}

fn intMagnitude(x: i64) u64 {
    if (x >= 0) return @intCast(x);
    return @as(u64, @intCast(-(x + 1))) + 1;
}

pub fn formatValue(ctx: *Ctx, line: i64, value: KoValue, spec: FormatSpec, allow_null: bool) KoError![]u8 {
    const alloc = ctx.alloc;
    if (value.isNull()) {
        if (allow_null) {
            const body = try alloc.dupe(u8, "null");
            return applyWidth(ctx, alloc, body, value, spec);
        }
        return ctx.setFail(line, "TypeError", "cannot print null value");
    }
    var body: []u8 = undefined;
    const conv = spec.conv;
    if (conv) |c| {
        switch (c) {
            'd' => {
                body = switch (value) {
                    .int => |x| std.fmt.allocPrint(alloc, "{d}", .{x}) catch return error.OutOfMemory,
                    .byte => |b| std.fmt.allocPrint(alloc, "{d}", .{b}) catch return error.OutOfMemory,
                    else => return ctx.setFail(line, "TypeError", "format d requires int or byte"),
                };
            },
            'x', 'X' => {
                const upper = c == 'X';
                body = switch (value) {
                    .int => |x| blk: {
                        const mag = try hexText(alloc, intMagnitude(x), upper, 0);
                        if (x < 0) {
                            const signed = std.fmt.allocPrint(alloc, "-{s}{s}", .{ if (spec.alt) "0x" else "", mag }) catch return error.OutOfMemory;
                            break :blk signed;
                        }
                        if (spec.alt) break :blk std.fmt.allocPrint(alloc, "0x{s}", .{mag}) catch return error.OutOfMemory;
                        break :blk mag;
                    },
                    .byte => |b| blk: {
                        const mag = try hexText(alloc, b, upper, 2);
                        if (spec.alt) break :blk std.fmt.allocPrint(alloc, "0x{s}", .{mag}) catch return error.OutOfMemory;
                        break :blk mag;
                    },
                    .bytes => |bb| blk: {
                        var out: std.ArrayList(u8) = .empty;
                        if (spec.alt) out.appendSlice(alloc, if (upper) "0X" else "0x") catch return error.OutOfMemory;
                        for (bb) |byte| {
                            const part = try hexText(alloc, byte, upper, 2);
                            out.appendSlice(alloc, part) catch return error.OutOfMemory;
                        }
                        break :blk out.toOwnedSlice(alloc) catch return error.OutOfMemory;
                    },
                    else => return ctx.setFail(line, "TypeError", "format x requires int, byte or bytes"),
                };
            },
            'b' => {
                body = switch (value) {
                    .int => |x| blk: {
                        const mag = try binText(alloc, intMagnitude(x));
                        if (x < 0) break :blk std.fmt.allocPrint(alloc, "-{s}", .{mag}) catch return error.OutOfMemory;
                        break :blk mag;
                    },
                    .byte => |b| try binText(alloc, b),
                    else => return ctx.setFail(line, "TypeError", "format b requires int or byte"),
                };
            },
            'f' => {
                if (value != .freal) return ctx.setFail(line, "TypeError", "format f requires freal");
                body = try formatFrealFixed(ctx, line, alloc, value.freal, spec.precision orelse 6);
            },
            'e' => {
                if (value != .freal) return ctx.setFail(line, "TypeError", "format e requires freal");
                body = try formatFrealSci(ctx, line, alloc, value.freal, spec.precision);
            },
            's' => {
                if (value != .string) return ctx.setFail(line, "TypeError", "format s requires string");
                body = try alloc.dupe(u8, value.string);
            },
            'q' => {
                if (value != .string) return ctx.setFail(line, "TypeError", "format q requires string");
                body = try quoteString(alloc, value.string);
            },
            else => return ctx.setFail(line, "TypeError", "unknown format conversion"),
        }
    } else {
        body = try formatDefault(ctx, line, value, spec.alt, false);
    }
    return applyWidth(ctx, alloc, body, value, spec);
}

pub fn quoteString(alloc: Allocator, s: []const u8) KoError![]u8 {
    var out: std.ArrayList(u8) = .empty;
    out.append(alloc, '"') catch return error.OutOfMemory;
    for (s) |ch| {
        switch (ch) {
            '\n' => out.appendSlice(alloc, "\\n") catch return error.OutOfMemory,
            '\t' => out.appendSlice(alloc, "\\t") catch return error.OutOfMemory,
            '\r' => out.appendSlice(alloc, "\\r") catch return error.OutOfMemory,
            '"' => out.appendSlice(alloc, "\\\"") catch return error.OutOfMemory,
            '\\' => out.appendSlice(alloc, "\\\\") catch return error.OutOfMemory,
            0x20...0x21, 0x23...0x5B, 0x5D...0x7E => out.append(alloc, ch) catch return error.OutOfMemory,
            else => {
                const esc = std.fmt.allocPrint(alloc, "\\x{x:0>2}", .{ch}) catch return error.OutOfMemory;
                out.appendSlice(alloc, esc) catch return error.OutOfMemory;
            },
        }
    }
    out.append(alloc, '"') catch return error.OutOfMemory;
    return out.toOwnedSlice(alloc) catch return error.OutOfMemory;
}

fn formatDefault(ctx: *Ctx, line: i64, value: KoValue, alt: bool, in_container: bool) KoError![]u8 {
    const alloc = ctx.alloc;
    return switch (value) {
        .null_val => alloc.dupe(u8, "null") catch return error.OutOfMemory,
        .none => alloc.dupe(u8, "none") catch return error.OutOfMemory,
        .int => |x| std.fmt.allocPrint(alloc, "{d}", .{x}) catch return error.OutOfMemory,
        .freal => |x| formatFrealDefault(alloc, x),
        .string => |s| if (in_container) quoteString(alloc, s) else alloc.dupe(u8, s) catch return error.OutOfMemory,
        .booling => |b| alloc.dupe(u8, if (b) "True" else "False") catch return error.OutOfMemory,
        .byte => |b| std.fmt.allocPrint(alloc, "{d}", .{b}) catch return error.OutOfMemory,
        .bytes => |bb| blk: {
            var out: std.ArrayList(u8) = .empty;
            for (bb) |byte| {
                const part = try hexText(alloc, byte, false, 2);
                out.appendSlice(alloc, part) catch return error.OutOfMemory;
            }
            break :blk out.toOwnedSlice(alloc) catch return error.OutOfMemory;
        },
        .list => |l| blk: {
            var out: std.ArrayList(u8) = .empty;
            out.append(alloc, '(') catch return error.OutOfMemory;
            for (0..l.len()) |i| {
                if (i > 0) out.appendSlice(alloc, ", ") catch return error.OutOfMemory;
                const part = try formatDefault(ctx, line, l.cellAt(i).value, alt, true);
                out.appendSlice(alloc, part) catch return error.OutOfMemory;
            }
            out.append(alloc, ')') catch return error.OutOfMemory;
            break :blk out.toOwnedSlice(alloc) catch return error.OutOfMemory;
        },
        .dict => |d| blk: {
            var out: std.ArrayList(u8) = .empty;
            out.append(alloc, '{') catch return error.OutOfMemory;
            for (d.keys.items, 0..) |k, i| {
                if (i > 0) out.appendSlice(alloc, ", ") catch return error.OutOfMemory;
                const ks = try formatDefault(ctx, line, k, alt, true);
                out.appendSlice(alloc, ks) catch return error.OutOfMemory;
                out.appendSlice(alloc, ": ") catch return error.OutOfMemory;
                const vs = try formatDefault(ctx, line, d.vals.items[i].value, alt, true);
                out.appendSlice(alloc, vs) catch return error.OutOfMemory;
            }
            out.append(alloc, '}') catch return error.OutOfMemory;
            break :blk out.toOwnedSlice(alloc) catch return error.OutOfMemory;
        },
        .class => |inst| blk: {
            if (!alt) {
                break :blk std.fmt.allocPrint(alloc, "<{s} instance>", .{inst.class_name}) catch return error.OutOfMemory;
            }
            var out: std.ArrayList(u8) = .empty;
            const head = std.fmt.allocPrint(alloc, "<{s} instance ", .{inst.class_name}) catch return error.OutOfMemory;
            out.appendSlice(alloc, head) catch return error.OutOfMemory;
            out.append(alloc, '{') catch return error.OutOfMemory;
            for (inst.field_order.items, 0..) |fname, i| {
                if (i > 0) out.appendSlice(alloc, ", ") catch return error.OutOfMemory;
                out.appendSlice(alloc, fname) catch return error.OutOfMemory;
                out.appendSlice(alloc, ": ") catch return error.OutOfMemory;
                const cell = inst.fields.get(fname) orelse continue;
                const part = try formatDefault(ctx, line, cell.value, alt, true);
                out.appendSlice(alloc, part) catch return error.OutOfMemory;
            }
            out.appendSlice(alloc, "}>") catch return error.OutOfMemory;
            break :blk out.toOwnedSlice(alloc) catch return error.OutOfMemory;
        },
        .function => |f| std.fmt.allocPrint(alloc, "<function {s}>", .{f.display}) catch return error.OutOfMemory,
        .error_obj => |e| std.fmt.allocPrint(alloc, "<Error {s}: {s}>", .{ e.type_name, e.code }) catch return error.OutOfMemory,
    };
}

fn readLineRaw(ctx: *Ctx, line: i64) KoError![]u8 {
    try ctx.flushOut();
    var buf: std.ArrayList(u8) = .empty;
    while (true) {
        const b = ctx.stdin_reader.interface.takeByte() catch |e| {
            if (e == error.EndOfStream) {
                if (buf.items.len == 0) return ctx.setFail(line, "EndOfInput", "end of input");
                break;
            }
            return ctx.setFail(line, "InputError", "failed to read input");
        };
        if (b == '\n') {
            if (buf.items.len > 0 and buf.items[buf.items.len - 1] == '\r') {
                _ = buf.pop();
            }
            break;
        }
        buf.append(ctx.alloc, b) catch return error.OutOfMemory;
    }
    return buf.toOwnedSlice(ctx.alloc) catch return error.OutOfMemory;
}

fn trimSpace(s: []const u8) []const u8 {
    var start: usize = 0;
    var end: usize = s.len;
    while (start < end and (s[start] == ' ' or s[start] == '\t' or s[start] == '\r')) start += 1;
    while (end > start and (s[end - 1] == ' ' or s[end - 1] == '\t' or s[end - 1] == '\r')) end -= 1;
    return s[start..end];
}

pub fn parseInputByType(ctx: *Ctx, line: i64, raw: []const u8, target_tag: KoValue.Tag) KoError!KoValue {
    const alloc = ctx.alloc;
    return switch (target_tag) {
        .string => KoValue{ .string = alloc.dupe(u8, raw) catch return error.OutOfMemory },
        .int => blk: {
            const t = trimSpace(raw);
            if (t.len == 0) return ctx.setFail(line, "ParseError", "empty input for int");
            break :blk KoValue{ .int = std.fmt.parseInt(i64, t, 10) catch return ctx.setFail(line, "ParseError", "invalid int input") };
        },
        .freal => blk: {
            const t = trimSpace(raw);
            if (t.len == 0) return ctx.setFail(line, "ParseError", "empty input for freal");
            if (std.mem.eql(u8, t, "inf")) break :blk KoValue{ .freal = std.math.inf(f64) };
            if (std.mem.eql(u8, t, "-inf")) break :blk KoValue{ .freal = -std.math.inf(f64) };
            if (std.mem.eql(u8, t, "nan")) break :blk KoValue{ .freal = std.math.nan(f64) };
            break :blk KoValue{ .freal = std.fmt.parseFloat(f64, t) catch return ctx.setFail(line, "ParseError", "invalid freal input") };
        },
        .booling => blk: {
            const t = trimSpace(raw);
            var lower_buf: [64]u8 = undefined;
            if (t.len > lower_buf.len) return ctx.setFail(line, "ParseError", "invalid booling input");
            for (t, 0..) |ch, i| lower_buf[i] = std.ascii.toLower(ch);
            const lower = lower_buf[0..t.len];
            if (std.mem.eql(u8, lower, "true") or std.mem.eql(u8, lower, "1") or std.mem.eql(u8, lower, "yes"))
                break :blk KoValue{ .booling = true };
            if (std.mem.eql(u8, lower, "false") or std.mem.eql(u8, lower, "0") or std.mem.eql(u8, lower, "no"))
                break :blk KoValue{ .booling = false };
            return ctx.setFail(line, "ParseError", "invalid booling input");
        },
        .byte => blk: {
            if (raw.len == 0) return ctx.setFail(line, "ParseError", "empty input for byte");
            const seq_len = std.unicode.utf8ByteSequenceLength(raw[0]) catch return ctx.setFail(line, "ParseError", "invalid byte input");
            if (seq_len != raw.len) return ctx.setFail(line, "ParseError", "byte input must be a single character");
            break :blk KoValue{ .byte = raw[0] };
        },
        .bytes => KoValue{ .bytes = alloc.dupe(u8, raw) catch return error.OutOfMemory },
        else => ctx.setFail(line, "TypeError", "input target type is not readable"),
    };
}

pub fn inputPromptOnly(ctx: *Ctx, line: i64, raw_prompt: []const u8) KoError!void {
    const prompt = try unescapeOrFail(ctx, line, raw_prompt, true);
    try ctx.writeDirect(prompt);
    _ = try readLineRaw(ctx, line);
}

pub fn inputIntoVar(ctx: *Ctx, line: i64, name: []const u8) KoError!void {
    const cell = try ctx.rootCell(line, name);
    if (cell.value == .none) return ctx.setFail(line, "TypeError", "cannot read input into none value");
    if (cell.value.isNull()) return ctx.setFail(line, "TypeError", "cannot read input into null variable");
    const raw = try readLineRaw(ctx, line);
    const parsed = try parseInputByType(ctx, line, raw, tagOf(cell.value));
    cell.value = try v.cloneValue(ctx.alloc, &ctx.handle_counter, parsed);
}

pub fn inputPromptIntoVar(ctx: *Ctx, line: i64, raw_prompt: []const u8, name: []const u8) KoError!void {
    const cell = try ctx.rootCell(line, name);
    if (cell.value == .none) return ctx.setFail(line, "TypeError", "cannot read input into none value");
    if (cell.value.isNull()) return ctx.setFail(line, "TypeError", "cannot read input into null variable");
    const prompt = try unescapeOrFail(ctx, line, raw_prompt, true);
    try ctx.writeDirect(prompt);
    const raw = try readLineRaw(ctx, line);
    const parsed = try parseInputByType(ctx, line, raw, tagOf(cell.value));
    cell.value = try v.cloneValue(ctx.alloc, &ctx.handle_counter, parsed);
}

pub fn inputWithPrompt(ctx: *Ctx, line: i64, raw_prompt: []const u8, target_type_name: []const u8) KoError!KoValue {
    const prompt = try unescapeOrFail(ctx, line, raw_prompt, true);
    try ctx.writeDirect(prompt);
    const raw = try readLineRaw(ctx, line);
    const tag: KoValue.Tag = blk: {
        if (std.mem.eql(u8, target_type_name, "int")) break :blk .int;
        if (std.mem.eql(u8, target_type_name, "freal")) break :blk .freal;
        if (std.mem.eql(u8, target_type_name, "string")) break :blk .string;
        if (std.mem.eql(u8, target_type_name, "booling")) break :blk .booling;
        if (std.mem.eql(u8, target_type_name, "byte")) break :blk .byte;
        if (std.mem.eql(u8, target_type_name, "bytes")) break :blk .bytes;
        return ctx.setFail(line, "TypeError", "input target type is not readable");
    };
    return try parseInputByType(ctx, line, raw, tag);
}

pub fn encodeValue(ctx: *Ctx, line: i64, encoding: []const u8, value: KoValue) KoError!KoValue {
    const s = if (value == .string) value.string else return ctx.setFail(line, "TypeError", "encode requires a string");
    const alloc = ctx.alloc;
    if (std.mem.eql(u8, encoding, "ASCII")) {
        for (s) |ch| {
            if (ch >= 0x80) return ctx.setFail(line, "TypeError", "non-ASCII character in ASCII encoding");
        }
        return .{ .bytes = alloc.dupe(u8, s) catch return error.OutOfMemory };
    }
    if (std.mem.eql(u8, encoding, "UTF-8")) {
        return .{ .bytes = alloc.dupe(u8, s) catch return error.OutOfMemory };
    }
    if (std.mem.eql(u8, encoding, "UTF-16")) {
        var out: std.ArrayList(u8) = .empty;
        out.appendSlice(alloc, &.{ 0xFF, 0xFE }) catch return error.OutOfMemory;
        var ui: usize = 0;
        while (ui < s.len) {
            const seqlen = std.unicode.utf8ByteSequenceLength(s[ui]) catch return ctx.setFail(line, "TypeError", "invalid UTF-8 for UTF-16 encoding");
            if (ui + seqlen > s.len) return ctx.setFail(line, "TypeError", "invalid UTF-8 for UTF-16 encoding");
            const cp = std.unicode.utf8Decode(s[ui .. ui + seqlen]) catch return ctx.setFail(line, "TypeError", "invalid UTF-8 for UTF-16 encoding");
            ui += seqlen;
            var units_buf: [2]u16 = undefined;
            var units_len: usize = 0;
            if (cp < 0x10000) {
                units_buf[0] = @intCast(cp);
                units_len = 1;
            } else {
                const surrogate_v: u32 = cp - 0x10000;
                units_buf[0] = @intCast(0xD800 + (surrogate_v >> 10));
                units_buf[1] = @intCast(0xDC00 + (surrogate_v & 0x3FF));
                units_len = 2;
            }
            for (units_buf[0..units_len]) |u| {
                var b: [2]u8 = undefined;
                std.mem.writeInt(u16, &b, u, .little);
                out.appendSlice(alloc, &b) catch return error.OutOfMemory;
            }
        }
        return .{ .bytes = out.toOwnedSlice(alloc) catch return error.OutOfMemory };
    }
    return ctx.setFail(line, "TypeError", "unknown encoding");
}

pub fn expectInt(ctx: *Ctx, line: i64, value: KoValue) KoError!i64 {
    if (value == .int) return value.int;
    return ctx.setFail(line, "TypeError", "expected int value");
}

pub fn makeErrorValue(ctx: *Ctx) KoError!KoValue {
    const ei = ctx.alloc.create(ErrorInfo) catch return error.OutOfMemory;
    ei.* = .{
        .type_name = ctx.alloc.dupe(u8, ctx.fail.type_name) catch return error.OutOfMemory,
        .code = ctx.alloc.dupe(u8, ctx.fail.code) catch return error.OutOfMemory,
        .line = ctx.fail.line,
    };
    return .{ .error_obj = ei };
}

pub fn snapshotInstanceFields(ctx: *Ctx, inst: *Instance) KoError!void {
    for (inst.field_order.items) |fname| {
        const cell = inst.fields.get(fname) orelse continue;
        const cloned = try v.cloneValue(ctx.alloc, &ctx.handle_counter, cell.value);
        const snap = try v.makeCell(ctx.alloc, &ctx.handle_counter, cloned, cell.declared_type);
        try ctx.declareCell(fname, snap);
    }
}

pub fn typeBuiltin(ctx: *Ctx, line: i64, value: KoValue) KoError!KoValue {
    _ = line;
    const name = value.tagName();
    const text = std.fmt.allocPrint(ctx.alloc, "{s}\n", .{name}) catch return error.OutOfMemory;
    try ctx.writeDirect(text);
    return .{ .string = try ctx.alloc.dupe(u8, name) };
}

pub fn callModule(ctx: *Ctx, line: i64, module_name: []const u8, member: ?[]const u8, args: []const KoValue) KoError!KoValue {
    const alloc = ctx.alloc;
    if (std.mem.eql(u8, module_name, "Random")) {
        if (member != null) return ctx.setFail(line, "MemberError", "Random module has no named members");
        if (args.len == 2) {
            if (args[0] != .int or args[1] != .int) return ctx.setFail(line, "TypeError", "Random requires int bounds");
            const lo = args[0].int;
            const hi = args[1].int;
            if (lo > hi) return ctx.setFail(line, "ArgumentError", "Random range is empty");
            return .{ .int = ctx.rand.random().intRangeAtMost(i64, lo, hi) };
        }
        if (args.len == 1) {
            if (args[0] != .int) return ctx.setFail(line, "TypeError", "Random requires an int bound");
            if (args[0].int <= 0) return ctx.setFail(line, "ArgumentError", "Random bound must be positive");
            return .{ .int = ctx.rand.random().intRangeAtMost(i64, 0, args[0].int - 1) };
        }
        if (args.len == 0) return .{ .int = ctx.rand.random().intRangeAtMost(i64, 0, @as(i64, std.math.maxInt(i31))) };
        return ctx.setFail(line, "ArgumentError", "Random argument count mismatch");
    }
    if (std.mem.eql(u8, module_name, "Os")) {
        const op = member orelse "read";
        if (std.mem.eql(u8, op, "read")) {
            if (args.len != 1 or args[0] != .string) return ctx.setFail(line, "ArgumentError", "Os read requires one string path");
            const content = std.Io.Dir.cwd().readFileAlloc(ctx.io, args[0].string, alloc, .limited(10 * 1024 * 1024)) catch return ctx.setFail(line, "IOError", "failed to read file");
            return .{ .string = content };
        }
        if (std.mem.eql(u8, op, "write")) {
            if (args.len != 2 or args[0] != .string or args[1] != .string) return ctx.setFail(line, "ArgumentError", "Os write requires path and content");
            var file = std.Io.Dir.cwd().createFile(ctx.io, args[0].string, .{ .truncate = true }) catch return ctx.setFail(line, "IOError", "failed to create file");
            defer file.close(ctx.io);
            var wbuf: [4096]u8 = undefined;
            var w = file.writer(ctx.io, &wbuf);
            w.interface.writeAll(args[1].string) catch return ctx.setFail(line, "IOError", "failed to write file");
            w.interface.flush() catch return ctx.setFail(line, "IOError", "failed to write file");
            return .{ .int = @intCast(args[1].string.len) };
        }
        if (std.mem.eql(u8, op, "exists")) {
            if (args.len != 1 or args[0] != .string) return ctx.setFail(line, "ArgumentError", "Os exists requires one string path");
            std.Io.Dir.cwd().access(ctx.io, args[0].string, .{}) catch return KoValue{ .booling = false };
            return .{ .booling = true };
        }
        return ctx.setFail(line, "MemberError", "unknown Os member");
    }
    if (std.mem.eql(u8, module_name, "Website")) {
        const op = member orelse "get";
        if (std.mem.eql(u8, op, "domain")) {
            if (args.len != 1 or args[0] != .string) return ctx.setFail(line, "ArgumentError", "Website domain requires one string");
            var s = args[0].string;
            if (std.mem.indexOf(u8, s, "://")) |pos| s = s[pos + 3 ..];
            if (std.mem.indexOfScalar(u8, s, '/')) |pos| s = s[0..pos];
            return .{ .string = try alloc.dupe(u8, s) };
        }
        if (std.mem.eql(u8, op, "get")) {
            if (args.len != 1 or args[0] != .string) return ctx.setFail(line, "ArgumentError", "Website requires one URL string");
            var client = std.http.Client{ .allocator = alloc, .io = ctx.io };
            defer client.deinit();
            var bw = std.Io.Writer.Allocating.init(alloc);
            const res = client.fetch(.{
                .location = .{ .url = args[0].string },
                .response_writer = &bw.writer,
            }) catch return ctx.setFail(line, "IOError", "failed to fetch URL");
            if (@intFromEnum(res.status) < 200 or @intFromEnum(res.status) >= 300) return ctx.setFail(line, "IOError", "HTTP request failed");
            return .{ .string = bw.toOwnedSlice() catch return error.OutOfMemory };
        }
        return ctx.setFail(line, "MemberError", "unknown Website member");
    }
    return ctx.setFail(line, "ImportError", "native modules are empty in this build; module not loaded");
}

pub const ReplVar = struct {
    name: []const u8,
    declared_type: ?[]const u8,
    value: KoValue,
};

fn hexEncode(alloc: Allocator, data: []const u8) KoError![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (data) |b| {
        const part = std.fmt.allocPrint(alloc, "{x:0>2}", .{b}) catch return error.OutOfMemory;
        out.appendSlice(alloc, part) catch return error.OutOfMemory;
    }
    return out.toOwnedSlice(alloc) catch return error.OutOfMemory;
}

fn hexDecode(alloc: Allocator, text: []const u8) ![]u8 {
    if (text.len % 2 != 0) return error.InvalidCharacter;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) : (i += 2) {
        const byte = std.fmt.parseInt(u8, text[i .. i + 2], 16) catch return error.InvalidCharacter;
        try out.append(alloc, byte);
    }
    return out.toOwnedSlice(alloc);
}

pub fn encodeStateValue(ctx: *Ctx, writer: *std.Io.Writer, value: KoValue) anyerror!void {
    const alloc = ctx.alloc;
    switch (value) {
        .null_val => try writer.writeAll("null"),
        .none => try writer.writeAll("none"),
        .int => |x| try writer.print("int:{d}", .{x}),
        .freal => |x| {
            if (std.math.isInf(x)) {
                try writer.writeAll(if (x > 0) "freal:inf" else "freal:-inf");
            } else if (std.math.isNan(x)) {
                try writer.writeAll("freal:nan");
            } else {
                const s = std.fmt.allocPrint(alloc, "{d}", .{x}) catch return error.OutOfMemory;
                try writer.print("freal:{s}", .{s});
            }
        },
        .booling => |b| try writer.print("bool:{d}", .{@as(u64, if (b) 1 else 0)}),
        .byte => |b| try writer.print("byte:{d}", .{b}),
        .string => |s| {
            const h = try hexEncode(alloc, s);
            try writer.print("str:{s}", .{h});
        },
        .bytes => |bb| {
            const h = try hexEncode(alloc, bb);
            try writer.print("bytes:{s}", .{h});
        },
        .list => |l| {
            try writer.print("list:{s}:[", .{if (l.kind == .tuple) "tuple" else "list"});
            for (0..l.len()) |i| {
                if (i > 0) try writer.writeAll(",");
                try encodeStateValue(ctx, writer, l.cellAt(i).value);
            }
            try writer.writeAll("]");
        },
        .dict => |d| {
            try writer.writeAll("dict:[");
            for (d.keys.items, 0..) |k, i| {
                if (i > 0) try writer.writeAll(",");
                try encodeStateValue(ctx, writer, k);
                try writer.writeAll("=");
                try encodeStateValue(ctx, writer, d.vals.items[i].value);
            }
            try writer.writeAll("]");
        },
        .class => |inst| {
            try writer.print("class:{s}:{{", .{inst.class_name});
            for (inst.field_order.items, 0..) |fname, i| {
                if (i > 0) try writer.writeAll(",");
                try writer.print("{s}=", .{fname});
                const cell = inst.fields.get(fname) orelse continue;
                try encodeStateValue(ctx, writer, cell.value);
            }
            try writer.writeAll("}");
        },
        .function => |f| try writer.print("func:{s}:{s}", .{ f.name, f.display }),
        .error_obj => |e| try writer.print("err:{x}:{s}:{s}", .{ e.line, e.type_name, e.code }),
    }
}

pub fn writeReplState(ctx: *Ctx, scope: *Scope, writer: *std.Io.Writer) anyerror!void {
    var seen = std.StringHashMap(void).init(ctx.alloc);
    for (scope.order.items) |name| {
        if (seen.contains(name)) continue;
        const cell = scope.vars.get(name) orelse continue;
        if (!cell.alive) continue;
        seen.put(name, {}) catch return error.OutOfMemory;
        try writer.print("VAR {s} {s} ", .{ name, cell.declared_type orelse "-" });
        try encodeStateValue(ctx, writer, cell.value);
        try writer.writeAll("\n");
    }
}

const StateParser = struct {
    alloc: Allocator,
    text: []const u8,
    pos: usize = 0,
    ctx: *Ctx,

    fn peek(self: *StateParser) ?u8 {
        if (self.pos >= self.text.len) return null;
        return self.text[self.pos];
    }

    fn expect(self: *StateParser, ch: u8) bool {
        if (self.peek() == ch) {
            self.pos += 1;
            return true;
        }
        return false;
    }

    fn readUntil(self: *StateParser, delim: u8) []const u8 {
        const start = self.pos;
        while (self.pos < self.text.len and self.text[self.pos] != delim) self.pos += 1;
        return self.text[start..self.pos];
    }

    fn readUntil2(self: *StateParser) []const u8 {
        const start = self.pos;
        while (self.pos < self.text.len) {
            const ch = self.text[self.pos];
            if (ch == ',' or ch == ']' or ch == '}' or ch == '\n' or ch == '=') break;
            self.pos += 1;
        }
        return self.text[start..self.pos];
    }

    fn parseValue(self: *StateParser) KoError!KoValue {
        const alloc = self.alloc;
        const head = self.readUntil(':');
        if (!self.expect(':')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
        if (std.mem.eql(u8, head, "null")) return .null_val;
        if (std.mem.eql(u8, head, "none")) return .none;
        if (std.mem.eql(u8, head, "int")) {
            const t = self.readUntil2();
            return .{ .int = std.fmt.parseInt(i64, t, 10) catch return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state") };
        }
        if (std.mem.eql(u8, head, "freal")) {
            const t = self.readUntil2();
            if (std.mem.eql(u8, t, "inf")) return .{ .freal = std.math.inf(f64) };
            if (std.mem.eql(u8, t, "-inf")) return .{ .freal = -std.math.inf(f64) };
            if (std.mem.eql(u8, t, "nan")) return .{ .freal = std.math.nan(f64) };
            return .{ .freal = std.fmt.parseFloat(f64, t) catch return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state") };
        }
        if (std.mem.eql(u8, head, "bool")) {
            const t = self.readUntil2();
            return .{ .booling = std.mem.eql(u8, t, "1") };
        }
        if (std.mem.eql(u8, head, "byte")) {
            const t = self.readUntil2();
            const bv = std.fmt.parseInt(u16, t, 10) catch return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            return .{ .byte = @intCast(bv) };
        }
        if (std.mem.eql(u8, head, "str")) {
            const t = self.readUntil2();
            const decoded = hexDecode(alloc, t) catch return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            return .{ .string = decoded };
        }
        if (std.mem.eql(u8, head, "bytes")) {
            const t = self.readUntil2();
            const decoded = hexDecode(alloc, t) catch return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            return .{ .bytes = decoded };
        }
        if (std.mem.eql(u8, head, "list")) {
            const kind_text = self.readUntil(':');
            if (!self.expect(':')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            const kind: ListData.Kind = if (std.mem.eql(u8, kind_text, "tuple")) .tuple else .list;
            if (!self.expect('[')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            var elems: std.ArrayList(KoValue) = .empty;
            if (self.peek() != ']') {
                while (true) {
                    const ev = try self.parseValue();
                    elems.append(alloc, ev) catch return error.OutOfMemory;
                    if (!self.expect(',')) break;
                }
            }
            if (!self.expect(']')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            return v.makeList(alloc, &self.ctx.handle_counter, kind, elems.items);
        }
        if (std.mem.eql(u8, head, "dict")) {
            if (!self.expect('[')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            var keys: std.ArrayList(KoValue) = .empty;
            var vals: std.ArrayList(KoValue) = .empty;
            if (self.peek() != ']') {
                while (true) {
                    const k = try self.parseValue();
                    if (!self.expect('=')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
                    const val = try self.parseValue();
                    keys.append(alloc, k) catch return error.OutOfMemory;
                    vals.append(alloc, val) catch return error.OutOfMemory;
                    if (!self.expect(',')) break;
                }
            }
            if (!self.expect(']')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            return v.makeDict(alloc, &self.ctx.handle_counter, &self.ctx.fail, 0, keys.items, vals.items) catch |e| return self.ctx.propagate(e);
        }
        if (std.mem.eql(u8, head, "class")) {
            const class_name = self.readUntil(':');
            if (!self.expect(':')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            if (!self.expect('{')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            var names: std.ArrayList([]const u8) = .empty;
            var vals: std.ArrayList(KoValue) = .empty;
            if (self.peek() != '}') {
                while (true) {
                    const fname = self.readUntil('=');
                    if (!self.expect('=')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
                    const fval = try self.parseValue();
                    names.append(alloc, try alloc.dupe(u8, fname)) catch return error.OutOfMemory;
                    vals.append(alloc, fval) catch return error.OutOfMemory;
                    if (!self.expect(',')) break;
                }
            }
            if (!self.expect('}')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            var types: std.ArrayList(?[]const u8) = .empty;
            for (vals.items) |val| {
                types.append(alloc, v.typeNameOf(val)) catch return error.OutOfMemory;
            }
            return self.ctx.makeInstance(0, try alloc.dupe(u8, class_name), names.items, types.items, vals.items);
        }
        if (std.mem.eql(u8, head, "func")) {
            const name = self.readUntil(':');
            if (!self.expect(':')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            const fv = alloc.create(FuncVal) catch return error.OutOfMemory;
            fv.* = .{ .name = try alloc.dupe(u8, name), .display = try alloc.dupe(u8, name) };
            return .{ .function = fv };
        }
        if (std.mem.eql(u8, head, "err")) {
            const line_text = self.readUntil(':');
            if (!self.expect(':')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            const type_name = self.readUntil(':');
            if (!self.expect(':')) return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
            const code_text = self.readUntil2();
            const ei = alloc.create(ErrorInfo) catch return error.OutOfMemory;
            ei.* = .{
                .type_name = try alloc.dupe(u8, type_name),
                .code = try alloc.dupe(u8, code_text),
                .line = std.fmt.parseInt(i64, line_text, 16) catch 0,
            };
            return .{ .error_obj = ei };
        }
        return self.ctx.setFail(0, "RuntimeError", "corrupt REPL state");
    }
};

pub fn readReplState(ctx: *Ctx, text: []const u8) KoError![]ReplVar {
    const alloc = ctx.alloc;
    var vars: std.ArrayList(ReplVar) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |ln| {
        if (ln.len == 0) continue;
        if (!std.mem.startsWith(u8, ln, "VAR ")) continue;
        const rest = ln[4..];
        const sp1 = std.mem.indexOfScalar(u8, rest, ' ') orelse continue;
        const name = rest[0..sp1];
        const rest2 = rest[sp1 + 1 ..];
        const sp2 = std.mem.indexOfScalar(u8, rest2, ' ') orelse continue;
        const dt_text = rest2[0..sp2];
        const value_text = rest2[sp2 + 1 ..];
        var parser = StateParser{ .alloc = alloc, .text = value_text, .ctx = ctx };
        const value = try parser.parseValue();
        try vars.append(alloc, .{
            .name = try alloc.dupe(u8, name),
            .declared_type = if (std.mem.eql(u8, dt_text, "-")) null else try alloc.dupe(u8, dt_text),
            .value = value,
        });
    }
    return vars.toOwnedSlice(alloc) catch return error.OutOfMemory;
}
