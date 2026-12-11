//! File format and storage shared by Nalume applications.
const std = @import("std");
const Theme = @import("theme.zig");
const DynamicTheme = @import("dynamic_theme.zig");
const Allocator = std.mem.Allocator;
const max_size = 32 * 1024;
const wallpaper_seed_file = "wallpaper-seed.json";

pub const default_id = "pine";
const preset_batches = .{
    .{
        .marker = ".themes-initialized-v1",
        .initial = true,
        .presets = .{
            .{ default_id, @embedFile("themes/pine.json") },
            .{ "slate", @embedFile("themes/slate.json") },
            .{ "warm-light", @embedFile("themes/warm-light.json") },
            .{ "high-contrast", @embedFile("themes/high-contrast.json") },
        },
    },
    .{
        .marker = ".themes-initialized-v2",
        .initial = false,
        .presets = .{.{ "charcoal", @embedFile("themes/charcoal.json") }},
    },
};

const Document = struct {
    schema: u32,
    name: []const u8,
    mode: enum { dark, light },
    colors: std.json.ArrayHashMap([]const u8),
};
pub const Source = enum { preset, wallpaper };

pub const DynamicSettings = struct {
    dark: bool = true,
    variant: DynamicTheme.Variant = .tonal_spot,
    /// Contrast level percentage in [-100, 100], mapped to [-1.0, 1.0].
    contrast_percent: i8 = 0,

    pub fn validate(self: DynamicSettings) !void {
        if (self.contrast_percent < -100 or self.contrast_percent > 100) return error.InvalidAppearanceContrast;
    }

    pub fn contrastLevel(self: DynamicSettings) f64 {
        return @as(f64, @floatFromInt(self.contrast_percent)) / 100.0;
    }
};

// New fields are optional additions to schema 1.
const Selection = struct {
    schema: u32 = 1,
    source: Source = .preset,
    theme: []const u8,
    accent: ?u24 = null,
    dynamic: ?DynamicSettings = null,
    metrics: ?Metrics = null,
};

const WallpaperSeedDocument = struct {
    schema: u32 = 1,
    seed: u24,
};

/// Application-wide appearance controls.
pub const Metrics = struct {
    const defaults: Theme.Config = .{};

    opacity: u32 = defaults.opacity,
    background_opacity: u32 = defaults.background_opacity,
    surface_opacity: u32 = defaults.surface_opacity,
    foreground_opacity: u32 = defaults.foreground_opacity,
    window_corner_radius: u32 = defaults.window_corner_radius,
    surface_corner_radius: u32 = defaults.surface_corner_radius,
    control_corner_radius: u32 = defaults.control_corner_radius,
    popup_corner_radius: u32 = defaults.popup_corner_radius,
    tooltip_corner_radius: u32 = defaults.tooltip_corner_radius,
    animation_enabled: bool = true,

    pub fn themeConfig(self: Metrics) Theme.Config {
        var config: Theme.Config = .{};
        inline for (@typeInfo(Metrics).@"struct".field_names) |name| {
            if (@hasField(Theme.Config, name)) @field(config, name) = @field(self, name);
        }
        return config;
    }

    pub fn validate(self: Metrics) !void {
        inline for (.{ self.opacity, self.background_opacity, self.surface_opacity, self.foreground_opacity }) |value| {
            if (value > 100) return error.InvalidAppearanceOpacity;
        }
        inline for (.{ self.window_corner_radius, self.surface_corner_radius, self.control_corner_radius, self.popup_corner_radius, self.tooltip_corner_radius }) |value| {
            if (value > 128) return error.InvalidAppearanceRadius;
        }
    }
};

pub const Settings = struct {
    source: Source = .preset,
    theme: []const u8 = default_id,
    /// RGB packed as 0xRRGGBB. Null uses the selected preset's accent (or wallpaper seed in dynamic mode).
    accent: ?u24 = null,
    dynamic: DynamicSettings = .{},
    metrics: Metrics = .{},
};

pub const Entry = struct {
    id: []const u8,
    name: []const u8,
    appearance: Theme.Appearance,
};

pub const fallback: Entry = .{ .id = default_id, .name = "深松绿", .appearance = .{} };
pub const Catalog = struct {
    arena: std.heap.ArenaAllocator,
    entries: []const Entry,
    names: []const []const u8,
    selected: usize,
    status: Status = .valid,
    malformed_bytes: ?[]const u8 = null,
    settings: Settings = .{},
    wallpaper_seed: ?u24 = null,

    pub const Status = enum { valid, missing_preset, malformed, unsupported, unavailable };

    pub fn appearance(self: Catalog) Theme.Appearance {
        if (self.settings.source == .wallpaper) {
            const seed = self.settings.accent orelse self.wallpaper_seed orelse DynamicTheme.default_seed;
            return DynamicTheme.appearanceFromSeed(
                seed,
                self.settings.dynamic.variant,
                self.settings.dynamic.dark,
                self.settings.dynamic.contrastLevel(),
            );
        }
        return self.entries[self.selected].appearance.withAccent(self.settings.accent);
    }

    /// On live reload a missing preset leaves the caller's palette in place.
    /// Its valid metrics still apply. At startup the built-in palette is used.
    pub fn resolvedAppearance(self: Catalog, startup: bool) !?Theme.Appearance {
        return switch (self.status) {
            .valid => self.appearance(),
            .missing_preset => if (startup) self.appearance() else null,
            .malformed, .unsupported, .unavailable => error.InvalidThemeSelection,
        };
    }

    pub fn deinit(self: *Catalog) void {
        self.arena.deinit();
    }
};

fn validId(id: []const u8) bool {
    if (id.len == 0 or id.len > 64 or !std.ascii.isAlphanumeric(id[0])) return false;
    for (id) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '-' and ch != '_') return false;
    return true;
}

fn parseColor(hex: []const u8) !@FieldType(Theme.Palette, "text") {
    if (hex.len != 7 or hex[0] != '#') return error.InvalidThemeColor;
    for (hex[1..]) |ch| if (!std.ascii.isHex(ch)) return error.InvalidThemeColor;
    const rgb = try std.fmt.parseInt(u24, hex[1..], 16);
    return .{ .r = @truncate(rgb >> 16), .g = @truncate(rgb >> 8), .b = @truncate(rgb) };
}

fn parse(a: Allocator, id: []const u8, bytes: []const u8) !Entry {
    const doc = try std.json.parseFromSlice(Document, a, bytes, .{ .ignore_unknown_fields = true });
    defer doc.deinit();
    if (doc.value.schema != 1) return error.UnsupportedThemeSchema;
    const name = doc.value.name;
    if (name.len == 0 or name.len > 128 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidThemeName;
    for (name) |ch| if (ch < 0x20 or ch == 0x7f) return error.InvalidThemeName;
    var appearance: Theme.Appearance = .{ .dark = doc.value.mode == .dark };
    inline for (@typeInfo(Theme.Palette).@"struct".field_names) |field| {
        @field(appearance.palette, field) = try parseColor(doc.value.colors.map.get(field) orelse return error.MissingThemeColor);
    }
    return .{ .id = id, .name = try a.dupe(u8, name), .appearance = appearance };
}

fn writeAtomic(dir: std.Io.Dir, io: std.Io, path: []const u8, bytes: []const u8, replace: bool) !void {
    var file = try dir.createFileAtomic(io, path, .{ .replace = replace, .permissions = .fromMode(0o600) });
    defer file.deinit(io);
    try file.file.writeStreamingAll(io, bytes);
    try file.file.sync(io);
    if (replace) try file.replace(io) else try file.link(io);
}

fn createMissing(dir: std.Io.Dir, io: std.Io, path: []const u8, bytes: []const u8) !void {
    writeAtomic(dir, io, path, bytes, false) catch |err| switch (err) {
        error.PathAlreadyExists => {},
        else => return err,
    };
}

pub fn initialize(io: std.Io, root: std.Io.Dir) !void {
    // Seed each batch once so upgrades never recreate deleted older presets.
    inline for (preset_batches) |batch| {
        root.access(io, batch.marker, .{}) catch |err| switch (err) {
            error.FileNotFound => {
                try root.createDirPath(io, "themes");
                const dir = try root.openDir(io, "themes", .{});
                defer dir.close(io);
                inline for (batch.presets) |preset| try createMissing(dir, io, preset[0] ++ ".json", preset[1]);
                if (batch.initial) try createMissing(root, io, "theme.json", "{\"schema\":1,\"theme\":\"" ++ default_id ++ "\"}\n");
                try createMissing(root, io, batch.marker, "");
            },
            else => return err,
        };
    }
}

/// Replace the shared settings in one atomic file action. For a user editing
/// an existing snapshot, use commitChanged to preserve unrelated newer edits.
pub fn commit(a: Allocator, io: std.Io, root_path: []const u8, settings: Settings) !void {
    var root = try std.Io.Dir.cwd().openDir(io, root_path, .{});
    defer root.close(io);
    const lock = try root.openFile(io, ".", .{ .lock = .exclusive });
    defer lock.close(io);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    _ = try readSelection(arena.allocator(), io, root, null);
    try writeSettings(a, io, root, settings);
}

fn writeSettings(a: Allocator, io: std.Io, root: std.Io.Dir, settings: Settings) !void {
    if (!validId(settings.theme)) return error.InvalidThemeId;
    try settings.dynamic.validate();
    try settings.metrics.validate();
    const document: Selection = .{
        .source = settings.source,
        .theme = settings.theme,
        .accent = settings.accent,
        .dynamic = settings.dynamic,
        .metrics = settings.metrics,
    };
    const bytes = try std.json.Stringify.valueAlloc(a, document, .{ .whitespace = .indent_2 });
    defer a.free(bytes);
    try writeAtomic(root, io, "theme.json", bytes, true);
}

/// Atomically persist the wallpaper-extracted seed color in a dedicated file
/// (`wallpaper-seed.json`) so wallpaper playback never contends with `theme.json`.
pub fn commitWallpaperSeed(a: Allocator, io: std.Io, root_path: []const u8, seed: u24) !void {
    var root = try std.Io.Dir.cwd().createDirPathOpen(io, root_path, .{});
    defer root.close(io);
    const document: WallpaperSeedDocument = .{ .seed = seed };
    const bytes = try std.json.Stringify.valueAlloc(a, document, .{ .whitespace = .indent_2 });
    defer a.free(bytes);
    try writeAtomic(root, io, wallpaper_seed_file, bytes, true);
}

pub fn readWallpaperSeed(a: Allocator, io: std.Io, root: std.Io.Dir) ?u24 {
    const bytes = root.readFileAlloc(io, wallpaper_seed_file, a, .limited(max_size)) catch return null;
    defer a.free(bytes);
    const parsed = std.json.parseFromSlice(WallpaperSeedDocument, a, bytes, .{ .ignore_unknown_fields = true }) catch return null;
    defer parsed.deinit();
    if (parsed.value.schema != 1) return null;
    return parsed.value.seed;
}

/// Merge user-changed fields with the current disk state under a lock on the
/// stable parent directory. Renaming the settings file cannot invalidate it.
pub fn commitChanged(a: Allocator, io: std.Io, root_path: []const u8, base: Settings, draft: Settings) !void {
    var root = try std.Io.Dir.cwd().openDir(io, root_path, .{});
    defer root.close(io);
    const lock = try root.openFile(io, ".", .{ .lock = .exclusive });
    defer lock.close(io);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    var current = try loadSettings(arena.allocator(), io, root, null);
    if (base.source != draft.source) current.source = draft.source;
    if (!std.mem.eql(u8, base.theme, draft.theme)) current.theme = draft.theme;
    if (base.accent != draft.accent) current.accent = draft.accent;
    inline for (@typeInfo(DynamicSettings).@"struct".field_names) |name| {
        if (@field(base.dynamic, name) != @field(draft.dynamic, name))
            @field(current.dynamic, name) = @field(draft.dynamic, name);
    }
    inline for (@typeInfo(Metrics).@"struct".field_names) |name| {
        if (@field(base.metrics, name) != @field(draft.metrics, name))
            @field(current.metrics, name) = @field(draft.metrics, name);
    }
    try writeSettings(a, io, root, current);
}

/// This operation is only for an explicit recovery action in the editor. A
/// stale button must never reset someone else's repair (or another bad file).
pub fn recoverMalformed(a: Allocator, io: std.Io, root: std.Io.Dir, observed: *const Catalog) !void {
    if (observed.status != .malformed) return error.RecoveryUnavailable;
    const original = observed.malformed_bytes orelse return error.RecoveryUnavailable;
    const lock = try root.openFile(io, ".", .{ .lock = .exclusive });
    defer lock.close(io);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    var current: ?[]const u8 = null;
    if (readSelection(arena.allocator(), io, root, &current)) |_| {
        return error.AppearanceChanged;
    } else |err| switch (err) {
        error.MalformedSharedSettings => if (!std.mem.eql(u8, current.?, original)) return error.AppearanceChanged,
        else => return err,
    }
    try writeSettings(a, io, root, .{});
}

// Inspect the schema before decoding any schema-1 fields: future formats may
// remove or change their types. Only a failure decoding the current document
// is recoverable. Filesystem errors pass through separately.
fn parseSelection(arena: Allocator, bytes: []const u8) !Selection {
    const value = std.json.parseFromSliceLeaky(std.json.Value, arena, bytes, .{}) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.MalformedSharedSettings,
    };
    if (value != .object) return error.MalformedSharedSettings;
    if (value.object.get("schema")) |schema| switch (schema) {
        .integer => |n| if (n != 1) return error.UnsupportedSharedSettingsSchema,
        .number_string => return error.UnsupportedSharedSettingsSchema,
        else => return error.MalformedSharedSettings,
    };
    const selection = std.json.parseFromValueLeaky(Selection, arena, value, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.MalformedSharedSettings,
    };
    if (!validId(selection.theme)) return error.MalformedSharedSettings;
    if (selection.dynamic) |dynamic| dynamic.validate() catch return error.MalformedSharedSettings;
    if (selection.metrics) |metrics| metrics.validate() catch return error.MalformedSharedSettings;
    return selection;
}

fn readSelection(arena: Allocator, io: std.Io, root: std.Io.Dir, malformed: ?*?[]const u8) !Selection {
    const bytes = root.readFileAlloc(io, "theme.json", arena, .limited(max_size)) catch |err| switch (err) {
        error.FileNotFound => return .{ .theme = default_id },
        else => return err,
    };
    return parseSelection(arena, bytes) catch |err| {
        if (err == error.MalformedSharedSettings) {
            if (malformed) |out| out.* = bytes;
        }
        return err;
    };
}

fn loadSettings(arena: Allocator, io: std.Io, root: std.Io.Dir, malformed: ?*?[]const u8) !Settings {
    const selection = try readSelection(arena, io, root, malformed);
    return .{
        .source = selection.source,
        .theme = selection.theme,
        .accent = selection.accent,
        .dynamic = selection.dynamic orelse DynamicSettings{},
        .metrics = selection.metrics orelse Metrics{},
    };
}

pub fn load(gpa: Allocator, io: std.Io, root: std.Io.Dir) !Catalog {
    var catalog: Catalog = .{
        .arena = .init(gpa),
        .entries = &.{},
        .names = &.{},
        .selected = 0,
    };
    errdefer catalog.deinit();
    const a = catalog.arena.allocator();
    catalog.settings = loadSettings(a, io, root, &catalog.malformed_bytes) catch |err| blk: {
        catalog.status = switch (err) {
            error.OutOfMemory => return err,
            error.MalformedSharedSettings => .malformed,
            error.UnsupportedSharedSettingsSchema => .unsupported,
            else => .unavailable,
        };
        break :blk .{};
    };
    catalog.wallpaper_seed = readWallpaperSeed(gpa, io, root);
    const id = catalog.settings.theme;
    var entries: std.ArrayList(Entry) = .empty;
    if (root.openDir(io, "themes", .{ .iterate = true })) |opened| {
        var dir = opened;
        defer dir.close(io);
        var iterator = dir.iterate();
        while (try iterator.next(io)) |file| {
            if (!std.mem.endsWith(u8, file.name, ".json")) continue;
            const stem = file.name[0 .. file.name.len - ".json".len];
            if (!validId(stem)) continue;
            switch (file.kind) {
                .file => {},
                .sym_link, .unknown => {
                    const stat = dir.statFile(io, file.name, .{}) catch |err| {
                        if (catalog.status == .valid and std.mem.eql(u8, stem, id)) catalog.status = .missing_preset;
                        std.log.warn("Ignoring unreadable theme {s}: {s}", .{ stem, @errorName(err) });
                        continue;
                    };
                    if (stat.kind != .file) continue;
                },
                else => continue,
            }
            const bytes = dir.readFileAlloc(io, file.name, gpa, .limited(max_size)) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    if (catalog.status == .valid and std.mem.eql(u8, stem, id)) catalog.status = .missing_preset;
                    continue;
                },
            };
            defer gpa.free(bytes);
            var entry = parse(a, "", bytes) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    if (catalog.status == .valid and std.mem.eql(u8, stem, id)) catalog.status = .missing_preset;
                    std.log.warn("Ignoring invalid theme {s}: {s}", .{ stem, @errorName(err) });
                    continue;
                },
            };
            entry.id = try a.dupe(u8, stem);
            try entries.append(a, entry);
        }
    } else |err| if (err != error.FileNotFound) return err;

    for (entries.items) |entry| {
        if (std.mem.eql(u8, entry.id, default_id)) break;
    } else {
        try entries.append(a, fallback);
    }
    std.mem.sort(Entry, entries.items, {}, lessThan);
    catalog.entries = entries.items;
    const names = try a.alloc([]const u8, entries.items.len);
    for (entries.items, names, 0..) |entry, *name, i| {
        name.* = entry.name;
        if (std.mem.eql(u8, entry.id, id)) catalog.selected = i;
    }
    if (catalog.status == .valid and catalog.settings.source == .preset and !std.mem.eql(u8, id, entries.items[catalog.selected].id)) catalog.status = .missing_preset;
    catalog.names = names;
    return catalog;
}

fn lessThan(_: void, a: Entry, b: Entry) bool {
    if (std.mem.eql(u8, a.id, default_id)) return !std.mem.eql(u8, b.id, default_id);
    if (std.mem.eql(u8, b.id, default_id)) return false;
    return std.mem.lessThan(u8, a.id, b.id);
}

test "default Metrics match Theme.Config defaults" {
    try std.testing.expectEqualDeep(Theme.Config{}, (Metrics{}).themeConfig());
}

test "theme presets initialize once and selection survives reload" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try initialize(io, tmp.dir);
    var initial = try load(a, io, tmp.dir);
    defer initial.deinit();
    try std.testing.expectEqual(@as(usize, 5), initial.entries.len);
    try std.testing.expectEqualDeep(fallback.appearance, initial.entries[initial.selected].appearance);

    const path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(path);
    try commitChanged(a, io, path, initial.settings, .{ .theme = "warm-light", .metrics = .{ .opacity = 45 } });
    var reopened = try load(a, io, tmp.dir);
    defer reopened.deinit();
    try std.testing.expectEqualStrings("warm-light", reopened.entries[reopened.selected].id);
    try std.testing.expect(!reopened.entries[reopened.selected].appearance.dark);

    try tmp.dir.deleteFile(io, "themes/warm-light.json");
    try initialize(io, tmp.dir);
    var missing = try load(a, io, tmp.dir);
    defer missing.deinit();
    try std.testing.expectEqual(@as(usize, 4), missing.entries.len);
    try std.testing.expectEqual(.missing_preset, missing.status);
    try std.testing.expectEqualStrings(default_id, missing.entries[missing.selected].id);
    try std.testing.expectEqualStrings("warm-light", missing.settings.theme);
    try std.testing.expectEqual(@as(u32, 45), missing.settings.metrics.opacity);
}

test "preset upgrade adds charcoal to an existing catalog once" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "themes");
    try createMissing(tmp.dir, io, ".themes-initialized-v1", "");
    try createMissing(tmp.dir, io, "themes/slate.json", @embedFile("themes/slate.json"));
    try createMissing(tmp.dir, io, "theme.json", "{\"schema\":1,\"theme\":\"slate\"}");

    try initialize(io, tmp.dir);
    var catalog = try load(a, io, tmp.dir);
    defer catalog.deinit();
    try std.testing.expectEqualStrings("slate", catalog.entries[catalog.selected].id);
    const charcoal = for (catalog.entries) |entry| {
        if (std.mem.eql(u8, entry.id, "charcoal")) break entry;
    } else return error.MissingCharcoalPreset;
    try std.testing.expect(charcoal.appearance.dark);
    try std.testing.expectEqualStrings("炭灰", charcoal.name);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "themes/warm-light.json", .{}));

    try tmp.dir.deleteFile(io, "themes/charcoal.json");
    try initialize(io, tmp.dir);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "themes/charcoal.json", .{}));
}

test "selection-only settings default metrics and preserve custom and symlinked presets" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const selection =
        \\{"schema":1,"theme":"linked"}
    ;
    try createMissing(tmp.dir, io, "theme.json", selection);
    try initialize(io, tmp.dir);
    const preset = @embedFile("themes/warm-light.json");
    try createMissing(tmp.dir, io, "external.json", preset);
    try tmp.dir.symLink(io, "../external.json", "themes/linked.json", .{});

    var first = try load(a, io, tmp.dir);
    defer first.deinit();
    try std.testing.expectEqual(.valid, first.status);
    try std.testing.expectEqualStrings("linked", first.settings.theme);
    try std.testing.expectEqualDeep(Metrics{}, first.settings.metrics);
    try expectFile(tmp.dir, "theme.json", selection);

    const path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(path);
    var draft = first.settings;
    draft.accent = 0xFFFFFF;
    draft.metrics.surface_opacity = 54;
    try commitChanged(a, io, path, first.settings, draft);
    var reopened = try load(a, io, tmp.dir);
    defer reopened.deinit();
    try std.testing.expectEqualDeep(draft, reopened.settings);
    try std.testing.expect(!reopened.appearance().dark);
    try std.testing.expectEqual(@as(u8, 255), reopened.appearance().palette.accent.b);
    try std.testing.expectEqual(@as(u8, 0), reopened.appearance().palette.on_accent.r);
    try std.testing.expectEqual(@as(u8, 0x28), reopened.entries[reopened.selected].appearance.palette.accent.r);
    try expectFile(tmp.dir, "external.json", preset);
}

test "stale drafts merge independently across preset, accent, radius and motion actions" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try initialize(io, tmp.dir);
    const path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(path);
    const base: Settings = .{};
    var color = base;
    color.accent = 0x020304;
    color.metrics.popup_corner_radius = 21;
    try commitChanged(a, io, path, base, color);
    try commitChanged(a, io, path, base, .{ .theme = "slate" });
    var motion = base;
    motion.metrics.animation_enabled = false;
    try commitChanged(a, io, path, base, motion);
    var merged = try load(a, io, tmp.dir);
    defer merged.deinit();
    try std.testing.expectEqualStrings("slate", merged.settings.theme);
    try std.testing.expectEqual(color.accent, merged.settings.accent);
    try std.testing.expectEqual(@as(u32, 21), merged.settings.metrics.popup_corner_radius);
    try std.testing.expect(!merged.settings.metrics.animation_enabled);
    const custom = merged.appearance().palette;
    try std.testing.expectEqual(@as(u8, 2), custom.accent.r);
    try std.testing.expectEqual(@as(u8, 3), custom.accent.g);
    try std.testing.expectEqual(@as(u8, 4), custom.accent.b);
    try std.testing.expectEqual(@as(u8, 255), custom.on_accent.r);
    var reset = merged.settings;
    reset.accent = null;
    try commitChanged(a, io, path, merged.settings, reset);
    var restored = try load(a, io, tmp.dir);
    defer restored.deinit();
    try std.testing.expectEqualDeep(restored.entries[restored.selected].appearance, restored.appearance());
}

test "invalid edits and unreadable shared settings preserve the last stored bytes" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const original =
        \\{"schema":1,"theme":"pine"}
    ;
    try createMissing(tmp.dir, io, "theme.json", original);
    const path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(path);
    try std.testing.expectError(error.InvalidAppearanceOpacity, commitChanged(a, io, path, .{}, .{ .metrics = .{ .foreground_opacity = 101 } }));
    try std.testing.expectError(error.InvalidAppearanceRadius, commit(a, io, path, .{ .metrics = .{ .tooltip_corner_radius = 129 } }));
    try std.testing.expectError(error.InvalidThemeId, commitChanged(a, io, path, .{}, .{ .theme = "../preset" }));
    try expectFile(tmp.dir, "theme.json", original);
    const future =
        \\{"schema":2,"theme":"pine"}
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "theme.json", .data = future });
    var invalid = try load(a, io, tmp.dir);
    defer invalid.deinit();
    try std.testing.expectEqual(.unsupported, invalid.status);
    try std.testing.expectError(error.UnsupportedSharedSettingsSchema, commitChanged(a, io, path, .{}, .{ .accent = 0 }));
    try expectFile(tmp.dir, "theme.json", future);
}

test "explicit recovery is limited to the observed malformed shared document" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(path);
    const broken = "{\"schema\":1,\"theme\":{},\"metrics\":17}";
    try tmp.dir.writeFile(io, .{ .sub_path = "theme.json", .data = broken });
    var observed = try load(a, io, tmp.dir);
    defer observed.deinit();
    try std.testing.expectEqual(.malformed, observed.status);
    try std.testing.expectError(error.MalformedSharedSettings, commitChanged(a, io, path, .{}, .{ .accent = 1 }));
    try expectFile(tmp.dir, "theme.json", broken);

    const repaired = "{\"schema\":1,\"theme\":\"custom\",\"metrics\":{\"opacity\":31}}";
    try tmp.dir.writeFile(io, .{ .sub_path = "theme.json", .data = repaired });
    try std.testing.expectError(error.AppearanceChanged, recoverMalformed(a, io, tmp.dir, &observed));
    try expectFile(tmp.dir, "theme.json", repaired);
    try tmp.dir.writeFile(io, .{ .sub_path = "theme.json", .data = "{" });
    try std.testing.expectError(error.AppearanceChanged, recoverMalformed(a, io, tmp.dir, &observed));
    try expectFile(tmp.dir, "theme.json", "{");

    const future = "{\"theme\":{},\"metrics\":false,\"schema\":12}";
    try tmp.dir.writeFile(io, .{ .sub_path = "theme.json", .data = future });
    try std.testing.expectError(error.UnsupportedSharedSettingsSchema, recoverMalformed(a, io, tmp.dir, &observed));
    var unsupported = try load(a, io, tmp.dir);
    defer unsupported.deinit();
    try std.testing.expectEqual(.unsupported, unsupported.status);
    try std.testing.expectError(error.RecoveryUnavailable, recoverMalformed(a, io, tmp.dir, &unsupported));
    try expectFile(tmp.dir, "theme.json", future);

    try tmp.dir.writeFile(io, .{ .sub_path = "theme.json", .data = broken });
    try recoverMalformed(a, io, tmp.dir, &observed);
    var restored = try load(a, io, tmp.dir);
    defer restored.deinit();
    try std.testing.expectEqual(.valid, restored.status);
    try std.testing.expectEqualDeep(Settings{}, restored.settings);
    try std.testing.expectError(error.AppearanceChanged, recoverMalformed(a, io, tmp.dir, &observed));
}

test "selection read failures never offer destructive recovery" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDir(io, "theme.json", .default_dir);
    var unreadable = try load(a, io, tmp.dir);
    defer unreadable.deinit();
    try std.testing.expectEqual(.unavailable, unreadable.status);
    try std.testing.expectError(error.RecoveryUnavailable, recoverMalformed(a, io, tmp.dir, &unreadable));
}

test "dynamic wallpaper mode reads wallpaper-seed.json independently of theme.json" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try initialize(io, tmp.dir);
    const path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(path);

    try commitWallpaperSeed(a, io, path, 0x3366FF);
    try commitChanged(a, io, path, .{}, .{
        .source = .wallpaper,
        .dynamic = .{ .dark = false, .variant = .vibrant, .contrast_percent = 25 },
    });

    var catalog = try load(a, io, tmp.dir);
    defer catalog.deinit();
    try std.testing.expectEqual(.valid, catalog.status);
    try std.testing.expectEqual(Source.wallpaper, catalog.settings.source);
    try std.testing.expectEqual(@as(?u24, 0x3366FF), catalog.wallpaper_seed);
    try std.testing.expectEqual(DynamicTheme.Variant.vibrant, catalog.settings.dynamic.variant);
    try std.testing.expect(!catalog.appearance().dark);

    const expected = DynamicTheme.appearanceFromSeed(0x3366FF, .vibrant, false, 0.25);
    try std.testing.expectEqualDeep(expected, catalog.appearance());

    // Updating wallpaper-seed.json does not alter theme.json user settings.
    try commitWallpaperSeed(a, io, path, 0xE05A2B);
    var updated = try load(a, io, tmp.dir);
    defer updated.deinit();
    try std.testing.expectEqual(@as(?u24, 0xE05A2B), updated.wallpaper_seed);
    try std.testing.expectEqual(Source.wallpaper, updated.settings.source);
    try std.testing.expectEqual(DynamicTheme.Variant.vibrant, updated.settings.dynamic.variant);
    try std.testing.expect(!std.meta.eql(expected.palette.accent, updated.appearance().palette.accent));
}

fn expectFile(dir: std.Io.Dir, path: []const u8, expected: []const u8) !void {
    const bytes = try dir.readFileAlloc(std.testing.io, path, std.testing.allocator, .limited(max_size));
    defer std.testing.allocator.free(bytes);
    try std.testing.expectEqualStrings(expected, bytes);
}
