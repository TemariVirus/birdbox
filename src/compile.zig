const std = @import("std");
const Allocator = std.mem.Allocator;
const Reader = std.Io.Reader;
const Writer = std.Io.Writer;

const x64 = @import("x64_linux.zig");

pub const Options = struct {
    /// Number of memory cells
    data_size: u64,
};

pub const Diagnostics = struct {
    /// The line number where the error occured.
    line: usize = 1,
    /// The position in the line where the error occured.
    char: usize = 1,
    /// The error, if any.
    err: ?Error = null,
};

pub const Error = error{
    JumpTooLong,
    UnmatchedBracket,
};

const Block = struct {
    /// The line number where the block starts.
    line: usize,
    /// The position in the line where the block starts.
    char: usize,
    /// Byte offset where the block starts.
    start: u64,
    is_short: bool,
};

pub const ENTRY_ADDR = x64.countBytes(x64.routines);

/// Reads Brainfuck code from `r` and writes the equivalent machine code to `w.writer()`.
pub fn compile(
    gpa: Allocator,
    r: *Reader,
    fw: *std.Io.File.Writer,
    options: Options,
) !Diagnostics {
    const max_lookahead = 512;
    std.debug.assert(r.buffer.len >= max_lookahead);

    const startBlock8_bytes = comptime x64.countBytes1(x64.startBlock8, 1);
    const startBlock32_bytes = comptime x64.countBytes1(x64.startBlock32, 1);
    const endBlock8_bytes = comptime x64.countBytes1(x64.endBlock8, 1);
    const endBlock32_bytes = comptime x64.countBytes1(x64.endBlock32, 1);

    const start = fw.logicalPos();
    const writer: *Writer = &fw.interface;
    x64.routines(writer) catch return fw.err.?;
    x64.prologue(writer, options.data_size) catch return fw.err.?;

    var stack: std.ArrayList(Block) = .empty;
    defer stack.deinit(gpa);

    var diag: Diagnostics = .{};
    // TODO: async read while writing?
    while (r.takeByte()) |c| : (diag.char += 1) switch (c) {
        '>' => x64.incPtr(writer) catch return fw.err.?,
        '<' => x64.decPtr(writer) catch return fw.err.?,
        '+' => x64.inc(writer) catch return fw.err.?,
        '-' => x64.dec(writer) catch return fw.err.?,
        '.' => x64.putChar(writer, fw.logicalPos() - start) catch return fw.err.?,
        ',' => x64.getChar(writer, fw.logicalPos() - start) catch return fw.err.?,
        '[' => {
            // Check if jump offset is < 128 bytes
            var startBlock_bytes = startBlock32_bytes;
            var count: u64 = 0;
            var depth: u32 = 1;
            r.rebase(max_lookahead) catch {};
            outer: for (r.seek..r.buffer.len) |seek| {
                while (seek >= r.end) {
                    r.fillMore() catch |err| switch (err) {
                        error.EndOfStream => break :outer,
                        else => return err,
                    };
                }
                switch (r.buffer[seek]) {
                    '>' => count += comptime x64.countBytes(x64.incPtr),
                    '<' => count += comptime x64.countBytes(x64.decPtr),
                    '+' => count += comptime x64.countBytes(x64.inc),
                    '-' => count += comptime x64.countBytes(x64.dec),
                    '.' => count +=
                        if (fw.logicalPos() + count - start < x64.putChar_pos_tresh)
                            comptime x64.countBytes1(x64.putChar, 0)
                        else
                            comptime x64.countBytes1(x64.putChar, x64.putChar_pos_tresh + 1),
                    ',' => count +=
                        if (fw.logicalPos() + count - start < x64.getChar_pos_tresh)
                            comptime x64.countBytes1(x64.getChar, 0)
                        else
                            comptime x64.countBytes1(x64.getChar, x64.getChar_pos_tresh + 1),
                    '[' => {
                        count += startBlock8_bytes;
                        depth += 1;
                    },
                    ']' => {
                        count += endBlock8_bytes;
                        depth -= 1;
                    },
                    else => {},
                }
                if (count > std.math.maxInt(i8)) {
                    break;
                }
                if (depth == 0) {
                    startBlock_bytes = startBlock8_bytes;
                    break;
                }
            }

            // Can only be written later when we know the end of the block
            _ = writer.writableSlice(startBlock_bytes) catch return fw.err.?;
            try stack.append(gpa, .{
                .char = diag.char,
                .line = diag.line,
                .start = fw.logicalPos(),
                .is_short = startBlock_bytes == startBlock8_bytes,
            });
        },
        ']' => {
            const block = stack.pop() orelse {
                diag.err = Error.UnmatchedBracket;
                return diag;
            };
            const startBlock_bytes = if (block.is_short) startBlock8_bytes else startBlock32_bytes;
            const endBlock_bytes = if (block.is_short) endBlock8_bytes else endBlock32_bytes;
            const block_end = fw.logicalPos() + endBlock_bytes;
            const jump_offset = block_end - block.start;
            if (jump_offset > std.math.maxInt(i32)) {
                diag.err = Error.JumpTooLong;
                return diag;
            }

            const dist_to_start_block = fw.logicalPos() - (block.start - startBlock_bytes);
            if (dist_to_start_block <= fw.interface.end) {
                // Don't seek to avoid flushing
                var bw: Writer = .fixed(fw.interface.buffer[fw.interface.end - dist_to_start_block ..][0..startBlock_bytes]);
                startBlock(&bw, block.is_short, jump_offset) catch unreachable;
            } else {
                fw.seekTo(block.start - startBlock_bytes) catch |err| return switch (err) {
                    error.WriteFailed => fw.err.?,
                    else => |seek_err| return seek_err,
                };
                startBlock(writer, block.is_short, jump_offset) catch return fw.err.?;
                fw.seekTo(block_end - endBlock_bytes) catch |err| return switch (err) {
                    error.WriteFailed => fw.err.?,
                    else => |seek_err| return seek_err,
                };
            }
            endBlock(writer, block.is_short, jump_offset) catch return fw.err.?;
        },
        '\n' => {
            diag.line += 1;
            diag.char = 0;
            continue;
        },
        else => {},
    } else |err| switch (err) {
        Reader.Error.EndOfStream => {},
        else => return err,
    }
    if (stack.pop()) |block| {
        diag.line = block.line;
        diag.char = block.char;
        diag.err = Error.UnmatchedBracket;
        return diag;
    }

    x64.exit(writer) catch return fw.err.?;
    return diag;
}

fn startBlock(writer: *Writer, is_short: bool, jump_offset: u64) Writer.Error!void {
    if (is_short) {
        try x64.startBlock8(writer, @intCast(jump_offset));
    } else {
        try x64.startBlock32(writer, @intCast(jump_offset));
    }
}

fn endBlock(writer: *Writer, is_short: bool, jump_offset: u64) Writer.Error!void {
    if (is_short) {
        try x64.endBlock8(writer, -@as(i8, @intCast(jump_offset)));
    } else {
        try x64.endBlock32(writer, -@as(i32, @intCast(jump_offset)));
    }
}
