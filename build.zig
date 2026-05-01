const std = @import("std");

pub fn build(b: *std.Build) void {
    const lexopts_mod = b.dependency("lexopts", .{}).module("lexopts");

    const options = b.addOptions();
    options.addOption([]const u8, "version", version(b));
    const options_mod = options.createModule();

    const exe = b.addExecutable(.{
        .name = "birdbox",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = b.standardTargetOptions(.{}),
            .optimize = b.standardOptimizeOption(.{}),
        }),
    });
    exe.root_module.addImport("lexopts", lexopts_mod);
    exe.root_module.addImport("options", options_mod);
    b.installArtifact(exe);

    const run_exe = b.addRunArtifact(exe);
    if (b.args) |args| {
        run_exe.addArgs(args);
    }
    const run_step = b.step("run", "Run birdbox");
    run_step.dependOn(&run_exe.step);
    run_step.dependOn(b.getInstallStep());
}

fn version(b: *std.Build) []const u8 {
    const parsed = std.zon.parse.fromSliceAlloc(
        struct { version: []const u8 },
        b.allocator,
        @embedFile("build.zig.zon"),
        null,
        .{ .ignore_unknown_fields = true },
    ) catch @panic("Failed to parse build.zig.zon");
    return parsed.version;
}
