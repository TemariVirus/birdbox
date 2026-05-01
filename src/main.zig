const std = @import("std");
const Io = std.Io;

const compiler = @import("compile.zig");
const elf = @import("elf.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const cwd = Io.Dir.cwd();

    const read_buf = try arena.alloc(u8, 64 * 1024);
    const write_buf = try arena.alloc(u8, 64 * 1024);

    const src_file = try cwd.openFile(io, "test.bf", .{ .allow_directory = false });
    defer src_file.close(io);
    var src = src_file.reader(io, read_buf);

    const out_file = try cwd.createFile(io, "test", .{ .truncate = true });
    defer out_file.close(io);
    var out = out_file.writer(io, write_buf);

    // Emit code
    try out.seekToUnbuffered(elf.TEXT_OFFSET);
    const diag = try compiler.compile(
        init.gpa,
        &src.interface,
        &out,
        .{ .data_size = 0x10000 },
    );
    _ = diag;

    // Write elf header
    const text_len = out.logicalPos() - elf.TEXT_OFFSET;
    try out.seekTo(0);
    try elf.emitElfHeadersOnly(&out.interface, text_len, .{});
    try out.flush();
}
