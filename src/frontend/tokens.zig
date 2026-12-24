//! Token kinds produced by the lexer.
const std = @import("std");

pub const Kind = enum {
    eof,
    ident,
    int_lit,
    freal_lit,
    string_lit,
    backtick_ident,
    bool_lit,
    at,
    tilde,
    dollar,
    caret,
    amp_eq,
    and_and,
    or_or,
    eq,
    eq_eq,
    neq,
    bang,
    lt,
    gt,
    le,
    ge,
    plus,
    minus,
    star,
    slash,
    percent,
    amp,
    pipe,
    dot,
    lparen,
    rparen,
    lbracket,
    rbracket,
    lbrace,
    rbrace,
    comma,
    colon,
    fsuffix,
};

pub const Token = struct {
    kind: Kind,
    text: []const u8 = "",
    line: u32 = 1,
    col: u32 = 1,
    offset: u32 = 0,
};

pub fn isIdentStart(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
}

pub fn isIdentChar(c: u8) bool {
    return isIdentStart(c) or (c >= '0' and c <= '9');
}

pub fn isDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}
