//! Lexer and parser tests (frontend tier).
const std = @import("std");
const src = @import("src");
const lexer = src.lexer;
const parser = src.parser;
const diag_mod = src.diagnostics;

fn tokenizeAll(alloc: std.mem.Allocator, source: []const u8) ![]src.tokens.Token {
    var holder = diag_mod.Holder{ .source_text = source };
    return lexer.tokenize(alloc, "test.ko", source, &holder);
}

test "lexer produces sigils, tags and literals with spans" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const toks = try tokenizeAll(alloc, "int(10)~hp <printf>^(\"hi\\n\") | comment |");
    defer alloc.free(toks);
    // int ( 10 ) ~ hp
    try std.testing.expectEqual(src.tokens.Kind.ident, toks[0].kind);
    try std.testing.expectEqualStrings("int", toks[0].text);
    try std.testing.expectEqual(src.tokens.Kind.int_lit, toks[2].kind);
    try std.testing.expectEqual(src.tokens.Kind.tilde, toks[4].kind);
    var found_printf = false;
    for (toks) |t| {
        if (t.kind == .string_lit) try std.testing.expectEqualStrings("hi\\n", t.text);
        if (t.kind == .ident and std.mem.eql(u8, t.text, "printf")) found_printf = true;
    }
    try std.testing.expect(found_printf);
    try std.testing.expectEqual(src.tokens.Kind.eof, toks[toks.len - 1].kind);
}

test "lexer rejects unterminated string" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    var holder = diag_mod.Holder{ .source_text = "\"abc" };
    try std.testing.expectError(error.KoCompile, lexer.tokenize(alloc, "t.ko", "\"abc", &holder));
    try std.testing.expectEqualStrings("SyntaxError", holder.diags[0].kind);
}

test "parser builds program with func, class and main" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source =
        "add(int~a, int~b) [ <return>(a + b) ]\n" ++
        "Monster !class [ @private [ int(100)~hp ] ]\n" ++
        "[ int(~add(1, 2))~s ]\n";
    var holder = diag_mod.Holder{ .source_text = source };
    const toks = try tokenizeAll(alloc, source);
    defer alloc.free(toks);
    const prog = try parser.parse(alloc, toks, "test.ko", &holder);
    try std.testing.expectEqual(@as(usize, 1), prog.funcs.len);
    try std.testing.expectEqualStrings("add", prog.funcs[0].name);
    try std.testing.expectEqual(@as(usize, 2), prog.funcs[0].params.len);
    try std.testing.expectEqual(@as(usize, 1), prog.classes.len);
    try std.testing.expectEqualStrings("Monster", prog.classes[0].name);
    try std.testing.expectEqual(@as(usize, 1), prog.classes[0].fields.len);
    try std.testing.expect(prog.main_body != null);
    try std.testing.expectEqual(@as(usize, 1), prog.main_body.?.len);
}

test "parser handles dict literal, slice and generic clause" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source =
        "@girc(T: int|freal)\n" ++
        "ident(T~value) [ <return>(value) ]\n" ++
        "[ (1{'a'}, 2{'b'})~dic (1, 2, 3)~xs int(xs<0:2>)~sub ]\n";
    var holder = diag_mod.Holder{ .source_text = source };
    const toks = try tokenizeAll(alloc, source);
    defer alloc.free(toks);
    const prog = try parser.parse(alloc, toks, "test.ko", &holder);
    try std.testing.expectEqual(@as(usize, 1), prog.funcs.len);
    try std.testing.expectEqual(@as(usize, 1), prog.funcs[0].generic_params.len);
    try std.testing.expectEqualStrings("int|freal", prog.funcs[0].generic_params[0].bound);
    const body = prog.main_body.?;
    try std.testing.expectEqual(@as(usize, 3), body.len);
    try std.testing.expect(body[0].init != null and body[0].init.?.kind == .dict_lit);
}

test "parser reports syntax error for stray else" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const source = "[ <else> [ <printf>^(\"x\") ] ]";
    var holder = diag_mod.Holder{ .source_text = source };
    const toks = try tokenizeAll(alloc, source);
    defer alloc.free(toks);
    try std.testing.expectError(error.KoCompile, parser.parse(alloc, toks, "test.ko", &holder));
}
