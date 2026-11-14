//! Shared Nalume controls, design tokens, theme, and system-font sizing.
const dvui = @import("dvui");

pub const components = @import("components.zig");
pub const design = @import("design.zig");
pub const theme = @import("theme.zig");
pub const fonts = @import("font_runtime.zig");

/// Size the active body font in em pixels. Requires an active DVUI frame.
pub fn desktopFont(pixels: f32) dvui.Font {
    const base = dvui.Font.theme(.body);
    // DVUI sizes the capital M; query the system face at a stable probe size.
    const scale = dvui.parentGet().screenRectScale(dvui.Rect{}).s;
    const entry = dvui.fontCacheGet(base.withSize(64 * scale)) catch return base.withSize(pixels);
    const em_pixels: f32 = if (comptime dvui.useFreeType)
        @floatFromInt(entry.face.*.size.*.metrics.y_ppem)
    else
        entry.scaleFactor / dvui.c.stbtt_ScaleForMappingEmToPixels(&entry.face, 1.0);
    if (!(em_pixels > 0 and entry.em_height > 0)) return base.withSize(pixels);
    return base.withSize(pixels * entry.em_height / em_pixels);
}

test {
    _ = components;
    _ = design;
    _ = theme;
    if (@import("nalume_ui_options").native_types) _ = fonts;
}
