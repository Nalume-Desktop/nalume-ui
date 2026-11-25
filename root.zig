//! Shared Nalume controls, design tokens, theme, and system-font sizing.

pub const settings = @import("settings.zig");
pub const components = @import("components.zig");
pub const design = @import("design.zig");
pub const theme = @import("theme.zig");
pub const theme_store = @import("theme_store.zig");
pub const config_paths = @import("config_paths.zig");
pub const fonts = @import("font_runtime.zig");

pub const typography = @import("typography.zig");

/// Legacy pixel sizing for applications not yet migrated to semantic roles.
pub fn desktopFont(pixels: f32) @import("dvui").Font {
    return typography.sized(@import("dvui").Font.theme(.body), pixels);
}

test {
    _ = components;
    _ = settings;
    _ = design;
    _ = theme;
    _ = theme_store;
    _ = config_paths;
    _ = typography;
    if (@import("nalume_ui_options").native_types) _ = fonts;
}
