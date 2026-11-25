//! Configuration paths shared by Nalume applications.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Environment = std.process.Environ.Map;

/// Returns the XDG config directory, falling back to an absolute HOME.
/// The caller owns the returned path. Null means neither location is valid.
pub fn basePath(a: Allocator, environment: *const Environment) !?[]u8 {
    if (environment.get("XDG_CONFIG_HOME")) |base| {
        if (std.fs.path.isAbsolute(base)) return try a.dupe(u8, base);
    }
    const home = environment.get("HOME") orelse return null;
    if (!std.fs.path.isAbsolute(home)) return null;
    return try std.fs.path.join(a, &.{ home, ".config" });
}

/// Returns the caller-owned Nalume config root for shared settings such as themes.
pub fn rootPath(a: Allocator, environment: *const Environment) !?[]u8 {
    const base = (try basePath(a, environment)) orelse return null;
    defer a.free(base);
    return try std.fs.path.join(a, &.{ base, "nalume" });
}

/// Returns the caller-owned configuration directory for a single application name.
pub fn appPath(a: Allocator, environment: *const Environment, app_name: []const u8) !?[]u8 {
    const root = (try rootPath(a, environment)) orelse return null;
    defer a.free(root);
    return try std.fs.path.join(a, &.{ root, app_name });
}

test "shared configuration root and app directories honor XDG and HOME" {
    const a = std.testing.allocator;
    var env = Environment.init(a);
    defer env.deinit();
    try std.testing.expectEqual(@as(?[]u8, null), try rootPath(a, &env));
    try std.testing.expectEqual(@as(?[]u8, null), try appPath(a, &env, "zushell"));

    try env.put("XDG_CONFIG_HOME", "/config");
    const root = (try rootPath(a, &env)).?;
    defer a.free(root);
    try std.testing.expectEqualStrings("/config/nalume", root);
    const zushell = (try appPath(a, &env, "zushell")).?;
    defer a.free(zushell);
    try std.testing.expectEqualStrings("/config/nalume/zushell", zushell);

    try env.put("HOME", "/home/example");
    for ([_][]const u8{ "", "relative/config" }) |base| {
        try env.put("XDG_CONFIG_HOME", base);
        const launcher = (try appPath(a, &env, "launcher")).?;
        defer a.free(launcher);
        try std.testing.expectEqualStrings("/home/example/.config/nalume/launcher", launcher);
    }
    try env.put("HOME", "relative/home");
    try std.testing.expectEqual(@as(?[]u8, null), try rootPath(a, &env));
}
