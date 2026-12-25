//! Test-facing re-exports of compiler internals.
pub const value = @import("core/value.zig");
pub const env = @import("core/env.zig");
pub const lexer = @import("frontend/lexer.zig");
pub const parser = @import("frontend/parser.zig");
pub const tokens = @import("frontend/tokens.zig");
pub const ast = @import("frontend/ast.zig");
pub const runtime = @import("runtime/gen_runtime.zig");
pub const diagnostics = @import("diagnostics.zig");
pub const installer = @import("import_subsystem/installer.zig");
pub const module_store = @import("import_subsystem/module_store.zig");
pub const ir_cfg = @import("ir/cfg.zig");
pub const ir_dominance = @import("ir/dominance.zig");
