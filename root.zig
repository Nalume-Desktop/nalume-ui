//! Shared Nalume controls, design tokens, theme, and system-font sizing.

pub const settings = @import("settings.zig");
pub const components = @import("components.zig");
pub const design = @import("design.zig");
pub const theme = @import("theme.zig");
pub const dynamic_theme = @import("dynamic_theme.zig");
pub const theme_store = @import("theme_store.zig");
pub const config_paths = @import("config_paths.zig");
pub const fonts = @import("font_runtime.zig");
pub const typography = @import("typography.zig");

const text_entry = @import("text_entry.zig");

test {
    _ = components;
    _ = settings;
    _ = design;
    _ = theme;
    _ = dynamic_theme;
    _ = theme_store;
    _ = config_paths;
    _ = typography;
    _ = text_entry;
    if (@import("nalume_ui_options").native_types) _ = fonts;
}
