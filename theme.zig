//! Per-frame theme shared by all shell components.
//! Geometry/fill colors use surface alpha; text and glyphs use foreground alpha.
const std = @import("std");
const dvui = @import("dvui");
const Design = @import("design.zig");
pub const typography = @import("typography.zig");
pub const Role = typography.Role;
pub const font = typography.font;
pub const scaledFont = typography.scaled;

pub const Config = struct {
    opacity: u32 = 100,
    background_opacity: u32 = 100,
    surface_opacity: u32 = 100,
    foreground_opacity: u32 = 100,
    bar_corner_radius: u32 = 10,
    window_corner_radius: u32 = 16,
    surface_corner_radius: u32 = 12,
    control_corner_radius: u32 = 8,
    popup_corner_radius: u32 = 16,
    tooltip_corner_radius: u32 = 12,
};

pub const Palette = Design.Palette;
pub const Appearance = struct {
    palette: Palette = .{},
    dark: bool = true,

    /// Keep the preset's label color if it stays legible on the custom accent.
    pub fn withAccent(self: Appearance, accent: ?u24) Appearance {
        const rgb = accent orelse return self;
        var result = self;
        result.palette.accent = .{ .r = @truncate(rgb >> 16), .g = @truncate(rgb >> 8), .b = @truncate(rgb) };
        const fill = luminance(result.palette.accent);
        const label = luminance(result.palette.on_accent);
        if ((@max(fill, label) + 0.05) / (@min(fill, label) + 0.05) < 4.5) {
            result.palette.on_accent = if ((fill + 0.05) / 0.05 >= 1.05 / (fill + 0.05)) .black else .white;
        }
        return result;
    }

    fn luminance(color: dvui.Color) f32 {
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b);
    }

    fn linear(byte: u8) f32 {
        const c = @as(f32, @floatFromInt(byte)) / 255;
        return if (c <= 0.04045) c / 12.92 else std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
    }
};

// Selected by the application owner thread, shared by every view.
var appearance: Appearance = .{};

pub fn setAppearance(value: Appearance) void {
    appearance = value;
}

pub fn basePalette() *const Palette {
    return &appearance.palette;
}

// Rendering is confined to the shared event loop; every view installs its palette.
pub var colors: Palette = .{};
var surface_opacity: f32 = 1;
pub var foreground_opacity: f32 = 1;
const default_config: Config = .{};
pub const LayerRadii = struct {
    bar: f32 = default_config.bar_corner_radius,
    window: f32 = default_config.window_corner_radius,
    surface: f32 = default_config.surface_corner_radius,
    control: f32 = default_config.control_corner_radius,
    popup: f32 = default_config.popup_corner_radius,
    tooltip: f32 = default_config.tooltip_corner_radius,
};
pub var radii: LayerRadii = .{};

pub fn radius(value: u32) f32 {
    return @floatFromInt(@min(value, 128));
}

pub fn opacityFraction(percent: u32) f32 {
    return @as(f32, @floatFromInt(@min(percent, 100))) / 100;
}

pub fn paletteFor(settings: Config) Palette {
    var palette = appearance.palette;
    inline for (@typeInfo(Palette).@"struct".field_names, 0..) |field_name, index| {
        const percent = switch (comptime @as(std.meta.FieldEnum(Palette), @fromBackingInt(@intCast(index)))) {
            .background => settings.background_opacity,
            .surface, .raised, .border, .sidebar, .input, .selected, .track, .divider, .destructive, .selected_icon, .slider_thumb, .input_border, .switch_track => settings.surface_opacity,
            .text, .muted, .accent, .warning, .danger, .on_accent => settings.foreground_opacity,
        };
        @field(palette, field_name) = @field(palette, field_name).opacity(opacityFraction(percent));
    }
    return palette;
}

pub fn surfaceColor(color: dvui.Color) dvui.Color {
    return color.opacity(surface_opacity);
}

pub fn foregroundColor(color: dvui.Color) dvui.Color {
    return color.opacity(foreground_opacity);
}

pub fn install(settings: Config, reduced_motion: bool) void {
    // The pinned DVUI hover/animation gate is global; set it for each active frame.
    dvui.reduce_motion = reduced_motion;
    colors = paletteFor(settings);
    surface_opacity = opacityFraction(settings.surface_opacity);
    foreground_opacity = opacityFraction(settings.foreground_opacity);
    radii = .{ .bar = radius(settings.bar_corner_radius), .window = radius(settings.window_corner_radius), .surface = radius(settings.surface_corner_radius), .control = radius(settings.control_corner_radius), .popup = radius(settings.popup_corner_radius), .tooltip = radius(settings.tooltip_corner_radius) };
    // Dropdown popups and their rows use DVUI defaults rather than selector options.
    dvui.FloatingMenuWidget.defaults.corners = .all(radii.popup);
    dvui.MenuItemWidget.defaults.corners = .all(radii.control);
    // Native grab geometry insets each side by 2px: an 8px strip yields a 4px thumb.
    dvui.ScrollBarWidget.defaults.min_size_content = .{ .w = Design.Size.scrollbar + 4, .h = Design.Size.scrollbar + 4 };
    dvui.alphaSet(opacityFraction(settings.opacity));
    var theme = dvui.themeGet();
    theme.font_body = typography.resolve(theme.font_body, .body);
    theme.font_title = typography.resolve(theme.font_body, .section);
    theme.font_heading = typography.resolve(theme.font_body, .page);
    theme.font_mono = typography.resolve(theme.font_mono, .mono);
    const base = basePalette();
    theme.dark = appearance.dark;
    theme.fill = colors.surface;
    theme.fill_hover = colors.raised;
    theme.fill_press = surfaceColor(base.background);
    theme.text = colors.text;
    theme.border = colors.border;
    theme.focus = foregroundColor(base.accent);
    theme.text_select = colors.accent;
    theme.control = .{ .fill = colors.surface, .fill_hover = colors.raised, .fill_press = surfaceColor(base.background), .text = colors.text, .border = colors.input_border };
    theme.window = .{ .fill = colors.surface, .text = colors.text, .border = colors.border };
    theme.highlight = .{ .fill = surfaceColor(base.accent), .fill_hover = surfaceColor(base.accent.lerp(base.text, 0.08)), .fill_press = surfaceColor(base.accent), .text = colors.on_accent, .border = surfaceColor(base.accent) };
    theme.err = .{ .fill = surfaceColor(base.danger), .text = foregroundColor(base.input), .border = surfaceColor(base.danger) };
    dvui.themeSet(theme);
}
