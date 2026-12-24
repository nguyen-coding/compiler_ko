//! Stack-frame layout description (cell slots + shadow space).
pub const Layout = struct {
    cell_slots: usize,
    call_arg_slots: usize,
    spill_slots: usize,

    pub fn total(self: *const Layout) usize {
        return self.cell_slots + self.call_arg_slots + self.spill_slots;
    }
};

pub fn layoutFor(param_count: usize, local_count: usize, max_call_args: usize) Layout {
    return .{
        .cell_slots = param_count + local_count,
        .call_arg_slots = max_call_args,
        .spill_slots = 4,
    };
}
