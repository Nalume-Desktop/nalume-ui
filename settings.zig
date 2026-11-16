//! Shared presentation for settings pages. Callers own draft and persistence behavior.
const std = @import("std");
const dvui = @import("dvui");
const Theme = @import("theme.zig");
const Design = @import("design.zig");
const Controls = @import("components.zig");
const C = &Theme.colors;

pub const Metrics = struct {
    pub const heading_height: f32 = 36;
    pub const content_top: f32 = 80;
    pub const footer_height: f32 = 80;
    pub const compact_footer_height: f32 = 104;
    pub const compact_width: f32 = 400;
    pub const action_height: f32 = 40;
    pub const cancel_width: f32 = 88;
    pub const apply_width: f32 = 120;
};

pub fn footerHeight(width: f32) f32 {
    return if (width < Metrics.compact_width) Metrics.compact_footer_height else Metrics.footer_height;
}

pub fn pageTitle(src: std.builtin.SourceLocation, value: []const u8, rect: dvui.Rect) void {
    Controls.pageTitle(src, value, .{ .rect = rect, .padding = .{}, .margin = .{} });
}

pub fn card(src: std.builtin.SourceLocation, opts: dvui.Options) *dvui.BoxWidget {
    return dvui.box(src, .{ .dir = .vertical }, @as(dvui.Options, .{ .padding = .all(Design.Space.card), .margin = .{}, .border = .{}, .background = true, .color_fill = .{ .color = C.surface }, .corners = .all(Theme.radii.surface) }).override(opts));
}

pub const Footer = struct {
    cancel_enabled: bool = true,
    apply_enabled: bool = false,
    show_reload: bool = false,
    reload_enabled: bool = true,
    note: ?[]const u8 = null,
    warning: bool = false,
    tag: ?[]const u8 = null,
    cancel_tag: ?[]const u8 = null,
    apply_tag: ?[]const u8 = null,
    reload_tag: ?[]const u8 = null,
};
pub const Actions = struct { cancel: bool = false, apply: bool = false, reload: bool = false };

pub fn footer(src: std.builtin.SourceLocation, rect: dvui.Rect, config: Footer) Actions {
    var panel = dvui.box(src, .{}, .{ .rect = rect, .padding = .{}, .margin = .{}, .border = .{ .y = 1 }, .color_border = .{ .color = C.divider }, .background = true, .color_fill = .{ .color = C.background }, .tag = config.tag });
    defer panel.deinit();
    const small = rect.w < Metrics.compact_width;
    const gap = Design.Space.card;
    const y: f32 = if (small) 48 else gap;
    const apply_w = @max(0, @min(Metrics.apply_width, rect.w / 2 - gap / 2));
    const cancel_w = @max(0, @min(Metrics.cancel_width, rect.w / 2 - gap / 2));
    const note_inset: f32 = if (config.show_reload and !small) 112 else 0;
    if (config.note) |message| Controls.text(@src(), message, if (config.warning) C.warning else C.muted, .{ .rect = .{ .x = note_inset, .y = if (small) 8 else 24, .w = if (small) rect.w else @max(0, rect.w - 248 - note_inset), .h = 24 }, .font = Theme.font(.caption), .padding = .{}, .margin = .{} });
    return .{
        .reload = config.show_reload and action(@src(), "重载", .{ .y = y, .w = @min(96, @max(0, rect.w - apply_w - cancel_w - gap * 2)), .h = Metrics.action_height }, config.reload_enabled, .neutral, 79, config.reload_tag),
        .cancel = action(@src(), "取消", .{ .x = @max(0, rect.w - apply_w - cancel_w - gap), .y = y, .w = cancel_w, .h = Metrics.action_height }, config.cancel_enabled, .neutral, 80, config.cancel_tag),
        .apply = action(@src(), "应用", .{ .x = @max(0, rect.w - apply_w), .y = y, .w = apply_w, .h = Metrics.action_height }, config.apply_enabled, .primary, 81, config.apply_tag),
    };
}

fn action(src: std.builtin.SourceLocation, label: []const u8, rect: dvui.Rect, enabled: bool, tone: Controls.Tone, tab: u16, tag: ?[]const u8) bool {
    return Controls.button(src, label, .{ .enabled = enabled, .tone = tone }, .{ .rect = rect, .font = Theme.font(.control), .min_size_content = .{}, .padding = .{ .x = Design.Space.medium, .w = Design.Space.medium }, .margin = .{}, .tab_index = tab, .tag = tag });
}
