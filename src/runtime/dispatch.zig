//! Runtime plug-in surface (implementation: gen_runtime.zig).
const rt = @import("gen_runtime.zig");
pub const makeErrorValue = rt.makeErrorValue;
pub const snapshotInstanceFields = rt.snapshotInstanceFields;
