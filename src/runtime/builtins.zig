//! Runtime plug-in surface (implementation: gen_runtime.zig).
const rt = @import("gen_runtime.zig");
pub const callModule = rt.callModule;
pub const encodeValue = rt.encodeValue;
