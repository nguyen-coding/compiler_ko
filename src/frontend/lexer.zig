//! DFA scanner: source text -> token stream with source spans.
//! Pipe comments must close on the same line; a lone pipe is emitted as
//! a token (used by generic bounds such as int|freal).
const std = @import("std");
const tokens = @import("tokens.zig");
const diag_mod = @import("../diagnostics.zig");

pub const Token = tokens.Token;
pub const Kind = tokens.Kind;

pub const Lexer = struct {
    alloc: std.mem.Allocator,
    text: []const u8,
    source_name: []const u8,
    holder: *diag_mod.Holder,
    pos: usize = 0,
    line: u32 = 1,
    col: u32 = 1,

    fn err(self: *Lexer, msg: []const u8, line: u32, col: u32) diag_mod.CompileError {
        return self.holder.setSyn(msg, line, col, self.source_name);
    }

    fn peek(self: *const Lexer, ahead: usize) ?u8 {
        const idx = self.pos + ahead;
        if (idx >= self.text.len) return null;
        return self.text[idx];
    }

    fn advance(self: *Lexer) ?u8 {
        if (self.pos >= self.text.len) return null;
        const c = self.text[self.pos];
        self.pos += 1;
        if (c == '\n') {
            self.line += 1;
            self.col = 1;
        } else {
            self.col += 1;
        }
        return c;
    }

    pub fn tokenize(alloc: std.mem.Allocator, source_name: []const u8, text: []const u8, holder: *diag_mod.Holder) diag_mod.CompileError![]Token {
        var lx = Lexer{ .alloc = alloc, .text = text, .source_name = source_name, .holder = holder };
        var out: std.ArrayList(Token) = .empty;
        errdefer out.deinit(alloc);
        while (true) {
            const tok = try lx.nextToken();
            out.append(alloc, tok) catch return error.KoCompile;
            if (tok.kind == .eof) break;
        }
        return out.toOwnedSlice(alloc) catch return error.KoCompile;
    }

    fn nextToken(self: *Lexer) diag_mod.CompileError!Token {
        while (self.pos < self.text.len) {
            const c = self.text[self.pos];
            if (c == ' ' or c == '\t' or c == '\r' or c == ';') {
                _ = self.advance();
                continue;
            }
            if (c == '\n') {
                _ = self.advance();
                continue;
            }
            if (c == '#') {
                while (self.pos < self.text.len and self.text[self.pos] != '\n') _ = self.advance();
                continue;
            }
            if (c == '|') {
                const start_line = self.line;
                const start_col = self.col;
                const prev_is_ident = self.pos > 0 and tokens.isIdentChar(self.text[self.pos - 1]);
                const next_is_ident = self.peek(1) != null and tokens.isIdentStart(self.peek(1).?);
                if (prev_is_ident and next_is_ident) {
                    const off: u32 = @intCast(self.pos);
                    _ = self.advance();
                    return Token{ .kind = .pipe, .line = start_line, .col = start_col, .offset = off };
                }
                var look = self.pos + 1;
                var found_close = false;
                while (look < self.text.len and self.text[look] != '\n') : (look += 1) {
                    if (self.text[look] == '|') {
                        found_close = true;
                        break;
                    }
                }
                if (!found_close) {
                    _ = self.advance();
                    return Token{ .kind = .pipe, .line = start_line, .col = start_col, .offset = @intCast(self.pos - 1) };
                }
                _ = self.advance();
                while (self.pos < self.text.len) {
                    const ch = self.advance().?;
                    if (ch == '|') break;
                }
                continue;
            }
            break;
        }

        const start_line = self.line;
        const start_col = self.col;
        const start_off: u32 = @intCast(self.pos);
        const c = self.peek(0) orelse return Token{ .kind = .eof, .line = start_line, .col = start_col, .offset = start_off };

        if (c == '"' or c == '\'') {
            const quote = self.advance().?;
            const content_start = self.pos;
            var brace_depth: i32 = 0;
            while (self.pos < self.text.len) {
                const ch = self.text[self.pos];
                if (ch == '\n') return self.err("unterminated string literal", start_line, start_col);
                if (ch == '\\') {
                    _ = self.advance();
                    if (self.pos < self.text.len) _ = self.advance();
                    continue;
                }
                if (quote == '"' and brace_depth > 0 and (ch == '"' or ch == '\'')) {
                    const inner_quote = self.advance().?;
                    while (self.pos < self.text.len and self.text[self.pos] != inner_quote) {
                        if (self.text[self.pos] == '\n') return self.err("unterminated string literal", start_line, start_col);
                        if (self.text[self.pos] == '\\') {
                            _ = self.advance();
                            if (self.pos < self.text.len) _ = self.advance();
                            continue;
                        }
                        _ = self.advance();
                    }
                    if (self.pos >= self.text.len) return self.err("unterminated string literal", start_line, start_col);
                    _ = self.advance();
                    continue;
                }
                if (quote == '"') {
                    if (ch == '{') brace_depth += 1;
                    if (ch == '}' and brace_depth > 0) brace_depth -= 1;
                }
                if (ch == quote) {
                    const content_end = self.pos;
                    _ = self.advance();
                    return Token{ .kind = .string_lit, .text = self.text[content_start..content_end], .line = start_line, .col = start_col, .offset = start_off };
                }
                _ = self.advance();
            }
            return self.err("unterminated string literal", start_line, start_col);
        }

        if (c == '`') {
            _ = self.advance();
            const content_start = self.pos;
            while (self.pos < self.text.len and self.text[self.pos] != '`') {
                if (self.text[self.pos] == '\n') return self.err("unterminated backtick identifier", start_line, start_col);
                _ = self.advance();
            }
            if (self.pos >= self.text.len) return self.err("unterminated backtick identifier", start_line, start_col);
            const content_end = self.pos;
            _ = self.advance();
            return Token{ .kind = .backtick_ident, .text = self.text[content_start..content_end], .line = start_line, .col = start_col, .offset = start_off };
        }

        if (c == '\\') {
            _ = self.advance();
            const id_start = self.pos;
            while (self.pos < self.text.len and tokens.isIdentChar(self.text[self.pos])) _ = self.advance();
            const word = self.text[id_start..self.pos];
            if (self.peek(0) == '\\') {
                _ = self.advance();
                if (std.mem.eql(u8, word, "True") or std.mem.eql(u8, word, "False")) {
                    return Token{ .kind = .bool_lit, .text = word, .line = start_line, .col = start_col, .offset = start_off };
                }
                return self.err("invalid bool literal", start_line, start_col);
            }
            return self.err("invalid escape outside string", start_line, start_col);
        }

        if (tokens.isDigit(c) or (c == '.' and (self.peek(1) != null and tokens.isDigit(self.peek(1).?)))) {
            var is_float = false;
            if (c == '.') is_float = true;
            while (self.pos < self.text.len and tokens.isDigit(self.text[self.pos])) _ = self.advance();
            if (self.pos < self.text.len and self.text[self.pos] == '.') {
                const after = self.peek(1);
                if (after != null and tokens.isDigit(after.?)) {
                    is_float = true;
                    _ = self.advance();
                    while (self.pos < self.text.len and tokens.isDigit(self.text[self.pos])) _ = self.advance();
                }
            }
            if (self.pos < self.text.len and (self.text[self.pos] == 'e' or self.text[self.pos] == 'E')) {
                var look = self.pos + 1;
                if (look < self.text.len and (self.text[look] == '+' or self.text[look] == '-')) look += 1;
                if (look < self.text.len and tokens.isDigit(self.text[look])) {
                    is_float = true;
                    _ = self.advance();
                    if (self.pos < self.text.len and (self.text[self.pos] == '+' or self.text[self.pos] == '-')) _ = self.advance();
                    while (self.pos < self.text.len and tokens.isDigit(self.text[self.pos])) _ = self.advance();
                }
            }
            return Token{ .kind = if (is_float) .freal_lit else .int_lit, .text = self.text[start_off..self.pos], .line = start_line, .col = start_col, .offset = start_off };
        }

        if (tokens.isIdentStart(c)) {
            while (self.pos < self.text.len and tokens.isIdentChar(self.text[self.pos])) _ = self.advance();
            const word = self.text[start_off..self.pos];
            if (std.mem.eql(u8, word, "f") and self.peek(0) == '"') {
                _ = self.advance();
                const content_start = self.pos;
                while (self.pos < self.text.len and self.text[self.pos] != '"') {
                    if (self.text[self.pos] == '\n') return self.err("unterminated print suffix", start_line, start_col);
                    _ = self.advance();
                }
                if (self.pos >= self.text.len) return self.err("unterminated print suffix", start_line, start_col);
                const content_end = self.pos;
                _ = self.advance();
                return Token{ .kind = .fsuffix, .text = self.text[content_start..content_end], .line = start_line, .col = start_col, .offset = start_off };
            }
            return Token{ .kind = .ident, .text = word, .line = start_line, .col = start_col, .offset = start_off };
        }

        _ = self.advance();
        const two = self.peek(0) orelse 0;
        switch (c) {
            '@' => return Token{ .kind = .at, .line = start_line, .col = start_col, .offset = start_off },
            '~' => return Token{ .kind = .tilde, .line = start_line, .col = start_col, .offset = start_off },
            '$' => return Token{ .kind = .dollar, .line = start_line, .col = start_col, .offset = start_off },
            '^' => return Token{ .kind = .caret, .line = start_line, .col = start_col, .offset = start_off },
            '=' => {
                if (two == '=') {
                    _ = self.advance();
                    return Token{ .kind = .eq_eq, .line = start_line, .col = start_col, .offset = start_off };
                }
                return Token{ .kind = .eq, .line = start_line, .col = start_col, .offset = start_off };
            },
            '!' => {
                if (two == '=') {
                    _ = self.advance();
                    return Token{ .kind = .neq, .line = start_line, .col = start_col, .offset = start_off };
                }
                return Token{ .kind = .bang, .line = start_line, .col = start_col, .offset = start_off };
            },
            '<' => {
                if (two == '=') {
                    _ = self.advance();
                    return Token{ .kind = .le, .line = start_line, .col = start_col, .offset = start_off };
                }
                return Token{ .kind = .lt, .line = start_line, .col = start_col, .offset = start_off };
            },
            '>' => {
                if (two == '=') {
                    _ = self.advance();
                    return Token{ .kind = .ge, .line = start_line, .col = start_col, .offset = start_off };
                }
                return Token{ .kind = .gt, .line = start_line, .col = start_col, .offset = start_off };
            },
            '&' => {
                if (two == '&') {
                    _ = self.advance();
                    return Token{ .kind = .and_and, .line = start_line, .col = start_col, .offset = start_off };
                }
                if (two == '=') {
                    _ = self.advance();
                    return Token{ .kind = .amp_eq, .line = start_line, .col = start_col, .offset = start_off };
                }
                return Token{ .kind = .amp, .line = start_line, .col = start_col, .offset = start_off };
            },
            '%' => {
                if (two == '%') {
                    _ = self.advance();
                    return Token{ .kind = .or_or, .line = start_line, .col = start_col, .offset = start_off };
                }
                return Token{ .kind = .percent, .line = start_line, .col = start_col, .offset = start_off };
            },
            '+' => return Token{ .kind = .plus, .line = start_line, .col = start_col, .offset = start_off },
            '-' => return Token{ .kind = .minus, .line = start_line, .col = start_col, .offset = start_off },
            '*' => return Token{ .kind = .star, .line = start_line, .col = start_col, .offset = start_off },
            '/' => return Token{ .kind = .slash, .line = start_line, .col = start_col, .offset = start_off },
            '.' => return Token{ .kind = .dot, .line = start_line, .col = start_col, .offset = start_off },
            '(' => return Token{ .kind = .lparen, .line = start_line, .col = start_col, .offset = start_off },
            ')' => return Token{ .kind = .rparen, .line = start_line, .col = start_col, .offset = start_off },
            '[' => return Token{ .kind = .lbracket, .line = start_line, .col = start_col, .offset = start_off },
            ']' => return Token{ .kind = .rbracket, .line = start_line, .col = start_col, .offset = start_off },
            '{' => return Token{ .kind = .lbrace, .line = start_line, .col = start_col, .offset = start_off },
            '}' => return Token{ .kind = .rbrace, .line = start_line, .col = start_col, .offset = start_off },
            ',' => return Token{ .kind = .comma, .line = start_line, .col = start_col, .offset = start_off },
            ':' => return Token{ .kind = .colon, .line = start_line, .col = start_col, .offset = start_off },
            else => return self.err("unexpected character", start_line, start_col),
        }
    }
};

pub fn tokenize(alloc: std.mem.Allocator, source_name: []const u8, text: []const u8, holder: *diag_mod.Holder) diag_mod.CompileError![]Token {
    return Lexer.tokenize(alloc, source_name, text, holder);
}
