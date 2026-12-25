//! Recursive-descent parser: token stream -> AST (arena allocated).
const std = @import("std");
const tokens = @import("tokens.zig");
const lexer = @import("lexer.zig");
const ast = @import("ast.zig");
const diag_mod = @import("../diagnostics.zig");

pub const Token = tokens.Token;
pub const Kind = tokens.Kind;
pub const Expr = ast.Expr;
pub const Stmt = ast.Stmt;
pub const Program = ast.Program;

pub const Parser = struct {
    alloc: std.mem.Allocator,
    toks: []Token,
    pos: usize = 0,
    holder: *diag_mod.Holder,
    source_name: []const u8,
    suppress_dict: bool = false,
    no_relational: bool = false,
    prev_end: u32 = 0,
    prev_line: u32 = 0,

    fn cur(self: *const Parser) Token {
        if (self.pos >= self.toks.len) return self.toks[self.toks.len - 1];
        return self.toks[self.pos];
    }

    fn peekAt(self: *const Parser, ahead: usize) Token {
        const idx = self.pos + ahead;
        if (idx >= self.toks.len) return self.toks[self.toks.len - 1];
        return self.toks[idx];
    }

    fn at(self: *const Parser, kind: Kind) bool {
        return self.cur().kind == kind;
    }

    fn atIdent(self: *const Parser, text: []const u8) bool {
        const t = self.cur();
        return t.kind == .ident and std.mem.eql(u8, t.text, text);
    }

    fn tokenLen(t: Token) u32 {
        return switch (t.kind) {
            .eq_eq, .neq, .le, .ge, .and_and, .or_or, .amp_eq => 2,
            .fsuffix => @intCast(t.text.len + 3),
            .string_lit, .backtick_ident, .bool_lit => @intCast(t.text.len + 2),
            .ident, .int_lit, .freal_lit => @intCast(t.text.len),
            else => 1,
        };
    }

    fn advance(self: *Parser) Token {
        const t = self.cur();
        self.prev_end = t.offset + tokenLen(t);
        self.prev_line = t.line;
        if (self.pos < self.toks.len - 1) self.pos += 1;
        return t;
    }

    fn adjacent(self: *const Parser) bool {
        return self.cur().offset == self.prev_end;
    }

    fn errHere(self: *Parser, msg: []const u8) diag_mod.CompileError {
        const t = self.cur();
        return self.holder.setSyn(msg, t.line, t.col, self.source_name);
    }

    fn errTok(self: *Parser, tok: Token, msg: []const u8) diag_mod.CompileError {
        return self.holder.setSyn(msg, tok.line, tok.col, self.source_name);
    }

    fn errUnknownTag(self: *Parser, tok: Token, msg: []const u8) diag_mod.CompileError {
        return self.holder.set("UnknownSystemTag", "E0002", msg, tok.line, tok.col, self.source_name);
    }

    fn expect(self: *Parser, kind: Kind, msg: []const u8) diag_mod.CompileError!Token {
        if (!self.at(kind)) return self.errHere(msg);
        return self.advance();
    }

    fn newExpr(self: *Parser, kind: ast.ExprKind, line: u32) diag_mod.CompileError!*Expr {
        const e = self.alloc.create(Expr) catch return self.errHere("out of memory");
        e.* = .{ .kind = kind, .line = line };
        return e;
    }

    fn newStmt(self: *Parser, kind: ast.StmtKind, line: u32) diag_mod.CompileError!*Stmt {
        const s = self.alloc.create(Stmt) catch return self.errHere("out of memory");
        s.* = .{ .kind = kind, .line = line };
        return s;
    }

    fn nullLit(self: *Parser, line: u32) diag_mod.CompileError!*Expr {
        return self.newExpr(.null_lit, line);
    }

    fn identExpr(self: *Parser, name: []const u8, line: u32) diag_mod.CompileError!*Expr {
        const e = try self.newExpr(.ident, line);
        e.name = name;
        return e;
    }

    fn atTag(self: *const Parser, name: []const u8) bool {
        if (!self.at(.lt)) return false;
        var idx = self.pos + 1;
        var name_pos: usize = 0;
        while (true) {
            const dot = std.mem.indexOfScalar(u8, name[name_pos..], '.');
            const part = if (dot) |d| name[name_pos .. name_pos + d] else name[name_pos..];
            if (idx >= self.toks.len) return false;
            const t = self.toks[idx];
            if (t.kind != .ident or !std.mem.eql(u8, t.text, part)) return false;
            idx += 1;
            if (dot == null) break;
            if (idx >= self.toks.len or self.toks[idx].kind != .dot) return false;
            idx += 1;
            name_pos += dot.? + 1;
        }
        return idx < self.toks.len and self.toks[idx].kind == .gt;
    }

    fn consumeTag(self: *Parser, name: []const u8) void {
        _ = name;
        _ = self.advance(); // lt
        _ = self.advance(); // first ident
        while (self.at(.dot)) {
            _ = self.advance();
            _ = self.advance();
        }
        _ = self.advance(); // gt
    }

    fn parseTagNameAlloc(self: *Parser) diag_mod.CompileError![]const u8 {
        _ = try self.expect(.lt, "expected '<'");
        const first = try self.expect(.ident, "expected tag name");
        var result = first.text;
        while (self.at(.dot)) {
            _ = self.advance();
            const part = try self.expect(.ident, "expected tag name part");
            result = std.fmt.allocPrint(self.alloc, "{s}.{s}", .{ result, part.text }) catch return self.errHere("out of memory");
        }
        _ = try self.expect(.gt, "expected '>' after tag name");
        return result;
    }

    fn sortByPriority(stmts: []*Stmt) void {
        if (stmts.len < 2) return;
        for (1..stmts.len) |i| {
            const key = stmts[i];
            var j = i;
            while (j > 0 and stmts[j - 1].priority > key.priority) {
                stmts[j] = stmts[j - 1];
                j -= 1;
            }
            stmts[j] = key;
        }
    }

    pub fn parseProgram(self: *Parser) diag_mod.CompileError!Program {
        var prog = Program{};
        while (!self.at(.eof)) {
            if (self.at(.at) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "import")) {
                const imp = try self.parseImport();
                prog.imports = try self.appendStmt(prog.imports, imp);
                continue;
            }
            if (self.at(.at) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "girc")) {
                const gen = try self.parseGenericClause();
                const f = try self.parseFuncDecl(gen);
                prog.funcs = try self.appendStmt(prog.funcs, f);
                continue;
            }
            if (self.atTag("catch")) {
                const c = try self.parseCatch();
                prog.global_catches = try self.appendStmt(prog.global_catches, c);
                continue;
            }
            if (self.at(.lbracket)) {
                if (prog.main_body != null) return self.errHere("duplicate main block");
                const line = self.cur().line;
                const body = try self.parseBracketBlock();
                prog.main_body = body;
                prog.main_line = line;
                continue;
            }
            if (self.isClassDeclAhead()) {
                const c = try self.parseClassDecl();
                prog.classes = try self.appendStmt(prog.classes, c);
                continue;
            }
            if (self.funcDeclLookahead(self.pos)) {
                const f = try self.parseFuncDecl(&.{});
                prog.funcs = try self.appendStmt(prog.funcs, f);
                continue;
            }
            const stmt = try self.parseStmt();
            if (stmt.kind == .instance_decl) {
                return self.errHere("instance creation is only allowed inside main function body");
            }
            prog.bare_exec = try self.appendStmt(prog.bare_exec, stmt);
        }
        if (prog.main_body != null and prog.bare_exec.len > 0) {
            return self.holder.setSyn("statements must be inside the main block", prog.main_line, 1, self.source_name);
        }
        return prog;
    }

    fn appendStmt(self: *Parser, list: []*Stmt, stmt: *Stmt) diag_mod.CompileError![]*Stmt {
        const out = self.alloc.alloc(*Stmt, list.len + 1) catch return self.errHere("out of memory");
        @memcpy(out[0..list.len], list);
        out[list.len] = stmt;
        return out;
    }

    fn appendExpr(self: *Parser, list: []*Expr, expr: *Expr) diag_mod.CompileError![]*Expr {
        const out = self.alloc.alloc(*Expr, list.len + 1) catch return self.errHere("out of memory");
        @memcpy(out[0..list.len], list);
        out[list.len] = expr;
        return out;
    }

    fn parseBracketBlock(self: *Parser) diag_mod.CompileError![]*Stmt {
        _ = try self.expect(.lbracket, "expected '['");
        var list: []*Stmt = &.{};
        while (!self.at(.rbracket)) {
            if (self.at(.eof)) return self.errHere("unterminated block");
            const stmt = try self.parseStmt();
            list = try self.appendStmt(list, stmt);
        }
        _ = self.advance();
        sortByPriority(list);
        return list;
    }

    fn parseStmt(self: *Parser) diag_mod.CompileError!*Stmt {
        if (self.at(.lbrace) and self.peekAt(1).kind == .int_lit and self.peekAt(2).kind == .rbrace) {
            const numTok = self.peekAt(1);
            _ = self.advance();
            _ = self.advance();
            _ = self.advance();
            const inner = try self.parseStmtInternal();
            inner.priority = std.fmt.parseInt(i64, numTok.text, 10) catch 0;
            return inner;
        }
        return self.parseStmtInternal();
    }

    fn parseStmtInternal(self: *Parser) diag_mod.CompileError!*Stmt {
        if (self.at(.at)) {
            const role = self.peekAt(1);
            if (role.kind == .ident and std.mem.eql(u8, role.text, "girc")) {
                const gen = try self.parseGenericClause();
                return self.parseFuncDecl(gen);
            }
            if (role.kind == .ident and std.mem.eql(u8, role.text, "loop")) {
                return self.parseWhile();
            }
            if (role.kind == .ident and std.mem.eql(u8, role.text, "import")) {
                return self.parseImport();
            }
            return self.errHere("unknown @ role");
        }
        if (self.at(.star) and self.peekAt(1).kind == .star and self.peekAt(2).kind == .ident and
            std.mem.eql(u8, self.peekAt(2).text, "Loop") and self.peekAt(3).kind == .star and self.peekAt(4).kind == .star)
        {
            _ = self.advance();
            _ = self.advance();
            _ = self.advance();
            _ = self.advance();
            _ = self.advance();
            return self.parseStmtInternal();
        }
        if (self.at(.lt)) {
            if (self.peekAt(1).kind == .dollar) {
                const e = try self.parseExpr();
                return self.finishExprStatement(e);
            }
            if (self.atTag("if")) return self.parseIfChain();
            if (self.atTag("elif") or self.atTag("else")) return self.errHere("<elif>/<else> without preceding <if>");
            if (self.atTag("for")) return self.parseFor();
            if (self.atTag("for.f.while")) return self.errHere("<for.f.while> must be inside @loop(...) { }");
            if (self.atTag("catch")) return self.parseCatch();
            if (self.atTag("return")) {
                const start = self.cur();
                self.consumeTag("return");
                _ = try self.expect(.lparen, "expected '(' after <return>");
                var val: *Expr = undefined;
                if (self.at(.rparen)) {
                    val = try self.nullLit(start.line);
                } else {
                    val = try self.parseExpr();
                }
                _ = try self.expect(.rparen, "expected ')' after return value");
                const stmt = try self.newStmt(.return_stmt, start.line);
                stmt.init = val;
                return stmt;
            }
            if (self.atTag("printf")) return self.parsePrintf();
            if (self.atTag("print")) return self.parsePrint();
            if (self.atTag("input")) return self.parseInputStmt();
            if (self.atTag("now")) {
                const start = self.cur();
                self.consumeTag("now");
                _ = try self.expect(.lparen, "expected '(' after <now>");
                const val = try self.parseExpr();
                _ = try self.expect(.rparen, "expected ')' in <now>");
                _ = try self.expect(.gt, "expected '>' and target after <now>(...)");
                const target = try self.parseLvalue();
                const stmt = try self.newStmt(.now_stmt, start.line);
                stmt.init = val;
                stmt.target = target;
                return stmt;
            }
            if (self.atTag("enone")) {
                const start = self.cur();
                self.consumeTag("enone");
                _ = try self.expect(.caret, "expected '^' after <enone>");
                const target = try self.parseLvalue();
                const e = try self.newExpr(.enone_op, start.line);
                e.lhs = target;
                const stmt = try self.newStmt(.expr_stmt, start.line);
                stmt.init = e;
                return stmt;
            }
            if (self.atTag("memory")) {
                const start = self.cur();
                self.consumeTag("memory");
                if (self.at(.caret)) {
                    _ = self.advance();
                    const target = try self.parseLvalue();
                    const e = try self.newExpr(.memory_op, start.line);
                    e.lhs = target;
                    const stmt = try self.newStmt(.expr_stmt, start.line);
                    stmt.init = e;
                    return stmt;
                }
                if (self.atIdent("dete")) {
                    _ = self.advance();
                    _ = try self.expect(.lparen, "expected '(' after dete");
                    const target = try self.parseLvalue();
                    _ = try self.expect(.rparen, "expected ')' after dete target");
                    const stmt = try self.newStmt(.memory_dete, start.line);
                    stmt.target = target;
                    return stmt;
                }
                return self.errHere("expected '^' or 'dete' after <memory>");
            }
            if (self.atTag("len") or self.atTag("encode") or (self.at(.lt) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "encode") and self.peekAt(2).kind == .lparen)) {
                const e = try self.parseExpr();
                return self.finishExprStatement(e);
            }
            const tok = self.cur();
            return self.errUnknownTag(tok, "unknown system tag");
        }
        // Instance creation: ~ClassName~var
        if (self.at(.tilde) and self.peekAt(1).kind == .ident and self.peekAt(2).kind == .tilde and
            self.peekAt(3).kind == .ident and
            self.peekAt(1).offset == self.peekAt(0).offset + 1 and
            self.peekAt(2).offset == self.peekAt(1).offset + @as(u32, @intCast(self.peekAt(1).text.len)) and
            self.peekAt(3).offset == self.peekAt(2).offset + 1 and
            !(self.peekAt(4).offset == self.peekAt(3).offset + @as(u32, @intCast(self.peekAt(3).text.len)) and self.peekAt(4).kind == .lparen))
        {
            const start = self.cur();
            _ = self.advance();
            const classTok = self.advance();
            _ = self.advance();
            const nameTok = self.advance();
            const stmt = try self.newStmt(.instance_decl, start.line);
            stmt.type_name = classTok.text;
            stmt.name = nameTok.text;
            return stmt;
        }
        if (self.isClassDeclAhead()) return self.parseClassDecl();
        if (self.funcDeclLookahead(self.pos)) return self.parseFuncDecl(&.{});
        const e = try self.parseExpr();
        return self.finishExprStatement(e);
    }

    fn finishExprStatement(self: *Parser, e: *Expr) diag_mod.CompileError!*Stmt {
        if (self.at(.tilde) and self.adjacent() and self.peekAt(1).kind == .ident) {
            _ = self.advance();
            const nameTok = self.advance();
            const stmt = try self.newStmt(.var_decl, e.line);
            stmt.init = e;
            stmt.name = nameTok.text;
            return stmt;
        }
        if (self.at(.amp_eq)) {
            _ = self.advance();
            const target = try self.parseLvalue();
            if (!ast.isLvalueKind(target.kind)) return self.errHere("invalid assignment target");
            const stmt = try self.newStmt(.replace_assign, e.line);
            stmt.init = e;
            stmt.target = target;
            return stmt;
        }
        const stmt = try self.newStmt(.expr_stmt, e.line);
        stmt.init = e;
        return stmt;
    }

    fn parseLvalue(self: *Parser) diag_mod.CompileError!*Expr {
        const base = try self.parsePrimary();
        return self.parsePostfix(base);
    }

    fn parsePrintf(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        self.consumeTag("printf");
        _ = try self.expect(.caret, "expected '^' after <printf>");
        _ = try self.expect(.lparen, "expected '(' after <printf>^");
        const stmt = try self.newStmt(.printf_stmt, start.line);
        if (self.at(.string_lit)) {
            const tok = self.advance();
            const lit = try self.newExpr(.string_lit, tok.line);
            lit.str_val = tok.text;
            stmt.init = lit;
            stmt.segments = try self.buildSegments(tok.text, tok);
        } else {
            stmt.init = try self.parseExpr();
        }
        _ = try self.expect(.rparen, "expected ')' after <printf> argument");
        if (self.at(.fsuffix)) return self.errHere("print suffix is not allowed after <printf>");
        return stmt;
    }

    fn parsePrint(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        self.consumeTag("print");
        var cast: []const u8 = "";
        if (self.at(.ident) and self.peekAt(1).kind == .caret) {
            cast = self.advance().text;
        }
        _ = try self.expect(.caret, "expected '^' after <print>");
        _ = try self.expect(.lparen, "expected '(' after <print>^");
        const val = try self.parseExpr();
        _ = try self.expect(.rparen, "expected ')' after <print> argument");
        var suffix: []const u8 = "";
        if (self.at(.fsuffix)) {
            const suf = self.advance();
            for (suf.text) |ch| {
                if (ch != 'n' and ch != 'r' and ch != 't' and ch != 'u') {
                    return self.errTok(suf, "invalid print suffix character");
                }
            }
            suffix = suf.text;
        }
        const stmt = try self.newStmt(.print_stmt, start.line);
        stmt.init = val;
        stmt.type_name = cast;
        stmt.suffix = suffix;
        return stmt;
    }

    fn parseInputStmt(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        self.consumeTag("input");
        _ = try self.expect(.lparen, "expected '(' after <input>");
        const stmt = try self.newStmt(.input_stmt, start.line);
        if (self.at(.string_lit)) {
            const promptTok = self.advance();
            stmt.prompt = promptTok.text;
            _ = try self.expect(.rparen, "expected ')' after input prompt");
            if (self.at(.amp_eq)) {
                _ = self.advance();
                if (self.at(.ident) and self.peekAt(1).kind != .lparen) {
                    const nameTok = self.advance();
                    stmt.input_form = 4;
                    stmt.name = nameTok.text;
                    stmt.target = try self.identExpr(nameTok.text, nameTok.line);
                    return stmt;
                }
                const typeTok = try self.expect(.ident, "expected type in input declaration");
                _ = try self.expect(.lparen, "expected '(' in input declaration");
                var initE: *Expr = undefined;
                if (self.at(.rparen)) {
                    initE = try self.nullLit(typeTok.line);
                } else {
                    initE = try self.parseExpr();
                }
                _ = try self.expect(.rparen, "expected ')' in input declaration");
                _ = try self.expect(.tilde, "expected '~' in input declaration");
                const nameTok = try self.expect(.ident, "expected variable name in input declaration");
                stmt.input_form = 3;
                stmt.type_name = typeTok.text;
                stmt.name = nameTok.text;
                stmt.init = initE;
                return stmt;
            }
            stmt.input_form = 1;
            return stmt;
        }
        if (self.at(.ident)) {
            const nameTok = self.advance();
            _ = try self.expect(.rparen, "expected ')' after input target");
            stmt.input_form = 2;
            stmt.name = nameTok.text;
            stmt.target = try self.identExpr(nameTok.text, nameTok.line);
            return stmt;
        }
        return self.errHere("expected prompt string or variable after <input>(");
    }

    fn parseIfChain(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        self.consumeTag("if");
        _ = try self.expect(.lparen, "expected '(' after <if>");
        const cond = try self.parseExpr();
        _ = try self.expect(.rparen, "expected ')' after if condition");
        const body = try self.parseBracketBlock();
        var branches: []ast.Branch = &.{}
        ;
        branches = try self.appendBranch(branches, .{ .cond = cond, .body = body, .line = start.line });
        while (self.atTag("elif") or self.atTag("else")) {
            if (self.atTag("elif")) {
                const line = self.cur().line;
                self.consumeTag("elif");
                _ = try self.expect(.lparen, "expected '(' after <elif>");
                const c = try self.parseExpr();
                _ = try self.expect(.rparen, "expected ')' after elif condition");
                const b = try self.parseBracketBlock();
                branches = try self.appendBranch(branches, .{ .cond = c, .body = b, .line = line });
            } else {
                const line = self.cur().line;
                self.consumeTag("else");
                const b = try self.parseBracketBlock();
                branches = try self.appendBranch(branches, .{ .cond = null, .body = b, .line = line });
                break;
            }
        }
        const stmt = try self.newStmt(.if_stmt, start.line);
        stmt.branches = branches;
        return stmt;
    }

    fn appendBranch(self: *Parser, list: []ast.Branch, br: ast.Branch) diag_mod.CompileError![]ast.Branch {
        const out = self.alloc.alloc(ast.Branch, list.len + 1) catch return self.errHere("out of memory");
        @memcpy(out[0..list.len], list);
        out[list.len] = br;
        return out;
    }

    fn parseFor(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        self.consumeTag("for");
        _ = try self.expect(.lparen, "expected '(' after <for>");
        _ = try self.expect(.tilde, "expected '~' before loop variable");
        const varTok = try self.expect(.ident, "expected loop variable name");
        _ = try self.expect(.eq, "expected '=' in for header");
        const startE = try self.parseExpr();
        var stepE: ?*Expr = null;
        if (self.at(.lparen)) {
            _ = self.advance();
            stepE = try self.parseExpr();
            _ = try self.expect(.rparen, "expected ')' after for step");
        }
        _ = try self.expect(.amp_eq, "expected '&=' in for header");
        const endE = try self.parseExpr();
        _ = try self.expect(.rparen, "expected ')' after for header");
        const body = try self.parseBracketBlock();
        const stmt = try self.newStmt(.for_stmt, start.line);
        stmt.loop_var = varTok.text;
        stmt.start_expr = startE;
        stmt.step_expr = stepE;
        stmt.end_expr = endE;
        stmt.body = body;
        return stmt;
    }

    fn parseWhile(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        _ = self.advance(); // @
        _ = self.advance(); // loop
        _ = try self.expect(.lparen, "expected '(' after @loop");
        const cond = try self.parseExpr();
        _ = try self.expect(.rparen, "expected ')' after @loop condition");
        var body: []*Stmt = undefined;
        if (self.at(.lbrace)) {
            _ = self.advance();
            if (!self.atTag("for.f.while")) return self.errHere("expected <for.f.while> inside @loop { }");
            self.consumeTag("for.f.while");
            if (self.at(.at) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "also")) {
                _ = self.advance();
                _ = self.advance();
            }
            body = try self.parseBracketBlock();
            _ = try self.expect(.rbrace, "expected '}' to close @loop");
        } else if (self.atTag("for.f.while")) {
            self.consumeTag("for.f.while");
            if (self.at(.at) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "also")) {
                _ = self.advance();
                _ = self.advance();
            }
            body = try self.parseBracketBlock();
        } else {
            return self.errHere("expected <for.f.while> after @loop condition");
        }
        const stmt = try self.newStmt(.while_stmt, start.line);
        stmt.init = cond;
        stmt.body = body;
        return stmt;
    }

    fn parseCatch(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        self.consumeTag("catch");
        _ = try self.expect(.lparen, "expected '(' after <catch>");
        var name: []const u8 = "";
        if (self.at(.backtick_ident)) {
            name = self.advance().text;
        } else if (self.at(.ident)) {
            name = self.advance().text;
        } else {
            return self.errHere("expected error name in <catch>(...)");
        }
        _ = try self.expect(.rparen, "expected ')' after catch error name");
        const body = try self.parseBracketBlock();
        const stmt = try self.newStmt(.catch_stmt, start.line);
        stmt.name = name;
        stmt.body = body;
        return stmt;
    }

    fn parseImport(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        _ = self.advance(); // @
        _ = self.advance(); // import
        _ = try self.expect(.lparen, "expected '(' after @import");
        if (!self.at(.dollar)) return self.errHere("@import requires $ before the module name");
        _ = self.advance();
        const modTok = try self.expect(.ident, "expected module name in @import");
        _ = try self.expect(.rparen, "expected ')' in @import");
        _ = try self.expect(.tilde, "expected '~' in @import");
        const aliasTok = try self.expect(.ident, "expected alias in @import");
        const stmt = try self.newStmt(.import_decl, start.line);
        stmt.type_name = modTok.text;
        stmt.name = aliasTok.text;
        return stmt;
    }

    fn parseGenericClause(self: *Parser) diag_mod.CompileError![]ast.GenericParam {
        _ = self.advance(); // @
        _ = self.advance(); // girc
        _ = try self.expect(.lparen, "expected '(' after @girc");
        var params: []ast.GenericParam = &.{};
        var seen = std.StringHashMap(void).init(self.alloc);
        while (!self.at(.rparen)) {
            const nameTok = try self.expect(.ident, "expected type parameter name in @girc");
            if (seen.contains(nameTok.text)) return self.errTok(nameTok, "duplicate type parameter in @girc");
            seen.put(nameTok.text, {}) catch return self.errHere("out of memory");
            var bound: []const u8 = "";
            if (self.at(.colon)) {
                _ = self.advance();
                const first = try self.expect(.ident, "expected bound in @girc");
                bound = first.text;
                while (self.at(.pipe)) {
                    _ = self.advance();
                    const part = try self.expect(.ident, "expected bound type in @girc");
                    bound = std.fmt.allocPrint(self.alloc, "{s}|{s}", .{ bound, part.text }) catch return self.errHere("out of memory");
                }
            }
            const out = self.alloc.alloc(ast.GenericParam, params.len + 1) catch return self.errHere("out of memory");
            @memcpy(out[0..params.len], params);
            out[params.len] = .{ .name = nameTok.text, .bound = bound };
            params = out;
            if (self.at(.comma)) {
                _ = self.advance();
                continue;
            }
            break;
        }
        _ = try self.expect(.rparen, "expected ')' after @girc");
        return params;
    }

    fn isClassDeclAhead(self: *const Parser) bool {
        return self.cur().kind == .ident and self.peekAt(1).kind == .bang and
            self.peekAt(2).kind == .ident and std.mem.eql(u8, self.peekAt(2).text, "class");
    }

    fn parseClassDecl(self: *Parser) diag_mod.CompileError!*Stmt {
        const start = self.cur();
        const nameTok = self.advance();
        _ = self.advance(); // !
        _ = self.advance(); // class
        _ = try self.expect(.lbracket, "expected '[' after class name");
        const stmt = try self.newStmt(.class_decl, start.line);
        stmt.name = nameTok.text;
        var seen = std.StringHashMap(void).init(self.alloc);
        while (!self.at(.rbracket)) {
            if (self.at(.eof)) return self.errHere("unterminated class body");
            if (self.at(.at) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "private")) {
                _ = self.advance();
                _ = self.advance();
                _ = try self.expect(.lbracket, "expected '[' after @private");
                while (!self.at(.rbracket)) {
                    if (self.at(.eof)) return self.errHere("unterminated @private block");
                    try self.parseClassMember(stmt, &seen);
                }
                _ = self.advance();
                continue;
            }
            try self.parseClassMember(stmt, &seen);
        }
        _ = self.advance();
        return stmt;
    }

    fn parseClassMember(self: *Parser, classStmt: *Stmt, seen: *std.StringHashMap(void)) diag_mod.CompileError!void {
        const has_girc = self.at(.at) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "girc");
        if (has_girc) return self.errHere("@girc is not allowed on class methods");
        const generics: []ast.GenericParam = &.{};
        if (self.funcDeclLookahead(self.pos)) {
            const m = try self.parseFuncDecl(generics);
            if (seen.contains(m.name)) return self.errTok(try self.tokAtLine(m.line), "duplicate class member");
            seen.put(m.name, {}) catch return self.errHere("out of memory");
            classStmt.methods = try self.appendStmt(classStmt.methods, m);
            return;
        }
        const member = try self.parseStmt();
        if (member.kind != .var_decl) return self.errTok(try self.tokAtLine(member.line), "class member must be a field declaration or a method");
        if (seen.contains(member.name)) return self.errTok(try self.tokAtLine(member.line), "duplicate class member");
        seen.put(member.name, {}) catch return self.errHere("out of memory");
        classStmt.fields = try self.appendStmt(classStmt.fields, member);
    }

    fn tokAtLine(self: *Parser, line: u32) diag_mod.CompileError!Token {
        _ = self;
        return Token{ .kind = .eof, .line = line, .col = 1 };
    }

    fn funcDeclLookahead(self: *const Parser, startPos: usize) bool {
        if (startPos >= self.toks.len or self.toks[startPos].kind != .ident) return false;
        if (startPos + 1 >= self.toks.len or self.toks[startPos + 1].kind != .lparen) return false;
        var depth: usize = 0;
        var idx = startPos + 1;
        var close_idx: usize = self.toks.len;
        while (idx < self.toks.len) {
            const k = self.toks[idx].kind;
            if (k == .lparen) depth += 1;
            if (k == .rparen) {
                depth -= 1;
                if (depth == 0) {
                    close_idx = idx;
                    break;
                }
            }
            if (k == .eof) return false;
            idx += 1;
        }
        if (close_idx >= self.toks.len) return false;
        if (close_idx + 1 >= self.toks.len or self.toks[close_idx + 1].kind != .lbracket) return false;
        var i = startPos + 2;
        if (i == close_idx) return true;
        while (i < close_idx) {
            if (self.toks[i].kind == .dollar) {
                if (i + 1 >= close_idx or self.toks[i + 1].kind != .ident) return false;
                i += 2;
            } else if (self.toks[i].kind == .ident) {
                if (i + 2 >= close_idx + 1 or i + 2 > close_idx - 1) return false;
                if (self.toks[i + 1].kind != .tilde or self.toks[i + 2].kind != .ident) return false;
                i += 3;
            } else {
                return false;
            }
            if (i == close_idx) return true;
            if (self.toks[i].kind != .comma) return false;
            i += 1;
            if (i == close_idx) return false;
        }
        return i == close_idx;
    }

    fn parseFuncDecl(self: *Parser, generics: []ast.GenericParam) diag_mod.CompileError!*Stmt {
        const nameTok = try self.expect(.ident, "expected function name");
        _ = try self.expect(.lparen, "expected '(' in function declaration");
        var params: []ast.Param = &.{};
        if (!self.at(.rparen)) {
            while (true) {
                var param = ast.Param{ .name = "" };
                if (self.at(.dollar)) {
                    _ = self.advance();
                    const pn = try self.expect(.ident, "expected parameter name after $");
                    param = .{ .name = pn.text, .is_ref = true };
                } else {
                    const tt = try self.expect(.ident, "expected parameter type");
                    _ = try self.expect(.tilde, "expected '~' in parameter");
                    const pn = try self.expect(.ident, "expected parameter name");
                    param = .{ .name = pn.text, .type_name = tt.text };
                }
                const out = self.alloc.alloc(ast.Param, params.len + 1) catch return self.errHere("out of memory");
                @memcpy(out[0..params.len], params);
                out[params.len] = param;
                params = out;
                if (self.at(.comma)) {
                    _ = self.advance();
                    continue;
                }
                break;
            }
        }
        _ = try self.expect(.rparen, "expected ')' in function declaration");
        const body = try self.parseBracketBlock();
        const stmt = try self.newStmt(.func_decl, nameTok.line);
        stmt.name = nameTok.text;
        stmt.params = params;
        stmt.body = body;
        stmt.generic_params = generics;
        return stmt;
    }

    // ---------- Expressions ----------

    pub fn parseExpr(self: *Parser) diag_mod.CompileError!*Expr {
        return self.parseOr();
    }

    fn binaryNode(self: *Parser, op: []const u8, lhs: *Expr, rhs: *Expr, line: u32) diag_mod.CompileError!*Expr {
        const e = try self.newExpr(.binary, line);
        e.name = op;
        e.lhs = lhs;
        e.rhs = rhs;
        return e;
    }

    fn parseOr(self: *Parser) diag_mod.CompileError!*Expr {
        var lhs = try self.parseAnd();
        while (self.at(.or_or)) {
            const line = self.advance().line;
            const rhs = try self.parseAnd();
            lhs = try self.binaryNode("%%", lhs, rhs, line);
        }
        return lhs;
    }

    fn parseAnd(self: *Parser) diag_mod.CompileError!*Expr {
        var lhs = try self.parseEquality();
        while (self.at(.and_and)) {
            const line = self.advance().line;
            const rhs = try self.parseEquality();
            lhs = try self.binaryNode("&&", lhs, rhs, line);
        }
        return lhs;
    }

    fn parseEquality(self: *Parser) diag_mod.CompileError!*Expr {
        var lhs = try self.parseRelational();
        while (self.at(.eq_eq) or self.at(.neq)) {
            const opTok = self.advance();
            const rhs = try self.parseRelational();
            lhs = try self.binaryNode(if (opTok.kind == .eq_eq) "==" else "!=", lhs, rhs, opTok.line);
        }
        return lhs;
    }

    fn parseRelational(self: *Parser) diag_mod.CompileError!*Expr {
        var lhs = try self.parseAdditive();
        if (self.no_relational) return lhs;
        while (true) {
            const op: []const u8 = blk: {
                if (self.at(.lt)) break :blk "<";
                if (self.at(.gt)) break :blk ">";
                if (self.at(.le)) break :blk "<=";
                if (self.at(.ge)) break :blk ">=";
                break :blk "";
            };
            if (op.len == 0) break;
            if (self.cur().line != self.prev_line) break;
            const line = self.advance().line;
            const rhs = try self.parseAdditive();
            lhs = try self.binaryNode(op, lhs, rhs, line);
        }
        return lhs;
    }

    fn parseAdditive(self: *Parser) diag_mod.CompileError!*Expr {
        var lhs = try self.parseMultiplicative();
        while (self.at(.plus) or self.at(.minus)) {
            const opTok = self.advance();
            const rhs = try self.parseMultiplicative();
            lhs = try self.binaryNode(if (opTok.kind == .plus) "+" else "-", lhs, rhs, opTok.line);
        }
        return lhs;
    }

    fn parseMultiplicative(self: *Parser) diag_mod.CompileError!*Expr {
        var lhs = try self.parseUnary();
        while (self.at(.star) or self.at(.slash) or self.at(.percent)) {
            const opTok = self.advance();
            const rhs = try self.parseUnary();
            const op: []const u8 = switch (opTok.kind) {
                .star => "*",
                .slash => "/",
                else => "%",
            };
            lhs = try self.binaryNode(op, lhs, rhs, opTok.line);
        }
        return lhs;
    }

    fn parseUnary(self: *Parser) diag_mod.CompileError!*Expr {
        if (self.at(.minus)) {
            const line = self.advance().line;
            const operand = try self.parseUnary();
            const e = try self.newExpr(.unary_neg, line);
            e.lhs = operand;
            return e;
        }
        const base = try self.parsePrimary();
        return self.parsePostfix(base);
    }

    fn parsePostfix(self: *Parser, baseIn: *Expr) diag_mod.CompileError!*Expr {
        var base = baseIn;
        while (true) {
            if (self.at(.lt) and self.adjacent()) {
                base = try self.parseIndexPostfix(base);
                continue;
            }
            if (self.at(.lbrace) and !self.suppress_dict and self.adjacent()) {
                base = try self.parseDictPostfix(base);
                continue;
            }
            break;
        }
        return base;
    }

    fn parseIndexPostfix(self: *Parser, base: *Expr) diag_mod.CompileError!*Expr {
        const line = self.advance().line; // lt
        const saved_nr = self.no_relational;
        self.no_relational = true;
        var first: ?*Expr = null;
        if (!self.at(.colon) and !self.at(.gt)) {
            first = try self.parseExpr();
        }
        if (self.at(.colon)) {
            _ = self.advance();
            var second: ?*Expr = null;
            var third: ?*Expr = null;
            if (!self.at(.colon) and !self.at(.gt)) second = try self.parseExpr();
            if (self.at(.colon)) {
                _ = self.advance();
                if (!self.at(.gt)) third = try self.parseExpr();
            }
            self.no_relational = saved_nr;
            _ = try self.expect(.gt, "expected '>' after slice");
            const e = try self.newExpr(.slice, line);
            e.lhs = base;
            var args: []*Expr = &.{}
            ;
            args = try self.appendExpr(args, first orelse try self.nullLit(line));
            args = try self.appendExpr(args, second orelse try self.nullLit(line));
            args = try self.appendExpr(args, third orelse try self.nullLit(line));
            e.args = args;
            return e;
        }
        self.no_relational = saved_nr;
        _ = try self.expect(.gt, "expected '>' after index");
        if (first == null) return self.errHere("expected index expression");
        const e = try self.newExpr(.index, line);
        e.lhs = base;
        e.rhs = first;
        return e;
    }

    fn parseDictPostfix(self: *Parser, base: *Expr) diag_mod.CompileError!*Expr {
        const line = self.advance().line; // {
        const key = try self.parseExpr();
        if (self.at(.lbrace)) {
            // Legacy dic{1{'a'}} read form.
            _ = self.advance();
            _ = try self.parseExpr();
            _ = try self.expect(.rbrace, "expected '}' in legacy dict access");
        }
        _ = try self.expect(.rbrace, "expected '}' after dict key");
        const e = try self.newExpr(.dict_index, line);
        e.lhs = base;
        e.rhs = key;
        return e;
    }

    fn parseCallArgs(self: *Parser) diag_mod.CompileError![]*Expr {
        _ = try self.expect(.lparen, "expected '('");
        var args: []*Expr = &.{};
        if (self.at(.rparen)) {
            _ = self.advance();
            return args;
        }
        const saved = self.suppress_dict;
        self.suppress_dict = false;
        defer self.suppress_dict = saved;
        const saved_nr = self.no_relational;
        self.no_relational = false;
        defer self.no_relational = saved_nr;
        while (true) {
            const arg = try self.parseExpr();
            args = try self.appendExpr(args, arg);
            if (self.at(.comma)) {
                _ = self.advance();
                continue;
            }
            break;
        }
        _ = try self.expect(.rparen, "expected ')' after arguments");
        return args;
    }

    fn canStartExpr(tok: Token) bool {
        return switch (tok.kind) {
            .ident, .int_lit, .freal_lit, .string_lit, .bool_lit, .lparen, .lbrace, .lt, .tilde, .dollar, .minus => true,
            else => false,
        };
    }

    fn validateSpec(self: *Parser, spec: []const u8, tok: Token) diag_mod.CompileError!void {
        var i: usize = 0;
        if (i < spec.len and spec[i] == '#') i += 1;
        if (i + 1 < spec.len and (spec[i + 1] == '<' or spec[i + 1] == '>' or spec[i + 1] == '^')) {
            i += 2;
        } else if (i < spec.len and (spec[i] == '<' or spec[i] == '>' or spec[i] == '^')) {
            i += 1;
        }
        if (i < spec.len and spec[i] == '#') i += 1;
        while (i < spec.len and tokens.isDigit(spec[i])) i += 1;
        if (i < spec.len and spec[i] == '.') {
            i += 1;
            if (i >= spec.len or !tokens.isDigit(spec[i])) return self.errTok(tok, "invalid format spec: precision needs digits");
            while (i < spec.len and tokens.isDigit(spec[i])) i += 1;
        }
        if (i < spec.len and spec[i] == '#') i += 1;
        if (i < spec.len) {
            const c = spec[i];
            if (c != 'd' and c != 'x' and c != 'X' and c != 'b' and c != 'f' and c != 'e' and c != 's' and c != 'q') {
                return self.errTok(tok, "invalid format spec conversion");
            }
            i += 1;
        }
        if (i != spec.len) return self.errTok(tok, "invalid format spec");
    }

    fn validateEscapes(self: *Parser, raw: []const u8, tok: Token) diag_mod.CompileError!void {
        var i: usize = 0;
        while (i < raw.len) {
            if (raw[i] != '\\') {
                i += 1;
                continue;
            }
            i += 1;
            if (i >= raw.len) return self.errTok(tok, "unterminated escape in string");
            const e = raw[i];
            i += 1;
            switch (e) {
                'n', 't', 'r', '\\', '"', '\'', '{', '}', '0' => {},
                'u' => {
                    if (i >= raw.len or raw[i] != '{') return self.errTok(tok, "invalid unicode escape");
                    i += 1;
                    var any_digit = false;
                    while (i < raw.len and raw[i] != '}') {
                        const d = raw[i];
                        const ok = (d >= '0' and d <= '9') or (d >= 'a' and d <= 'f') or (d >= 'A' and d <= 'F');
                        if (!ok) return self.errTok(tok, "invalid unicode escape");
                        any_digit = true;
                        i += 1;
                    }
                    if (i >= raw.len or !any_digit) return self.errTok(tok, "invalid unicode escape");
                    i += 1;
                },
                else => return self.errTok(tok, "unknown escape in string"),
            }
        }
    }

    fn buildSegments(self: *Parser, raw: []const u8, tok: Token) diag_mod.CompileError![]ast.Segment {
        var segs: []ast.Segment = &.{};
        var lit_start: usize = 0;
        var i: usize = 0;
        while (i < raw.len) {
            const c = raw[i];
            if (c == '\\') {
                if (i + 1 < raw.len and raw[i + 1] == 'u') {
                    var j: usize = i + 2;
                    if (j < raw.len and raw[j] == '{') {
                        j += 1;
                        while (j < raw.len and raw[j] != '}') j += 1;
                        if (j < raw.len) j += 1;
                    }
                    try self.validateEscapes(raw[i..j], tok);
                    i = j;
                } else {
                    try self.validateEscapes(raw[i .. @min(raw.len, i + 2)], tok);
                    i += 2;
                }
                continue;
            }
            if (c == '{') {
                var depth: usize = 1;
                var angle: i32 = 0;
                var paren: i32 = 0;
                var bracket: i32 = 0;
                var j = i + 1;
                var spec_colon: ?usize = null;
                var in_str: ?u8 = null;
                var closed = false;
                while (j < raw.len) {
                    const ch = raw[j];
                    if (in_str) |q| {
                        if (ch == '\\') {
                            j += 2;
                            continue;
                        }
                        if (ch == q) in_str = null;
                        j += 1;
                        continue;
                    }
                    if (ch == '\\') {
                        j += 2;
                        continue;
                    }
                    if (ch == '"' or ch == '\'') {
                        in_str = ch;
                        j += 1;
                        continue;
                    }
                    if (ch == '{') {
                        depth += 1;
                    } else if (ch == '}') {
                        depth -= 1;
                        if (depth == 0) {
                            closed = true;
                            break;
                        }
                    } else if (ch == '<') {
                        angle += 1;
                    } else if (ch == '>') {
                        if (angle > 0) angle -= 1;
                    } else if (ch == '(') {
                        paren += 1;
                    } else if (ch == ')') {
                        paren -= 1;
                    } else if (ch == '[') {
                        bracket += 1;
                    } else if (ch == ']') {
                        bracket -= 1;
                    } else if (ch == ':' and depth == 1 and angle == 0 and paren == 0 and bracket == 0 and spec_colon == null) {
                        spec_colon = j;
                    }
                    j += 1;
                }
                if (!closed) return self.errTok(tok, "unterminated interpolation in string");
                const expr_end = spec_colon orelse j;
                const expr_text = raw[i + 1 .. expr_end];
                const spec_text: []const u8 = if (spec_colon) |sc| raw[sc + 1 .. j] else "";
                try self.validateSpec(spec_text, tok);
                if (i > lit_start) {
                    try self.validateEscapes(raw[lit_start..i], tok);
                    segs = try self.appendSegment(segs, .{ .text = raw[lit_start..i] });
                }
                const subExpr = try self.parseSubExpr(expr_text, tok);
                segs = try self.appendSegment(segs, .{ .expr = subExpr, .spec = spec_text });
                i = j + 1;
                lit_start = i;
                continue;
            }
            if (c == '}') return self.errTok(tok, "unmatched '}' in string (escape it)");
            i += 1;
        }
        if (lit_start < raw.len) {
            try self.validateEscapes(raw[lit_start..raw.len], tok);
            segs = try self.appendSegment(segs, .{ .text = raw[lit_start..raw.len] });
        }
        if (segs.len == 0) {
            segs = try self.appendSegment(segs, .{ .text = raw });
        }
        return segs;
    }

    fn appendSegment(self: *Parser, list: []ast.Segment, seg: ast.Segment) diag_mod.CompileError![]ast.Segment {
        const out = self.alloc.alloc(ast.Segment, list.len + 1) catch return self.errHere("out of memory");
        @memcpy(out[0..list.len], list);
        out[list.len] = seg;
        return out;
    }

    fn patchExprLines(expr: *Expr, line: u32) void {
        expr.line = line;
        if (expr.lhs) |l| patchExprLines(l, line);
        if (expr.rhs) |r| patchExprLines(r, line);
        for (expr.args) |a| patchExprLines(a, line);
    }

    fn parseSubExpr(self: *Parser, text: []const u8, tok: Token) diag_mod.CompileError!*Expr {
        const subToks = lexer.tokenize(self.alloc, self.source_name, text, self.holder) catch {
            if (self.holder.diag_count > 0) self.holder.diags[0].line = tok.line + self.holder.diags[0].line - 1;
            return error.KoCompile;
        };
        var sub = Parser{ .alloc = self.alloc, .toks = subToks, .holder = self.holder, .source_name = self.source_name };
        const e = sub.parseExpr() catch {
            if (self.holder.diag_count > 0) self.holder.diags[0].line = tok.line + self.holder.diags[0].line - 1;
            return error.KoCompile;
        };
        if (!sub.at(.eof)) return self.errTok(tok, "invalid interpolation expression");
        patchExprLines(e, tok.line);
        return e;
    }

    fn parsePrimary(self: *Parser) diag_mod.CompileError!*Expr {
        const tok = self.cur();
        switch (tok.kind) {
            .int_lit => {
                _ = self.advance();
                const e = try self.newExpr(.int_lit, tok.line);
                e.int_val = std.fmt.parseInt(i64, tok.text, 10) catch return self.errTok(tok, "integer literal out of range");
                return e;
            },
            .freal_lit => {
                _ = self.advance();
                const e = try self.newExpr(.freal_lit, tok.line);
                e.freal_val = std.fmt.parseFloat(f64, tok.text) catch return self.errTok(tok, "invalid freal literal");
                return e;
            },
            .string_lit => {
                _ = self.advance();
                try self.validateEscapes(tok.text, tok);
                const e = try self.newExpr(.string_lit, tok.line);
                e.str_val = tok.text;
                return e;
            },
            .bool_lit => {
                _ = self.advance();
                const e = try self.newExpr(.bool_lit, tok.line);
                e.bool_val = std.mem.eql(u8, tok.text, "True");
                return e;
            },
            .lparen => return self.parseParenPrimary(),
            .lbrace => return self.parseBraceDictPrimary(),
            .ident => return self.parseIdentPrimary(),
            .tilde => {
                _ = self.advance();
                const nameTok = try self.expect(.ident, "expected name after '~'");
                if (self.at(.lparen)) {
                    const args = try self.parseCallArgs();
                    const e = try self.newExpr(.call_user, nameTok.line);
                    e.name = nameTok.text;
                    e.args = args;
                    return e;
                }
                const e = try self.newExpr(.func_ref, nameTok.line);
                e.name = nameTok.text;
                return e;
            },
            .dollar => return self.parseDollarPrimary(),
            .lt => return self.parseTagPrimary(),
            else => return self.errTok(tok, "unexpected token in expression"),
        }
    }

    fn parseIdentPrimary(self: *Parser) diag_mod.CompileError!*Expr {
        const tok = self.advance(); // ident
        if (std.mem.eql(u8, tok.text, "none")) {
            return self.newExpr(.none_lit, tok.line);
        }
        if (ast.isPrimitiveType(tok.text)) {
            _ = try self.expect(.lparen, "expected '(' after type name");
            var inner: *Expr = undefined;
            if (self.at(.rparen)) {
                inner = try self.nullLit(tok.line);
            } else {
                inner = try self.parseExpr();
            }
            _ = try self.expect(.rparen, "expected ')' after type conversion");
            const e = try self.newExpr(.convert, tok.line);
            e.name = tok.text;
            e.lhs = inner;
            return e;
        }
        if (std.mem.eql(u8, tok.text, "type") and self.at(.lparen)) {
            _ = self.advance();
            const arg = try self.parseExpr();
            _ = try self.expect(.rparen, "expected ')' after type(...)");
            const e = try self.newExpr(.type_call, tok.line);
            e.lhs = arg;
            return e;
        }
        if (self.at(.lparen)) {
            const args = try self.parseCallArgs();
            const e = try self.newExpr(.call_user, tok.line);
            e.name = tok.text;
            e.args = args;
            return e;
        }
        const e = try self.newExpr(.ident, tok.line);
        e.name = tok.text;
        return e;
    }

    fn parseDollarPrimary(self: *Parser) diag_mod.CompileError!*Expr {
        const startTok = self.advance(); // $
        const nameTok = try self.expect(.ident, "expected name after '$'");
        var base = try self.identExpr(nameTok.text, nameTok.line);
        _ = startTok;
        while (true) {
            if (self.at(.tilde)) {
                _ = self.advance();
                const memTok = try self.expect(.ident, "expected member name after '~'");
                if (self.at(.lparen)) {
                    const args = try self.parseCallArgs();
                    const e = try self.newExpr(.call_method, memTok.line);
                    e.lhs = base;
                    e.name = memTok.text;
                    e.args = args;
                    return e;
                }
                const e = try self.newExpr(.member, memTok.line);
                e.lhs = base;
                e.name = memTok.text;
                base = e;
                continue;
            }
            if (self.at(.lt) and self.adjacent()) {
                base = try self.parseIndexPostfix(base);
                continue;
            }
            if (self.at(.lbrace) and !self.suppress_dict and self.adjacent()) {
                base = try self.parseDictPostfix(base);
                continue;
            }
            break;
        }
        return base;
    }

    fn parseTagPrimary(self: *Parser) diag_mod.CompileError!*Expr {
        const startTok = self.cur();
        if (self.peekAt(1).kind == .dollar) {
            _ = self.advance(); // lt
            _ = self.advance(); // $
            const aliasTok = try self.expect(.ident, "expected module alias");
            _ = try self.expect(.gt, "expected '>' after module alias");
            var member: []const u8 = "";
            if (self.at(.ident) and self.peekAt(1).kind == .lparen) {
                member = self.advance().text;
            }
            const args = try self.parseCallArgs();
            const e = try self.newExpr(.module_call, startTok.line);
            e.name = aliasTok.text;
            e.str_val = member;
            e.args = args;
            return e;
        }
        if (self.at(.lt) and self.peekAt(1).kind == .ident and std.mem.eql(u8, self.peekAt(1).text, "encode") and self.peekAt(2).kind == .lparen) {
            _ = self.advance();
            _ = self.advance();
            _ = try self.expect(.lparen, "expected '(' after <encode>");
            var enc: []const u8 = "";
            if (self.at(.backtick_ident) or self.at(.ident)) {
                enc = self.advance().text;
            } else {
                return self.errHere("expected encoding name");
            }
            _ = try self.expect(.rparen, "expected ')' after encoding");
            _ = try self.expect(.gt, "expected '>' after <encode(...)>");
            _ = try self.expect(.caret, "expected '^' after <encode(...)>");
            _ = try self.expect(.lparen, "expected '(' after <encode(...)>)");
            const inner = try self.parseExpr();
            _ = try self.expect(.rparen, "expected ')' after encode argument");
            if (!std.mem.eql(u8, enc, "ASCII") and !std.mem.eql(u8, enc, "UTF-8") and !std.mem.eql(u8, enc, "UTF-16")) {
                return self.errTok(startTok, "unknown encoding");
            }
            const e = try self.newExpr(.encode_op, startTok.line);
            e.name = enc;
            e.lhs = inner;
            return e;
        }
        const tagName = try self.parseTagNameAlloc();
        if (std.mem.eql(u8, tagName, "len")) {
            _ = try self.expect(.caret, "expected '^' after <len>");
            _ = try self.expect(.lparen, "expected '(' after <len>^");
            const inner = try self.parseExpr();
            _ = try self.expect(.rparen, "expected ')' after <len> argument");
            const e = try self.newExpr(.len_op, startTok.line);
            e.lhs = inner;
            return e;
        }
        if (std.mem.eql(u8, tagName, "encode")) {
            _ = try self.expect(.lparen, "expected '(' after <encode>");
            var enc: []const u8 = "";
            if (self.at(.backtick_ident) or self.at(.ident)) {
                enc = self.advance().text;
            } else {
                return self.errHere("expected encoding name");
            }
            _ = try self.expect(.rparen, "expected ')' after encoding");
            _ = try self.expect(.gt, "expected '>' after <encode(...)>");
            _ = try self.expect(.caret, "expected '^' after <encode(...)>");
            _ = try self.expect(.lparen, "expected '(' after <encode(...)>)");
            const inner = try self.parseExpr();
            _ = try self.expect(.rparen, "expected ')' after encode argument");
            if (!std.mem.eql(u8, enc, "ASCII") and !std.mem.eql(u8, enc, "UTF-8") and !std.mem.eql(u8, enc, "UTF-16")) {
                return self.errTok(startTok, "unknown encoding");
            }
            const e = try self.newExpr(.encode_op, startTok.line);
            e.name = enc;
            e.lhs = inner;
            return e;
        }
        if (std.mem.eql(u8, tagName, "memory")) {
            _ = try self.expect(.caret, "expected '^' after <memory>");
            const target = try self.parseLvalue();
            const e = try self.newExpr(.memory_op, startTok.line);
            e.lhs = target;
            return e;
        }
        if (std.mem.eql(u8, tagName, "enone")) {
            _ = try self.expect(.caret, "expected '^' after <enone>");
            const target = try self.parseLvalue();
            const e = try self.newExpr(.enone_op, startTok.line);
            e.lhs = target;
            return e;
        }
        if (std.mem.eql(u8, tagName, "printf") or std.mem.eql(u8, tagName, "print") or std.mem.eql(u8, tagName, "input") or
            std.mem.eql(u8, tagName, "now") or std.mem.eql(u8, tagName, "if") or std.mem.eql(u8, tagName, "elif") or
            std.mem.eql(u8, tagName, "else") or std.mem.eql(u8, tagName, "for") or std.mem.eql(u8, tagName, "catch") or
            std.mem.eql(u8, tagName, "return"))
        {
            return self.errTok(startTok, "system tag is a statement, not an expression");
        }
        return self.errUnknownTag(startTok, "unknown system tag");
    }

    fn parseParenPrimary(self: *Parser) diag_mod.CompileError!*Expr {
        const startTok = self.advance(); // (
        if (self.at(.rparen)) {
            _ = self.advance();
            return self.nullLit(startTok.line);
        }
        var elems: []*Expr = &.{}
        ;
        var had_comma = false;
        var had_pair = false;
        while (true) {
            const saved = self.suppress_dict;
            self.suppress_dict = true;
            const saved_nr = self.no_relational;
            self.no_relational = false;
            const elem = try self.parseExpr();
            self.suppress_dict = saved;
            self.no_relational = saved_nr;
            var finalElem = elem;
            if (self.at(.lbrace)) {
                const pairLine = self.advance().line;
                const saved2 = self.suppress_dict;
                self.suppress_dict = false;
                const val = try self.parseExpr();
                self.suppress_dict = saved2;
                _ = try self.expect(.rbrace, "expected '}' in dict entry");
                const pair = try self.newExpr(.dict_pair, pairLine);
                pair.lhs = elem;
                pair.rhs = val;
                finalElem = pair;
                had_pair = true;
            }
            elems = try self.appendExpr(elems, finalElem);
            if (self.at(.comma)) {
                _ = self.advance();
                had_comma = true;
                if (self.at(.rparen)) break;
                continue;
            }
            if (self.at(.rparen)) break;
            if (canStartExpr(self.cur())) continue;
            return self.errHere("expected ',' or ')' in tuple");
        }
        _ = try self.expect(.rparen, "expected ')' after tuple");
        if (had_pair) {
            for (elems) |el| {
                if (el.kind != .dict_pair) return self.errTok(startTok, "dict literal entries must all be key{value}");
            }
            const e = try self.newExpr(.dict_lit, startTok.line);
            var flat: []*Expr = &.{};
            for (elems) |p| {
                flat = try self.appendExpr(flat, p.lhs.?);
                flat = try self.appendExpr(flat, p.rhs.?);
            }
            e.args = flat;
            return e;
        }
        if (elems.len == 1 and !had_comma) return elems[0];
        const e = try self.newExpr(.list_lit, startTok.line);
        e.args = elems;
        return e;
    }

    fn parseBraceDictPrimary(self: *Parser) diag_mod.CompileError!*Expr {
        const startTok = self.advance(); // {
        const e = try self.newExpr(.dict_lit, startTok.line);
        if (self.at(.rbrace)) {
            _ = self.advance();
            return e;
        }
        var flat: []*Expr = &.{};
        while (true) {
            const key = try self.parseExpr();
            if (flat.len == 0 and self.at(.rbrace)) {
                _ = self.advance();
                return key;
            }
            var val: *Expr = undefined;
            if (self.at(.colon)) {
                _ = self.advance();
                val = try self.parseExpr();
            } else if (self.at(.lbrace)) {
                _ = self.advance();
                val = try self.parseExpr();
                _ = try self.expect(.rbrace, "expected '}' in dict literal");
            } else {
                return self.errHere("expected ':' in dict literal");
            }
            flat = try self.appendExpr(flat, key);
            flat = try self.appendExpr(flat, val);
            if (self.at(.comma)) {
                _ = self.advance();
                if (self.at(.rbrace)) break;
                continue;
            }
            break;
        }
        _ = try self.expect(.rbrace, "expected '}' after dict literal");
        e.args = flat;
        return e;
    }
};

pub fn parse(alloc: std.mem.Allocator, toks: []Token, source_name: []const u8, holder: *diag_mod.Holder) diag_mod.CompileError!Program {
    var parser = Parser{ .alloc = alloc, .toks = toks, .holder = holder, .source_name = source_name };
    return parser.parseProgram();
}
