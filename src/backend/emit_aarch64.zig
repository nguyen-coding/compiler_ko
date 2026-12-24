//! AArch64 target plug-in point. The host Zig emitter is shared;
//! selecting a non-host target passes -target to zig build-exe
//! in the runner (codegen.zig).
const emitter = @import("emit_x86_64.zig");
pub const Gen = emitter.Gen;
pub const generate = emitter.generate;
pub const Options = emitter.Options;
pub const Mode = emitter.Mode;
