const std = @import("std");

const Parser = @import("lexopts").Parser;

src: union(enum) {
    stdin: void,
    file: []const u8,

    pub fn name(self: @This()) []const u8 {
        return switch (self) {
            .file => |n| n,
            .stdin => "stdin",
        };
    }
},
out: []const u8,
memory: u64,

const Temp = struct {
    src: ?[]const u8 = null,
    out: ?[]const u8 = null,
    stdin: bool = false,
    memory: []const u8 = "1MiB",
};

pub fn parse(io: std.Io, argv: []const [:0]const u8) @This() {
    var stdout = std.Io.File.stdout().writer(io, &.{});

    var args: Temp = .{};
    var p: Parser = .init(argv);
    while (p.next() catch p.unexpectedValue()) |arg| switch (arg) {
        .pos_arg => |val| {
            if (args.src == null) {
                args.src = val;
            } else {
                std.process.fatal("Too many arguments. Only one source file is accepted.", .{});
            }
        },
        .option => |opt| {
            if (opt.match("-h") or opt.match("--help")) {
                printHelp(&stdout.interface, p);
            } else if (opt.match("-v") or opt.match("--version")) {
                stdout.interface.writeAll(@import("options").version ++ "\n") catch {};
                stdout.flush() catch {};
                std.process.exit(0);
            } else if (opt.match("--stdin")) {
                args.stdin = true;
            } else if (opt.match("-o")) {
                args.out = p.value() catch p.missingValue();
            } else if (opt.match("-m") or opt.match("--memory")) {
                args.memory = p.value() catch p.missingValue();
            } else {
                p.unknownOpt();
            }
        },
    };

    var final: @This() = undefined;
    if (args.stdin) {
        if (args.out == null) std.process.fatal("--stdin requires -o to be set", .{});
        final.src = .stdin;
    } else if (args.src) |src| {
        if (src.len == 0) std.process.fatal("Source file path cannot be empty", .{});
        final.src = .{ .file = src };
    } else printHelp(&stdout.interface, p);

    if (args.out) |out| {
        if (out.len == 0) std.process.fatal("Output file path cannot be empty", .{});
        final.out = out;
    } else {
        const name = std.fs.path.basename(final.src.file);
        const ext = std.fs.path.extension(name);
        if (ext.len == 0) {
            std.process.fatal(
                "Default output file clashes with source file. Use -o to specify an output file.",
                .{},
            );
        }
        final.out = name[0 .. name.len - ext.len];
    }

    final.memory = parseMemorySize(args.memory) catch |err| switch (err) {
        error.Overflow => std.process.fatal("Memory size exceeds {d}B", .{std.math.maxInt(u64)}),
        error.InvalidCharacter => std.process.fatal("Invalid memory size. Accepted formats include 1024, 1KiB, 1K, 2KB", .{}),
    };
    return final;
}

fn printHelp(stdout: *std.Io.Writer, parser: Parser) noreturn {
    stdout.print(
        \\Usage: {[bin]s} [options] SOURCE
        \\
        \\The Birdbox Brainfuck compiler.
        \\
        \\Compiles the Brainfuck source file at SOURCE into an executable file.
        \\
        \\General Options:
        \\-h, --help     Print this help message.
        \\-v, --version  Print the program version.
        \\--stdin        Read Brainfuck source from STDIN instead of SOURCE.
        \\
        \\Output Options:
        \\-o             The output file. Uses a default value if not provided.
        \\-m, --memory   The amount of memory cells allocated (default: {[mem]s}).
        \\
    , .{ .bin = parser.bin_name, .mem = (Temp{}).memory }) catch {};
    stdout.flush() catch {};
    std.process.exit(0);
}

fn parseMemorySize(str: []const u8) std.fmt.ParseIntError!u64 {
    var without_suffix = str;
    var magnitude_base: usize = 1024;
    if (std.mem.endsWith(u8, without_suffix, "iB")) {
        without_suffix.len -= 2;
    } else if (std.mem.endsWith(u8, str, "B")) {
        without_suffix.len -= 1;
        magnitude_base = 1000;
    }
    if (without_suffix.len == 0) return error.InvalidCharacter;

    const orders_of_magnitude: u64 = switch (without_suffix[without_suffix.len - 1]) {
        '0'...'9' => 0,
        'k', 'K' => 1,
        'M' => 2,
        'G' => 3,
        'T' => 4,
        'P' => 5,
        'E' => 6,
        'Z' => 7,
        'Y' => 8,
        else => return error.InvalidCharacter,
    };
    if (orders_of_magnitude > 0) {
        without_suffix.len -= 1;
    } else if (std.mem.endsWith(u8, without_suffix, "iB")) {
        return error.InvalidCharacter;
    }
    const multiplier = std.math.powi(u64, magnitude_base, orders_of_magnitude) catch |err| switch (err) {
        error.Underflow => unreachable,
        error.Overflow => return error.Overflow,
    };

    const number = try std.fmt.parseInt(u64, without_suffix, 10);
    return std.math.mul(u64, number, multiplier);
}
