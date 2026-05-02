const std = @import("std");
const Io = std.Io;

const CliArgs = @import("CliArgs.zig");
const compiler = @import("compile.zig");
const elf = @import("elf.zig");

pub fn main(init: std.process.Init) void {
    const arena = init.arena.allocator();
    const io = init.io;
    const cwd = Io.Dir.cwd();

    const stderr_mode = Io.Terminal.Mode.detect(
        io,
        Io.File.stderr(),
        (init.environ_map.get("NO_COLOR") orelse @as([]const u8, "")).len > 0,
        (init.environ_map.get("CLICOLOR_FORCE") orelse @as([]const u8, "")).len > 0,
    ) catch unreachable;
    var stderr_writer = Io.File.stderr().writer(io, &.{});
    const stderr: Io.Terminal = .{
        .mode = stderr_mode,
        .writer = &stderr_writer.interface,
    };

    const argv = init.minimal.args.toSlice(arena) catch panic("Out of memory", .{});
    const args: CliArgs = .parse(io, argv);

    var read_buf: [16 * 1024]u8 = undefined;
    const src_file = switch (args.src) {
        .stdin => Io.File.stdin(),
        .file => |path| cwd.openFile(io, path, .{ .allow_directory = false }) catch |err| switch (err) {
            error.NameTooLong => panic("Source path was too long", .{}),
            else => panic("Error while opening {s}: {}", .{ path, err }),
        },
    };
    defer src_file.close(io);
    var src = src_file.reader(io, &read_buf);

    var write_buf: [16 * 1024]u8 = undefined;
    const out_file = createFile(io, cwd, args.out);
    defer out_file.close(io);
    var out = out_file.writer(io, &write_buf);

    // Emit code
    out.seekToUnbuffered(elf.TEXT_OFFSET) catch handleWriteError(out.err.?, args.out);
    const diag = compiler.compile(
        init.gpa,
        &src.interface,
        &out,
        .{ .data_size = args.memory },
    ) catch |err| switch (err) {
        error.EndOfStream => unreachable,
        error.ReadFailed => panic("Error while reading source file: {}", .{src.err.?}),
        else => panic("Error while writing to {s}: {}", .{ args.out, err }),
    };
    if (diag.err) |err| {
        stderr.setColor(.bold) catch {};
        _ = switch (args.src) {
            .file => |name| stderr.writer.print("{s}:{d}:{d}: ", .{ name, diag.line, diag.char }),
            .stdin => stderr.writer.print("{d}:{d}: ", .{ diag.line, diag.char }),
        } catch {};

        stderr.setColor(.red) catch {};
        stderr.writer.writeAll("error: ") catch {};

        stderr.setColor(.white) catch {};
        _ = switch (err) {
            compiler.Error.JumpTooLong => stderr.writer.writeAll("Jump length exceeded 2147483647 bytes\n"),
            compiler.Error.UnmatchedBracket => stderr.writer.writeAll("Unmatched bracket\n"),
        } catch {};

        stderr.setColor(.reset) catch {};
        std.process.exit(1);
    }

    // Write elf header
    const text_len = out.logicalPos() - elf.TEXT_OFFSET;
    out.seekTo(0) catch handleWriteError(out.err.?, args.out);
    elf.emitElfHeaders(
        &out.interface,
        text_len,
        .{ .entry_addr = compiler.ENTRY_ADDR },
    ) catch handleWriteError(out.err.?, args.out);
    out.flush() catch handleWriteError(out.err.?, args.out);

    std.process.cleanExit(io);
}

fn panic(comptime format: []const u8, args: anytype) noreturn {
    if (@import("builtin").have_error_return_tracing) {
        // Inline to not show this function in the stack trace
        @call(.always_inline, std.debug.panic, .{ format, args });
    } else {
        std.process.fatal(format, args);
    }
}

fn createFile(io: Io, cwd: Io.Dir, path: []const u8) Io.File {
    return cwd.createFile(io, path, .{
        .exclusive = false,
        .truncate = true,
        .permissions = .executable_file,
    }) catch |err| switch (err) {
        error.SymLinkLoop => {
            cwd.deleteFile(io, path) catch |err2|
                panic("Failed to delete symlink at {s}: {}", .{ path, err2 });
            return createFile(io, cwd, path);
        },
        error.NameTooLong => panic("Output path was too long", .{}),
        else => panic("Error while creating {s}: {}", .{ path, err }),
    };
}

fn handleWriteError(err: Io.File.Writer.Error, path: []const u8) noreturn {
    panic("Error while writing to {s}: {}", .{ path, err });
}
