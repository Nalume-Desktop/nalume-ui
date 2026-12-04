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
    // Only the appearance notification module needs the native session bus.
    const bus = b.addModule("appearance_bus", .{
        .root_source_file = b.path("appearance_bus.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "libdbus", .module = b.dependency("libdbus", .{ .target = target, .optimize = optimize }).module("libdbus") }},
    });
    const bus_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("appearance_bus_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "appearance_bus", .module = bus }},
    }) });
    // A stable, private socket address lets the test stop and replace the broker.
    const run_bus_tests = b.addSystemCommand(&.{
        "sh", "-c", "export DBUS_SESSION_BUS_ADDRESS=unix:abstract=nalume-appearance-test-$$; exec \"$@\"", "test-appearance-bus",
    });
    run_bus_tests.addArtifactArg(bus_tests);
    b.step("test-appearance-bus", "Test appearance invalidation on a private session bus").dependOn(&run_bus_tests.step);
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
