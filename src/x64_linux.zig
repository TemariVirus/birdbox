const std = @import("std");
const syscalls = std.os.linux.syscalls.X64;
const Writer = std.Io.Writer;

const data_pointer: R64 = .rbx;

const R32 = enum(u4) {
    eax = 0,
    ecx = 1,
    edx = 2,
    ebx = 3,
    esp = 4,
    ebp = 5,
    esi = 6,
    edi = 7,
    r8d = 8,
    r9d = 9,
    r10d = 10,
    r11d = 11,
    r12d = 12,
    r13d = 13,
    r14d = 14,
    r15d = 15,

    pub fn isHigh(self: R32) bool {
        return @intFromEnum(self) > 7;
    }

    pub fn bits(self: R32) u3 {
        return @truncate(@intFromEnum(self));
    }
};

const R64 = enum(u4) {
    rax = 0,
    rcx = 1,
    rdx = 2,
    rbx = 3,
    rsp = 4,
    rbp = 5,
    rsi = 6,
    rdi = 7,
    r8 = 8,
    r9 = 9,
    r10 = 10,
    r11 = 11,
    r12 = 12,
    r13 = 13,
    r14 = 14,
    r15 = 15,

    /// For LEA src operand
    pub const rip: R64 = @enumFromInt(5);

    pub fn isHigh(self: R64) bool {
        return @intFromEnum(self) > 7;
    }

    pub fn bits(self: R64) u3 {
        return @truncate(@intFromEnum(self));
    }
};

/// Register embedded into opcode byte.
const OpReg = packed struct(u8) {
    reg: u3,
    opcode: u5,
};

const Rex = packed struct(u8) {
    b: bool = false,
    x: bool = false,
    r: bool = false,
    w: bool = false,
    unused4: u4 = 0x4,
};

const AddrMode = enum(u2) {
    /// Memory address in register
    mem0 = 0,
    /// Memory address in register + 1 byte
    mem1 = 1,
    /// Memory address in register + 4 bytes
    mem4 = 2,
    /// Register direct
    reg = 3,
};

const ModRM = packed struct(u8) {
    /// Register/memory
    src: u3,
    /// Register
    dst: u3,
    /// Addressing mode of `src`
    mod: AddrMode,
};

const ModMR = packed struct(u8) {
    /// Register/memory
    dst: u3,
    /// Register
    src: u3,
    /// Addressing mode of `dst`
    mod: AddrMode,
};

const Instruction = union(enum) {
    mov_r32_imm32: struct { R32, u32 },
    mov_r64_imm64: struct { R64, u64 },
    mov_r64_r64: struct { R64, R64 },
    inc_m8: R64,
    inc_r64: R64,
    dec_m8: R64,
    dec_r64: R64,
    lea_r64_m: struct { R64, R64, i32 },
    /// Sign-extended
    or_r64_imm8: struct { R64, i8 },
    xor_r32_r32: struct { R32, R32 },
    cmp_m8_imm8: struct { R64, u8 },
    jz_rel8: i8,
    jnz_rel8: i8,
    jz_rel32: i32,
    jnz_rel32: i32,
    // TODO: which call to use?
    // call_rel32: i32,
    call_r64: R64,
    ret: void,
    syscall: void,
};

fn emit(w: *Writer, self: Instruction) Writer.Error!void {
    emit: switch (self) {
        .mov_r32_imm32 => |in| {
            if (in.@"1" == 0) {
                continue :emit .{ .xor_r32_r32 = .{ in.@"0", in.@"0" } };
            }

            if (in.@"0".isHigh()) {
                try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh() }));
            }
            try w.writeByte(@bitCast(OpReg{
                .opcode = 0xB8 >> 3,
                .reg = in.@"0".bits(),
            }));
            try w.writeInt(u32, in.@"1", .little);
        },
        .mov_r64_imm64 => |in| {
            // Upper 32 bits are zeroed out automatically
            if (in.@"1" == 0) {
                continue :emit .{ .xor_r32_r32 = .{
                    @enumFromInt(@intFromEnum(in.@"0")),
                    @enumFromInt(@intFromEnum(in.@"0")),
                } };
            }
            if (in.@"1" <= std.math.maxInt(u32)) {
                continue :emit .{ .mov_r32_imm32 = .{
                    @enumFromInt(@intFromEnum(in.@"0")),
                    @intCast(in.@"1"),
                } };
            }
            if (in.@"1" == std.math.maxInt(u64)) {
                continue :emit .{ .or_r64_imm8 = .{ in.@"0", -1 } };
            }

            try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh(), .w = true }));
            try w.writeByte(@bitCast(OpReg{
                .opcode = 0xB8 >> 3,
                .reg = in.@"0".bits(),
            }));
            try w.writeInt(u64, in.@"1", .little);
        },
        .mov_r64_r64 => |in| {
            try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh(), .r = in.@"1".isHigh(), .w = true }));
            try w.writeByte('\x89'); // Opcode
            try w.writeByte(@bitCast(ModMR{
                .mod = .reg,
                .dst = in.@"0".bits(),
                .src = in.@"1".bits(),
            }));
        },
        .inc_m8 => |r| {
            if (r.isHigh()) {
                try w.writeByte(@bitCast(Rex{ .b = r.isHigh() }));
            }
            try w.writeByte('\xFE'); // Opcode
            try w.writeByte(@bitCast(ModMR{
                .mod = .mem0,
                .dst = r.bits(),
                .src = 0,
            }));
        },
        .inc_r64 => |r| {
            try w.writeByte(@bitCast(Rex{ .b = r.isHigh(), .w = true }));
            try w.writeByte('\xFF'); // Opcode
            try w.writeByte(@bitCast(ModMR{
                .mod = .reg,
                .dst = r.bits(),
                .src = 0,
            }));
        },
        .dec_m8 => |r| {
            if (r.isHigh()) {
                try w.writeByte(@bitCast(Rex{ .b = r.isHigh() }));
            }
            try w.writeByte('\xFE'); // Opcode
            try w.writeByte(@bitCast(ModMR{
                .mod = .mem0,
                .dst = r.bits(),
                .src = 1,
            }));
        },
        .dec_r64 => |r| {
            try w.writeByte(@bitCast(Rex{ .b = r.isHigh(), .w = true }));
            try w.writeByte('\xFF'); // Opcode
            try w.writeByte(@bitCast(ModMR{
                .mod = .reg,
                .dst = r.bits(),
                .src = 1,
            }));
        },
        .lea_r64_m => |in| {
            try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh(), .r = in.@"1".isHigh(), .w = true }));
            try w.writeByte(0x8D); // Opcode
            try w.writeByte(@bitCast(ModRM{
                .mod = .mem0,
                .dst = in.@"0".bits(),
                .src = in.@"1".bits(),
            }));
            try w.writeInt(i32, in.@"2", .little);
        },
        .or_r64_imm8 => |in| {
            try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh(), .w = true }));
            try w.writeByte('\x83'); // Opcode
            try w.writeByte(@bitCast(ModMR{
                .mod = .reg,
                .dst = in.@"0".bits(),
                .src = 1,
            }));
            try w.writeByte(@bitCast(in.@"1"));
        },
        .xor_r32_r32 => |in| {
            if (in.@"0".isHigh() or in.@"1".isHigh()) {
                try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh(), .r = in.@"1".isHigh() }));
            }
            try w.writeByte('\x31'); // Opcode
            try w.writeByte(@bitCast(ModRM{
                .mod = .reg,
                .dst = in.@"0".bits(),
                .src = in.@"1".bits(),
            }));
        },
        .cmp_m8_imm8 => |in| {
            if (in.@"0".isHigh()) {
                try w.writeByte(@bitCast(Rex{ .b = in.@"0".isHigh() }));
            }
            try w.writeByte('\x80'); // Opcode
            try w.writeByte(@bitCast(ModRM{
                .mod = .mem0,
                .dst = 7,
                .src = in.@"0".bits(),
            }));
            try w.writeByte(in.@"1");
        },
        .jz_rel8 => |rel| {
            try w.writeByte('\x74'); // Opcode
            try w.writeByte(@bitCast(rel));
        },
        .jnz_rel8 => |rel| {
            try w.writeByte('\x75'); // Opcode
            try w.writeByte(@bitCast(rel));
        },
        .jz_rel32 => |rel| {
            try w.writeAll("\x0F\x84"); // Opcode
            try w.writeInt(i32, rel, .little);
        },
        .jnz_rel32 => |rel| {
            try w.writeAll("\x0F\x85"); // Opcode
            try w.writeInt(i32, rel, .little);
        },
        .call_r64 => |r| {
            if (r.isHigh()) {
                try w.writeByte(@bitCast(Rex{ .b = r.isHigh() }));
            }
            try w.writeByte(0xFF); // Opcode
            try w.writeByte(@bitCast(ModRM{
                .mod = .reg,
                .dst = 2,
                .src = r.bits(),
            }));
        },
        .ret => try w.writeByte(0xC3),
        .syscall => try w.writeAll("\x0F\x05"),
    }
}

pub fn countBytes(f: anytype) u64 {
    var discard: Writer.Discarding = .init(&.{});
    _ = f(&discard.writer) catch unreachable;
    return discard.fullCount();
}

pub fn countBytes1(f: anytype, n: anytype) u64 {
    var discard: Writer.Discarding = .init(&.{});
    _ = f(&discard.writer, n) catch unreachable;
    return discard.fullCount();
}

/// Emits assembly routines.
pub fn routines(w: *Writer) Writer.Error!void {
    try putCharRoutine(w);
    try emit(w, .ret);
    // TODO: make routine for getChar?
}

/// Emits the prologue to set up registers and memory cells.
pub fn prologue(w: *Writer, data_size: u64) Writer.Error!void {
    // Store address of putChar routine
    const putChar_bytes: comptime_int = comptime countBytes(putCharRoutine);
    try emit(w, .{ .lea_r64_m = .{ .rbp, .rip, -(putChar_bytes + 8) } });
    // Allocate memory cells
    try alloc(w, data_size);
    try emit(w, .{ .mov_r64_r64 = .{ data_pointer, .rax } });
}

/// Allocates `len` bytes of memory, storing the start of the allocation in rax.
fn alloc(w: *Writer, len: u64) Writer.Error!void {
    try emit(w, .{ .mov_r64_imm64 = .{ .rax, @intFromEnum(syscalls.mmap) } });
    try emit(w, .{ .mov_r64_imm64 = .{ .rdi, 0 } }); // Address
    try emit(w, .{ .mov_r64_imm64 = .{ .rsi, len } }); // Length
    try emit(w, .{ .mov_r64_imm64 = .{ .rdx, 0x03 } }); // Prot = RW
    try emit(w, .{ .mov_r64_imm64 = .{ .r10, 0x22 } }); // Flags = PRIVATE | ANNONYMOUS
    try emit(w, .{ .mov_r64_imm64 = .{ .r8, @bitCast(@as(i64, -1)) } }); // fd
    try emit(w, .{ .mov_r64_imm64 = .{ .r9, 0 } }); // offset
    try emit(w, .syscall);
}

/// Emits an instruction to increment the data pointer by one.
pub fn incPtr(w: *Writer) Writer.Error!void {
    try emit(w, .{ .inc_r64 = data_pointer });
}

/// Emits an instruction to decrement the data pointer by one.
pub fn decPtr(w: *Writer) Writer.Error!void {
    try emit(w, .{ .dec_r64 = data_pointer });
}

/// Emits an instruction to increment the current cell by one.
pub fn inc(w: *Writer) Writer.Error!void {
    try emit(w, .{ .inc_m8 = data_pointer });
}

/// Emits an instruction to decrement the current cell by one.
pub fn dec(w: *Writer) Writer.Error!void {
    try emit(w, .{ .dec_m8 = data_pointer });
}

fn putCharRoutine(w: *Writer) Writer.Error!void {
    try emit(w, .{ .mov_r64_imm64 = .{ .rax, @intFromEnum(syscalls.write) } });
    try emit(w, .{ .mov_r64_imm64 = .{ .rdi, std.os.linux.STDOUT_FILENO } }); // fd
    try emit(w, .{ .mov_r64_r64 = .{ .rsi, data_pointer } }); // Buf
    try emit(w, .{ .mov_r64_imm64 = .{ .rdx, 1 } }); // Count
    try emit(w, .syscall);
}

/// Emits an instruction to output the current cell to stdout.
pub fn putChar(w: *Writer) Writer.Error!void {
    try emit(w, .{ .call_r64 = .rbp });
}

/// Emits an instruction to write the next char from stdin to the current cell.
pub fn getChar(w: *Writer) Writer.Error!void {
    try emit(w, .{ .mov_r64_imm64 = .{ .rax, @intFromEnum(syscalls.read) } });
    try emit(w, .{ .mov_r64_imm64 = .{ .rdi, std.os.linux.STDIN_FILENO } }); // fd
    try emit(w, .{ .mov_r64_r64 = .{ .rsi, data_pointer } }); // Buf
    try emit(w, .{ .mov_r64_imm64 = .{ .rdx, 1 } }); // Count
    try emit(w, .syscall);
}

/// Emits instructions to jump to the offset (in bytes) of the current cell is 0.
/// The last instruction is the jump.
pub fn startBlock8(w: *Writer, offset: i8) Writer.Error!void {
    try emit(w, .{ .cmp_m8_imm8 = .{ data_pointer, 0 } });
    try emit(w, .{ .jz_rel8 = offset });
}

/// Emits instructions to jump to the offset (in bytes) of the current cell is 0.
/// The last instruction is the jump.
pub fn startBlock32(w: *Writer, offset: i32) Writer.Error!void {
    try emit(w, .{ .cmp_m8_imm8 = .{ data_pointer, 0 } });
    try emit(w, .{ .jz_rel32 = offset });
}

/// Emits instructions to jump to the offset (in bytes) of the current cell is not 0.
/// The last instruction is the jump.
pub fn endBlock8(w: *Writer, offset: i8) Writer.Error!void {
    try emit(w, .{ .cmp_m8_imm8 = .{ data_pointer, 0 } });
    try emit(w, .{ .jnz_rel8 = offset });
}

/// Emits instructions to jump to the offset (in bytes) of the current cell is not 0.
/// The last instruction is the jump.
pub fn endBlock32(w: *Writer, offset: i32) Writer.Error!void {
    try emit(w, .{ .cmp_m8_imm8 = .{ data_pointer, 0 } });
    try emit(w, .{ .jnz_rel32 = offset });
}

/// Emits a syscall to exit with status code 0.
pub fn exit(w: *Writer) Writer.Error!void {
    try emit(w, .{ .mov_r64_imm64 = .{ .rax, @intFromEnum(syscalls.exit) } });
    try emit(w, .{ .mov_r64_imm64 = .{ .rdi, 0 } }); // status = 0
    try emit(w, .syscall);
}
