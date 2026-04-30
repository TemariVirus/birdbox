const std = @import("std");
const Io = std.Io;

const elf = @import("elf.zig");
const x64 = @import("x64_linux.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const cwd = Io.Dir.cwd();

    const file = try cwd.createFile(io, "test", .{ .truncate = true });
    defer file.close(io);
    const file_buf = try arena.alloc(u8, 64 * 1024);
    defer arena.free(file_buf);
    var f = file.writer(io, file_buf);
    const w = &f.interface;

    // Emit code
    try f.seekToUnbuffered(elf.TEXT_OFFSET);
    try x64.prologue(w, 0x10000);
    //
    for (0..'A') |_| {
        try x64.inc(w);
    }
    for (0..26) |_| {
        try x64.putChar(w);
        try x64.inc(w);
    }
    try x64.incPtr(w);
    for (0..'\n') |_| {
        try x64.inc(w);
    }
    try x64.putChar(w);
    //
    try x64.exit(w);
    const text_len = f.logicalPos() - elf.TEXT_OFFSET;

    // Write elf header
    try f.seekTo(0);
    try elf.emitElfHeadersOnly(w, text_len, .{});
    try f.flush();
}
