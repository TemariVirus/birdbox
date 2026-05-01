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
        '.' => x64.putChar(writer) catch return fw.err.?,
        ',' => x64.getChar(writer) catch return fw.err.?,
        '[' => {
            // TODO: optimize near jumps with JZ rel8,
            // by checking the reader buffer for dest

            // Can only be written later when we know the end of the block
            _ = writer.writableArray(startBlock32_bytes) catch return fw.err.?;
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

            const dist_to_start_block = fw.logicalPos() - (block.start - startBlock32_bytes);
            if (dist_to_start_block <= fw.interface.end) {
                // Don't seek to avoid flushing
                var bw: Writer = .fixed(fw.interface.buffer[fw.interface.end - dist_to_start_block ..][0..startBlock32_bytes]);
                x64.startBlock32(&bw, @intCast(jump_offset)) catch unreachable;
            } else {
                fw.seekTo(block.start - startBlock32_bytes) catch |err| return switch (err) {
                    error.WriteFailed => fw.err.?,
                    else => |seek_err| return seek_err,
                };
                x64.startBlock32(writer, @intCast(jump_offset)) catch return fw.err.?;
                fw.seekTo(block_end - endBlock32_bytes) catch |err| return switch (err) {
                    error.WriteFailed => fw.err.?,
                    else => |seek_err| return seek_err,
                };
            }
            x64.endBlock32(writer, -@as(i32, @intCast(jump_offset))) catch return fw.err.?;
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
