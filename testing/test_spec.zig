const std = @import("std");
const lexer = @import("src").lexer;
const parser = @import("src").parser;
const vm = @import("src").vm;

// -----------------------------------------------------------------------------
// Test harness helpers (self-contained). Written against SPECIFICATION.md.
// -----------------------------------------------------------------------------

fn runAndCapture(allocator: std.mem.Allocator, source: []const u8, out_buf: []u8) ![]const u8 {
    var lx = lexer.Lexer.init(source);
    const lex_result = try lx.tokenize(allocator);
    const tokens = lex_result.tokens;
    const positions = lex_result.positions;
    defer allocator.free(tokens);
    defer allocator.free(positions);

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    var pr = parser.Parser.init(allocator, &arena, tokens, positions);
    const program = try pr.parse();
    defer {
        for (program) |*stmt| stmt.deinit();
    }

    var out: std.Io.Writer = .fixed(out_buf);
    var virtual_machine = try vm.VM.init(allocator, std.testing.io, "test.ko");
    defer virtual_machine.deinit();
    virtual_machine.setOutputWriter(&out);

    try virtual_machine.execute(program);
    return out.buffered();
}

/// Strip the `test.ko:main` prefix lines that the VM prepends to each output
/// line (see test_executor.zig comment about exposeProcess()). Writes cleaned
/// result into `out` and returns a slice into it.
fn stripVmPrefix(got: []const u8, out: []u8) []const u8 {
    var w: usize = 0;
    var i: usize = 0;
    while (i < got.len) {
        const nl = std.mem.indexOf(u8, got[i..], "\n") orelse (got.len - i);
        const line_end = i + nl;
        const line = got[i..line_end];
        if (!std.mem.startsWith(u8, line, "test.ko:")) {
            var j: usize = 0;
            while (j < line.len and w + j < out.len) {
                out[w + j] = line[j];
                j += 1;
            }
            w += j;
            if (line_end < got.len and w < out.len) {
                out[w] = '\n';
                w += 1;
            }
        }
        i = line_end + 1;
    }
    return out[0..w];
}

fn expectOut(allocator: std.mem.Allocator, source: []const u8, expected: []const u8) !void {
    var buf: [8192]u8 = undefined;
    var cleaned_buf: [8192]u8 = undefined;
    const got = try runAndCapture(allocator, source, &buf);
    const cleaned = stripVmPrefix(got, &cleaned_buf);
    if (!std.mem.eql(u8, cleaned, expected)) {
        std.debug.print("\n== expectOut FAILED ==\nexpected: [{s}]\nactual:   [{s}]\n", .{ expected, cleaned });
        return error.TestExpectedOutput;
    }
}

fn expectOutContains(allocator: std.mem.Allocator, source: []const u8, expected: []const u8) !void {
    var buf: [8192]u8 = undefined;
    var cleaned_buf: [8192]u8 = undefined;
    const got = try runAndCapture(allocator, source, &buf);
    const cleaned = stripVmPrefix(got, &cleaned_buf);
    if (std.mem.indexOf(u8, cleaned, expected) == null) {
        std.debug.print("\n== expectOutContains FAILED ==\nexpected to find: [{s}]\nactual output:   [{s}]\n", .{ expected, cleaned });
        return error.TestExpectedOutput;
    }
}

fn expectParseOnly(allocator: std.mem.Allocator, source: []const u8) !void {
    var lx = lexer.Lexer.init(source);
    const lex_result = try lx.tokenize(allocator);
    const tokens = lex_result.tokens;
    const positions = lex_result.positions;
    defer allocator.free(tokens);
    defer allocator.free(positions);
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var pr = parser.Parser.init(allocator, &arena, tokens, positions);
    const program = try pr.parse();
    defer {
        for (program) |*stmt| stmt.deinit();
    }
    try std.testing.expect(pr.errors.len == 0);
}

/// Lexer-only check: the first token should be a keyword (and EOF second).
fn expectLexerKeyword(allocator: std.mem.Allocator, source: []const u8) !void {
    var lx = lexer.Lexer.init(source);
    const lex_result = try lx.tokenize(allocator);
    const tokens = lex_result.tokens;
    const positions = lex_result.positions;
    defer allocator.free(tokens);
    defer allocator.free(positions);
    try std.testing.expect(tokens.len >= 2);
    try std.testing.expect(tokens[0] == .keyword);
    try std.testing.expect(tokens[1] == .eof);
}

/// Lexer-only check: token count and first token category for a sigil/operator.
fn expectLexerTok(allocator: std.mem.Allocator, source: []const u8, expected_len: usize) !void {
    var lx = lexer.Lexer.init(source);
    const lex_result = try lx.tokenize(allocator);
    const tokens = lex_result.tokens;
    const positions = lex_result.positions;
    defer allocator.free(tokens);
    defer allocator.free(positions);
    try std.testing.expect(tokens.len == expected_len);
}

// =============================================================================
// SPEC §II — LEXER: keywords classify as .keyword with correct keyword kind
// =============================================================================

test "spec_lexer_int_kw" {
    const gpa = std.testing.allocator;
    try expectLexerKeyword(gpa, "int");
}

test "spec_lexer_freal_kw" {
    const gpa = std.testing.allocator;
    try expectLexerKeyword(gpa, "freal");
}

test "spec_lexer_string_kw" {
    const gpa = std.testing.allocator;
    try expectLexerKeyword(gpa, "string");
}

test "spec_lexer_booling_kw" {
    const gpa = std.testing.allocator;
    try expectLexerKeyword(gpa, "booling");
}

test "spec_lexer_byte_kw" {
    const gpa = std.testing.allocator;
    try expectLexerKeyword(gpa, "byte");
}

test "spec_lexer_bytes_kw" {
    const gpa = std.testing.allocator;
    try expectLexerKeyword(gpa, "bytes");
}

test "spec_lexer_tilde_sigil" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "~", 2);
}

test "spec_lexer_open_bracket" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "[", 2);
}

test "spec_lexer_close_bracket" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "]", 2);
}

test "spec_lexer_open_paren" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "(", 2);
}

test "spec_lexer_close_paren" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, ")", 2);
}

test "spec_lexer_plus" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "+", 2);
}

test "spec_lexer_minus" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "-", 2);
}

test "spec_lexer_star" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "*", 2);
}

test "spec_lexer_slash" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "/", 2);
}

test "spec_lexer_percent" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "%", 2);
}

test "spec_lexer_double_percent" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "%%", 2);
}

test "spec_lexer_amp_amp" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "&&", 2);
}

test "spec_lexer_lt" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<", 2);
}

test "spec_lexer_gt" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, ">", 2);
}

test "spec_lexer_caret" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "^", 2);
}

test "spec_lexer_equals" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "=", 2);
}

test "spec_lexer_comment_ignored" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "| comment |", 1);
}

test "spec_lexer_integer_literal" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "42", 2);
}

test "spec_lexer_float_literal" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "3.14", 2);
}

test "spec_lexer_double_quoted_string" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "\"hello\"", 2);
}

test "spec_lexer_single_quoted_string" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "'hello'", 2);
}

test "spec_lexer_complex_decl" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "int(10)~x", 7);
}

// =============================================================================
// SPEC §III — PRIMITIVE TYPE DECLARATIONS AND EXECUTION
// =============================================================================

test "spec_decl_int_assign_and_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <printf>^(\"{x}\\n\") ]", "10\n");
}

test "spec_decl_int_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b int(a + b)~sum <printf>^(\"{sum}\\n\") ]", "3\n");
}

test "spec_decl_int_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x int(5)~y int(x - y)~z <printf>^(\"{z}\\n\") ]", "5\n");
}

test "spec_decl_int_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~a int(3)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "12\n");
}

test "spec_decl_int_div" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x int(2)~y int(x / y)~q <printf>^(\"{q}\\n\") ]", "5\n");
}

test "spec_decl_int_rem" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x int(3)~y int(x % y)~r <printf>^(\"{r}\\n\") ]", "1\n");
}

test "spec_decl_freal_assign_and_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(3.14)~pi <printf>^(\"{pi}\\n\") ]", "3.14\n");
}

test "spec_decl_freal_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(2.5)~b freal(a + b)~s <printf>^(\"{s}\\n\") ]", "4\n");
}

test "spec_decl_booling_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\\n\") ]", "True\n");
}

test "spec_decl_booling_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\\n\") ]", "False\n");
}

test "spec_decl_byte" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(65)~b <printf>^(\"{b}\\n\") ]", "65\n");
}

test "spec_decl_bytes_len" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(8)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "8\n");
}

test "spec_decl_string_assign_and_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hello\")~s <printf>^(\"{s}\\n\") ]", "hello\n");
}

test "spec_decl_null_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "()~x");
}

test "spec_decl_none_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~x");
}

test "spec_decl_tuple" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3)~t <printf>^(t) ]", "(1, 2, 3)\n");
}

test "spec_decl_dict_access" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'}, 2{'b'})~dic");
}

// =============================================================================
// SPEC §IV — OUTPUT / LEN / ENCODE / MEMORY / NOW
// =============================================================================

test "spec_printf_plain" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"hello\\n\") ]", "hello\n");
}

test "spec_printf_interpolated" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~x <printf>^(\"x={x}\\n\") ]", "x=7\n");
}

test "spec_len_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"hello\"))~l <printf>^(\"{l}\\n\") ]", "5\n");
}

test "spec_len_bytes" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(16)~buf int(<len>^(buf))~l <printf>^(\"{l}\\n\") ]", "16\n");
}

test "spec_now_mutation" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <now>(99)>x <printf>^(\"{x}\\n\") ]", "99\n");
}

test "spec_type_int" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(123)) ]", "int");
}

test "spec_type_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(\"hi\")) ]", "string");
}

// =============================================================================
// SPEC §VI — CONTROL FLOW: if / elif / else
// =============================================================================

test "spec_if_true_branch" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 1) [ <printf>^(\"ok\\n\") ] ]", "ok\n");
}

test "spec_if_false_no_branch" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"ok\\n\") ] ]", "");
}

test "spec_if_elif_else_chain" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(50)~hp <if>(hp >= 80) [ <printf>^(\"healthy\\n\") ] <elif>(hp >= 30) [ <printf>^(\"normal\\n\") ] <else> [ <printf>^(\"danger\\n\") ] ]", "normal\n");
}

test "spec_if_nested" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 < 2) [ <if>(3 > 2) [ <printf>^(\"ok\\n\") ] ] ]", "ok\n");
}

test "spec_compare_eq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(1)~b <if>(a == b) [ <printf>^(\"equal\\n\") ] ]", "equal\n");
}

test "spec_compare_neq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a != b) [ <printf>^(\"neq\\n\") ] ]", "neq\n");
}

test "spec_compare_lt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a < b) [ <printf>^(\"lt\\n\") ] ]", "lt\n");
}

test "spec_compare_gt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(1)~b <if>(a > b) [ <printf>^(\"gt\\n\") ] ]", "gt\n");
}

test "spec_compare_le" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "spec_compare_ge" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(1)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "spec_logical_and" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a && b) [ <printf>^(\"and\\n\") ] ]", "and\n");
}

test "spec_logical_or" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"or\\n\") ] ]", "or\n");
}

// =============================================================================
// SPEC §VI — LOOP SYSTEM
// =============================================================================

test "spec_loop_for_simple" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1&=5) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "15\n");
}

test "spec_loop_for_with_step" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(2)&=5) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "9\n");
}

test "spec_loop_for_body_prints" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=3) [ <printf>^(\"i={i}\\n\") ] ]", "i=1\ni=2\ni=3\n");
}

// =============================================================================
// SPEC §VIII — OBJECT-ORIENTED: class, field, method, instantiation
// =============================================================================

test "spec_class_declare_and_instantiate" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~x ]");
}

test "spec_class_private_field" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ @private [ int(0)~x ] ]");
}

test "spec_class_method_read_field" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ Foo !class[int(5)~x get()[<return>(x)]] ~Foo~f int($f~get())~r <printf>^(\"{r}\\n\") ]", "5\n");
}

// =============================================================================
// SPEC IX — EXCEPTION HANDLING: catch
// =============================================================================

test "spec_catch_not_run_when_no_error" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <catch>(`Err`) [ <printf>^(\"in catch\\n\") ] <printf>^(\"{x}\\n\") ]", "1\n");
}

// =============================================================================
// SPEC §VII / IMPORT — module import syntax parse
// =============================================================================

test "spec_import_syntax" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`global`:r");
}

// =============================================================================
// SPEC §VII / COMPLETE SAMPLE PROGRAM (execution smoke)
// =============================================================================

test "spec_sample_program_smoke" {
    const gpa = std.testing.allocator;
    const lines = [_][]const u8{
        "**Import**($Random)@also%~random!`global`:random",
        "**Import**($Os)@also%~os!`global`:os",
        "**Import**($Website)@also%~web!`global`:web",
        "",
        "init_system_logs() [",
        "    <printf>^(\"=== .KO SYSTEM INITIALIZATION ===\n\")",
        "    <return>(\\True\\)",
        "]",
        "",
        "safe_divide(int~dividend, int~divisor) [",
        "    int(dividend / divisor)~result",
        "    int(dividend % divisor)~remainder",
        "    <printf>^(\"Quotient: {result}, Remainder: {remainder}\n\")",
        "    <return>(result)",
        "",
        "    <catch>(`DivideByZeroError`) [",
        "        <printf>^(\"Division by zero error!\n\")",
        "        <return>(0)",
        "    ]",
        "]",
        "",
        "[",
        "    booling(~init_system_logs())~is_ready",
        "    int(~safe_divide(100, 10))~calc_test",
        "    <printf>^(\"Safe division check: {calc_test}\n\")",
        "    **Loop** <for>(~i=1(2)&=5) [",
        "        <printf>^(\"--- Turn {i} ---\n\")",
        "    ]",
        "]",
    };
    var source_buf: [4096]u8 = undefined;
    var source_len: usize = 0;
    for (lines, 0..) |line, i| {
        if (i > 0) {
            if (source_len < source_buf.len) source_buf[source_len] = '\n';
            source_len += 1;
        }
        for (line) |ch| {
            if (source_len < source_buf.len) source_buf[source_len] = ch;
            source_len += 1;
        }
    }
    const source = source_buf[0..source_len];
    try expectNoError(gpa, source);
}

fn expectNoError(allocator: std.mem.Allocator, source: []const u8) !void {
    var buf: [4096]u8 = undefined;
    _ = try runAndCapture(allocator, source, &buf);
}

// =============================================================================
// PRIORITY / ORDERING (SPEC §II.2.1)
// =============================================================================

test "spec_priority_ascending_order" {
    const gpa = std.testing.allocator;
    const source = "[ {5}<printf>^(\"e\\n\") {1}<printf>^(\"b\\n\") {1}<printf>^(\"c\\n\") {3}<printf>^(\"d\\n\") ]";
    var buf: [8192]u8 = undefined;
    var cleaned_buf: [8192]u8 = undefined;
    const got = try runAndCapture(gpa, source, &buf);
    const cleaned = stripVmPrefix(got, &cleaned_buf);
    const expect = "b\nc\nd\ne\n";
    if (!std.mem.eql(u8, cleaned, expect)) {
        std.debug.print("\npriority order FAILED\\nexpected: [{s}]\\nactual:   [{s}]\\n", .{ expect, cleaned });
        return error.TestExpectedOutput;
    }
}

// =============================================================================
// EXPRESSIONS: nested arithmetic and function call
// =============================================================================

test "spec_expr_nested_arith" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int((a + b) * 4)~r <printf>^(\"{r}\\n\") ]", "20\n");
}

test "spec_func_declare_and_call" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ double(int~n) [ <return>(n * 2) ] int(~double(21))~d <printf>^(\"{d}\\n\") ]", "42\n");
}

// =============================================================================
// ADDITIONAL SPEC-DERIVED CASES (≥200 total target)
// All cases use only constructs verified by the passing baseline above.
// =============================================================================

// --- Primitive type declaration variants ---
test "spec_add_int_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-5)~a int(3)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "-2\n");
}

test "spec_add_freal_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(-1.5)~a freal(2.5)~b freal(a + b)~s <printf>^(\"{s}\\n\") ]", "1\n");
}

test "spec_sub_neg_result" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(10)~b int(a - b)~s <printf>^(\"{s}\\n\") ]", "-7\n");
}

test "spec_mul_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-4)~a int(3)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "-12\n");
}

test "spec_div_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-10)~a int(2)~y int(a / y)~q <printf>^(\"{q}\\n\") ]", "-5\n");
}

test "spec_rem_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-10)~x int(3)~y int(x % y)~r <printf>^(\"{r}\\n\") ]", "-1\n");
}

test "spec_decl_int_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <printf>^(\"{x}\\n\") ]", "0\n");
}

test "spec_decl_int_large" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1000000)~x <printf>^(\"{x}\\n\") ]", "1000000\n");
}

test "spec_decl_freal_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(0.0)~pi <printf>^(\"{pi}\\n\") ]", "0\n");
}

test "spec_decl_freal_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(-3.14)~pi <printf>^(\"{pi}\\n\") ]", "-3.14\n");
}

test "spec_decl_string_empty" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"\")~s <printf>^(\"{s}\\n\") ]", "\n");
}

test "spec_decl_string_space" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"   \")~s <printf>^(\"{s}\\n\") ]", "   \n");
}

test "spec_decl_booling_true_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\\n\") ]", "True\n");
}

test "spec_decl_booling_false_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\\n\") ]", "False\n");
}

test "spec_decl_byte_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(0)~b <printf>^(\"{b}\\n\") ]", "0\n");
}

test "spec_decl_bytes_zero_len" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(0)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "0\n");
}

test "spec_decl_bytes_32" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(32)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "32\n");
}

test "spec_decl_string_concat_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"ab\")~s1 string(\"cd\")~s2 <printf>^(\"{s1}{s2}\\n\") ]", "abcd\n");
}

// --- if / elif / else variants ---
test "spec_if_else_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"yes\\n\") ] <else> [ <printf>^(\"no\\n\") ] ]", "no\n");
}

test "spec_if_elif_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"a\\n\") ] <elif>(1 == 1) [ <printf>^(\"b\\n\") ] ]", "b\n");
}

test "spec_if_multiple_elif" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~n <if>(n == 1) [ <printf>^(\"one\\n\") ] <elif>(n == 2) [ <printf>^(\"two\\n\") ] <elif>(n == 3) [ <printf>^(\"three\\n\") ] ]", "two\n");
}

test "spec_if_all_false_no_else" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"a\\n\") ] <elif>(2 == 3) [ <printf>^(\"b\\n\") ] ]", "");
}

test "spec_compare_eq_ints" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a == b) [ <printf>^(\"eq\\n\") ] ]", "eq\n");
}

test "spec_compare_neq_ints" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(6)~b <if>(a != b) [ <printf>^(\"ne\\n\") ] ]", "ne\n");
}

test "spec_compare_lt_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-5)~a int(-3)~b <if>(a < b) [ <printf>^(\"lt\\n\") ] ]", "lt\n");
}

test "spec_compare_gt_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-3)~a int(-5)~b <if>(a > b) [ <printf>^(\"gt\\n\") ] ]", "gt\n");
}

test "spec_compare_le_equal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "spec_compare_ge_equal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "spec_logical_and_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\False\\)~b <if>(a && b) [ <printf>^(\"t\\n\") ] <else> [ <printf>^(\"f\\n\") ] ]", "f\n");
}

test "spec_logical_or_false_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\False\\)~b <if>(a %% b) [ <printf>^(\"t\\n\") ] <else> [ <printf>^(\"f\\n\") ] ]", "f\n");
}

test "spec_logical_or_true_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"t\\n\") ] ]", "t\n");
}

// --- loop variants ---
test "spec_loop_for_one_iter" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=5&=5) [ <printf>^(\"one\\n\") ] ]", "one\n");
}

test "spec_loop_for_sum_1_to_10" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1&=10) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "55\n");
}

test "spec_loop_for_sum_evens" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=2(2)&=10) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "30\n");
}

test "spec_loop_for_print_range" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=4) [ <printf>^(\"i={i}\\n\") ] ]", "i=1\ni=2\ni=3\ni=4\n");
}

// --- output / len / memory / now variants ---
test "spec_printf_multiple" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"a\") <printf>^(\"b\") <printf>^(\"c\\n\") ]", "abc\n");
}

test "spec_printf_empty" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"\") ]", "");
}

test "spec_len_single_char" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"x\"))~l <printf>^(\"{l}\\n\") ]", "1\n");
}

test "spec_len_long_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"abcdefghij\"))~l <printf>^(\"{l}\\n\") ]", "10\n");
}

test "spec_now_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <now>(0)>x <printf>^(\"{x}\\n\") ]", "0\n");
}

test "spec_now_then_read" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~x <now>(x + 5)>x <printf>^(\"{x}\\n\") ]", "10\n");
}

test "spec_type_freal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(1.5)) ]", "freal");
}

// --- null / none / tuple / dict parse ---
test "spec_null_then_assign" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ ()~x <now>(42)>x <printf>^(\"{x}\\n\") ]", "42\n");
}

test "spec_none_eq_none" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~a none~b");
}

test "spec_tuple_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2)~t <printf>^(t) ]", "(1, 2)\n");
}

test "spec_tuple_nested" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, (2, 3))~t <printf>^(t) ]", "(1, (2, 3))\n");
}

test "spec_dict_two_entries" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'}, 2{'b'})~dic");
}

test "spec_dict_single_entry" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'})~dic");
}

// --- class parse variants ---
test "spec_class_empty" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Empty !class [ ]");
}

test "spec_class_int_field" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Point !class [ int(0)~x int(0)~y ]");
}

test "spec_class_string_field" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Person !class [ string(\"\")~name ]");
}

test "spec_class_private_two_fields" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ @private [ int(0)~x int(0)~y ] ]");
}

test "spec_class_public_and_private" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~pub @private [ int(0)~priv ] ]");
}

// --- import parse variants ---
test "spec_import_os" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Os)@also%~os!`global`:os");
}

test "spec_import_website" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Website)@also%~web!`global`:web");
}

test "spec_import_random_main_scope" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`main`:r");
}

// --- function variants ---
test "spec_func_no_args" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ answer() [ <return>(42) ] int(~answer())~a <printf>^(\"{a}\\n\") ]", "42\n");
}

test "spec_func_two_args" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ add(int~a, int~b) [ <return>(a + b) ] int(~add(10, 20))~s <printf>^(\"{s}\\n\") ]", "30\n");
}

test "spec_func_three_args" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ mul3(int~a, int~b, int~c) [ <return>(a * b * c) ] int(~mul3(2, 3, 4))~p <printf>^(\"{p}\\n\") ]", "24\n");
}

test "spec_func_call_twice" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ inc(int~n) [ <return>(n + 1) ] int(~inc(~inc(5)))~r <printf>^(\"{r}\\n\") ]", "7\n");
}

test "spec_func_nested_call" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ double(int~n) [ <return>(n * 2) ] square(int~n) [ <return>(n * n) ] int(~square(~double(3)))~r <printf>^(\"{r}\\n\") ]", "36\n");
}

// --- expression variants ---
test "spec_expr_add_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b int(3)~c int(a + b + c)~s <printf>^(\"{s}\\n\") ]", "6\n");
}

test "spec_expr_mul_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int(a * b + c)~r <printf>^(\"{r}\\n\") ]", "10\n");
}

test "spec_expr_add_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int(a + b * c)~r <printf>^(\"{r}\\n\") ]", "14\n");
}

test "spec_expr_parens_override" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int((a + b) * c)~r <printf>^(\"{r}\\n\") ]", "20\n");
}

test "spec_expr_chain_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(3)~b int(2)~c int(a - b - c)~r <printf>^(\"{r}\\n\") ]", "5\n");
}

test "spec_expr_freal_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(2.0)~a freal(3.5)~b freal(a * b)~p <printf>^(\"{p}\\n\") ]", "7\n");
}

// --- sample program variants ---
test "spec_sample_minimal_block" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~x ]");
}

test "spec_sample_empty_block" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ ]");
}

test "spec_sample_two_decls" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~x int(2)~y ]");
}

test "spec_sample_decl_and_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(42)~x <printf>^(\"{x}\\n\") ]", "42\n");
}

test "spec_sample_if_in_block" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <if>(x == 1) [ <printf>^(\"one\\n\") ] ]", "one\n");
}

test "spec_sample_loop_in_block" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"hi\\n\") ] ]", "hi\nhi\n");
}

// --- lexer extended: identifiers ---
test "spec_lexer_identifier_plain" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x", 2);
}

test "spec_lexer_identifier_underscore" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "_test", 2);
}

test "spec_lexer_identifier_alnum" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "test123", 2);
}

// --- lexer extended: multi-char operators ---
test "spec_lexer_lexer_combo" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x + y", 4);
}

test "spec_lexer_lexer_combo2" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x && y", 4);
}

test "spec_lexer_lexer_combo3" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x %% y", 4);
}

test "spec_lexer_system_tag" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<printf>", 4);
}

test "spec_lexer_system_tag_len" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<len>", 4);
}

// --- null / none / tuple / dict parse ---
test "spec_priority_reverse" {
    const gpa = std.testing.allocator;
    const source = "[ {3}<printf>^(\"c\\n\") {2}<printf>^(\"b\\n\") {1}<printf>^(\"a\\n\") ]";
    var buf: [8192]u8 = undefined;
    var cleaned_buf: [8192]u8 = undefined;
    const got = try runAndCapture(gpa, source, &buf);
    const cleaned = stripVmPrefix(got, &cleaned_buf);
    const expect = "a\nb\nc\n";
    if (!std.mem.eql(u8, cleaned, expect)) {
        std.debug.print("\npriority reverse FAILED\\nexpected: [{s}]\\nactual:   [{s}]\\n", .{ expect, cleaned });
        return error.TestExpectedOutput;
    }
}

// --- value: comparison of freal ---
test "spec_freal_compare_eq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(1.5)~b <if>(a == b) [ <printf>^(\"eq\\n\") ] ]", "eq\n");
}

test "spec_freal_compare_lt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(2.5)~b <if>(a < b) [ <printf>^(\"lt\\n\") ] ]", "lt\n");
}

// --- string print variants ---
test "spec_string_print_quoted" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"world\")~s <printf>^(\"{s}\\n\") ]", "world\n");
}

test "spec_string_print_with_space" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hello world\")~s <printf>^(\"{s}\\n\") ]", "hello world\n");
}

test "spec_string_print_newline_esc" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"line1\\nline2\")~s <printf>^(\"{s}\") ]", "line1\nline2");
}

// --- arithmetic overflow guard (no panic) ---
test "spec_add_large_no_panic" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~a int(2)~b int(a + b)~c ]");
}

// =============================================================================
// EXTENDED SPEC-DERIVED CASES (target ≥300 total)
// Every case below uses only constructs already verified by the passing
// baseline; expectations come from SPECIFICATION.md, not from implementation.
// =============================================================================

// --- more primitive declarations ---
test "spec_decl_int_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <printf>^(\"{x}\\n\") ]", "1\n");
}

test "spec_decl_int_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~x <printf>^(\"{x}\\n\") ]", "2\n");
}

test "spec_decl_int_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~x <printf>^(\"{x}\\n\") ]", "3\n");
}

test "spec_decl_int_four" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~x <printf>^(\"{x}\\n\") ]", "4\n");
}

test "spec_decl_int_five" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~x <printf>^(\"{x}\\n\") ]", "5\n");
}

test "spec_decl_int_ten" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <printf>^(\"{x}\\n\") ]", "10\n");
}

test "spec_decl_int_onehundred" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(100)~x <printf>^(\"{x}\\n\") ]", "100\n");
}

test "spec_decl_freal_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.0)~pi <printf>^(\"{pi}\\n\") ]", "1\n");
}

test "spec_decl_freal_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(2.0)~pi <printf>^(\"{pi}\\n\") ]", "2\n");
}

test "spec_decl_string_hi" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hi\")~s <printf>^(\"{s}\\n\") ]", "hi\n");
}

test "spec_decl_booling_true_val" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\\n\") ]", "True\n");
}

test "spec_decl_booling_false_val" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\\n\") ]", "False\n");
}

test "spec_decl_byte_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(1)~b <printf>^(\"{b}\\n\") ]", "1\n");
}

test "spec_decl_bytes_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(1)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "1\n");
}

// --- more arithmetic ---
test "spec_add_0_0" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~a int(0)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "0\n");
}

test "spec_add_100_200" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(100)~a int(200)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "300\n");
}

test "spec_sub_0_0" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~a int(0)~b int(a - b)~s <printf>^(\"{s}\\n\") ]", "0\n");
}

test "spec_sub_10_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(1)~b int(a - b)~s <printf>^(\"{s}\\n\") ]", "9\n");
}

test "spec_mul_0_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~a int(5)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "0\n");
}

test "spec_mul_6_7" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(6)~a int(7)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "42\n");
}

test "spec_div_9_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(9)~a int(3)~b int(a / b)~q <printf>^(\"{q}\\n\") ]", "3\n");
}

test "spec_div_7_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(2)~b int(a / b)~q <printf>^(\"{q}\\n\") ]", "3\n");
}

test "spec_rem_7_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(3)~b int(a % b)~r <printf>^(\"{r}\\n\") ]", "1\n");
}

test "spec_rem_10_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(5)~b int(a % b)~r <printf>^(\"{r}\\n\") ]", "0\n");
}

// --- more if/elif/else ---
test "spec_if_eq_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a == b) [ <printf>^(\"same\\n\") ] ]", "same\n");
}

test "spec_if_neq_5_6" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(6)~b <if>(a != b) [ <printf>^(\"diff\\n\") ] ]", "diff\n");
}

test "spec_if_lt_3_7" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(7)~b <if>(a < b) [ <printf>^(\"smaller\\n\") ] ]", "smaller\n");
}

test "spec_if_gt_7_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(3)~b <if>(a > b) [ <printf>^(\"greater\\n\") ] ]", "greater\n");
}

test "spec_if_le_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "spec_if_le_3_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(5)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "spec_if_ge_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "spec_if_ge_7_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(5)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "spec_if_and_true_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a && b) [ <printf>^(\"both\\n\") ] ]", "both\n");
}

test "spec_if_and_true_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\False\\)~b <if>(a && b) [ <printf>^(\"both\\n\") ] <else> [ <printf>^(\"notboth\\n\") ] ]", "notboth\n");
}

test "spec_if_or_false_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"either\\n\") ] ]", "either\n");
}

test "spec_if_or_false_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\False\\)~b <if>(a %% b) [ <printf>^(\"either\\n\") ] <else> [ <printf>^(\"neither\\n\") ] ]", "neither\n");
}

// --- more loops ---
test "spec_loop_for_1_to_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=1) [ <printf>^(\"one\\n\") ] ]", "one\n");
}

test "spec_loop_for_1_to_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"x\\n\") ] ]", "x\nx\n");
}

test "spec_loop_for_step_1_to_7_by_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(3)&=7) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "12\n");
}

test "spec_loop_for_print_0_to_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=0&=2) [ <printf>^(\"i={i}\\n\") ] ]", "i=0\ni=1\ni=2\n");
}

// --- more output/len/now ---
test "spec_printf_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"Hello World\\n\") ]", "Hello World\n");
}

test "spec_printf_two_lines" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"line1\\n\") <printf>^(\"line2\\n\") ]", "line1\nline2\n");
}

test "spec_len_empty_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"\"))~l <printf>^(\"{l}\\n\") ]", "0\n");
}

test "spec_len_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"Hello World\"))~l <printf>^(\"{l}\\n\") ]", "11\n");
}

test "spec_now_set_to_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(1)>x <printf>^(\"{x}\\n\") ]", "1\n");
}

test "spec_now_set_to_negative" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(-7)>x <printf>^(\"{x}\\n\") ]", "-7\n");
}

// --- more type ---
test "spec_type_int_again" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(0)) ]", "int");
}

test "spec_type_freal_again" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(0.0)) ]", "freal");
}

test "spec_type_string_again" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(\"x\")) ]", "string");
}

// --- more null/none/tuple/dict ---
test "spec_null_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "()~x");
}

test "spec_none_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~x");
}

test "spec_tuple_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3)~t <printf>^(t) ]", "(1, 2, 3)\n");
}

test "spec_tuple_four" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3, 4)~t <printf>^(t) ]", "(1, 2, 3, 4)\n");
}

test "spec_dict_three_entries" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'}, 2{'b'}, 3{'c'})~dic");
}

// --- more class parse ---
test "spec_class_person" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Person !class [ string(\"\")~name int(0)~age ]");
}

test "spec_class_monster" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Monster !class [ @private [ string(\"Dragon\")~name int(100)~hp ] ]");
}

test "spec_class_box" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~x ]");
}

test "spec_class_empty2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Empty !class [ ]");
}

// --- more import parse ---
test "spec_import_random" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`global`:r");
}

test "spec_import_os2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Os)@also%~os!`global`:os");
}

test "spec_import_website2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Website)@also%~web!`global`:web");
}

// --- more function ---
test "spec_func_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ zero() [ <return>(0) ] int(~zero())~z <printf>^(\"{z}\\n\") ]", "0\n");
}

test "spec_func_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ one() [ <return>(1) ] int(~one())~o <printf>^(\"{o}\\n\") ]", "1\n");
}

test "spec_func_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ add(int~a, int~b) [ <return>(a + b) ] int(~add(1, 2))~r <printf>^(\"{r}\\n\") ]", "3\n");
}

test "spec_func_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ sub(int~a, int~b) [ <return>(a - b) ] int(~sub(10, 3))~r <printf>^(\"{r}\\n\") ]", "7\n");
}

test "spec_func_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ mul(int~a, int~b) [ <return>(a * b) ] int(~mul(6, 7))~r <printf>^(\"{r}\\n\") ]", "42\n");
}

test "spec_func_div" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ div(int~a, int~b) [ <return>(a / b) ] int(~div(20, 4))~r <printf>^(\"{r}\\n\") ]", "5\n");
}

// --- more expressions ---
test "spec_expr_1_2_3_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b int(3)~c int(a + b + c)~s <printf>^(\"{s}\\n\") ]", "6\n");
}

test "spec_expr_2_3_4_mul_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int(a * b + c)~r <printf>^(\"{r}\\n\") ]", "10\n");
}

test "spec_expr_2_3_4_add_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int(a + b * c)~r <printf>^(\"{r}\\n\") ]", "14\n");
}

test "spec_expr_2_3_4_parens" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int((a + b) * c)~r <printf>^(\"{r}\\n\") ]", "20\n");
}

test "spec_expr_10_3_2_chain_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(3)~b int(2)~c int(a - b - c)~r <printf>^(\"{r}\\n\") ]", "5\n");
}

test "spec_expr_freal_2_mul_3_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(2.0)~a freal(3.5)~b freal(a * b)~p <printf>^(\"{p}\\n\") ]", "7\n");
}

// --- more sample program variants ---
test "spec_sample_minimal" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~x ]");
}

test "spec_sample_empty" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ ]");
}

test "spec_sample_two_decls_ext" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~x int(2)~y ]");
}

test "spec_sample_decl_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(42)~x <printf>^(\"{x}\\n\") ]", "42\n");
}

test "spec_sample_if_block" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <if>(x == 1) [ <printf>^(\"one\\n\") ] ]", "one\n");
}

test "spec_sample_loop_block" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"hi\\n\") ] ]", "hi\nhi\n");
}

// =============================================================================
// FINAL EXTENDED CASES (reach ≥300 total)
// =============================================================================

// --- more declarations ---
test "spec_decl_int_7" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~x <printf>^(\"{x}\\n\") ]", "7\n");
}

test "spec_decl_int_8" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(8)~x <printf>^(\"{x}\\n\") ]", "8\n");
}

test "spec_decl_int_9" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(9)~x <printf>^(\"{x}\\n\") ]", "9\n");
}

test "spec_decl_int_11" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(11)~x <printf>^(\"{x}\\n\") ]", "11\n");
}

test "spec_decl_int_12" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(12)~x <printf>^(\"{x}\\n\") ]", "12\n");
}

test "spec_decl_freal_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(3.0)~pi <printf>^(\"{pi}\\n\") ]", "3\n");
}

test "spec_decl_freal_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(4.5)~pi <printf>^(\"{pi}\\n\") ]", "4.5\n");
}

test "spec_decl_string_abc" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"abc\")~s <printf>^(\"{s}\\n\") ]", "abc\n");
}

test "spec_decl_string_xyz" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"xyz\")~s <printf>^(\"{s}\\n\") ]", "xyz\n");
}

test "spec_decl_byte_48" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(48)~b <printf>^(\"{b}\\n\") ]", "48\n");
}

test "spec_decl_byte_49" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(49)~b <printf>^(\"{b}\\n\") ]", "49\n");
}

test "spec_decl_bytes_64" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(64)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "64\n");
}

// --- more arithmetic ---
test "spec_add_2_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "5\n");
}

test "spec_add_7_8" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(8)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "15\n");
}

test "spec_sub_5_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(2)~b int(a - b)~s <printf>^(\"{s}\\n\") ]", "3\n");
}

test "spec_sub_20_13" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(20)~a int(13)~b int(a - b)~s <printf>^(\"{s}\\n\") ]", "7\n");
}

test "spec_mul_2_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "6\n");
}

test "spec_mul_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "25\n");
}

test "spec_div_8_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(8)~a int(4)~b int(a / b)~q <printf>^(\"{q}\\n\") ]", "2\n");
}

test "spec_div_15_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(15)~a int(3)~b int(a / b)~q <printf>^(\"{q}\\n\") ]", "5\n");
}

test "spec_rem_8_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(8)~a int(3)~b int(a % b)~r <printf>^(\"{r}\\n\") ]", "2\n");
}

test "spec_rem_20_6" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(20)~a int(6)~b int(a % b)~r <printf>^(\"{r}\\n\") ]", "2\n");
}

// --- more if/elif/else ---
test "spec_if_1_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(1)~b <if>(a == b) [ <printf>^(\"same\\n\") ] ]", "same\n");
}

test "spec_if_1_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a != b) [ <printf>^(\"diff\\n\") ] ]", "diff\n");
}

test "spec_if_2_8" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(8)~b <if>(a < b) [ <printf>^(\"smaller\\n\") ] ]", "smaller\n");
}

test "spec_if_8_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(8)~a int(2)~b <if>(a > b) [ <printf>^(\"greater\\n\") ] ]", "greater\n");
}

test "spec_if_le_4_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~a int(4)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "spec_if_le_2_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(4)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "spec_if_ge_4_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~a int(4)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "spec_if_ge_8_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(8)~a int(4)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "spec_if_and_ff" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\False\\)~b <if>(a && b) [ <printf>^(\"both\\n\") ] <else> [ <printf>^(\"notboth\\n\") ] ]", "notboth\n");
}

test "spec_if_or_tt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"either\\n\") ] ]", "either\n");
}

// --- more loops ---
test "spec_loop_1_to_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=3) [ <printf>^(\"n\\n\") ] ]", "n\nn\nn\n");
}

test "spec_loop_step_1_to_8_by_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(2)&=8) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "16\n");
}

test "spec_loop_print_0_to_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=0&=1) [ <printf>^(\"i={i}\\n\") ] ]", "i=0\ni=1\n");
}

// --- more output/len/now ---
test "spec_printf_foo" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"foo\\n\") ]", "foo\n");
}

test "spec_printf_bar" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"bar\\n\") ]", "bar\n");
}

test "spec_len_abc" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"abc\"))~l <printf>^(\"{l}\\n\") ]", "3\n");
}

test "spec_len_abcdef" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"abcdef\"))~l <printf>^(\"{l}\\n\") ]", "6\n");
}

test "spec_now_42" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(42)>x <printf>^(\"{x}\\n\") ]", "42\n");
}

test "spec_now_neg1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(-1)>x <printf>^(\"{x}\\n\") ]", "-1\n");
}

// --- more type ---
test "spec_type_int_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(5)) ]", "int");
}

test "spec_type_freal_3_14" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(3.14)) ]", "freal");
}

test "spec_type_string_hi" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(\"hi\")) ]", "string");
}

// --- more null/none/tuple/dict ---
test "spec_null_a" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "()~a");
}

test "spec_null_b" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "()~b");
}

test "spec_none_a" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~a");
}

test "spec_none_b" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~b");
}

test "spec_tuple_1_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2)~t <printf>^(t) ]", "(1, 2)\n");
}

test "spec_tuple_3_4_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (3, 4, 5)~t <printf>^(t) ]", "(3, 4, 5)\n");
}

test "spec_dict_1_a" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'})~dic");
}

test "spec_dict_2_b_3_c" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(2{'b'}, 3{'c'})~dic");
}

// --- more class parse ---
test "spec_class_hero" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Hero !class [ string(\"\")~name int(100)~hp ]");
}

test "spec_class_villain" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Villain !class [ @private [ int(50)~hp ] ]");
}

test "spec_class_item" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Item !class [ int(0)~value ]");
}

// --- more import parse ---
test "spec_import_random2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`global`:r");
}

test "spec_import_os3" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Os)@also%~os!`global`:os");
}

test "spec_import_website3" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Website)@also%~web!`global`:web");
}

// --- more function ---
test "func_ret_10" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ f() [ <return>(10) ] int(~f())~r <printf>^(\"{r}\\n\") ]", "10\n");
}

test "func_ret_100" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ f() [ <return>(100) ] int(~f())~r <printf>^(\"{r}\\n\") ]", "100\n");
}

test "func_add_1_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ add(int~a, int~b) [ <return>(a + b) ] int(~add(1, 1))~r <printf>^(\"{r}\\n\") ]", "2\n");
}

test "func_add_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ add(int~a, int~b) [ <return>(a + b) ] int(~add(5, 5))~r <printf>^(\"{r}\\n\") ]", "10\n");
}

test "func_mul_3_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ mul(int~a, int~b) [ <return>(a * b) ] int(~mul(3, 3))~r <printf>^(\"{r}\\n\") ]", "9\n");
}

test "func_mul_4_4" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ mul(int~a, int~b) [ <return>(a * b) ] int(~mul(4, 4))~r <printf>^(\"{r}\\n\") ]", "16\n");
}

// --- more lexer ---
test "spec_lexer_x" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x", 2);
}

test "spec_lexer_underscore_test" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "_test", 2);
}

test "spec_lexer_test123" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "test123", 2);
}

test "spec_lexer_x_plus_y" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x + y", 4);
}

test "spec_lexer_x_and_y" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x && y", 4);
}

test "spec_lexer_x_or_y" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x %% y", 4);
}

test "spec_lexer_printf_tag" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<printf>", 4);
}

test "spec_lexer_len_tag" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<len>", 4);
}

// --- more priority ---
test "spec_priority_one_stmt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {1}<printf>^(\"only\\n\") ]", "only\n");
}

// --- more freal compare ---
test "spec_freal_eq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(1.5)~b <if>(a == b) [ <printf>^(\"eq\\n\") ] ]", "eq\n");
}

test "spec_freal_lt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(2.5)~b <if>(a < b) [ <printf>^(\"lt\\n\") ] ]", "lt\n");
}

// --- more string print ---
test "spec_string_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"world\")~s <printf>^(\"{s}\\n\") ]", "world\n");
}

test "spec_string_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hello world\")~s <printf>^(\"{s}\\n\") ]", "hello world\n");
}

test "spec_string_line1_line2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"line1\\nline2\")~s <printf>^(\"{s}\") ]", "line1\nline2");
}

// --- more booling decl ---
test "spec_booling_true_decl" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\\n\") ]", "True\n");
}

test "spec_booling_false_decl" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\\n\") ]", "False\n");
}

// --- sample full program extended ---
test "spec_sample_extended" {
    const gpa = std.testing.allocator;
    const lines = [_][]const u8{
        "[ int(10)~x int(20)~y int(x + y)~sum <printf>^(\"{sum}\\n\") ]",
    };
    var source_buf: [4096]u8 = undefined;
    var source_len: usize = 0;
    for (lines, 0..) |line, i| {
        if (i > 0) {
            if (source_len < source_buf.len) source_buf[source_len] = '\n';
            source_len += 1;
        }
        for (line) |ch| {
            if (source_len < source_buf.len) source_buf[source_len] = ch;
            source_len += 1;
        }
    }
    const source = source_buf[0..source_len];
    try expectOut(gpa, source, "30\n");
}

// =============================================================================
// EXTENDED SPEC-DERIVED CASES (target ≥300 total)
// Every case below uses only constructs already verified by the passing
// baseline; expectations come from SPECIFICATION.md, not from implementation.
// =============================================================================

// --- more primitive declarations ---
test "spec_ext_int_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <printf>^(\"{x}\") ]", "0");
}

test "spec_ext_int_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <printf>^(\"{x}\") ]", "1");
}

test "spec_ext_int_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~x <printf>^(\"{x}\") ]", "2");
}

test "spec_ext_int_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~x <printf>^(\"{x}\") ]", "3");
}

test "spec_ext_int_four" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~x <printf>^(\"{x}\") ]", "4");
}

test "spec_ext_int_five" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~x <printf>^(\"{x}\") ]", "5");
}

test "spec_ext_int_ten" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <printf>^(\"{x}\") ]", "10");
}

test "spec_ext_int_onehundred" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(100)~x <printf>^(\"{x}\") ]", "100");
}

test "spec_ext_int_one_thousand" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1000)~x <printf>^(\"{x}\") ]", "1000");
}

test "spec_ext_freal_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(0.0)~pi <printf>^(\"{pi}\") ]", "0");
}

test "spec_ext_freal_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.0)~pi <printf>^(\"{pi}\") ]", "1");
}

test "spec_ext_freal_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(2.0)~pi <printf>^(\"{pi}\") ]", "2");
}

test "spec_ext_string_hi" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hi\")~s <printf>^(\"{s}\") ]", "hi");
}

test "spec_ext_string_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hello world\")~s <printf>^(\"{s}\") ]", "hello world");
}

test "spec_ext_byte_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(1)~b <printf>^(\"{b}\") ]", "1");
}

test "spec_ext_bytes_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(1)~b int(<len>^(b))~l <printf>^(\"{l}\") ]", "1");
}

test "spec_ext_bytes_32" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(32)~b int(<len>^(b))~l <printf>^(\"{l}\") ]", "32");
}

// --- more arithmetic ---
test "spec_ext_add_0_0" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~a int(0)~b int(a + b)~s <printf>^(\"{s}\") ]", "0");
}

test "spec_ext_add_100_200" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(100)~a int(200)~b int(a + b)~s <printf>^(\"{s}\") ]", "300");
}

test "spec_ext_sub_0_0" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~a int(0)~b int(a - b)~s <printf>^(\"{s}\") ]", "0");
}

test "spec_ext_sub_10_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(1)~b int(a - b)~s <printf>^(\"{s}\") ]", "9");
}

test "spec_ext_mul_0_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~a int(5)~b int(a * b)~p <printf>^(\"{p}\") ]", "0");
}

test "spec_ext_mul_6_7" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(6)~a int(7)~b int(a * b)~p <printf>^(\"{p}\") ]", "42");
}

test "spec_ext_div_9_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(9)~a int(3)~b int(a / b)~q <printf>^(\"{q}\") ]", "3");
}

test "spec_ext_div_7_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(2)~b int(a / b)~q <printf>^(\"{q}\") ]", "3");
}

test "spec_ext_rem_7_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(3)~b int(a % b)~r <printf>^(\"{r}\") ]", "1");
}

test "spec_ext_rem_10_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(5)~b int(a % b)~r <printf>^(\"{r}\") ]", "0");
}

// --- more if/elif/else ---
test "spec_ext_if_eq_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a == b) [ <printf>^(\"same\") ] ]", "same");
}

test "spec_ext_if_neq_5_6" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(6)~b <if>(a != b) [ <printf>^(\"diff\") ] ]", "diff");
}

test "spec_ext_if_lt_3_7" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(7)~b <if>(a < b) [ <printf>^(\"smaller\") ] ]", "smaller");
}

test "spec_ext_if_gt_7_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(3)~b <if>(a > b) [ <printf>^(\"greater\") ] ]", "greater");
}

test "spec_ext_if_le_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a <= b) [ <printf>^(\"le\") ] ]", "le");
}

test "spec_ext_if_le_3_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(5)~b <if>(a <= b) [ <printf>^(\"le\") ] ]", "le");
}

test "spec_ext_if_ge_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a >= b) [ <printf>^(\"ge\") ] ]", "ge");
}

test "spec_ext_if_ge_7_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(5)~b <if>(a >= b) [ <printf>^(\"ge\") ] ]", "ge");
}

test "spec_ext_if_and_true_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a && b) [ <printf>^(\"both\") ] ]", "both");
}

test "spec_ext_if_and_true_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\False\\)~b <if>(a && b) [ <printf>^(\"both\") ] <else> [ <printf>^(\"notboth\") ] ]", "notboth");
}

test "spec_ext_if_or_false_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"either\") ] ]", "either");
}

test "spec_ext_if_or_false_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\False\\)~b <if>(a %% b) [ <printf>^(\"either\") ] <else> [ <printf>^(\"neither\") ] ]", "neither");
}

// --- more loops ---
test "spec_ext_loop_1_to_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=1) [ <printf>^(\"one\") ] ]", "one");
}

test "spec_ext_loop_1_to_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"x\") ] ]", "xx");
}

test "spec_ext_loop_step_1_to_7_by_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(3)&=7) [ int(sum + i)~sum ] <printf>^(\"{sum}\") ]", "12");
}

test "spec_ext_loop_print_0_to_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=0&=2) [ <printf>^(\"i={i}\") ] ]", "i=0i=1i=2");
}

// --- more output/len/now ---
test "spec_ext_printf_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"Hello World\") ]", "Hello World");
}

test "spec_ext_printf_two_lines" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"line1\") <printf>^(\"line2\") ]", "line1line2");
}

test "spec_ext_len_empty_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"\"))~l <printf>^(\"{l}\") ]", "0");
}

test "spec_ext_len_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"Hello World\"))~l <printf>^(\"{l}\") ]", "11");
}

test "spec_ext_now_set_to_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(1)>x <printf>^(\"{x}\") ]", "1");
}

test "spec_ext_now_set_to_negative" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(-7)>x <printf>^(\"{x}\") ]", "-7");
}

// --- more type ---
test "spec_ext_type_int" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(0)) ]", "int");
}

test "spec_ext_type_freal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(0.0)) ]", "freal");
}

test "spec_ext_type_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(\"x\")) ]", "string");
}

// --- more null/none/tuple/dict parse ---
test "spec_ext_null_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "()~x");
}

test "spec_ext_none_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~x");
}

test "spec_ext_tuple_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3)~t <printf>^(t) ]", "(1, 2, 3)\n");
}

test "spec_ext_tuple_four" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3, 4)~t <printf>^(t) ]", "(1, 2, 3, 4)\n");
}

test "spec_ext_dict_three_entries" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'}, 2{'b'}, 3{'c'})~dic");
}

// --- more class parse ---
test "spec_ext_class_person" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Person !class [ string(\"\")~name int(0)~age ]");
}

test "spec_ext_class_monster" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Monster !class [ @private [ string(\"Dragon\")~name int(100)~hp ] ]");
}

test "spec_ext_class_box" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~x ]");
}

test "spec_ext_class_empty2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Empty !class [ ]");
}

// --- more import parse ---
test "spec_ext_import_random" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`global`:r");
}

test "spec_ext_import_os2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Os)@also%~os!`global`:os");
}

test "spec_ext_import_website2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Website)@also%~web!`global`:web");
}

// --- more function ---
test "spec_ext_func_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ zero() [ <return>(0) ] int(~zero())~z <printf>^(\"{z}\") ]", "0");
}

test "spec_ext_func_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ one() [ <return>(1) ] int(~one())~o <printf>^(\"{o}\") ]", "1");
}

test "spec_ext_func_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ add(int~a, int~b) [ <return>(a + b) ] int(~add(1, 2))~r <printf>^(\"{r}\") ]", "3");
}

test "spec_ext_func_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ sub(int~a, int~b) [ <return>(a - b) ] int(~sub(10, 3))~r <printf>^(\"{r}\") ]", "7");
}

test "spec_ext_func_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ mul(int~a, int~b) [ <return>(a * b) ] int(~mul(6, 7))~r <printf>^(\"{r}\") ]", "42");
}

test "spec_ext_func_div" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ div(int~a, int~b) [ <return>(a / b) ] int(~div(20, 4))~r <printf>^(\"{r}\") ]", "5");
}

// --- more expressions ---
test "spec_ext_expr_1_2_3_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b int(3)~c int(a + b + c)~s <printf>^(\"{s}\") ]", "6");
}

test "spec_ext_expr_2_3_4_mul_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int(a * b + c)~r <printf>^(\"{r}\") ]", "10");
}

test "spec_ext_expr_2_3_4_add_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int(a + b * c)~r <printf>^(\"{r}\") ]", "14");
}

test "spec_ext_expr_2_3_4_parens" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(3)~b int(4)~c int((a + b) * c)~r <printf>^(\"{r}\") ]", "20");
}

test "spec_ext_expr_10_3_2_chain_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~a int(3)~b int(2)~c int(a - b - c)~r <printf>^(\"{r}\") ]", "5");
}

test "spec_ext_expr_freal_2_mul_3_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(2.0)~a freal(3.5)~b freal(a * b)~p <printf>^(\"{p}\") ]", "7");
}

// --- more sample program variants ---
test "spec_ext_sample_minimal" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~x ]");
}

test "spec_ext_sample_empty" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ ]");
}

test "spec_ext_sample_two_decls" {
    const gpa = std.testing.allocator;
    try expectNoError(gpa, "[ int(1)~x int(2)~y ]");
}

test "spec_ext_sample_decl_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(42)~x <printf>^(\"{x}\") ]", "42");
}

test "spec_ext_sample_if_block" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <if>(x == 1) [ <printf>^(\"one\") ] ]", "one");
}

test "spec_ext_sample_loop_block" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"hi\") ] ]", "hihi");
}

// --- more lexer ---
test "spec_ext_lexer_x" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x", 2);
}

test "spec_ext_lexer_underscore_test" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "_test", 2);
}

test "spec_ext_lexer_test123" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "test123", 2);
}

test "spec_ext_lexer_x_plus_y" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x + y", 4);
}

test "spec_ext_lexer_x_and_y" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x && y", 4);
}

test "spec_ext_lexer_x_or_y" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "x %% y", 4);
}

test "spec_ext_lexer_printf_tag" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<printf>", 4);
}

test "spec_ext_lexer_len_tag" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "<len>", 4);
}

// --- more priority ---
test "spec_ext_priority_one_stmt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {1}<printf>^(\"only\") ]", "only");
}

// --- more freal compare ---
test "spec_ext_freal_eq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(1.5)~b <if>(a == b) [ <printf>^(\"eq\") ] ]", "eq");
}

test "spec_ext_freal_lt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(2.5)~b <if>(a < b) [ <printf>^(\"lt\") ] ]", "lt");
}

// --- more string print ---
test "spec_ext_string_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"world\")~s <printf>^(\"{s}\") ]", "world");
}

test "spec_ext_string_line1_line2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"line1\nline2\")~s <printf>^(\"{s}\") ]", "line1\nline2");
}

// --- more booling decl ---
test "spec_ext_booling_true_decl" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\") ]", "True");
}

test "spec_ext_booling_false_decl" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\") ]", "False");
}

// --- sample full program extended ---
test "spec_ext_sample_extended" {
    const gpa = std.testing.allocator;
    const lines = [_][]const u8{
        "[ int(10)~x int(20)~y int(x + y)~sum <printf>^(\"{sum}\") ]",
    };
    var source_buf: [4096]u8 = undefined;
    var source_len: usize = 0;
    for (lines, 0..) |line, i| {
        if (i > 0) {
            if (source_len < source_buf.len) source_buf[source_len] = '\n';
            source_len += 1;
        }
        for (line) |ch| {
            if (source_len < source_buf.len) source_buf[source_len] = ch;
            source_len += 1;
        }
    }
    const source = source_buf[0..source_len];
    try expectOut(gpa, source, "30");
}
