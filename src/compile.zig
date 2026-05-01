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
};

/// Reads Brainfuck code from `r` and writes the equivalent machine code to `w.writer()`.
pub fn compile(
    gpa: Allocator,
    r: *Reader,
    fw: *std.Io.File.Writer,
    options: Options,
) !Diagnostics {
    const startBlock32_bytes = comptime countBytes1(x64.startBlock32, 1);
    const endBlock32_bytes = comptime countBytes1(x64.endBlock32, 1);

    const writer: *Writer = &fw.interface;
    try x64.prologue(writer, options.data_size);

    var stack: std.ArrayList(Block) = .empty;
    defer stack.deinit(gpa);

    var diag: Diagnostics = .{};
    // TODO: async read while writing?
    while (r.takeByte()) |c| {
        switch (c) {
            '>' => try x64.incPtr(writer),
            '<' => try x64.decPtr(writer),
            '+' => try x64.inc(writer),
            '-' => try x64.dec(writer),
            '.' => try x64.putChar(writer),
            ',' => try x64.getChar(writer),
            '[' => {
                // TODO: optimize near jumps with JZ rel8,
                // by checking the reader buffer for dest

                // Can only be written later when we know the end of the block
                _ = try writer.writableArray(startBlock32_bytes);
                try stack.append(gpa, .{
                    .char = diag.char,
                    .line = diag.line,
                    .start = fw.logicalPos(),
                });
            },
            ']' => {
                const block = stack.pop() orelse {
                    diag.err = Error.UnmatchedBracket;
                    return diag;
                };
                const block_end = fw.logicalPos() + endBlock32_bytes;
                const jump_offset = block_end - block.start;
                if (jump_offset > std.math.maxInt(i32)) {
                    diag.err = Error.JumpTooLong;
                    return diag;
                }

                try x64.endBlock32(writer, -@as(i32, @intCast(jump_offset)));
                // TODO: don't flush if possible
                try fw.seekTo(block.start - startBlock32_bytes);
                try x64.startBlock32(writer, @intCast(jump_offset));
                try fw.seekTo(block_end);
            },
            '\n' => {
                diag.line += 1;
                diag.char = 1;
                continue;
            },
            else => {},
        }
        diag.char += 1;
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

    try x64.exit(writer);
    return diag;
}

fn countBytes(f: anytype) u64 {
    var discard: Writer.Discarding = .init(&.{});
    _ = f(&discard.writer) catch unreachable;
    return discard.fullCount();
}

fn countBytes1(f: anytype, n: anytype) u64 {
    var discard: Writer.Discarding = .init(&.{});
    _ = f(&discard.writer, n) catch unreachable;
    return discard.fullCount();
}
