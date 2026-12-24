//! KoValue tagged union, memory cells/scopes, containers and the unified
//! value algebra for the .ko language (SPEC Phan III, IV.7, detail TYPE.md).
//! This file is used both by the compiler process (unit tests, REPL state)
//! and embedded verbatim into every generated native program.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const KoError = error{ KoRuntime, OutOfMemory };

/// Failure payload filled by value operations before returning error.KoRuntime.
pub const FailInfo = struct {
    type_name: []const u8 = "RuntimeError",
    code: []const u8 = "",
    line: i64 = 0,
};

pub const ErrorInfo = struct {
    type_name: []const u8,
    code: []const u8,
    line: i64,
};

pub const Cell = struct {
    value: KoValue = .null_val,
    declared_type: ?[]const u8 = null,
    alive: bool = true,
    handle: i64 = 0,
};

pub const DictData = struct {
    keys: std.ArrayList(KoValue) = .empty,
    vals: std.ArrayList(*Cell) = .empty,
    key_tag: ?KoValue.Tag = null,
};

pub const ListData = struct {
    pub const Kind = enum { tuple, list };
    /// Owned element cells (only when view_cells == null).
    elems: std.ArrayList(*Cell) = .empty,
    kind: Kind = .list,
    /// Slice views hold an explicit snapshot of backing cell pointers
    /// (LIST.md sharing); owner is the ultimate owned list.
    view_cells: ?[]*Cell = null,
    owner: ?*ListData = null,
    views: std.ArrayList(*ListData) = .empty,

    pub fn len(self: *const ListData) usize {
        if (self.view_cells) |vc| return vc.len;
        return self.elems.items.len;
    }

    pub fn cellAt(self: *const ListData, idx: usize) *Cell {
        if (self.view_cells) |vc| return vc[idx];
        return self.elems.items[idx];
    }
};

pub const Instance = struct {
    class_name: []const u8,
    id: u64,
    fields: std.StringHashMap(*Cell),
    field_order: std.ArrayList([]const u8) = .empty,
    alive: bool = true,
};

pub const FuncVal = struct {
    /// Dispatch key understood by the generated call dispatcher.
    name: []const u8,
    /// Display name used when printing a function value.
    display: []const u8,
    self_inst: ?*Instance = null,
    /// Lexical scope captured at registration; opaque here because Scope
    /// lives in the runtime layer. Cast back in gen_runtime/codegen.
    closure: ?*anyopaque = null,
};

pub const KoValue = union(enum) {
    null_val,
    none,
    int: i64,
    freal: f64,
    string: []const u8,
    booling: bool,
    byte: u8,
    bytes: []const u8,
    list: *ListData,
    dict: *DictData,
    class: *Instance,
    function: *FuncVal,
    error_obj: *ErrorInfo,

    pub const Tag = enum {
        null_val,
        none,
        int,
        freal,
        string,
        booling,
        byte,
        bytes,
        list,
        dict,
        class,
        function,
        error_obj,
    };

    pub fn tagName(self: KoValue) []const u8 {
        return switch (self) {
            .null_val => "null",
            .none => "none",
            .int => "int",
            .freal => "freal",
            .string => "string",
            .booling => "booling",
            .byte => "byte",
            .bytes => "bytes",
            .list => |l| if (l.kind == .tuple) "tuple" else "list",
            .dict => "dict",
            .class => |inst| inst.class_name,
            .function => "function",
            .error_obj => "error",
        };
    }

    pub fn isNull(self: KoValue) bool {
        return self == .null_val;
    }
};

pub fn typeNameOf(v: KoValue) []const u8 {
    return switch (v) {
        .null_val => "null",
        .none => "none",
        .int => "int",
        .freal => "freal",
        .string => "string",
        .booling => "booling",
        .byte => "byte",
        .bytes => "bytes",
        .list => |l| if (l.kind == .tuple) "tuple" else "list",
        .dict => "dict",
        .class => "class",
        .function => "function",
        .error_obj => "error",
    };
}

fn fail(fail_info: *FailInfo, line: i64, type_name: []const u8, code: []const u8) KoError {
    fail_info.type_name = type_name;
    fail_info.code = code;
    fail_info.line = line;
    return error.KoRuntime;
}

pub fn nextHandle(counter: *u64) i64 {
    counter.* += 1;
    return @intCast(counter.*);
}

pub fn makeCell(alloc: Allocator, handle_counter: *u64, value: KoValue, declared_type: ?[]const u8) KoError!*Cell {
    const cell = alloc.create(Cell) catch return error.OutOfMemory;
    cell.* = .{ .value = value, .declared_type = declared_type, .handle = nextHandle(handle_counter) };
    return cell;
}

/// Deep clone. Lists that are views keep sharing the backing (LIST.md);
/// owned lists clone element cells; instances are fresh identities.
pub fn cloneValue(alloc: Allocator, handle_counter: *u64, v: KoValue) KoError!KoValue {
    return switch (v) {
        .null_val, .none => v,
        .int, .freal, .booling, .byte => v,
        .string => |s| .{ .string = alloc.dupe(u8, s) catch return error.OutOfMemory },
        .bytes => |b| .{ .bytes = alloc.dupe(u8, b) catch return error.OutOfMemory },
        .list => |l| .{ .list = try cloneList(alloc, handle_counter, l) },
        .dict => |d| .{ .dict = try cloneDict(alloc, handle_counter, d) },
        .class => |inst| .{ .class = try cloneInstance(alloc, handle_counter, inst) },
        .function => |f| blk: {
            const nf = alloc.create(FuncVal) catch return error.OutOfMemory;
            nf.* = f.*;
            break :blk KoValue{ .function = nf };
        },
        .error_obj => |e| blk: {
            const ne = alloc.create(ErrorInfo) catch return error.OutOfMemory;
            ne.* = .{
                .type_name = alloc.dupe(u8, e.type_name) catch return error.OutOfMemory,
                .code = alloc.dupe(u8, e.code) catch return error.OutOfMemory,
                .line = e.line,
            };
            break :blk KoValue{ .error_obj = ne };
        },
    };
}

pub fn cloneList(alloc: Allocator, handle_counter: *u64, l: *ListData) KoError!*ListData {
    const out = alloc.create(ListData) catch return error.OutOfMemory;
    out.* = .{ .kind = l.kind };
    if (l.view_cells) |vc| {
        out.view_cells = alloc.dupe(*Cell, vc) catch return error.OutOfMemory;
        out.owner = l.owner;
        if (l.owner) |owner| {
            owner.views.append(alloc, out) catch return error.OutOfMemory;
        }
        return out;
    }
    out.elems = .empty;
    for (l.elems.items) |cell| {
        const cloned = try cloneValue(alloc, handle_counter, cell.value);
        const nc = try makeCell(alloc, handle_counter, cloned, cell.declared_type);
        out.elems.append(alloc, nc) catch return error.OutOfMemory;
    }
    return out;
}

pub fn cloneDict(alloc: Allocator, handle_counter: *u64, d: *DictData) KoError!*DictData {
    const out = alloc.create(DictData) catch return error.OutOfMemory;
    out.* = .{ .key_tag = d.key_tag };
    for (d.keys.items, 0..) |k, i| {
        const nk = try cloneValue(alloc, handle_counter, k);
        const nv = try cloneValue(alloc, handle_counter, d.vals.items[i].value);
        const nc = try makeCell(alloc, handle_counter, nv, d.vals.items[i].declared_type);
        out.keys.append(alloc, nk) catch return error.OutOfMemory;
        out.vals.append(alloc, nc) catch return error.OutOfMemory;
    }
    return out;
}

var fallback_instance_counter: u64 = 1000000;

pub fn cloneInstance(alloc: Allocator, handle_counter: *u64, inst: *Instance) KoError!*Instance {
    fallback_instance_counter += 1;
    const out = alloc.create(Instance) catch return error.OutOfMemory;
    out.* = .{
        .class_name = inst.class_name,
        .id = fallback_instance_counter,
        .fields = std.StringHashMap(*Cell).init(alloc),
        .field_order = .empty,
        .alive = true,
    };
    var it = inst.fields.iterator();
    while (it.next()) |entry| {
        const cloned = try cloneValue(alloc, handle_counter, entry.value_ptr.*.value);
        const nc = try makeCell(alloc, handle_counter, cloned, entry.value_ptr.*.declared_type);
        out.fields.put(entry.key_ptr.*, nc) catch return error.OutOfMemory;
    }
    for (inst.field_order.items) |name| {
        out.field_order.append(alloc, name) catch return error.OutOfMemory;
    }
    return out;
}

pub fn toBool(fail_info: *FailInfo, line: i64, v: KoValue) KoError!bool {
    if (v.isNull() or v == .none) return false;
    return switch (v) {
        .null_val, .none => false,
        .int => |x| x != 0,
        .freal => |x| x != 0.0,
        .string => |s| s.len > 0,
        .booling => |b| b,
        .byte => |b| b != 0,
        .bytes => |b| b.len > 0,
        .list => |l| l.len() > 0,
        .dict => |d| d.vals.items.len > 0,
        .class => true,
        .function, .error_obj => return fail(fail_info, line, "TypeError", "value has no truthiness"),
    };
}

pub fn equalsValues(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!bool {
    if (a.isNull() or b.isNull()) {
        return fail(fail_info, line, "TypeError", "null value cannot be compared");
    }
    if (a == .none or b == .none) return a == .none and b == .none;
    return switch (a) {
        .int => |x| if (b == .int) x == b.int else fail(fail_info, line, "TypeError", "int compared with different type"),
        .freal => |x| if (b == .freal) x == b.freal else fail(fail_info, line, "TypeError", "freal compared with different type"),
        .string => |x| if (b == .string) std.mem.eql(u8, x, b.string) else fail(fail_info, line, "TypeError", "string compared with different type"),
        .booling => |x| if (b == .booling) x == b.booling else fail(fail_info, line, "TypeError", "booling compared with different type"),
        .byte => |x| if (b == .byte) x == b.byte else fail(fail_info, line, "TypeError", "byte compared with different type"),
        .bytes => |x| if (b == .bytes) std.mem.eql(u8, x, b.bytes) else fail(fail_info, line, "TypeError", "bytes compared with different type"),
        .list => |la| blk: {
            const lb = if (b == .list) b.list else return fail(fail_info, line, "TypeError", "list compared with different type");
            if (la.len() != lb.len()) break :blk false;
            for (0..la.len()) |i| {
                const eq = try equalsValues(alloc, handle_counter, fail_info, line, la.cellAt(i).value, lb.cellAt(i).value);
                if (!eq) break :blk false;
            }
            break :blk true;
        },
        .dict => |da| blk: {
            const db = if (b == .dict) b.dict else return fail(fail_info, line, "TypeError", "dict compared with different type");
            if (da.keys.items.len != db.keys.items.len) break :blk false;
            for (da.keys.items, 0..) |k, i| {
                const j = dictFind(db, k) orelse break :blk false;
                const eq = try equalsValues(alloc, handle_counter, fail_info, line, da.vals.items[i].value, db.vals.items[j].value);
                if (!eq) break :blk false;
            }
            break :blk true;
        },
        .class => |ia| if (b == .class) ia.id == b.class.id else fail(fail_info, line, "TypeError", "instance compared with different type"),
        .function => |fa| if (b == .function) blk: {
            const same_self = (fa.self_inst == null and b.function.self_inst == null) or
                (fa.self_inst != null and b.function.self_inst != null and fa.self_inst.?.id == b.function.self_inst.?.id);
            break :blk std.mem.eql(u8, fa.name, b.function.name) and same_self;
        } else fail(fail_info, line, "TypeError", "function compared with different type"),
        .error_obj => |ea| if (b == .error_obj)
            std.mem.eql(u8, ea.type_name, b.error_obj.type_name) and std.mem.eql(u8, ea.code, b.error_obj.code) and ea.line == b.error_obj.line
        else
            fail(fail_info, line, "TypeError", "error compared with different type"),
        .null_val, .none => unreachable,
    };
}

pub fn lessThan(fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!bool {
    if (a.isNull() or b.isNull()) return fail(fail_info, line, "TypeError", "null value cannot be ordered");
    return switch (a) {
        .int => |x| if (b == .int) x < b.int else fail(fail_info, line, "TypeError", "int compared with different type"),
        .freal => |x| if (b == .freal) x < b.freal else fail(fail_info, line, "TypeError", "freal compared with different type"),
        .string => |x| if (b == .string) std.mem.order(u8, x, b.string) == .lt else fail(fail_info, line, "TypeError", "string compared with different type"),
        .byte => |x| if (b == .byte) x < b.byte else fail(fail_info, line, "TypeError", "byte compared with different type"),
        else => fail(fail_info, line, "TypeError", "ordering comparison not supported for this type"),
    };
}

pub fn greaterThan(fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!bool {
    if (a.isNull() or b.isNull()) return fail(fail_info, line, "TypeError", "null value cannot be ordered");
    return switch (a) {
        .int => |x| if (b == .int) x > b.int else fail(fail_info, line, "TypeError", "int compared with different type"),
        .freal => |x| if (b == .freal) x > b.freal else fail(fail_info, line, "TypeError", "freal compared with different type"),
        .string => |x| if (b == .string) std.mem.order(u8, x, b.string) == .gt else fail(fail_info, line, "TypeError", "string compared with different type"),
        .byte => |x| if (b == .byte) x > b.byte else fail(fail_info, line, "TypeError", "byte compared with different type"),
        else => fail(fail_info, line, "TypeError", "ordering comparison not supported for this type"),
    };
}

pub fn lessOrEqual(fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!bool {
    if (a.isNull() or b.isNull()) return fail(fail_info, line, "TypeError", "null value cannot be ordered");
    return switch (a) {
        .int => |x| if (b == .int) x <= b.int else fail(fail_info, line, "TypeError", "int compared with different type"),
        .freal => |x| if (b == .freal) x <= b.freal else fail(fail_info, line, "TypeError", "freal compared with different type"),
        .string => |x| if (b == .string) std.mem.order(u8, x, b.string) != .gt else fail(fail_info, line, "TypeError", "string compared with different type"),
        .byte => |x| if (b == .byte) x <= b.byte else fail(fail_info, line, "TypeError", "byte compared with different type"),
        else => fail(fail_info, line, "TypeError", "ordering comparison not supported for this type"),
    };
}

pub fn greaterOrEqual(fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!bool {
    if (a.isNull() or b.isNull()) return fail(fail_info, line, "TypeError", "null value cannot be ordered");
    return switch (a) {
        .int => |x| if (b == .int) x >= b.int else fail(fail_info, line, "TypeError", "int compared with different type"),
        .freal => |x| if (b == .freal) x >= b.freal else fail(fail_info, line, "TypeError", "freal compared with different type"),
        .string => |x| if (b == .string) std.mem.order(u8, x, b.string) != .lt else fail(fail_info, line, "TypeError", "string compared with different type"),
        .byte => |x| if (b == .byte) x >= b.byte else fail(fail_info, line, "TypeError", "byte compared with different type"),
        else => fail(fail_info, line, "TypeError", "ordering comparison not supported for this type"),
    };
}

fn typeErr(fail_info: *FailInfo, line: i64, code: []const u8) KoError {
    return fail(fail_info, line, "TypeError", code);
}

pub fn addValues(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
    if (a.isNull() or b.isNull()) return typeErr(fail_info, line, "null value in arithmetic");
    return switch (a) {
        .int => |x| blk: {
            const y = if (b == .int) b.int else return typeErr(fail_info, line, "int + non-int");
            const r = @addWithOverflow(x, y);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "integer overflow");
            break :blk KoValue{ .int = r[0] };
        },
        .freal => |x| if (b == .freal) KoValue{ .freal = x + b.freal } else typeErr(fail_info, line, "freal + non-freal"),
        .string => |x| if (b == .string) KoValue{ .string = std.fmt.allocPrint(alloc, "{s}{s}", .{ x, b.string }) catch return error.OutOfMemory } else typeErr(fail_info, line, "string + non-string"),
        .byte => |x| blk: {
            const y = if (b == .byte) b.byte else return typeErr(fail_info, line, "byte + non-byte");
            const r = @addWithOverflow(x, y);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "byte overflow");
            break :blk KoValue{ .byte = r[0] };
        },
        .bytes => |x| if (b == .bytes) blk: {
            const out = alloc.alloc(u8, x.len + b.bytes.len) catch return error.OutOfMemory;
            @memcpy(out[0..x.len], x);
            @memcpy(out[x.len..], b.bytes);
            break :blk KoValue{ .bytes = out };
        } else typeErr(fail_info, line, "bytes + non-bytes"),
        .list => |la| blk: {
            const lb = if (b == .list) b.list else return typeErr(fail_info, line, "list + non-list");
            const out = alloc.create(ListData) catch return error.OutOfMemory;
            out.* = .{ .kind = .list };
            for (0..la.len()) |i| {
                const cv = try cloneValue(alloc, handle_counter, la.cellAt(i).value);
                const nc = try makeCell(alloc, handle_counter, cv, typeNameOf(la.cellAt(i).value));
                out.elems.append(alloc, nc) catch return error.OutOfMemory;
            }
            for (0..lb.len()) |i| {
                const cv = try cloneValue(alloc, handle_counter, lb.cellAt(i).value);
                const nc = try makeCell(alloc, handle_counter, cv, typeNameOf(lb.cellAt(i).value));
                out.elems.append(alloc, nc) catch return error.OutOfMemory;
            }
            break :blk KoValue{ .list = out };
        },
        else => typeErr(fail_info, line, "addition not supported for this type"),
    };
}

pub fn subValues(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
    _ = alloc;
    _ = handle_counter;
    if (a.isNull() or b.isNull()) return typeErr(fail_info, line, "null value in arithmetic");
    return switch (a) {
        .int => |x| blk: {
            const y = if (b == .int) b.int else return typeErr(fail_info, line, "int - non-int");
            const r = @subWithOverflow(x, y);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "integer overflow");
            break :blk KoValue{ .int = r[0] };
        },
        .freal => |x| if (b == .freal) KoValue{ .freal = x - b.freal } else typeErr(fail_info, line, "freal - non-freal"),
        .byte => |x| blk: {
            const y = if (b == .byte) b.byte else return typeErr(fail_info, line, "byte - non-byte");
            const r = @subWithOverflow(x, y);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "byte overflow");
            break :blk KoValue{ .byte = r[0] };
        },
        else => typeErr(fail_info, line, "subtraction not supported for this type"),
    };
}

pub fn mulValues(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
    _ = alloc;
    _ = handle_counter;
    if (a.isNull() or b.isNull()) return typeErr(fail_info, line, "null value in arithmetic");
    return switch (a) {
        .int => |x| blk: {
            const y = if (b == .int) b.int else return typeErr(fail_info, line, "int * non-int");
            const r = @mulWithOverflow(x, y);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "integer overflow");
            break :blk KoValue{ .int = r[0] };
        },
        .freal => |x| if (b == .freal) KoValue{ .freal = x * b.freal } else typeErr(fail_info, line, "freal * non-freal"),
        .byte => |x| blk: {
            const y = if (b == .byte) b.byte else return typeErr(fail_info, line, "byte * non-byte");
            const r = @mulWithOverflow(x, y);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "byte overflow");
            break :blk KoValue{ .byte = r[0] };
        },
        else => typeErr(fail_info, line, "multiplication not supported for this type"),
    };
}

pub fn divValues(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
    _ = alloc;
    _ = handle_counter;
    if (a.isNull() or b.isNull()) return typeErr(fail_info, line, "null value in arithmetic");
    return switch (a) {
        .int => |x| blk: {
            const y = if (b == .int) b.int else return typeErr(fail_info, line, "int / non-int");
            if (y == 0) return fail(fail_info, line, "DivideByZeroError", "division by zero");
            if (x == std.math.minInt(i64) and y == -1) return fail(fail_info, line, "OverflowError", "integer overflow");
            break :blk KoValue{ .int = @divTrunc(x, y) };
        },
        .freal => |x| if (b == .freal) KoValue{ .freal = x / b.freal } else typeErr(fail_info, line, "freal / non-freal"),
        .byte => |x| blk: {
            const y = if (b == .byte) b.byte else return typeErr(fail_info, line, "byte / non-byte");
            if (y == 0) return fail(fail_info, line, "DivideByZeroError", "division by zero");
            break :blk KoValue{ .byte = @divTrunc(x, y) };
        },
        else => typeErr(fail_info, line, "division not supported for this type"),
    };
}

pub fn remValues(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, a: KoValue, b: KoValue) KoError!KoValue {
    _ = alloc;
    _ = handle_counter;
    if (a.isNull() or b.isNull()) return typeErr(fail_info, line, "null value in arithmetic");
    return switch (a) {
        .int => |x| blk: {
            const y = if (b == .int) b.int else return typeErr(fail_info, line, "int % non-int");
            if (y == 0) return fail(fail_info, line, "DivideByZeroError", "division by zero");
            if (x == std.math.minInt(i64) and y == -1) break :blk KoValue{ .int = 0 };
            break :blk KoValue{ .int = @rem(x, y) };
        },
        .byte => |x| blk: {
            const y = if (b == .byte) b.byte else return typeErr(fail_info, line, "byte % non-byte");
            if (y == 0) return fail(fail_info, line, "DivideByZeroError", "division by zero");
            break :blk KoValue{ .byte = @rem(x, y) };
        },
        else => typeErr(fail_info, line, "remainder not supported for this type"),
    };
}

pub fn negValue(fail_info: *FailInfo, line: i64, a: KoValue) KoError!KoValue {
    if (a.isNull()) return typeErr(fail_info, line, "null value in arithmetic");
    return switch (a) {
        .int => |x| blk: {
            const r = @subWithOverflow(@as(i64, 0), x);
            if (r[1] != 0) return fail(fail_info, line, "OverflowError", "integer overflow");
            break :blk KoValue{ .int = r[0] };
        },
        .freal => |x| KoValue{ .freal = -x },
        else => typeErr(fail_info, line, "negation not supported for this type"),
    };
}

/// Explicit conversion used by typed declarations. Target is a primitive
/// type name, a class name, or a generic type parameter (skip when flagged).
pub fn convertValue(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, v: KoValue, target: []const u8, is_generic_param: bool) KoError!KoValue {
    if (is_generic_param) return v;
    if (v.isNull()) return typeErr(fail_info, line, "null value cannot be converted");
    if (std.mem.eql(u8, target, "int")) {
        return switch (v) {
            .int => v,
            .byte => |b| KoValue{ .int = b },
            .freal => |x| blk: {
                if (std.math.isNan(x) or std.math.isInf(x)) return typeErr(fail_info, line, "freal to int conversion of non-finite value");
                if (x > @as(f64, @floatFromInt(std.math.maxInt(i64))) or x < @as(f64, @floatFromInt(std.math.minInt(i64))))
                    return fail(fail_info, line, "OverflowError", "freal to int overflow");
                break :blk KoValue{ .int = @intFromFloat(x) };
            },
            else => typeErr(fail_info, line, "cannot convert value to int"),
        };
    }
    if (std.mem.eql(u8, target, "freal")) {
        return switch (v) {
            .freal => v,
            .int => |x| KoValue{ .freal = @floatFromInt(x) },
            else => typeErr(fail_info, line, "cannot convert value to freal"),
        };
    }
    if (std.mem.eql(u8, target, "string")) {
        if (v == .string) return v;
        return typeErr(fail_info, line, "cannot convert value to string");
    }
    if (std.mem.eql(u8, target, "booling")) {
        if (v == .booling) return v;
        return typeErr(fail_info, line, "cannot convert value to booling");
    }
    if (std.mem.eql(u8, target, "byte")) {
        return switch (v) {
            .byte => v,
            .int => |x| blk: {
                if (x < 0 or x > 255) return fail(fail_info, line, "OverflowError", "int to byte overflow");
                break :blk KoValue{ .byte = @intCast(x) };
            },
            .string => |s| blk: {
                if (s.len != 1) return typeErr(fail_info, line, "byte(string) requires a single character");
                break :blk KoValue{ .byte = s[0] };
            },
            else => typeErr(fail_info, line, "cannot convert value to byte"),
        };
    }
    if (std.mem.eql(u8, target, "bytes")) {
        return switch (v) {
            .bytes => try cloneValue(alloc, handle_counter, v),
            .string => |s| KoValue{ .bytes = alloc.dupe(u8, s) catch return error.OutOfMemory },
            .int => |n| blk: {
                if (n < 0) return fail(fail_info, line, "RangeError", "bytes size is negative");
                const buf = alloc.alloc(u8, @intCast(n)) catch return error.OutOfMemory;
                @memset(buf, 0);
                break :blk KoValue{ .bytes = buf };
            },
            .list => |l| blk: {
                var out: std.ArrayList(u8) = .empty;
                for (0..l.len()) |i| {
                    const el = l.cellAt(i).value;
                    switch (el) {
                        .byte => |bb| out.append(alloc, bb) catch return error.OutOfMemory,
                        .bytes => |bb| out.appendSlice(alloc, bb) catch return error.OutOfMemory,
                        .int => |iv| {
                            if (iv < 0 or iv > 255) return fail(fail_info, line, "OverflowError", "bytes(list) element out of range");
                            out.append(alloc, @intCast(iv)) catch return error.OutOfMemory;
                        },
                        else => return typeErr(fail_info, line, "bytes(list) element is not a byte"),
                    }
                }
                break :blk KoValue{ .bytes = out.toOwnedSlice(alloc) catch return error.OutOfMemory };
            },
            else => typeErr(fail_info, line, "cannot convert value to bytes"),
        };
    }
    if (std.mem.eql(u8, target, "tuple") or std.mem.eql(u8, target, "list")) {
        if (v == .list) return v;
        return typeErr(fail_info, line, "cannot convert value to list");
    }
    if (std.mem.eql(u8, target, "dict")) {
        if (v == .dict) return v;
        return typeErr(fail_info, line, "cannot convert value to dict");
    }
    // Otherwise target is a class name (typed parameters/declarations).
    if (v == .class and std.mem.eql(u8, v.class.class_name, target)) return v;
    return typeErr(fail_info, line, "value type does not match declared type");
}

pub fn dictKeyEquals(a: KoValue, b: KoValue) bool {
    return switch (a) {
        .int => b == .int and a.int == b.int,
        .string => b == .string and std.mem.eql(u8, a.string, b.string),
        else => false,
    };
}

pub fn dictFind(d: *DictData, key: KoValue) ?usize {
    for (d.keys.items, 0..) |k, i| {
        if (dictKeyEquals(k, key)) return i;
    }
    return null;
}

pub fn dictKeyTypeOk(fail_info: *FailInfo, line: i64, d: *DictData, key: KoValue) KoError!void {
    switch (key) {
        .int, .string => {},
        else => return typeErr(fail_info, line, "dict key must be int or string"),
    }
    if (d.key_tag) |kt| {
        const key_tag: KoValue.Tag = if (key == .int) .int else .string;
        if (kt != key_tag) return typeErr(fail_info, line, "dict key type does not match dict key type");
    }
}

/// Read access base{key} / base<index> returning a clone.
pub fn indexRead(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, base: KoValue, key: KoValue) KoError!KoValue {
    if (base.isNull()) return typeErr(fail_info, line, "index access on null value");
    if (key.isNull()) return typeErr(fail_info, line, "null index");
    return switch (base) {
        .list => |l| blk: {
            const idx = if (key == .int) key.int else return typeErr(fail_info, line, "list index must be int");
            if (idx < 0 or idx >= @as(i64, @intCast(l.len()))) return fail(fail_info, line, "IndexError", "list index out of range");
            break :blk try cloneValue(alloc, handle_counter, l.cellAt(@intCast(idx)).value);
        },
        .string => |s| blk: {
            const idx = if (key == .int) key.int else return typeErr(fail_info, line, "string index must be int");
            if (idx < 0 or idx >= @as(i64, @intCast(s.len))) return fail(fail_info, line, "IndexError", "string index out of range");
            const uidx: usize = @intCast(idx);
            break :blk KoValue{ .string = try alloc.dupe(u8, s[uidx .. uidx + 1]) };
        },
        .bytes => |bb| blk: {
            const idx = if (key == .int) key.int else return typeErr(fail_info, line, "bytes index must be int");
            if (idx < 0 or idx >= @as(i64, @intCast(bb.len))) return fail(fail_info, line, "IndexError", "bytes index out of range");
            break :blk KoValue{ .byte = bb[@intCast(idx)] };
        },
        .dict => |d| blk: {
            try dictKeyTypeOk(fail_info, line, d, key);
            const pos = dictFind(d, key) orelse return fail(fail_info, line, "KeyError", "dict key not found");
            break :blk try cloneValue(alloc, handle_counter, d.vals.items[pos].value);
        },
        .error_obj => |e| blk: {
            const ks = if (key == .string) key.string else return typeErr(fail_info, line, "error index must be string");
            if (std.mem.eql(u8, ks, "type")) break :blk KoValue{ .string = try alloc.dupe(u8, e.type_name) };
            if (std.mem.eql(u8, ks, "code")) break :blk KoValue{ .string = try alloc.dupe(u8, e.code) };
            if (std.mem.eql(u8, ks, "line")) break :blk KoValue{ .int = e.line };
            return fail(fail_info, line, "KeyError", "error object has no such field");
        },
        else => typeErr(fail_info, line, "index access not supported for this type"),
    };
}

/// Slice creation base<start:end:step> sharing the base backing (LIST.md).
pub fn makeSlice(alloc: Allocator, fail_info: *FailInfo, line: i64, base: KoValue, start: ?i64, end: ?i64, step: ?i64) KoError!KoValue {
    if (base.isNull()) return typeErr(fail_info, line, "slice of null value");
    const l = if (base == .list) base.list else return typeErr(fail_info, line, "slice requires a list");
    const len_i: i64 = @intCast(l.len());
    const st: i64 = start orelse 0;
    const en: i64 = end orelse len_i;
    const sp: i64 = step orelse 1;
    if (sp < 1) return fail(fail_info, line, "RangeError", "slice step must be at least 1");
    if (st < 0 or en < st or en > len_i) return fail(fail_info, line, "IndexError", "slice bounds out of range");
    const view = alloc.create(ListData) catch return error.OutOfMemory;
    var cells: std.ArrayList(*Cell) = .empty;
    var pos_i: i64 = st;
    while (pos_i < en) : (pos_i += sp) {
        cells.append(alloc, l.cellAt(@intCast(pos_i))) catch return error.OutOfMemory;
    }
    const owner: *ListData = if (l.view_cells != null) (l.owner orelse l) else l;
    view.* = .{
        .kind = l.kind,
        .view_cells = cells.toOwnedSlice(alloc) catch return error.OutOfMemory,
        .owner = owner,
    };
    owner.views.append(alloc, view) catch return error.OutOfMemory;
    return .{ .list = view };
}

pub fn makeList(alloc: Allocator, handle_counter: *u64, kind: ListData.Kind, elems: []const KoValue) KoError!KoValue {
    const data = alloc.create(ListData) catch return error.OutOfMemory;
    data.* = .{ .kind = kind };
    for (elems) |el| {
        const cv = try cloneValue(alloc, handle_counter, el);
        const cell = try makeCell(alloc, handle_counter, cv, typeNameOf(el));
        data.elems.append(alloc, cell) catch return error.OutOfMemory;
    }
    return .{ .list = data };
}

pub fn makeDict(alloc: Allocator, handle_counter: *u64, fail_info: *FailInfo, line: i64, keys: []const KoValue, vals: []const KoValue) KoError!KoValue {
    const data = alloc.create(DictData) catch return error.OutOfMemory;
    data.* = .{};
    for (keys, vals) |k, v| {
        try dictKeyTypeOk(fail_info, line, data, k);
        if (data.key_tag == null) data.key_tag = if (k == .int) .int else .string;
        const ck = try cloneValue(alloc, handle_counter, k);
        const cv = try cloneValue(alloc, handle_counter, v);
        if (dictFind(data, k)) |pos| {
            data.vals.items[pos].value = cv;
        } else {
            const cell = try makeCell(alloc, handle_counter, cv, typeNameOf(v));
            data.keys.append(alloc, ck) catch return error.OutOfMemory;
            data.vals.append(alloc, cell) catch return error.OutOfMemory;
        }
    }
    return .{ .dict = data };
}

/// Length used by the len system tag.
pub fn lenOf(fail_info: *FailInfo, line: i64, v: KoValue) KoError!i64 {
    if (v.isNull()) return typeErr(fail_info, line, "len of null value");
    return switch (v) {
        .string => |s| @intCast(s.len),
        .bytes => |b| @intCast(b.len),
        .list => |l| @intCast(l.len()),
        .dict => |d| @intCast(d.vals.items.len),
        else => typeErr(fail_info, line, "len not supported for this type"),
    };
}
