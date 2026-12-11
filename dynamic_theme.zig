//! Material 3 dynamic theme generation powered by mcu-zig.
//! Maps a 24-bit RGB seed color (e.g. extracted from the active wallpaper)
//! onto Nalume's 20-slot Theme.Palette.
const std = @import("std");
const dvui = @import("dvui");
const mcu = @import("mcu");
const Theme = @import("theme.zig");

pub const default_seed: u24 = 0x88DBB3;
pub const max_sample_dimension: u32 = 128;

pub const Variant = enum {
    tonal_spot,
    vibrant,
    expressive,
    fidelity,
    content,
    neutral,
    monochrome,
    rainbow,
    fruit_salad,

    pub fn toMcu(self: Variant) mcu.Variant {
        return switch (self) {
            .tonal_spot => .tonal_spot,
            .vibrant => .vibrant,
            .expressive => .expressive,
            .fidelity => .fidelity,
            .content => .content,
            .neutral => .neutral,
            .monochrome => .monochrome,
            .rainbow => .rainbow,
            .fruit_salad => .fruit_salad,
        };
    }

    pub fn index(self: Variant) usize {
        return @intFromEnum(self);
    }

    pub fn fromIndex(idx: usize) Variant {
        if (idx >= @typeInfo(Variant).@"enum".field_names.len) return .tonal_spot;
        return @enumFromInt(idx);
    }
};

pub const variant_names: []const []const u8 = &.{
    "色调点（默认）",
    "鲜艳",
    "表现力",
    "高保真",
    "内容",
    "中性",
    "单色",
    "彩虹",
    "果盘",
};

fn fromArgb(argb: mcu.Argb) dvui.Color {
    return .{
        .r = mcu.utils.red(argb),
        .g = mcu.utils.green(argb),
        .b = mcu.utils.blue(argb),
    };
}

/// Downsample straight RGBA8 pixels to at most 128x128 and extract the top-ranked
/// Material 3 seed color (0xRRGGBB). Safe to call on a background worker thread.
pub fn extractSeedFromRgba(
    allocator: std.mem.Allocator,
    rgba: []const u8,
    width: u32,
    height: u32,
) !u24 {
    if (width == 0 or height == 0) return default_seed;
    const expected_bytes = std.math.mul(usize, @as(usize, width) * @as(usize, height), 4) catch return error.InvalidImageSize;
    if (rgba.len < expected_bytes) return error.InvalidImageSize;

    const max_dim = @max(width, height);
    const out_w: usize = if (max_dim <= max_sample_dimension)
        width
    else
        @max(1, (@as(usize, width) * max_sample_dimension) / max_dim);
    const out_h: usize = if (max_dim <= max_sample_dimension)
        height
    else
        @max(1, (@as(usize, height) * max_sample_dimension) / max_dim);

    const pixels = try allocator.alloc(mcu.Argb, out_w * out_h);
    defer allocator.free(pixels);

    for (0..out_h) |y| {
        const src_y = (y * height) / out_h;
        for (0..out_w) |x| {
            const src_x = (x * width) / out_w;
            const offset = (src_y * width + src_x) * 4;
            pixels[y * out_w + x] = mcu.utils.argbFromRgba(
                rgba[offset],
                rgba[offset + 1],
                rgba[offset + 2],
                rgba[offset + 3],
            );
        }
    }

    const best = mcu.extractBestColor(pixels, 128);
    return @truncate(best & 0x00FF_FFFF);
}

/// Generate a complete Nalume Theme.Appearance from a 24-bit RGB seed color.
pub fn appearanceFromSeed(
    seed: u24,
    variant: Variant,
    dark: bool,
    contrast_level: f64,
) Theme.Appearance {
    const seed_argb: mcu.Argb = 0xFF00_0000 | @as(mcu.Argb, seed);
    const clamped_contrast = std.math.clamp(contrast_level, -1.0, 1.0);
    var scheme = mcu.DynamicScheme.init(seed_argb, variant.toMcu(), dark, clamped_contrast);
    defer scheme.deinit();
    const c = scheme.colors();
    const base_warning: mcu.Argb = if (dark) 0xFFEF_C162 else 0xFFB8_7503;

    return .{
        .dark = dark,
        .palette = .{
            .background = fromArgb(c.background),
            .surface = fromArgb(c.surface_container),
            .raised = fromArgb(c.surface_container_high),
            .text = fromArgb(c.on_surface),
            .muted = fromArgb(c.on_surface_variant),
            .border = fromArgb(c.outline),
            .accent = fromArgb(c.primary),
            .warning = fromArgb(mcu.blend.harmonize(base_warning, seed_argb)),
            .danger = fromArgb(c.error_color),
            .sidebar = fromArgb(c.surface_container_low),
            .input = fromArgb(c.surface_container_lowest),
            .selected = fromArgb(c.secondary_container),
            .track = fromArgb(c.surface_container_highest),
            .divider = fromArgb(c.outline_variant),
            .destructive = fromArgb(c.error_container),
            .selected_icon = fromArgb(c.primary_container),
            .slider_thumb = fromArgb(c.primary),
            .input_border = fromArgb(c.outline),
            .switch_track = fromArgb(c.surface_container_highest),
            .on_accent = fromArgb(c.on_primary),
        },
    };
}

test "appearanceFromSeed generates distinct dark and light palettes" {
    const dark = appearanceFromSeed(0x4285F4, .tonal_spot, true, 0.0);
    const light = appearanceFromSeed(0x4285F4, .tonal_spot, false, 0.0);
    try std.testing.expect(dark.dark);
    try std.testing.expect(!light.dark);
    try std.testing.expect(dark.palette.background.r < light.palette.background.r);
    try std.testing.expect(dark.palette.text.r > light.palette.text.r);
    try std.testing.expectEqual(@as(usize, @typeInfo(Variant).@"enum".field_names.len), variant_names.len);
}

test "extractSeedFromRgba downsamples large images and extracts dominant chromatic seed" {
    const a = std.testing.allocator;
    // 256x256 solid vibrant blue image
    const w: u32 = 256;
    const h: u32 = 256;
    const rgba = try a.alloc(u8, w * h * 4);
    defer a.free(rgba);
    for (0..w * h) |i| {
        rgba[i * 4 + 0] = 0x30;
        rgba[i * 4 + 1] = 0x80;
        rgba[i * 4 + 2] = 0xE8;
        rgba[i * 4 + 3] = 0xFF;
    }
    const seed = try extractSeedFromRgba(a, rgba, w, h);
    const b: u8 = @truncate(seed);
    const r: u8 = @truncate(seed >> 16);
    try std.testing.expect(b > r);
}
