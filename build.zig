const std = @import("std");

pub const Backend = enum { wayland, testing };

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const backend = b.option(Backend, "backend", "DVUI backend (default: wayland)") orelse .wayland;
    const native_types = b.option(bool, "native-types", "Expose native backend types with testing DVUI") orelse false;
    const dependency = b.dependency("dvui", .{
        .target = target,
        .optimize = optimize,
        .backend = backend,
        .@"native-types" = native_types,
    });
    const module = b.addModule("nalume_ui", .{
        .root_source_file = b.path("root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "dvui", .module = dependency.module("dvui") },
            .{ .name = "views", .module = b.dependency("views", .{ .target = target, .optimize = optimize, .backend = backend, .@"native-types" = native_types }).module("views") },
            .{ .name = "system_fonts", .module = b.dependency("system_fonts", .{ .target = target, .optimize = optimize }).module("system_fonts") },
        },
    });
    const options = b.addOptions();
    options.addOption(bool, "native_types", backend == .wayland or native_types);
    module.addOptions("nalume_ui_options", options);
    const test_step = b.step("test", "Run controls and optional native font runtime regressions");
    if (backend == .testing) {
        if (native_types) module.linkSystemLibrary("EGL", .{ .preferred_link_mode = .dynamic, .search_strategy = .mode_first });
        const tests = b.addTest(.{ .use_llvm = true, .root_module = module });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    } else {
        test_step.dependOn(&b.addFail("Shared UI frame tests require -Dbackend=testing").step);
    }
}
