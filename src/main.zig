const std = @import("std");
const Io = std.Io;

const CliArgs = @import("CliArgs.zig");
const compiler = @import("compile.zig");
const elf = @import("elf.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const cwd = Io.Dir.cwd();

    const argv = try init.minimal.args.toSlice(arena);
    const args: CliArgs = .parse(io, argv);

    const read_buf = try arena.alloc(u8, 64 * 1024);
    const write_buf = try arena.alloc(u8, 64 * 1024);

    const src_file = switch (args.src) {
        .stdin => Io.File.stdin(),
        .file => |path| try cwd.openFile(io, path, .{ .allow_directory = false }),
    };
    defer switch (args.src) {
        .file => src_file.close(io),
        .stdin => {},
    };
    var src = src_file.reader(io, read_buf);

    const out_file = try cwd.createFile(io, args.out, .{
        .exclusive = false,
        .truncate = true,
        .permissions = .executable_file,
    });
    defer out_file.close(io);
    var out = out_file.writer(io, write_buf);

    // Emit code
    try out.seekToUnbuffered(elf.TEXT_OFFSET);
    const diag = try compiler.compile(
        init.gpa,
        &src.interface,
        &out,
        .{ .data_size = args.memory },
    );
    // TODO: print error with diag
    _ = diag;

    // Write elf header
    const text_len = out.logicalPos() - elf.TEXT_OFFSET;
    try out.seekTo(0);
    try elf.emitElfHeadersOnly(&out.interface, text_len, .{});
    try out.flush();
}
