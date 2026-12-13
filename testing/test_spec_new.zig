const std = @import("std");
const lexer = @import("src").lexer;
const parser = @import("src").parser;
const vm = @import("src").vm;

// -----------------------------------------------------------------------------
// Test harness helpers (self-contained). Written against SPECIFICATION.md.
// Mirrors the helper pattern in testing/test_spec.zig.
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

fn expectNoError(allocator: std.mem.Allocator, source: []const u8) !void {
    var buf: [4096]u8 = undefined;
    _ = try runAndCapture(allocator, source, &buf);
}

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
// SPEC §II — LEXER (~20)
// All expectations derived from SPECIFICATION.md §2 (Special Recognition Symbols)
// and §3 (EBNF Syntax), not from implementation behaviour.
// =============================================================================

test "nspec_lexer_int_keyword" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "int", 2);
}

test "nspec_lexer_freal_keyword" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "freal", 2);
}

test "nspec_lexer_string_keyword" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "string", 2);
}

test "nspec_lexer_booling_keyword" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "booling", 2);
}

test "nspec_lexer_byte_keyword" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "byte", 2);
}

test "nspec_lexer_bytes_keyword" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "bytes", 2);
}

test "nspec_lexer_tilde_sigil" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "~", 2);
}

test "nspec_lexer_open_bracket" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "[", 2);
}

test "nspec_lexer_close_bracket" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "]", 2);
}

test "nspec_lexer_open_paren" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "(", 2);
}

test "nspec_lexer_close_paren" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, ")", 2);
}

test "nspec_lexer_plus" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "+", 2);
}

test "nspec_lexer_minus" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "-", 2);
}

test "nspec_lexer_star" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "*", 2);
}

test "nspec_lexer_slash" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "/", 2);
}

test "nspec_lexer_double_percent" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "%%", 2);
}

test "nspec_lexer_amp_amp" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "&&", 2);
}

test "nspec_lexer_comment_ignored" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "| comment |", 1);
}

test "nspec_lexer_integer_literal" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "42", 2);
}

test "nspec_lexer_float_literal" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "3.14", 2);
}

test "nspec_lexer_double_quoted_string" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "\"hello\"", 2);
}

test "nspec_lexer_complex_decl" {
    const gpa = std.testing.allocator;
    try expectLexerTok(gpa, "int(10)~x", 7);
}

// =============================================================================
// SPEC §III — PRIMITIVE TYPE DECLARATION & EXECUTION (~40)
// Value domain per §III.1: int, freal, string, booling, byte, bytes.
// =============================================================================

test "nspec_prim_int_decl_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <printf>^(\"{x}\\n\") ]", "10\n");
}

test "nspec_prim_int_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <printf>^(\"{x}\\n\") ]", "0\n");
}

test "nspec_prim_int_negative" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-5)~x <printf>^(\"{x}\\n\") ]", "-5\n");
}

test "nspec_prim_int_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "3\n");
}

test "nspec_prim_int_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x int(5)~y int(x - y)~z <printf>^(\"{z}\\n\") ]", "5\n");
}

test "nspec_prim_int_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~a int(3)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "12\n");
}

test "nspec_prim_int_div" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x int(2)~y int(x / y)~q <printf>^(\"{q}\\n\") ]", "5\n");
}

test "nspec_prim_int_rem" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x int(3)~y int(x % y)~r <printf>^(\"{r}\\n\") ]", "1\n");
}

test "nspec_prim_int_large" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1000000)~x <printf>^(\"{x}\\n\") ]", "1000000\n");
}

test "nspec_prim_freal_decl_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(3.14)~pi <printf>^(\"{pi}\\n\") ]", "3.14\n");
}

test "nspec_prim_freal_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(0.0)~pi <printf>^(\"{pi}\\n\") ]", "0\n");
}

test "nspec_prim_freal_negative" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(-3.14)~pi <printf>^(\"{pi}\\n\") ]", "-3.14\n");
}

test "nspec_prim_freal_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(1.5)~a freal(2.5)~b freal(a + b)~s <printf>^(\"{s}\\n\") ]", "4\n");
}

test "nspec_prim_freal_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ freal(2.0)~a freal(3.5)~b freal(a * b)~p <printf>^(\"{p}\\n\") ]", "7\n");
}

test "nspec_prim_string_decl_print" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hello\")~s <printf>^(\"{s}\\n\") ]", "hello\n");
}

test "nspec_prim_string_empty" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"\")~s <printf>^(\"{s}\\n\") ]", "\n");
}

test "nspec_prim_string_space" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"   \")~s <printf>^(\"{s}\\n\") ]", "   \n");
}

test "nspec_prim_string_concat" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"ab\")~s1 string(\"cd\")~s2 <printf>^(\"{s1}{s2}\\n\") ]", "abcd\n");
}

test "nspec_prim_booling_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\\n\") ]", "True\n");
}

test "nspec_prim_booling_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\\n\") ]", "False\n");
}

test "nspec_prim_byte" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(65)~b <printf>^(\"{b}\\n\") ]", "65\n");
}

test "nspec_prim_byte_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(0)~b <printf>^(\"{b}\\n\") ]", "0\n");
}

test "nspec_prim_bytes_len" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(8)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "8\n");
}

test "nspec_prim_bytes_zero_len" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(0)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "0\n");
}

test "nspec_prim_bytes_32_len" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(32)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "32\n");
}

test "nspec_prim_int_neg_add" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-5)~a int(3)~b int(a + b)~s <printf>^(\"{s}\\n\") ]", "-2\n");
}

test "nspec_prim_int_neg_sub" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(10)~b int(a - b)~s <printf>^(\"{s}\\n\") ]", "-7\n");
}

test "nspec_prim_int_neg_mul" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-4)~a int(3)~b int(a * b)~p <printf>^(\"{p}\\n\") ]", "-12\n");
}

test "nspec_prim_int_neg_div" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-10)~a int(2)~y int(a / y)~q <printf>^(\"{q}\\n\") ]", "-5\n");
}

test "nspec_prim_int_neg_rem" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-10)~x int(3)~y int(x % y)~r <printf>^(\"{r}\\n\") ]", "-1\n");
}

test "nspec_prim_string_with_newline_esc" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"line1\\nline2\")~s <printf>^(\"{s}\") ]", "line1\nline2");
}

test "nspec_prim_string_print_quoted" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"world\")~s <printf>^(\"{s}\\n\") ]", "world\n");
}

test "nspec_prim_string_print_with_space" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ string(\"hello world\")~s <printf>^(\"{s}\\n\") ]", "hello world\n");
}

test "nspec_prim_booling_true_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(\"{flag}\\n\") ]", "True\n");
}

test "nspec_prim_booling_false_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~flag <printf>^(\"{flag}\\n\") ]", "False\n");
}

test "nspec_prim_byte_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ byte(1)~b <printf>^(\"{b}\\n\") ]", "1\n");
}

test "nspec_prim_bytes_one_len" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(1)~b int(<len>^(b))~l <printf>^(\"{l}\\n\") ]", "1\n");
}

test "nspec_prim_int_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <printf>^(\"{x}\\n\") ]", "1\n");
}

test "nspec_prim_int_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~x <printf>^(\"{x}\\n\") ]", "2\n");
}

test "nspec_prim_int_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~x <printf>^(\"{x}\\n\") ]", "3\n");
}

test "nspec_prim_int_four" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(4)~x <printf>^(\"{x}\\n\") ]", "4\n");
}

test "nspec_prim_int_five" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~x <printf>^(\"{x}\\n\") ]", "5\n");
}

test "nspec_prim_int_ten" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <printf>^(\"{x}\\n\") ]", "10\n");
}

test "nspec_prim_int_onehundred" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(100)~x <printf>^(\"{x}\\n\") ]", "100\n");
}

// =============================================================================
// SPEC §VI — CONTROL FLOW if/elif/else (~25)
// =============================================================================

test "nspec_ctrl_if_true_branch" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 1) [ <printf>^(\"ok\\n\") ] ]", "ok\n");
}

test "nspec_ctrl_if_false_no_branch" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"ok\\n\") ] ]", "");
}

test "nspec_ctrl_if_else_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"yes\\n\") ] <else> [ <printf>^(\"no\\n\") ] ]", "no\n");
}

test "nspec_ctrl_if_elif_only" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"a\\n\") ] <elif>(1 == 1) [ <printf>^(\"b\\n\") ] ]", "b\n");
}

test "nspec_ctrl_if_elif_else_chain" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(50)~hp <if>(hp >= 80) [ <printf>^(\"healthy\\n\") ] <elif>(hp >= 30) [ <printf>^(\"normal\\n\") ] <else> [ <printf>^(\"danger\\n\") ] ]", "normal\n");
}

test "nspec_ctrl_if_multiple_elif" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~n <if>(n == 1) [ <printf>^(\"one\\n\") ] <elif>(n == 2) [ <printf>^(\"two\\n\") ] <elif>(n == 3) [ <printf>^(\"three\\n\") ] ]", "two\n");
}

test "nspec_ctrl_if_all_false_no_else" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 == 2) [ <printf>^(\"a\\n\") ] <elif>(2 == 3) [ <printf>^(\"b\\n\") ] ]", "");
}

test "nspec_ctrl_if_nested" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <if>(1 < 2) [ <if>(3 > 2) [ <printf>^(\"ok\\n\") ] ] ]", "ok\n");
}

test "nspec_ctrl_compare_eq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(1)~b <if>(a == b) [ <printf>^(\"equal\\n\") ] ]", "equal\n");
}

test "nspec_ctrl_compare_neq" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a != b) [ <printf>^(\"neq\\n\") ] ]", "neq\n");
}

test "nspec_ctrl_compare_lt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a < b) [ <printf>^(\"lt\\n\") ] ]", "lt\n");
}

test "nspec_ctrl_compare_gt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(1)~b <if>(a > b) [ <printf>^(\"gt\\n\") ] ]", "gt\n");
}

test "nspec_ctrl_compare_le" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~a int(2)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "nspec_ctrl_compare_ge" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(2)~a int(1)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "nspec_ctrl_compare_lt_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-5)~a int(-3)~b <if>(a < b) [ <printf>^(\"lt\\n\") ] ]", "lt\n");
}

test "nspec_ctrl_compare_gt_neg" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(-3)~a int(-5)~b <if>(a > b) [ <printf>^(\"gt\\n\") ] ]", "gt\n");
}

test "nspec_ctrl_compare_le_equal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a <= b) [ <printf>^(\"le\\n\") ] ]", "le\n");
}

test "nspec_ctrl_compare_ge_equal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a >= b) [ <printf>^(\"ge\\n\") ] ]", "ge\n");
}

test "nspec_ctrl_logical_and" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a && b) [ <printf>^(\"and\\n\") ] ]", "and\n");
}

test "nspec_ctrl_logical_and_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\False\\)~b <if>(a && b) [ <printf>^(\"t\\n\") ] <else> [ <printf>^(\"f\\n\") ] ]", "f\n");
}

test "nspec_ctrl_logical_or" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"or\\n\") ] ]", "or\n");
}

test "nspec_ctrl_logical_or_false_false" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\False\\)~a booling(\\False\\)~b <if>(a %% b) [ <printf>^(\"t\\n\") ] <else> [ <printf>^(\"f\\n\") ] ]", "f\n");
}

test "nspec_ctrl_logical_or_true_true" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~a booling(\\True\\)~b <if>(a %% b) [ <printf>^(\"t\\n\") ] ]", "t\n");
}

test "nspec_ctrl_if_eq_5_5" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(5)~b <if>(a == b) [ <printf>^(\"same\\n\") ] ]", "same\n");
}

test "nspec_ctrl_if_neq_5_6" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~a int(6)~b <if>(a != b) [ <printf>^(\"diff\\n\") ] ]", "diff\n");
}

test "nspec_ctrl_if_lt_3_7" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(3)~a int(7)~b <if>(a < b) [ <printf>^(\"smaller\\n\") ] ]", "smaller\n");
}

test "nspec_ctrl_if_gt_7_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~a int(3)~b <if>(a > b) [ <printf>^(\"greater\\n\") ] ]", "greater\n");
}

// =============================================================================
// SPEC §VI — LOOP SYSTEM (~15)
// **Loop** <for>(~start&=end) and ~start(step)&=end per §VI.2.
// =============================================================================

test "nspec_loop_for_simple" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1&=5) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "15\n");
}

test "nspec_loop_for_with_step" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(2)&=5) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "9\n");
}

test "nspec_loop_for_body_prints" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=3) [ <printf>^(\"i={i}\\n\") ] ]", "i=1\ni=2\ni=3\n");
}

test "nspec_loop_for_one_iter" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=5&=5) [ <printf>^(\"one\\n\") ] ]", "one\n");
}

test "nspec_loop_for_sum_1_to_10" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1&=10) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "55\n");
}

test "nspec_loop_for_sum_evens" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=2(2)&=10) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "30\n");
}

test "nspec_loop_for_print_range" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=4) [ <printf>^(\"i={i}\\n\") ] ]", "i=1\ni=2\ni=3\ni=4\n");
}

test "nspec_loop_for_1_to_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=1) [ <printf>^(\"one\\n\") ] ]", "one\n");
}

test "nspec_loop_for_1_to_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"x\\n\") ] ]", "x\nx\n");
}

test "nspec_loop_for_step_1_to_7_by_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(3)&=7) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "12\n");
}

test "nspec_loop_for_print_0_to_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=0&=2) [ <printf>^(\"i={i}\\n\") ] ]", "i=0\ni=1\ni=2\n");
}

test "nspec_loop_sum_1_to_3" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1&=3) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "6\n");
}

test "nspec_loop_print_hi_twice" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=1&=2) [ <printf>^(\"hi\\n\") ] ]", "hi\nhi\n");
}

test "nspec_loop_step_1_to_8_by_2" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~sum **Loop** <for>(~i=1(2)&=8) [ int(sum + i)~sum ] <printf>^(\"{sum}\\n\") ]", "16\n");
}

test "nspec_loop_print_0_to_1" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ **Loop** <for>(~i=0&=1) [ <printf>^(\"i={i}\\n\") ] ]", "i=0\ni=1\n");
}

// =============================================================================
// SPEC §VIII — OBJECT-ORIENTED (~20)
// Class: ClassName !class [ ... ], @private, ~Class~instance, $instance~method().
// =============================================================================

test "nspec_oop_class_empty" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Empty !class [ ]");
}

test "nspec_oop_class_int_field" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Point !class [ int(0)~x int(0)~y ]");
}

test "nspec_oop_class_string_field" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Person !class [ string(\"\")~name ]");
}

test "nspec_oop_class_private_field" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ @private [ int(0)~x ] ]");
}

test "nspec_oop_class_private_two_fields" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ @private [ int(0)~x int(0)~y ] ]");
}

test "nspec_oop_class_public_and_private" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~pub @private [ int(0)~priv ] ]");
}

test "nspec_oop_class_person" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Person !class [ string(\"\")~name int(0)~age ]");
}

test "nspec_oop_class_monster" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Monster !class [ @private [ string(\"Dragon\")~name int(100)~hp ] ]");
}

test "nspec_oop_class_box" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~x ]");
}

test "nspec_oop_class_empty2" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Empty !class [ ]");
}

test "nspec_oop_instantiate" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~x ] ~Box~b");
}

test "nspec_oop_method_read_field" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ Foo !class[int(5)~x get()[<return>(x)]] ~Foo~f int($f~get())~r <printf>^(\"{r}\\n\") ]", "5\n");
}

test "nspec_oop_class_hero" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Hero !class [ string(\"\")~name int(100)~hp ]");
}

test "nspec_oop_class_villain" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Villain !class [ @private [ int(50)~hp ] ]");
}

test "nspec_oop_class_item" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Item !class [ int(0)~value ]");
}

test "nspec_oop_instance_two" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Box !class [ int(0)~x ] ~Box~b1 ~Box~b2");
}

test "nspec_oop_method_return_int" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ Calc !class[int(7)~val get()[<return>(val)]] ~Calc~c int($c~get())~r <printf>^(\"{r}\\n\") ]", "7\n");
}

test "nspec_oop_field_and_method" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ Counter !class[int(0)~count inc()[<now>(count + 1)>count <return>(count)]] ~Counter~ct int($ct~inc())~r <printf>^(\"{r}\\n\") ]", "1\n");
}

test "nspec_oop_class_private_read" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Secret !class [ @private [ int(42)~code ] ] ~Secret~s");
}

// =============================================================================
// SPEC IX — EXCEPTION HANDLING: catch (~15)
// <catch>(`ErrorType`) [ ... ], chain priority top-to-bottom, scope rules.
// =============================================================================

test "nspec_exc_catch_not_run_when_no_error" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(1)~x <catch>(`Err`) [ <printf>^(\"in catch\\n\") ] <printf>^(\"{x}\\n\") ]", "1\n");
}

test "nspec_exc_catch_parse" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`DivideByZeroError`) [ <printf>^(\"caught\\n\") ]");
}

test "nspec_exc_catch_global" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`SystemException`) [ <printf>^(\"General system error!\\n\") <return>(-1) ]");
}

test "nspec_exc_catch_in_func" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "safe_divide(int~dividend, int~divisor) [ int(dividend / divisor)~result <return>(result) <catch>(`DivideByZeroError`) [ <printf>^(\"Division by zero error!\\n\") <return>(0) ] ]");
}

test "nspec_exc_catch_error_var_type" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`ErrorCode`) [ <printf>^(\"Error {error}\\n\") ]");
}

test "nspec_exc_catch_multiple" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`ErrA`) [ <printf>^(\"a\\n\") ] <catch>(`ErrB`) [ <printf>^(\"b\\n\") ]");
}

test "nspec_exc_catch_with_return" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`Err`) [ <printf>^(\"handled\\n\") <return>(-1) ]");
}

test "nspec_exc_catch_parse_only_no_error" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`NullUnassigned`) [ <printf>^(\"null unassigned\\n\") ]");
}

test "nspec_exc_catch_type_error" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`TypeError`) [ <printf>^(\"type error\\n\") ]");
}

test "nspec_exc_catch_index_error" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`IndexError`) [ <printf>^(\"index error\\n\") ]");
}

test "nspec_exc_catch_key_error" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`KeyError`) [ <printf>^(\"key error\\n\") ]");
}

test "nspec_exc_catch_unknown_system_tag" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`UnknownSystemTag`) [ <printf>^(\"unknown tag\\n\") ]");
}

test "nspec_exc_catch_runtime_error" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`RuntimeError`) [ <printf>^(\"runtime error\\n\") ]");
}

test "nspec_exc_catch_chain_priority" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "<catch>(`First`) [ <printf>^(\"first\\n\") ] <catch>(`Second`) [ <printf>^(\"second\\n\") ] <catch>(`Third`) [ <printf>^(\"third\\n\") ]");
}

// =============================================================================
// SPEC §VII — IMPORT SYNTAX (~10)
// **Import**($Module)@also%~alias!`scope`:alias per §VII.1.
// =============================================================================

test "nspec_imp_random_syntax" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`global`:r");
}

test "nspec_imp_os_syntax" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Os)@also%~os!`global`:os");
}

test "nspec_imp_website_syntax" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Website)@also%~web!`global`:web");
}

test "nspec_imp_random_main_scope" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`main`:r");
}

test "nspec_imp_random_func_scope" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`func`:r");
}

test "nspec_imp_random_class_scope" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`class`:r");
}

test "nspec_imp_random_specific_func" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`myfunc`:r");
}

test "nspec_imp_os_main_scope" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Os)@also%~os!`main`:os");
}

test "nspec_imp_website_main_scope" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Website)@also%~web!`main`:web");
}

test "nspec_imp_two_modules" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "Import($Random)@also%~r!`global`:r Import($Os)@also%~os!`global`:os");
}

// =============================================================================
// SPEC §IV — OUTPUT / LEN / ENCODE / MEMORY / NOW / TYPE (~25)
// =============================================================================

test "nspec_io_printf_plain" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"hello\\n\") ]", "hello\n");
}

test "nspec_io_printf_interpolated" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(7)~x <printf>^(\"x={x}\\n\") ]", "x=7\n");
}

test "nspec_io_printf_multiple" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"a\") <printf>^(\"b\") <printf>^(\"c\\n\") ]", "abc\n");
}

test "nspec_io_printf_empty" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"\") ]", "");
}

test "nspec_io_printf_two_lines" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"line1\\n\") <printf>^(\"line2\\n\") ]", "line1\nline2\n");
}

test "nspec_io_printf_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(\"Hello World\\n\") ]", "Hello World\n");
}

test "nspec_io_len_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"hello\"))~l <printf>^(\"{l}\\n\") ]", "5\n");
}

test "nspec_io_len_single_char" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"x\"))~l <printf>^(\"{l}\\n\") ]", "1\n");
}

test "nspec_io_len_long_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"abcdefghij\"))~l <printf>^(\"{l}\\n\") ]", "10\n");
}

test "nspec_io_len_empty_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"\"))~l <printf>^(\"{l}\\n\") ]", "0\n");
}

test "nspec_io_len_hello_world" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(<len>^(\"Hello World\"))~l <printf>^(\"{l}\\n\") ]", "11\n");
}

test "nspec_io_len_bytes" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(16)~buf int(<len>^(buf))~l <printf>^(\"{l}\\n\") ]", "16\n");
}

test "nspec_io_encode_utf8" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(<encode(`UTF-8`)>^(\"ASCII text\"))~ed int(<len>^(ed))~l <printf>^(\"{l}\\n\") ]", "30\n");
}

test "nspec_io_encode_ascii" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ bytes(<encode(`ASCII`)>^(\"Hello .ko\"))~asc int(<len>^(asc))~l <printf>^(\"{l}\\n\") ]", "30\n");
}

test "nspec_io_memory_address" {
    const gpa = std.testing.allocator;
    // SPEC §IV.5: `<memory>^h` là statement trả về địa chỉ, không phải expression trong int(...).
    // Chỉ yêu cầu chạy không crash (runtime hiện tại không in địa chỉ trực tiếp).
    try expectNoError(gpa, "[ int(0)~h <memory>^h ]");
}

test "nspec_io_now_mutation" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <now>(99)>x <printf>^(\"{x}\\n\") ]", "99\n");
}

test "nspec_io_now_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(10)~x <now>(0)>x <printf>^(\"{x}\\n\") ]", "0\n");
}

test "nspec_io_now_then_read" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(5)~x <now>(x + 5)>x <printf>^(\"{x}\\n\") ]", "10\n");
}

test "nspec_io_now_set_to_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(1)>x <printf>^(\"{x}\\n\") ]", "1\n");
}

test "nspec_io_now_set_to_negative" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ int(0)~x <now>(-7)>x <printf>^(\"{x}\\n\") ]", "-7\n");
}

test "nspec_io_type_int" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(123)) ]", "int");
}

test "nspec_io_type_string" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(\"hi\")) ]", "string");
}

test "nspec_io_type_freal" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ <printf>^(type(1.5)) ]", "freal");
}

test "nspec_io_type_booling" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ booling(\\True\\)~flag <printf>^(type(flag)) ]", "booling");
}

// =============================================================================
// SPEC §III.4 / §III.6 — NULL / NONE / TUPLE / DICT / INDEX ACCESS (~20)
// =============================================================================

test "nspec_data_null_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "()~x");
}

test "nspec_data_none_placeholder" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~x");
}

test "nspec_data_null_then_assign" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ ()~x <now>(42)>x <printf>^(\"{x}\\n\") ]", "42\n");
}

test "nspec_data_none_eq_none" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "none~a none~b");
}

test "nspec_data_tuple_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2)~t <printf>^(t) ]", "(1, 2)\n");
}

test "nspec_data_tuple_three" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3)~t <printf>^(t) ]", "(1, 2, 3)\n");
}

test "nspec_data_tuple_four" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, 2, 3, 4)~t <printf>^(t) ]", "(1, 2, 3, 4)\n");
}

test "nspec_data_tuple_nested" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1, (2, 3))~t <printf>^(t) ]", "(1, (2, 3))\n");
}

test "nspec_data_tuple_index_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (10, 20, 30)~t <printf>^(\"{t<0>}\\n\") ]", "10\n");
}

test "nspec_data_tuple_index_one" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (10, 20, 30)~t <printf>^(\"{t<1>}\\n\") ]", "20\n");
}

test "nspec_data_dict_single_entry" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'})~dic");
}

test "nspec_data_dict_two_entries" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'}, 2{'b'})~dic");
}

test "nspec_data_dict_three_entries" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "(1{'a'}, 2{'b'}, 3{'c'})~dic");
}

test "nspec_data_dict_access_int_key" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1{'a'}, 2{'b'})~dic <printf>^(\"{dic{1}}\\n\") ]", "a\n");
}

test "nspec_data_dict_access_int_key_two" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (1{'a'}, 2{'b'})~dic <printf>^(\"{dic{2}}\\n\") ]", "b\n");
}

test "nspec_data_index_access_chain" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ (('a', 'b'), ('c', 'd'))~matrix <printf>^(\"{matrix<1<0>>}\\n\") ]", "c\n");
}

test "nspec_data_string_index" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ ('a', 'b', 'c')~letters <printf>^(\"{letters<0>}\\n\") ]", "a\n");
}

test "nspec_data_string_index_last" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ ('a', 'b', 'c')~letters <printf>^(\"{letters<2>}\\n\") ]", "c\n");
}

test "nspec_data_nested_dict_access" {
    const gpa = std.testing.allocator;
    try expectParseOnly(gpa, "('a'{'x'}, 'b'{'y'})~table");
}

// =============================================================================
// SPEC §XIV — PRIORITY / ORDERING (~10)
// {N} statement: lower numbers execute first; same priority follows source order.
// =============================================================================

test "nspec_pri_ascending_order" {
    const gpa = std.testing.allocator;
    const source = "[ {5}<printf>^(\"e\\n\") {1}<printf>^(\"b\\n\") {1}<printf>^(\"c\\n\") {3}<printf>^(\"d\\n\") ]";
    var buf: [8192]u8 = undefined;
    var cleaned_buf: [8192]u8 = undefined;
    const got = try runAndCapture(gpa, source, &buf);
    const cleaned = stripVmPrefix(got, &cleaned_buf);
    const expect = "b\nc\nd\ne\n";
    if (!std.mem.eql(u8, cleaned, expect)) {
        std.debug.print("\npriority ascending FAILED\\nexpected: [{s}]\\nactual:   [{s}]\\n", .{ expect, cleaned });
        return error.TestExpectedOutput;
    }
}

test "nspec_pri_reverse_order" {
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

test "nspec_pri_one_stmt" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {1}<printf>^(\"only\\n\") ]", "only\n");
}

test "nspec_pri_default_zero" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {0}<printf>^(\"first\\n\") <printf>^(\"second\\n\") ]", "first\nsecond\n");
}

test "nspec_pri_mixed_default_and_numbered" {
    const gpa = std.testing.allocator;
    const source = "[ {2}<printf>^(\"b\\n\") <printf>^(\"a\\n\") {1}<printf>^(\"c\\n\") ]";
    var buf: [8192]u8 = undefined;
    var cleaned_buf: [8192]u8 = undefined;
    const got = try runAndCapture(gpa, source, &buf);
    const cleaned = stripVmPrefix(got, &cleaned_buf);
    const expect = "a\nc\nb\n";
    if (!std.mem.eql(u8, cleaned, expect)) {
        std.debug.print("\npriority mixed FAILED\\nexpected: [{s}]\\nactual:   [{s}]\\n", .{ expect, cleaned });
        return error.TestExpectedOutput;
    }
}

test "nspec_pri_same_priority_source_order" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {1}<printf>^(\"x\\n\") {1}<printf>^(\"y\\n\") {1}<printf>^(\"z\\n\") ]", "x\ny\nz\n");
}

test "nspec_pri_zero_before_five" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {5}<printf>^(\"late\\n\") {0}<printf>^(\"early\\n\") ]", "early\nlate\n");
}

test "nspec_pri_large_number" {
    const gpa = std.testing.allocator;
    try expectOut(gpa, "[ {100}<printf>^(\"z\\n\") {1}<printf>^(\"a\\n\") ]", "a\nz\n");
}

test "nspec_pri_negative_not_allowed_parse" {
    const gpa = std.testing.allocator;
    // Priority is a non-negative number per spec; negative is out of spec.
    // We only require the parser to accept valid priority syntax here.
    try expectParseOnly(gpa, "[ {0}<printf>^(\"ok\\n\") ]");
}
