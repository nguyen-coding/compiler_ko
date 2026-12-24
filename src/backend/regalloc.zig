//! Frame/register accounting helpers for the Zig-source backend.
//! Values live in runtime cells; this module computes the static
//! frame slot counts used for diagnostics and future native emitters.

pub const FrameInfo = struct {
    params: usize,
    locals: usize,
    slots: usize,
};

pub fn frameSlots(params: usize, locals: usize) FrameInfo {
    return .{ .params = params, .locals = locals, .slots = params + locals };
}
