//! End-to-end tests: compile .ko programs with the real ko binary
//! (which links a native executable) and run them, comparing exact
//! stdout and exit codes.
const std = @import("std");
const builtin = @import("builtin");
const src = @import("src");

var case_counter: usize = 0;

const RunResult = struct {
    exit_code: u8,
    stdout: []u8,
    stderr: []u8,
};

fn koExe() []const u8 {
    return if (builtin.os.tag == .windows) "zig-out/bin/ko.exe" else "zig-out/bin/ko";
}

fn writeTempFile(io: std.Io, alloc: std.mem.Allocator, path: []const u8, content: []const u8) !void {
    var file = try std.Io.Dir.cwd().createFile(io, path, .{ .truncate = true });
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var w = file.writer(io, &buf);
    try w.interface.writeAll(content);
    try w.interface.flush();
    _ = alloc;
}

fn runKoEnv(io: std.Io, alloc: std.mem.Allocator, name: []const u8, source: []const u8, stdin_data: ?[]const u8, extra_env: ?[]const [2][]const u8) !RunResult {
    case_counter += 1;
    const id = case_counter;
    try std.Io.Dir.cwd().createDirPath(io, ".ko_cache/test_runs");
    const base = try std.fmt.allocPrint(alloc, ".ko_cache/test_runs/{s}_{d}", .{ name, id });
    const src_path = try std.fmt.allocPrint(alloc, "{s}.ko", .{base});
    const out_path = try std.fmt.allocPrint(alloc, "{s}.out", .{base});
    const err_path = try std.fmt.allocPrint(alloc, "{s}.err", .{base});
    const in_path = try std.fmt.allocPrint(alloc, "{s}.in", .{base});
    try writeTempFile(io, alloc, src_path, source);
    if (stdin_data) |sd| try writeTempFile(io, alloc, in_path, sd);

    var env_map = try src.env.globalMap(alloc, std.testing.io);
    defer env_map.deinit();
    if (extra_env) |kv| {
        for (kv) |pair| env_map.put(pair[0], pair[1]) catch {};
    }

    var out_file = try std.Io.Dir.cwd().createFile(io, out_path, .{ .truncate = true });
    defer out_file.close(io);
    var err_file = try std.Io.Dir.cwd().createFile(io, err_path, .{ .truncate = true });
    defer err_file.close(io);
    var in_file: ?std.Io.File = null;
    if (stdin_data != null) {
        in_file = try std.Io.Dir.cwd().openFile(io, in_path, .{});
    }
    defer if (in_file) |f| f.close(io);

    var child = try std.process.spawn(io, .{
        .argv = &.{ koExe(), "run", src_path },
        .environ_map = &env_map,
        .stdin = if (in_file) |f| .{ .file = f } else .ignore,
        .stdout = .{ .file = out_file },
        .stderr = .{ .file = err_file },
    });
    const term = try child.wait(io);
    const exit_code: u8 = switch (term) {
        .exited => |c| c,
        else => 3,
    };
    const stdout_data = std.Io.Dir.cwd().readFileAlloc(io, out_path, alloc, .limited(4 * 1024 * 1024)) catch return error.OutOfMemory;
    const stderr_data = std.Io.Dir.cwd().readFileAlloc(io, err_path, alloc, .limited(4 * 1024 * 1024)) catch return error.OutOfMemory;
    return .{ .exit_code = exit_code, .stdout = stdout_data, .stderr = stderr_data };
}

fn runKo(io: std.Io, alloc: std.mem.Allocator, name: []const u8, source: []const u8, stdin_data: ?[]const u8) !RunResult {
    return runKoEnv(io, alloc, name, source, stdin_data, null);
}

fn expectCaseEnv(name: []const u8, source: []const u8, stdin_data: ?[]const u8, extra_env: ?[]const [2][]const u8, expected_exit: u8, expected_stdout: []const u8, stderr_contains: ?[]const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    // The x86_64 KO-ABI emitter only runs on x86_64 hosts; on other
    // arches (e.g. the ARM CI job) skip those variants instead of
    // feeding x86 assembly to the host assembler.
    if (builtin.cpu.arch != .x86_64) {
        if (extra_env) |kv| {
            for (kv) |pair| {
                if (std.mem.eql(u8, pair[0], "KO_BACKEND") and std.mem.eql(u8, pair[1], "koabi")) return;
            }
        }
    }
    const res = try runKoEnv(std.testing.io, alloc, name, source, stdin_data, extra_env);
    if (res.exit_code != expected_exit) {
        std.debug.print("\n[ko-diag {s}] exit={d} expected={d}\n--- stdout ---\n{s}\n--- stderr ---\n{s}\n--- end ---\n", .{ name, res.exit_code, expected_exit, res.stdout, res.stderr });
    }
    try std.testing.expectEqual(expected_exit, res.exit_code);
    try std.testing.expectEqualStrings(expected_stdout, res.stdout);
    if (stderr_contains) |needle| {
        try std.testing.expect(std.mem.indexOf(u8, res.stderr, needle) != null);
    }
}

fn expectCase(name: []const u8, source: []const u8, stdin_data: ?[]const u8, expected_exit: u8, expected_stdout: []const u8, stderr_contains: ?[]const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const res = try runKo(std.testing.io, alloc, name, source, stdin_data);
    if (res.exit_code != expected_exit) {
        std.debug.print("\n[ko-diag {s}] exit={d} expected={d}\n--- stdout ---\n{s}\n--- stderr ---\n{s}\n--- end ---\n", .{ name, res.exit_code, expected_exit, res.stdout, res.stderr });
    }
    try std.testing.expectEqual(expected_exit, res.exit_code);
    try std.testing.expectEqualStrings(expected_stdout, res.stdout);
    if (stderr_contains) |needle| {
        try std.testing.expect(std.mem.indexOf(u8, res.stderr, needle) != null);
    }
}

test "hello world" {
    try expectCase("hello", "[ <printf>^(\"Hello World\\n\") ]\n", null, 0, "Hello World\n", null);
}

test "arithmetic interpolation and for loop" {
    const source =
        "[\n" ++
        " int(10)~x\n" ++
        " int(20)~y\n" ++
        " int(x + y * 2)~z\n" ++
        " <printf>^(\"z={z}\\n\")\n" ++
        " <for>(~i=1&=3) [ <printf>^(\"i={i} \") ]\n" ++
        " <printf>^(\"\\n\")\n" ++
        "]\n";
    try expectCase("arith", source, null, 0, "z=50\ni=1 i=2 i=3 \n", null);
}

test "function catch divide by zero" {
    const source =
        "safe_divide(int~a, int~b) [\n" ++
        " int(a / b)~r\n" ++
        " <return>(r)\n" ++
        " <catch>(`DivideByZeroError`) [ <printf>^(\"div0\\n\") <return>(0) ]\n" ++
        "]\n" ++
        "[\n" ++
        " int(~safe_divide(100, 0))~v\n" ++
        " <printf>^(\"v={v}\\n\")\n" ++
        " int(~safe_divide(100, 4))~w\n" ++
        " <printf>^(\"w={w}\\n\")\n" ++
        "]\n";
    try expectCase("funccatch", source, null, 0, "div0\nv=0\nw=25\n", null);
}

test "class method snapshot semantics" {
    const source =
        "Monster !class [\n" ++
        "    @private [\n" ++
        "        string(\"Dragon\")~name\n" ++
        "        int(100)~hp\n" ++
        "        take_damage(int~dmg) [\n" ++
        "            <now>(hp - dmg)>hp\n" ++
        "            <return>(hp)\n" ++
        "        ]\n" ++
        "    ]\n" ++
        "]\n" ++
        "[\n" ++
        "    ~Monster~m1\n" ++
        "    int($m1~take_damage(15))~r1\n" ++
        "    <printf>^(\"{m1} hp={r1} field={$m1~hp}\\n\")\n" ++
        "]\n";
    try expectCase("class", source, null, 0, "<Monster instance> hp=85 field=100\n", null);
}

test "while loop" {
    const source =
        "[\n" ++
        " int(10)~hp\n" ++
        " @loop(hp > 0) {\n" ++
        " <for.f.while>@also [\n" ++
        "   <printf>^(\"{hp} \")\n" ++
        "   <now>(hp - 3)>hp\n" ++
        " ]\n" ++
        " }\n" ++
        " <printf>^(\"\\n\")\n" ++
        "]\n";
    try expectCase("while", source, null, 0, "10 7 4 1 \n", null);
}

test "list index slice sharing and dict" {
    const source =
        "[\n" ++
        " ('a', 'b', 'c')~letters\n" ++
        " <printf>^(\"{letters<0>} {letters<2>}\\n\")\n" ++
        " (1, 2, 3, 4, 5, 6)~n\n" ++
        " int(n<0:3>)~sub\n" ++
        " <printf>^(\"sub={sub}\\n\")\n" ++
        " <now>(99)>sub<0>\n" ++
        " <printf>^(\"n={n}\\n\")\n" ++
        " (1{'a'}, 2{'b'})~dic\n" ++
        " <printf>^(\"{dic{1}} {dic{2}}\\n\")\n" ++
        "]\n";
    try expectCase("index", source, null, 0, "a c\nsub=(1, 2, 3)\nn=(99, 2, 3, 4, 5, 6)\na b\n", null);
}

test "input forms and EOF catch" {
    const source1 =
        "[\n" ++
        " <input>(\"Name: \")&=string(\"\")~name\n" ++
        " <input>(\"Age: \")&=int(0)~age\n" ++
        " <printf>^(\"Hello {name}, age {age}\\n\")\n" ++
        "]\n";
    try expectCase("input", source1, "Phong\n42\n", 0, "Name: Age: Hello Phong, age 42\n", null);
    const source2 =
        "[\n" ++
        " <input>(\"Name: \")&=string(\"\")~name\n" ++
        " <printf>^(\"Hello {name}\\n\")\n" ++
        " <catch>(`EndOfInput`) [ <printf>^(\"eof caught\\n\") ]\n" ++
        "]\n";
    try expectCase("inputeof", source2, null, 0, "Name: eof caught\n", null);
}

test "print specs encode memory enone and type" {
    const source =
        "[\n" ++
        " <print>string^(\"Hello\")f\"n\"\n" ++
        " int(42)~n\n" ++
        " freal(3.14159)~pi\n" ++
        " <printf>^(\"n={n:05d} pi={pi:.2f} hex={n:X}\\n\")\n" ++
        " bytes(<encode(`UTF-8`)>^(\"OK\"))~payload\n" ++
        " int(<len>^(payload))~plen\n" ++
        " <printf>^(\"bytes={payload:x} len={plen}\\n\")\n" ++
        " int(7)~m\n" ++
        " int(<memory>^m)~a1\n" ++
        " <now>(8)>m\n" ++
        " int(<memory>^m)~a2\n" ++
        " <if>(a1 == a2) [ <printf>^(\"same addr\\n\") ]\n" ++
        " ()~opt\n" ++
        " <enone>^(opt)\n" ++
        " <printf>^(\"opt={opt}\\n\")\n" ++
        " type(123)~t\n" ++
        " <printf>^(\"t={t}\\n\")\n" ++
        "]\n";
    try expectCase("misc", source, null, 0, "Hello\nn=00042 pi=3.14 hex=2A\nbytes=4f4b len=2\nsame addr\nopt=none\nint\nt=int\n", null);
}

test "generics inference and conflict" {
    const ok_source =
        "@girc(T)\n" ++
        "identity(T~value) [ <return>(value) ]\n" ++
        "[ int(~identity(100))~number string(~identity(\"Phong\"))~name <printf>^(\"n={number} s={name}\\n\") ]\n";
    try expectCase("genok", ok_source, null, 0, "n=100 s=Phong\n", null);
    const bad_source =
        "@girc(T)\n" ++
        "either(T~a, T~b) [ <return>(a) ]\n" ++
        "[ int(~either(1, \"x\"))~bad ]\n";
    try expectCase("genbad", bad_source, null, 2, "", "generic inference conflict");
}

test "priority ordering" {
    const source = "[ {1}<printf>^(\"second\\n\") {0}<printf>^(\"first\\n\") <printf>^(\"third\\n\") ]\n";
    try expectCase("prio", source, null, 0, "first\nthird\nsecond\n", null);
}

test "random module range check" {
    const source =
        "@import($Random)~random\n" ++
        "[ int(<$random>(1, 100))~r <if>(r >= 1 && r <= 100) [ <printf>^(\"rand ok\\n\") ] ]\n";
    try expectCase("rand", source, null, 0, "rand ok\n", null);
}

test "ref params koabi and transpile" {
    const source =
        "inc($x) [\n" ++
        " <now>(x + 1)>x\n" ++
        " <return>(x)\n" ++
        "]\n" ++
        "swap2($a, $b) [\n" ++
        " int(a)~t\n" ++
        " <now>(b)>a\n" ++
        " <now>(t)>b\n" ++
        " <return>(a)\n" ++
        "]\n" ++
        "set_str($s) [\n" ++
        " <now>(\"changed\")>s\n" ++
        " <return>(s)\n" ++
        "]\n" ++
        "bump($f) [\n" ++
        " <now>(f + 0.5)>f\n" ++
        " <return>(f)\n" ++
        "]\n" ++
        "[\n" ++
        " int(10)~n\n" ++
        " int(~inc(n))~r\n" ++
        " <printf>^(\"n={n} r={r}\\n\")\n" ++
        " int(1)~a\n" ++
        " int(2)~b\n" ++
        " int(~swap2(a, b))~sw\n" ++
        " <printf>^(\"a={a} b={b} sw={sw}\\n\")\n" ++
        " string(\"orig\")~s\n" ++
        " string(~set_str(s))~sr\n" ++
        " <printf>^(\"s={s} sr={sr}\\n\")\n" ++
        " freal(1.5)~f\n" ++
        " freal(~bump(f))~fr\n" ++
        " <printf>^(\"f={f} fr={fr}\\n\")\n" ++
        "]\n";
    const expected = "n=11 r=11\na=2 b=1 sw=2\ns=changed sr=changed\nf=2 fr=2\n";
    try expectCase("refparams", source, null, 0, expected, null);
    try expectCaseEnv("refparams_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
}

test "dicts koabi and transpile" {
    const source =
        "[\n" ++
        " (1{\"a\"}, 2{\"b\"})~dic\n" ++
        " <printf>^(\"dic={dic}\\n\")\n" ++
        " string(dic{1})~first\n" ++
        " <printf>^(\"first={first} seg={dic{2}}\\n\")\n" ++
        " <now>(\"z\")>dic{2}\n" ++
        " <printf>^(\"dic={dic}\\n\")\n" ++
        " <now>(\"new\")>dic{9}\n" ++
        " <printf>^(\"dic={dic}\\n\")\n" ++
        " int(<len>^(dic))~n\n" ++
        " <printf>^(\"n={n}\\n\")\n" ++
        " (\"k1\"{10}, \"k2\"{20})~sd\n" ++
        " <printf>^(\"sd={sd}\\n\")\n" ++
        " int(sd{\"k2\"})~v2\n" ++
        " <printf>^(\"v2={v2}\\n\")\n" ++
        " (1{\"a\"}, 1{\"dup\"})~dd\n" ++
        " <printf>^(\"dd={dd}\\n\")\n" ++
        " booling(dic == dic)~eqd1\n" ++
        " <printf>^(\"eqd1={eqd1}\\n\")\n" ++
        " booling(dic == dd)~eqd2\n" ++
        " <printf>^(\"eqd2={eqd2}\\n\")\n" ++
        " booling(sd == sd)~eqd3\n" ++
        " <printf>^(\"eqd3={eqd3}\\n\")\n" ++
        "]\n";
    const expected = "dic={1: \"a\", 2: \"b\"}\nfirst=a seg=b\ndic={1: \"a\", 2: \"z\"}\ndic={1: \"a\", 2: \"z\", 9: \"new\"}\nn=3\nsd={\"k1\": 10, \"k2\": 20}\nv2=20\ndd={1: \"dup\"}\neqd1=True\neqd2=False\neqd3=True\n";
    try expectCase("dicts", source, null, 0, expected, null);
    try expectCaseEnv("dicts_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
    const missing =
        "[\n" ++
        " (1{\"a\"})~d\n" ++
        " int(d{9})~x\n" ++
        "]\n";
    try expectCase("dictmissing", missing, null, 3, "", "KeyError: dict key not found at line 3");
    try expectCaseEnv("dictmissing_koabi", missing, null, &.{ .{ "KO_BACKEND", "koabi" } }, 3, "", "KeyError: dict key not found at line 3");
}

test "list concat koabi and transpile" {
    const source =
        "[\n" ++
        " (1, 2) + (3, 4)~merged\n" ++
        " <printf>^(\"merged={merged}\\n\")\n" ++
        " (1, 2)~a\n" ++
        " <now>(a + (5,))>a\n" ++
        " <printf>^(\"a={a}\\n\")\n" ++
        " booling(a == (1, 2, 5))~eq3\n" ++
        " <printf>^(\"eq3={eq3}\\n\")\n" ++
        " booling(a == (1, 2))~eq4\n" ++
        " <printf>^(\"eq4={eq4}\\n\")\n" ++
        " (10, 20, 30)~src\n" ++
        " <now>(src<1:3> + src<0:1>)>a\n" ++
        " <printf>^(\"a={a} src={src}\\n\")\n" ++
        " (\"x\", \"y\")~s\n" ++
        " (\"z\",)~one\n" ++
        " (\"q\", \"w\")~dummy\n" ++
        " <now>(s + one)>dummy\n" ++
        " <printf>^(\"dummy={dummy} s={s}\\n\")\n" ++
        "]\n";
    const expected = "merged=(1, 2, 3, 4)\na=(1, 2, 5)\neq3=True\neq4=False\na=(20, 30, 10) src=(10, 20, 30)\ndummy=(\"x\", \"y\", \"z\") s=(\"x\", \"y\")\n";
    try expectCase("concat", source, null, 0, expected, null);
    try expectCaseEnv("concat_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
}

test "typed lists and slices koabi and transpile" {
    const source =
        "[\n" ++
        " (1.5, 2.0, -0.5)~fs\n" ++
        " <printf>^(\"fs={fs}\\n\")\n" ++
        " (\\True\\, \\False\\)~bs\n" ++
        " <printf>^(\"bs={bs}\\n\")\n" ++
        " (\"a\", \"hi there\")~ss\n" ++
        " <printf>^(\"ss={ss}\\n\")\n" ++
        " string(ss<1>)~second\n" ++
        " <printf>^(\"second={second} seg={ss<0>}\\n\")\n" ++
        " (\"AB\", \"C\")~bb\n" ++
        " <printf>^(\"bb={bb}\\n\")\n" ++
        " bytes(bb<0>)~b0\n" ++
        " <printf>^(\"b0={b0}\\n\")\n" ++
        " freal(fs<0> + fs<2>)~f0\n" ++
        " <printf>^(\"f0={f0}\\n\")\n" ++
        " booling(bs<1>)~bb1\n" ++
        " <printf>^(\"bb1={bb1}\\n\")\n" ++
        " <now>(\"zz\")>ss<0>\n" ++
        " <printf>^(\"ss={ss}\\n\")\n" ++
        "]\n";
    const expected = "fs=(1.5, 2, -0.5)\nbs=(True, False)\nss=(\"a\", \"hi there\")\nsecond=hi there seg=a\nbb=(\"AB\", \"C\")\nb0=4142\nf0=1\nbb1=False\nss=(\"zz\", \"hi there\")\n";
    try expectCase("typedlists", source, null, 0, expected, null);
    try expectCaseEnv("typedlists_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
    const slice_source =
        "[\n" ++
        " (10, 20, 30, 40, 50)~n\n" ++
        " int(n<1:4>)~sub\n" ++
        " <printf>^(\"sub={sub} n={n}\\n\")\n" ++
        " <now>(99)>sub<0>\n" ++
        " <printf>^(\"sub={sub} n={n}\\n\")\n" ++
        " int(n<3:>)~tail\n" ++
        " <printf>^(\"tail={tail}\\n\")\n" ++
        " int(n<::2>)~ev\n" ++
        " <printf>^(\"ev={ev}\\n\")\n" ++
        " int(n<2:2>)~emp\n" ++
        " <printf>^(\"emp={emp} len={emp}\\n\")\n" ++
        " int(<len>^(emp))~el\n" ++
        " <printf>^(\"el={el}\\n\")\n" ++
        "]\n";
    const slice_expected = "sub=(20, 30, 40) n=(10, 20, 30, 40, 50)\nsub=(99, 30, 40) n=(10, 99, 30, 40, 50)\ntail=(40, 50)\nev=(10, 30, 50)\nemp=() len=()\nel=0\n";
    try expectCase("slices", slice_source, null, 0, slice_expected, null);
    try expectCaseEnv("slices_koabi", slice_source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, slice_expected, null);
    const bad =
        "[\n" ++
        " (1, 2, 3)~n\n" ++
        " int(n<0:9>)~s\n" ++
        "]\n";
    try expectCase("slicebad", bad, null, 3, "", "IndexError: slice bounds out of range at line 3");
    try expectCaseEnv("slicebad_koabi", bad, null, &.{ .{ "KO_BACKEND", "koabi" } }, 3, "", "IndexError: slice bounds out of range at line 3");
    const badstep =
        "[\n" ++
        " (1, 2, 3)~n\n" ++
        " int(n<0:2:0>)~s\n" ++
        "]\n";
    try expectCase("slicestep", badstep, null, 3, "", "RangeError: slice step must be at least 1 at line 3");
    try expectCaseEnv("slicestep_koabi", badstep, null, &.{ .{ "KO_BACKEND", "koabi" } }, 3, "", "RangeError: slice step must be at least 1 at line 3");
}

test "int lists koabi and transpile" {
    const source =
        "[\n" ++
        " (1, 2, 3)~nums\n" ++
        " <printf>^(\"nums={nums}\\n\")\n" ++
        " int(nums<1>)~second\n" ++
        " <printf>^(\"second={second} seg={nums<1>}\\n\")\n" ++
        " int(<len>^(nums))~n\n" ++
        " <printf>^(\"n={n}\\n\")\n" ++
        " <now>(99)>nums<0>\n" ++
        " <printf>^(\"nums={nums}\\n\")\n" ++
        " int(nums<0> + nums<2>)~sum\n" ++
        " <printf>^(\"sum={sum}\\n\")\n" ++
        " (10, 20)~pair\n" ++
        " <now>(nums<2>)>pair<0>\n" ++
        " <printf>^(\"pair={pair}\\n\")\n" ++
        " int(1)~one\n" ++
        " <printf>^(\"at={nums<one>}\\n\")\n" ++
        "]\n";
    const expected = "nums=(1, 2, 3)\nsecond=2 seg=2\nn=3\nnums=(99, 2, 3)\nsum=102\npair=(3, 20)\nat=2\n";
    try expectCase("intlist", source, null, 0, expected, null);
    try expectCaseEnv("intlist_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
    const oob =
        "[\n" ++
        " (1, 2)~xs\n" ++
        " int(xs<5>)~v\n" ++
        " <printf>^(\"v={v}\\n\")\n" ++
        "]\n";
    try expectCase("listoob", oob, null, 3, "", "IndexError: list index out of range at line 3");
    try expectCaseEnv("listoob_koabi", oob, null, &.{ .{ "KO_BACKEND", "koabi" } }, 3, "", "IndexError: list index out of range at line 3");
}

test "input koabi and transpile" {
    const source =
        "[\n" ++
        " <input>(\"Name: \")&=string(\"\")~name\n" ++
        " <input>(\"Score: \")&=freal(0.0)~score\n" ++
        " <input>(\"Ready: \")&=booling(False)~ready\n" ++
        " string(\"unset\")~city\n" ++
        " <input>(\"City: \")&=city\n" ++
        " int(0)~age\n" ++
        " <input>(age)\n" ++
        " <input>(\"dummy> \")\n" ++
        " <printf>^(\"name={name} score={score} ready={ready} city={city} age={age}\\n\")\n" ++
        "]\n";
    const expected = "Name: Score: Ready: City: dummy> name=Phong score=2.5 ready=True city=Hue age=33\n";
    try expectCase("inputforms", source, "Phong\n2.5\nyes\nHue\n33\nwhatever\n", 0, expected, null);
    try expectCaseEnv("inputforms_koabi", source, "Phong\n2.5\nyes\nHue\n33\nwhatever\n", &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
    const eof =
        "[ <input>(\"Name: \")&=string(\"\")~name ]\n";
    try expectCase("inputeof2", eof, "", 4, "Name: ", "EndOfInput: end of input at line 1");
    try expectCaseEnv("inputeof2_koabi", eof, "", &.{ .{ "KO_BACKEND", "koabi" } }, 4, "Name: ", "EndOfInput: end of input at line 1");
    const badint =
        "[ <input>(\"Age: \")&=int(0)~age ]\n";
    try expectCase("inputbad", badint, "xyz\n", 3, "Age: ", "ParseError: invalid int input at line 1");
    try expectCaseEnv("inputbad_koabi", badint, "xyz\n", &.{ .{ "KO_BACKEND", "koabi" } }, 3, "Age: ", "ParseError: invalid int input at line 1");
}

test "class methods koabi and transpile" {
    const source =
        "Monster !class [\n" ++
        " @private [\n" ++
        "  string(\"Dragon\")~name\n" ++
        "  int(100)~hp\n" ++
        "  take_damage(int~dmg) [\n" ++
        "   <printf>^(\"hit {dmg} hp={hp}\\n\")\n" ++
        "   <now>(hp - dmg)>hp\n" ++
        "   <return>(hp)\n" ++
        "  ]\n" ++
        "  describe() [\n" ++
        "   <return>(name)\n" ++
        "  ]\n" ++
        "  heal(int~amt) [\n" ++
        "   <now>(hp + amt)>hp\n" ++
        "   <return>(hp)\n" ++
        "  ]\n" ++
        " ]\n" ++
        "]\n" ++
        "[\n" ++
        " ~Monster~m1\n" ++
        " int($m1~take_damage(15))~r1\n" ++
        " <printf>^(\"{m1} hp={r1} field={$m1~hp} name={$m1~name}\\n\")\n" ++
        " <now>(99)>$m1~hp\n" ++
        " <printf>^(\"hp2={$m1~hp}\\n\")\n" ++
        " string($m1~describe())~dn\n" ++
        " <printf>^(\"dn={dn}\\n\")\n" ++
        " int($m1~heal(1))~r2\n" ++
        " <printf>^(\"r2={r2} field={$m1~hp}\\n\")\n" ++
        " ~Monster~m2\n" ++
        " <printf>^(\"m2={$m2~hp} {m2}\\n\")\n" ++
        "]\n";
    const expected = "hit 15 hp=100\n<Monster instance> hp=85 field=100 name=Dragon\nhp2=99\ndn=Dragon\nr2=100 field=99\nm2=100 <Monster instance>\n";
    try expectCase("classkoabi", source, null, 0, expected, null);
    try expectCaseEnv("classkoabi_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
}

test "function calls koabi and transpile" {
    const source =
        "add2(int~a, int~b) [\n" ++
        " int(a + b)~r\n" ++
        " <return>(r)\n" ++
        "]\n" ++
        "fact(int~n) [\n" ++
        " <if>(n <= 1) [ <return>(1) ]\n" ++
        " <return>(n * ~fact(n - 1))\n" ++
        "]\n" ++
        "greet(string~who) [\n" ++
        " <printf>^(\"hi {who}\\n\")\n" ++
        " <return>(who + \"!\")\n" ++
        "]\n" ++
        "scale(freal~x, int~k) [\n" ++
        " <return>(x * freal(k))\n" ++
        "]\n" ++
        "is_pos(int~x) [\n" ++
        " <return>(x > 0)\n" ++
        "]\n" ++
        "half(int~x) [\n" ++
        " <return>(x / 2)\n" ++
        "]\n" ++
        "[\n" ++
        " int(~add2(20, 22))~s\n" ++
        " <printf>^(\"s={s}\\n\")\n" ++
        " int(~fact(6))~f\n" ++
        " <printf>^(\"fact={f}\\n\")\n" ++
        " int(~fact(~add2(2, 2)))~f2\n" ++
        " <printf>^(\"f2={f2}\\n\")\n" ++
        " string(~greet(\"bob\"))~g\n" ++
        " <printf>^(\"g={g}\\n\")\n" ++
        " freal(~scale(2.5, 4))~sc\n" ++
        " <printf>^(\"sc={sc}\\n\")\n" ++
        " booling(~is_pos(3 - 5))~p\n" ++
        " <printf>^(\"p={p}\\n\")\n" ++
        " int(~half(~add2(10, 30)))~h\n" ++
        " <printf>^(\"h={h}\\n\")\n" ++
        "]\n";
    const expected = "s=42\nfact=720\nf2=24\nhi bob\ng=bob!\nsc=10\np=False\nh=20\n";
    try expectCase("funcs", source, null, 0, expected, null);
    try expectCaseEnv("funcs_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
}

test "loops koabi and transpile" {
    const source =
        "[\n" ++
        " int(0)~sum\n" ++
        " <for>(~i=1&=5) [ <now>(sum + i)>sum ]\n" ++
        " <printf>^(\"sum={sum}\\n\")\n" ++
        " <for>(~k=10(-3)&=1) [ <printf>^(\"{k} \") ]\n" ++
        " <printf>^(\"\\n\")\n" ++
        " int(10)~hp\n" ++
        " @loop(hp > 0) { <for.f.while>@also [ <printf>^(\"{hp} \") <now>(hp - 3)>hp ] }\n" ++
        " <printf>^(\"\\n\")\n" ++
        " <for>(~i2=1&=3) [ <for>(~j=1&=2) [ <printf>^(\"{i2}x{j} \") ] ]\n" ++
        " <printf>^(\"\\n\")\n" ++
        " int(3)~n\n" ++
        " <for>(~m=1&=n) [ <printf>^(\"{m}\") ]\n" ++
        " <printf>^(\"\\n\")\n" ++
        " freal(1.5)~f\n" ++
        " int(0)~cnt\n" ++
        " @loop(cnt < 3) { <for.f.while>@also [ <now>(f + 0.5)>f <now>(cnt + 1)>cnt ] }\n" ++
        " <printf>^(\"f={f}\\n\")\n" ++
        "]\n";
    const expected = "sum=15\n10 7 4 1 \n10 7 4 1 \n1x1 1x2 2x1 2x2 3x1 3x2 \n123\nf=3\n";
    try expectCase("loops", source, null, 0, expected, null);
    try expectCaseEnv("loops_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
    const zero =
        "[\n" ++
        " <for>(~i=1(0)&=3) [ <printf>^(\"x\\n\") ]\n" ++
        "]\n";
    try expectCase("loopzero", zero, null, 3, "", "LoopError: for loop step is zero");
    try expectCaseEnv("loopzero_koabi", zero, null, &.{ .{ "KO_BACKEND", "koabi" } }, 3, "", "LoopError: for loop step is zero");
}

test "string bytes koabi and transpile" {
    const source =
        "[\n" ++
        " string(\"hello\")~s\n" ++
        " <printf>^(\"s={s}\\n\")\n" ++
        " string(s + \" world\")~t\n" ++
        " <printf>^(\"t={t}\\n\")\n" ++
        " int(<len>^(t))~n\n" ++
        " <printf>^(\"n={n}\\n\")\n" ++
        " booling(s == \"hello\")~eq\n" ++
        " <printf>^(\"eq={eq}\\n\")\n" ++
        " booling(s < t)~lt\n" ++
        " <printf>^(\"lt={lt}\\n\")\n" ++
        " bytes(\"AB\")~b\n" ++
        " <printf>^(\"b={b}\\n\")\n" ++
        " bytes(3)~z\n" ++
        " <printf>^(\"z={z}\\n\")\n" ++
        " bytes(\"C\")~c1\n" ++
        " bytes(b + c1)~bc\n" ++
        " <printf>^(\"bc={bc}\\n\")\n" ++
        " int(<len>^(bc))~bl\n" ++
        " <printf>^(\"bl={bl}\\n\")\n" ++
        " string(\"\")~e\n" ++
        " <if>(e) [ <printf>^(\"nonempty\\n\") ] <else> [ <printf>^(\"empty\\n\") ]\n" ++
        " <now>(\"bye\")>s\n" ++
        " <printf>^(\"s={s}\\n\")\n" ++
        " booling(s && eq)~both\n" ++
        " <printf>^(\"both={both}\\n\")\n" ++
        "]\n";
    const expected = "s=hello\nt=hello world\nn=11\neq=True\nlt=True\nb=4142\nz=000000\nbc=414243\nbl=3\nempty\ns=bye\nboth=True\n";
    try expectCase("str", source, null, 0, expected, null);
    try expectCaseEnv("str_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
}

test "bytes operators and comparisons koabi and transpile" {
    const eq_same =
        "bytes(\"AB\")~a\n" ++
        "bytes(\"AB\")~b\n" ++
        "booling(a == b)~eq\n" ++
        "<printf>^(\"{eq}\\n\")\n";
    try expectCase("byteopeq_same", eq_same, null, 0, "True\n", null);
    try expectCaseEnv("byteopeq_same_koabi", eq_same, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, "True\n", null);
    const eq_diff =
        "bytes(\"AB\")~a\n" ++
        "bytes(\"CD\")~c\n" ++
        "booling(a == c)~eq\n" ++
        "<printf>^(\"{eq}\\n\")\n";
    try expectCase("byteopeq_diff", eq_diff, null, 0, "False\n", null);
    try expectCaseEnv("byteopeq_diff_koabi", eq_diff, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, "False\n", null);
}

test "freal arithmetic printing and conversion" {
    const source =
        "[\n" ++
        " freal(2.5)~a\n" ++
        " freal(7.5 - 2.25)~j\n" ++
        " <printf>^(\"j={j}\\n\")\n" ++
        " booling(j > 5.0)~bigf\n" ++
        " <printf>^(\"bigf={bigf}\\n\")\n" ++
        " freal(1.0 / 3.0)~c\n" ++
        " <if>(c < 0.5) [ <printf>^(\"small\\n\") ] <else> [ <printf>^(\"big\\n\") ]\n" ++
        " freal(3)~three\n" ++
        " <printf>^(\"three={three}\\n\")\n" ++
        " int(7.9)~n\n" ++
        " <printf>^(\"n={n}\\n\")\n" ++
        " <now>(a + 1.25)>a\n" ++
        " <printf>^(\"a={a}\\n\")\n" ++
        " freal(-a)~nega\n" ++
        " <printf>^(\"nega={nega}\\n\")\n" ++
        " freal(j * 2.0 - 0.5)~k\n" ++
        " <printf>^(\"k={k}\\n\")\n" ++
        " booling(3.0 == 3.0 && c > 0.1)~bothf\n" ++
        " <printf>^(\"bothf={bothf}\\n\")\n" ++
        " freal(1.0 / 0.0)~infv\n" ++
        " <printf>^(\"inf={infv}\\n\")\n" ++
        "]\n";
    const expected = "j=5.25\nbigf=True\nsmall\nthree=3\nn=7\na=3.75\nnega=-3.75\nk=10\nbothf=True\ninf=inf\n";
    try expectCase("freal", source, null, 0, expected, null);
    try expectCaseEnv("freal_koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, expected, null);
}

test "logic short circuit" {
    const source =
        "[\n" ++
        " int(0)~z\n" ++
        " booling(z != 0 && 10 / z > 1)~guarded\n" ++
        " <printf>^(\"guarded={guarded}\\n\")\n" ++
        " booling(z == 0 %% 10 / z > 1)~either\n" ++
        " <printf>^(\"either={either}\\n\")\n" ++
        " booling(z == 0 && 20 / 2 == 10)~both\n" ++
        " <printf>^(\"both={both}\\n\")\n" ++
        " <if>(z != 0 && 10 / z > 1) [ <printf>^(\"bad\\n\") ] <else> [ <printf>^(\"safe\\n\") ]\n" ++
        "]\n";
    try expectCase("logic", source, null, 0, "guarded=False\neither=True\nboth=True\nsafe\n", null);
}

test "koabi backend subset" {
    const source =
        "[\n" ++
        " int(40)~a\n" ++
        " int(2)~b\n" ++
        " int(a + b * 3)~c\n" ++
        " <printf>^(\"c={c}\\n\")\n" ++
        " booling(c > 40)~big\n" ++
        " <printf>^(\"big={big}\\n\")\n" ++
        " <if>(big) [ <printf>^(\"BIG\\n\") ] <else> [ <printf>^(\"small\\n\") ]\n" ++
        " <if>(c < 40) [ <printf>^(\"small\\n\") ] <elif>(c == 46) [ <printf>^(\"EDGE46\\n\") ] <else> [ <printf>^(\"other\\n\") ]\n" ++
        " <now>(c <= 40)>big\n" ++
        " <printf>^(\"big={big}\\n\")\n" ++
        " int(0)~z\n" ++
        " booling(z != 0 && 10 / z > 1)~guarded\n" ++
        " <printf>^(\"guarded={guarded}\\n\")\n" ++
        " booling(z == 0 %% 10 / z > 1)~either\n" ++
        " <printf>^(\"either={either}\\n\")\n" ++
        " booling(z == 0 && 20 / 2 == 10)~both\n" ++
        " <printf>^(\"both={both}\\n\")\n" ++
        " <if>(z != 0 && 10 / z > 1) [ <printf>^(\"bad\\n\") ] <else> [ <printf>^(\"safe\\n\") ]\n" ++
        " <now>(c / 2)>c\n" ++
        " <printf>^(\"half={c}\\n\")\n" ++
        "]\n";
    try expectCaseEnv("koabi", source, null, &.{ .{ "KO_BACKEND", "koabi" } }, 0, "c=46\nbig=True\nBIG\nEDGE46\nbig=False\nguarded=False\neither=True\nboth=True\nsafe\nhalf=23\n", null);
    const bad =
        "@import($Random)~random\n" ++
        "[ int(1)~x ]\n";
    try expectCaseEnv("koabibad", bad, null, &.{ .{ "KO_BACKEND", "koabi" } }, 1, "", "KO-ABI x86_64 emitter");
}

test "syntax error and uncaught runtime exit codes" {
    try expectCase("synerr", "[ int( ]\n", null, 2, "", "SyntaxError");
    try expectCase("uncaught", "[ int(100 / 0)~x ]\n", null, 3, "", "DivideByZeroError");
}

test "E#### exit codes: type and name errors (E1001/E1002)" {
    try expectCase("e1001_type", "[ int(1)~x string(\"s\")~y int(x + y)~z ]\n", null, 3, "", "TypeError");
    try expectCase("e1002_name", "[ int(undefined_var + 1)~x ]\n", null, 3, "", "NameError");
    try expectCase("e0001_stray_else", "[ <else> [ <printf>^(\"x\") ] ]\n", null, 2, "", "SyntaxError");
}
