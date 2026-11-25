//! File format and storage shared by Nalume applications.
const std = @import("std");
const Theme = @import("theme.zig");
const Allocator = std.mem.Allocator;
const max_size = 32 * 1024;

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
const Selection = struct { schema: u32 = 1, theme: []const u8 };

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
    invalid_selection: bool,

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

pub fn save(a: Allocator, io: std.Io, root_path: []const u8, id: []const u8) !void {
    if (!validId(id)) return error.InvalidThemeId;
    var root = try std.Io.Dir.cwd().openDir(io, root_path, .{});
    defer root.close(io);
    const bytes = try std.json.Stringify.valueAlloc(a, Selection{ .theme = id }, .{ .whitespace = .indent_2 });
    defer a.free(bytes);
    try writeAtomic(root, io, "theme.json", bytes, true);
}

fn loadSelection(a: Allocator, io: std.Io, root: std.Io.Dir) ![]const u8 {
    const bytes = root.readFileAlloc(io, "theme.json", a, .limited(max_size)) catch |err| switch (err) {
        error.FileNotFound => return default_id,
        else => return err,
    };
    defer a.free(bytes);
    const doc = try std.json.parseFromSlice(Selection, a, bytes, .{ .ignore_unknown_fields = true });
    defer doc.deinit();
    if (doc.value.schema != 1 or !validId(doc.value.theme)) return error.InvalidThemeSelection;
    return a.dupe(u8, doc.value.theme);
}

pub fn load(gpa: Allocator, io: std.Io, root: std.Io.Dir) !Catalog {
    var catalog: Catalog = .{
        .arena = .init(gpa),
        .entries = &.{},
        .names = &.{},
        .selected = 0,
        .invalid_selection = false,
    };
    errdefer catalog.deinit();
    const a = catalog.arena.allocator();
    const id = loadSelection(a, io, root) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => blk: {
            catalog.invalid_selection = true;
            break :blk default_id;
        },
    };
    var entries: std.ArrayList(Entry) = .empty;
    if (root.openDir(io, "themes", .{ .iterate = true })) |opened| {
        var dir = opened;
        defer dir.close(io);
        var iterator = dir.iterate();
        while (try iterator.next(io)) |file| {
            if (file.kind != .file or !std.mem.endsWith(u8, file.name, ".json")) continue;
            const stem = file.name[0 .. file.name.len - ".json".len];
            if (!validId(stem)) continue;
            const bytes = dir.readFileAlloc(io, file.name, gpa, .limited(max_size)) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => continue,
            };
            defer gpa.free(bytes);
            var entry = parse(a, "", bytes) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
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
    if (!std.mem.eql(u8, id, entries.items[catalog.selected].id)) catalog.invalid_selection = true;
    catalog.names = names;
    return catalog;
}

fn lessThan(_: void, a: Entry, b: Entry) bool {
    if (std.mem.eql(u8, a.id, default_id)) return !std.mem.eql(u8, b.id, default_id);
    if (std.mem.eql(u8, b.id, default_id)) return false;
    return std.mem.lessThan(u8, a.id, b.id);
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
    try save(a, io, path, "warm-light");
    var reopened = try load(a, io, tmp.dir);
    defer reopened.deinit();
    try std.testing.expectEqualStrings("warm-light", reopened.entries[reopened.selected].id);
    try std.testing.expect(!reopened.entries[reopened.selected].appearance.dark);

    try tmp.dir.deleteFile(io, "themes/warm-light.json");
    try initialize(io, tmp.dir);
    var missing = try load(a, io, tmp.dir);
    defer missing.deinit();
    try std.testing.expectEqual(@as(usize, 4), missing.entries.len);
    try std.testing.expect(missing.invalid_selection);
    try std.testing.expectEqualStrings(default_id, missing.entries[missing.selected].id);
    try std.testing.expectEqualStrings("warm-light", try loadSelection(missing.arena.allocator(), io, tmp.dir));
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
