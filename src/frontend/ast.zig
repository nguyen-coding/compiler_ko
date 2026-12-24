//! AST node types for the .ko language. Flat structs with an explicit
//! kind tag keep the representation simple; every switch in semantic /
//! IR / backend must handle each kind exhaustively where it matters.
const std = @import("std");

pub const ExprKind = enum {
    int_lit,
    freal_lit,
    string_lit,
    bool_lit,
    none_lit,
    null_lit,
    ident,
    func_ref,
    list_lit,
    dict_lit,
    dict_pair,
    index,
    dict_index,
    slice,
    member,
    call_user,
    call_method,
    type_call,
    convert,
    len_op,
    encode_op,
    memory_op,
    enone_op,
    module_call,
    binary,
    unary_neg,
};

pub const Expr = struct {
    kind: ExprKind,
    line: u32 = 1,
    int_val: i64 = 0,
    freal_val: f64 = 0,
    bool_val: bool = false,
    /// Raw string content for string_lit; member name for module_call.
    str_val: []const u8 = "",
    /// Identifier / field / method / type name / binary operator text.
    name: []const u8 = "",
    args: []*Expr = &.{},
    lhs: ?*Expr = null,
    rhs: ?*Expr = null,
    /// Set by IR lowering: resolved module name for module_call.
    resolved_module: []const u8 = "",
    /// Set by IR lowering: static parameter count for call_user, -1 if unknown.
    static_arity: i64 = -1,
};

pub const Param = struct {
    name: []const u8,
    type_name: []const u8 = "",
    is_ref: bool = false,
};

pub const GenericParam = struct {
    name: []const u8,
    bound: []const u8 = "",
};

pub const Branch = struct {
    cond: ?*Expr = null,
    body: []*Stmt,
    line: u32 = 1,
};

pub const Segment = struct {
    /// Raw literal text (when expr == null).
    text: []const u8 = "",
    expr: ?*Expr = null,
    spec: []const u8 = "",
};

pub const StmtKind = enum {
    var_decl,
    instance_decl,
    func_decl,
    class_decl,
    import_decl,
    main_block,
    expr_stmt,
    now_stmt,
    print_stmt,
    printf_stmt,
    input_stmt,
    memory_dete,
    return_stmt,
    if_stmt,
    for_stmt,
    while_stmt,
    catch_stmt,
    replace_assign,
};

pub const Stmt = struct {
    kind: StmtKind,
    line: u32 = 1,
    priority: i64 = 0,
    /// Var/func/class/alias name; catch error name for catch_stmt.
    name: []const u8 = "",
    /// Declared type (var_decl), class name (instance_decl), module name (import_decl), cast type (print_stmt).
    type_name: []const u8 = "",
    init: ?*Expr = null,
    target: ?*Expr = null,
    body: []*Stmt = &.{},
    params: []Param = &.{},
    generic_params: []GenericParam = &.{},
    branches: []Branch = &.{},
    fields: []*Stmt = &.{},
    methods: []*Stmt = &.{},
    segments: []Segment = &.{},
    suffix: []const u8 = "",
    // for_stmt
    loop_var: []const u8 = "",
    start_expr: ?*Expr = null,
    step_expr: ?*Expr = null,
    end_expr: ?*Expr = null,
    // input_stmt: 1 prompt only, 2 into var, 3 prompt + new decl, 4 prompt + existing var
    input_form: u8 = 0,
    prompt: []const u8 = "",
    /// Set by IR lowering for var_decl: primitive/class type to convert to ("
    /// means no conversion; init then evaluates the inner expression).
    ir_declared_type: []const u8 = "",
    ir_needs_convert: bool = false,
    /// Set by IR lowering for instance_decl.
    ir_class_exists: bool = true,
};

pub const Program = struct {
    imports: []*Stmt = &.{},
    funcs: []*Stmt = &.{},
    classes: []*Stmt = &.{},
    global_catches: []*Stmt = &.{},
    main_body: ?[]*Stmt = null,
    main_line: u32 = 1,
    bare_exec: []*Stmt = &.{},

    pub fn effectiveMainBody(self: *const Program) []*Stmt {
        if (self.main_body) |mb| return mb;
        return self.bare_exec;
    }
};

pub fn isPrimitiveType(name: []const u8) bool {
    return std.mem.eql(u8, name, "int") or std.mem.eql(u8, name, "freal") or
        std.mem.eql(u8, name, "string") or std.mem.eql(u8, name, "booling") or
        std.mem.eql(u8, name, "byte") or std.mem.eql(u8, name, "bytes");
}

pub fn isLvalueKind(k: ExprKind) bool {
    return k == .ident or k == .index or k == .dict_index or k == .member;
}
