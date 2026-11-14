//! Shared tokens from the approved .ulpi OpenPencil design.
//! Font families remain supplied by the system font controller.
const dvui = @import("dvui");

pub const Type = struct {
    pub const workspace: f32 = 12;
    pub const caption: f32 = 13;
    pub const section: f32 = 14;
    pub const body: f32 = 15;
    pub const title: f32 = 18;
    pub const page: f32 = 20;
    pub const brand: f32 = 28;
    pub const display: f32 = 36;
};

pub const Space = struct {
    pub const tiny: f32 = 4;
    pub const small: f32 = 8;
    pub const medium: f32 = 12;
    pub const card: f32 = 16;
    pub const panel: f32 = 24;
};

pub const Size = struct {
    pub const bar: f32 = 36;
    pub const action: f32 = 36;
    pub const list_row: f32 = 48;
    pub const icon_tile: f32 = 32;
    pub const icon: f32 = 17;
    pub const heading_icon: f32 = 20;
    pub const switch_width: f32 = 36;
    pub const switch_height: f32 = 20;
    pub const switch_inset: f32 = 2;
    pub const slider_height: f32 = 24;
    pub const track: f32 = 4;
    pub const thumb: f32 = 14;
    pub const thumb_border: f32 = 2;
    pub const scrollbar: f32 = 4;
    pub const settings_width: f32 = 840;
    pub const settings_height: f32 = 640;
    pub const sidebar: f32 = 152;
    pub const page_heading: f32 = 28;
    pub const module_breakpoint: f32 = 560;
    pub const large: f32 = 32;
};

pub const Palette = struct {
    background: dvui.Color = .{ .r = 0x24, .g = 0x2C, .b = 0x29 },
    surface: dvui.Color = .{ .r = 0x2C, .g = 0x37, .b = 0x30 },
    raised: dvui.Color = .{ .r = 0x30, .g = 0x3D, .b = 0x35 },
    text: dvui.Color = .{ .r = 0xEF, .g = 0xF5, .b = 0xF2 },
    muted: dvui.Color = .{ .r = 0xB6, .g = 0xBD, .b = 0xB9 },
    border: dvui.Color = .{ .r = 0x46, .g = 0x53, .b = 0x4B },
    accent: dvui.Color = .{ .r = 0x88, .g = 0xDB, .b = 0xB3 },
    warning: dvui.Color = .{ .r = 0xEF, .g = 0xC1, .b = 0x62 },
    danger: dvui.Color = .{ .r = 0xF2, .g = 0x9A, .b = 0x93 },
    sidebar: dvui.Color = .{ .r = 0x2C, .g = 0x37, .b = 0x30 },
    input: dvui.Color = .{ .r = 0x1C, .g = 0x23, .b = 0x1F },
    selected: dvui.Color = .{ .r = 0x30, .g = 0x48, .b = 0x3B },
    track: dvui.Color = .{ .r = 0x55, .g = 0x61, .b = 0x5A },
    divider: dvui.Color = .{ .r = 0x3C, .g = 0x46, .b = 0x40 },
    destructive: dvui.Color = .{ .r = 0x43, .g = 0x2C, .b = 0x2C },
    selected_icon: dvui.Color = .{ .r = 0x3D, .g = 0x5D, .b = 0x4B },
    slider_thumb: dvui.Color = .{ .r = 0xD9, .g = 0xF4, .b = 0xE6 },
};
