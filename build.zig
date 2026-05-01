const std = @import("std");

pub fn build(b: *std.Build) void {
    const lexopts_mod = b.dependency("lexopts", .{}).module("lexopts");

    const exe = b.addExecutable(.{
        .name = "birdbox",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = b.standardTargetOptions(.{}),
            .optimize = b.standardOptimizeOption(.{}),
        }),
    });
    exe.root_module.addImport("lexopts", lexopts_mod);
    b.installArtifact(exe);

    const run_exe = b.addRunArtifact(exe);
    if (b.args) |args| {
        run_exe.addArgs(args);
    }
    const run_step = b.step("run", "Run birdbox");
    run_step.dependOn(&run_exe.step);
    run_step.dependOn(b.getInstallStep());
}
