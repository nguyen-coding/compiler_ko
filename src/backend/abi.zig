//! KO-ABI v1 constants mirrored from detail ABI.md.
pub const abi_version: u32 = 1;
pub const ko_value_size: usize = 24;
pub const ko_value_align: usize = 8;

pub const Tag = enum(u32) {
    null_val = 0,
    none = 1,
    int = 2,
    freal = 3,
    booling = 4,
    byte = 5,
    string = 6,
    bytes = 7,
    list = 8,
    dict = 9,
    class = 10,
    function = 11,
    error_obj = 12,
};

pub const Status = enum(u32) {
    ok = 0,
    type_error = 1,
    index_error = 2,
    key_error = 3,
    name_error = 4,
    member_error = 5,
    call_error = 6,
    argument_error = 7,
    overflow_error = 8,
    divide_by_zero = 9,
    end_of_input = 10,
    parse_error = 11,
    memory_error = 12,
    loop_error = 13,
    range_error = 14,
    io_error = 15,
    out_of_memory = 16,
    import_error = 17,
    runtime_error = 18,
    stack_overflow = 19,
};

pub fn statusName(status: u32) []const u8 {
    return switch (status) {
        1 => "TypeError",
        2 => "IndexError",
        3 => "KeyError",
        4 => "NameError",
        5 => "MemberError",
        6 => "CallError",
        7 => "ArgumentError",
        8 => "OverflowError",
        9 => "DivideByZeroError",
        10 => "EndOfInput",
        11 => "ParseError",
        12 => "MemoryError",
        13 => "LoopError",
        14 => "RangeError",
        15 => "IOError",
        16 => "OutOfMemory",
        17 => "ImportError",
        18 => "RuntimeError",
        19 => "StackOverflow",
        else => "RuntimeError",
    };
}
