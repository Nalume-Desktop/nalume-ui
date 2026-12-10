//! Stateless controls: return user intent; pages own service state and actions.
const std = @import("std");
const dvui = @import("dvui");
const Design = @import("design.zig");
const Theme = @import("theme.zig");
const Input = @import("text_entry.zig");
const C = &Theme.colors;
const radii = &Theme.radii;

pub fn text(src: std.builtin.SourceLocation, str: []const u8, color: dvui.Color, opts: dvui.Options) void {
    dvui.labelNoFmt(src, str, .{ .align_y = 0.5 }, opts.override(.{ .font = opts.font orelse Theme.font(.control), .padding = opts.padding orelse .{}, .color_text = .{ .color = color } }));
}

/// Shared surface styling; callers keep geometry and native value validation.
pub fn pageTitle(src: std.builtin.SourceLocation, value: []const u8, opts: dvui.Options) void {
    text(src, value, C.text, opts.override(.{ .font = Theme.font(.page) }));
}
pub fn sectionTitle(src: std.builtin.SourceLocation, value: []const u8, opts: dvui.Options) void {
    text(src, value, C.text, opts.override(.{ .font = Theme.font(.section) }));
}
pub fn fieldLabel(src: std.builtin.SourceLocation, value: []const u8, opts: dvui.Options) void {
    text(src, value, C.muted, opts.override(.{ .font = Theme.font(.control) }));
}
pub fn caption(src: std.builtin.SourceLocation, value: []const u8, opts: dvui.Options) void {
    text(src, value, C.muted, opts.override(.{ .font = Theme.font(.caption) }));
}

pub fn inputOptions(opts: dvui.Options) dvui.Options {
    return @as(dvui.Options, .{ .font = Theme.font(.control), .corners = .all(radii.control), .border = .all(1), .background = true, .color_fill = .{ .color = C.input }, .color_border = .{ .color = C.input_border } }).override(opts);
}

pub fn initSelect(dropdown: *dvui.DropdownWidget, src: std.builtin.SourceLocation, label: []const u8, selected: ?usize, opts: dvui.Options) void {
    const options = inputOptions(opts).override(.{
        .color_text = .{ .color = C.text },
        .color_text_hover = .{ .color = C.text },
        .color_fill_hover = .{ .color = C.selected },
    });
    // Keep DVUI's popup and keyboard behavior, but give the trigger a single aligned row.
    dropdown.init(src, .{ .selected_index = selected }, options);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both, .padding = .{}, .margin = .{}, .role = .none });
    defer row.deinit();
    const style = options.strip().override(.{ .gravity_y = 0.5, .padding = .{}, .margin = .{} });
    dvui.labelNoFmt(@src(), label, .{ .ellipsize = true }, style.override(.{ .expand = .horizontal, .color_text = .{ .color = if (selected != null) C.text else C.muted } }));
    dvui.icon(@src(), "展开", dvui.entypo.chevron_small_down, .{}, style.override(.{ .min_size_content = .all(14), .max_size_content = .all(14), .margin = .{ .x = Design.Space.small }, .role = .none }));
}

pub fn select(src: std.builtin.SourceLocation, entries: []const []const u8, choice: *usize, opts: dvui.Options) bool {
    const previous_fade = dvui.hover_fade_secs;
    dvui.hover_fade_secs = 0;
    defer dvui.hover_fade_secs = previous_fade;
    const selected: ?usize = if (choice.* < entries.len) choice.* else null;
    const label = if (selected) |index| entries[index] else "";
    var dropdown: dvui.DropdownWidget = undefined;
    initSelect(&dropdown, src, label, selected, opts);
    defer dropdown.deinit();
    if (!dropdown.dropped()) return false;

    var changed = false;
    for (entries, 0..) |entry, index| {
        if (dropdown.addChoiceLabel(entry)) {
            choice.* = index;
            changed = true;
        }
    }
    return changed;
}

pub fn disclosure(src: std.builtin.SourceLocation, label: []const u8, expanded: ?*bool, opts: dvui.Options) bool {
    var widget: dvui.ButtonWidget = undefined;
    widget.init(src, .{}, @as(dvui.Options, .{
        .label = .{ .text = label },
        .expand = .horizontal,
        .min_size_content = .height(Design.Size.action),
        .padding = .{},
        .margin = .{},
        .background = false,
    }).override(opts));
    defer widget.deinit();
    const id = widget.data().id;
    var value = if (expanded) |state| state.* else dvui.dataGetDefault(null, id, "expanded", bool, false);
    widget.processEvents();
    if (widget.clicked()) value = !value;
    if (expanded) |state| state.* = value else dvui.dataSet(null, id, "expanded", value);
    widget.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both, .margin = .{}, .padding = .{}, .role = .none });
        defer row.deinit();
        dvui.icon(@src(), "展开", if (value) dvui.entypo.chevron_down else dvui.entypo.chevron_right, .{}, .{ .min_size_content = .all(14), .max_size_content = .all(14), .gravity_y = 0.5, .margin = .{ .w = Design.Space.small }, .padding = .{}, .color_text = .{ .color = C.muted }, .role = .none });
        text(@src(), label, C.muted, .{ .expand = .horizontal, .gravity_y = 0.5, .font = opts.font orelse Theme.font(.caption), .margin = .{}, .role = .none });
    }
    widget.drawFocus();
    return value;
}

pub const TextEntryState = Input.State;
pub const TextEntryOptions = Input.Options;
pub const TextEntryResult = Input.Result;

pub fn textEntry(src: std.builtin.SourceLocation, init_opts: TextEntryOptions, opts: dvui.Options) TextEntryResult {
    return Input.textEntry(src, init_opts, inputOptions(opts));
}

pub const NumberEntryOptions = Input.NumberOptions;

pub fn numberEntry(src: std.builtin.SourceLocation, comptime T: type, init_opts: NumberEntryOptions(T), opts: dvui.Options) dvui.TextEntryNumberResult(T) {
    return Input.numberEntry(src, T, init_opts, inputOptions(opts));
}

pub const Tab = struct {
    icon: ?[]const u8 = null,
    align_x: f32 = 0.5,
    inactive_fill: ?dvui.Color = null,
};

pub fn tab(src: std.builtin.SourceLocation, label: []const u8, selected: bool, config: Tab, opts: dvui.Options) bool {
    var widget: dvui.ButtonWidget = undefined;
    widget.init(src, .{}, @as(dvui.Options, .{ .role = .tab, .label = .{ .text = label }, .expand = .horizontal, .min_size_content = .{ .h = 32 }, .padding = .{}, .margin = .{}, .border = .{}, .corners = .all(radii.control), .background = true, .color_fill = .{ .color = if (selected) C.selected else config.inactive_fill orelse C.input }, .color_fill_hover = .{ .color = if (selected) C.selected else C.raised }, .color_fill_press = .{ .color = C.selected } }).override(opts));
    defer widget.deinit();
    widget.processEvents();
    widget.drawBackground();
    if (widget.data().accesskit_node()) |node| dvui.AccessKit.nodeSetSelected(node, selected);
    const color = if (selected) C.accent else C.muted;
    {
        var content = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .gravity_y = 0.5, .padding = .{}, .margin = .{}, .role = .none });
        defer content.deinit();
        if (config.icon) |svg| dvui.icon(@src(), label, svg, .{}, .{ .min_size_content = .all(Design.Size.icon), .max_size_content = .all(Design.Size.icon), .gravity_y = 0.5, .padding = .{}, .margin = .{ .w = 10 }, .color_text = .{ .color = color }, .role = .none });
        dvui.labelNoFmt(@src(), label, .{ .align_x = config.align_x, .align_y = 0.5 }, .{ .expand = .horizontal, .padding = .{}, .margin = .{}, .font = (opts.font orelse Theme.font(.control)).withWeight(if (selected) .bold else .normal), .color_text = .{ .color = color }, .role = .none });
    }
    widget.drawFocus();
    return widget.clicked();
}

pub const Tone = enum { neutral, primary, danger };
pub const Button = struct {
    enabled: bool = true,
    tone: Tone = .neutral,
    icon: ?[]const u8 = null,
    align_x: f32 = 0.5,
    weight: dvui.Font.Weight = .bold,
};

pub fn button(src: std.builtin.SourceLocation, name: []const u8, config: Button, opts: dvui.Options) bool {
    const fill = if (!config.enabled) C.raised else switch (config.tone) {
        .neutral => C.raised,
        .primary => Theme.surfaceColor(Theme.basePalette().accent),
        .danger => C.destructive,
    };
    const foreground = if (!config.enabled) C.muted else switch (config.tone) {
        .neutral => C.text,
        .primary => Theme.foregroundColor(Theme.basePalette().on_accent),
        .danger => C.danger,
    };
    const base: dvui.Options = .{ .label = .{ .text = name }, .tab_index = if (config.enabled) null else 0, .min_size_content = .{ .h = Design.Size.action }, .padding = .{ .x = Design.Space.medium, .w = Design.Space.medium }, .margin = .{}, .border = .{}, .background = true, .corners = .all(radii.control), .color_fill = .{ .color = fill }, .color_fill_hover = .{ .color = if (config.enabled) fill.lerp(C.selected, 0.15) else fill }, .color_fill_press = .{ .color = if (config.enabled) C.border else fill } };
    var widget: dvui.ButtonWidget = undefined;
    widget.init(src, .{}, base.override(opts));
    defer widget.deinit();
    if (config.enabled) widget.processEvents() else if (widget.data().accesskit_node()) |node| dvui.AccessKit.nodeSetDisabled(node);
    widget.drawBackground();
    {
        var content = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = config.align_x, .gravity_y = 0.5, .padding = .{}, .margin = .{}, .role = .none });
        defer content.deinit();
        if (config.icon) |svg| dvui.icon(@src(), name, svg, .{}, .{ .min_size_content = .all(16), .max_size_content = .all(16), .gravity_y = 0.5, .padding = .{}, .margin = .{ .w = Design.Space.small }, .color_text = .{ .color = foreground }, .role = .none });
        text(@src(), name, foreground, .{ .gravity_y = 0.5, .padding = .{}, .margin = .{}, .font = (opts.font orelse Theme.font(.control)).withWeight(config.weight), .role = .none });
    }
    widget.drawFocus();
    return config.enabled and widget.clicked();
}

pub const Dialog = struct {
    pub const Kind = enum { information, warning, failure };
    pub const Action = struct {
        label: []const u8,
        tone: Tone = .neutral,
        enabled: bool = true,
        tag: ?[]const u8 = null,
    };
    pub const Result = union(enum) { pending, dismissed, action: usize };

    title: []const u8,
    message: []const u8,
    kind: Kind = .information,
    actions: []const Action,
    id_extra: usize = 0,
    tag: ?[]const u8 = null,
};

/// Draw a modal above the current window without consuming space in its layout.
/// Call after painting the page. The caller owns visibility and action handling.
pub fn messageDialog(src: std.builtin.SourceLocation, config: Dialog) Dialog.Result {
    const viewport = dvui.windowRect();
    const width = @max(1, @min(480, viewport.w - 2 * Design.Space.card));
    const padding = @min(Design.Space.panel, width / 8);
    const inner_width = @max(1, width - 2 * padding - 2);
    const parent = dvui.subwindowCurrentId();
    const id = dvui.parentGet().extendId(src, config.id_extra);
    const previous_size = dvui.minSizeGet(id);
    // Measure first, then center against the current viewport on every frame.
    const height = @min(viewport.h, if (previous_size) |size| size.h else 0);
    var rect: dvui.Rect = .{
        .x = viewport.x + (viewport.w - width) / 2,
        .y = viewport.y + (viewport.h - height) / 2,
        .w = width,
        .h = height,
    };
    var dialog = dvui.floatingWindow(src, .{
        .modal = true,
        .modal_alpha = 112,
        .rect = &rect,
        .resize = .none,
        .window_avoid = .none,
    }, .{
        .id_extra = config.id_extra,
        .label = .{ .text = config.title },
        .tag = config.tag,
        .min_size_content = .width(inner_width),
        .max_size_content = .width(inner_width),
        .background = true,
        .color_fill = .{ .color = C.surface },
        .color_border = .{ .color = C.border },
        .color_text = .{ .color = dvui.Color.black }, // FloatingWindow uses this for the scrim.
        .border = .all(1),
        .corners = .all(radii.window),
        .padding = .all(padding),
        .margin = .{},
    });
    // A zero-area DVUI rect still contains its origin, so put it outside the viewport.
    dialog.dragAreaSet(.{ .x = -1, .y = -1 });
    var result: Dialog.Result = .pending;
    defer {
        dialog.deinit();
        if (dvui.minSizeGet(id)) |size| {
            // Wrapping can change the measured height after a viewport resize.
            if (@min(viewport.h, size.h) != height) dvui.refresh(null, @src(), id);
        }
        if (result != .pending) {
            dvui.focusSubwindow(parent, null);
            dvui.refresh(null, @src(), null);
        }
    }

    const color = switch (config.kind) {
        .information => C.text,
        .warning => C.warning,
        .failure => C.danger,
    };
    text(@src(), config.title, color, .{ .font = Theme.font(.section), .margin = .{}, .expand = .horizontal });
    {
        var body = dvui.textLayout(@src(), .{ .process_events_in_deinit = false }, .{
            .expand = .horizontal,
            .font = Theme.font(.body),
            .color_text = .{ .color = C.text },
            .padding = .{},
            .margin = .{ .y = Design.Space.small, .h = Design.Space.card },
        });
        defer body.deinit();
        body.addText(config.message, .{});
    }

    const horizontal = inner_width >= 400 or config.actions.len <= 1;
    {
        var actions = dvui.box(@src(), .{ .dir = if (horizontal) .horizontal else .vertical }, .{
            .gravity_x = 1,
            .expand = if (horizontal) .none else .horizontal,
            .padding = .{},
            .margin = .{},
        });
        defer actions.deinit();
        const first_frame = dvui.firstFrame(dialog.data().id);
        var focused = false;
        for (config.actions, 0..) |item, index| {
            var data: dvui.WidgetData = undefined;
            const clicked = button(@src(), item.label, .{ .tone = item.tone, .enabled = item.enabled }, .{
                .id_extra = index,
                .data_out = &data,
                .tag = item.tag,
                .expand = if (horizontal) .none else .horizontal,
                .margin = if (index == 0) .{} else if (horizontal) .{ .x = Design.Space.small } else .{ .y = Design.Space.small },
            });
            if (first_frame and item.enabled and !focused) {
                dvui.focusWidget(data.id, null, null);
                focused = true;
            }
            if (clicked) result = .{ .action = index };
        }
    }
    if (result == .pending and dvui.focusedSubwindowId() == dialog.data().id) {
        for (dvui.events()) |*event| {
            if (event.handled or event.evt != .key or event.evt.key.action != .down or event.evt.key.code != .escape) continue;
            event.handle(@src(), dialog.data());
            result = .dismissed;
            break;
        }
    }
    return result;
}

pub fn switchRow(src: std.builtin.SourceLocation, label: []const u8, current: bool, enabled: bool, opts: dvui.Options) ?bool {
    return switchRowWithDetail(src, label, null, current, enabled, opts);
}

pub const SwitchDetail = struct { text: []const u8, color: dvui.Color };

pub fn switchRowWithDetail(src: std.builtin.SourceLocation, label: []const u8, detail: ?SwitchDetail, current: bool, enabled: bool, opts: dvui.Options) ?bool {
    var row = dvui.box(src, .{ .dir = .horizontal }, @as(dvui.Options, .{ .role = .ak_switch, .label = .{ .text = label }, .tab_index = if (enabled) null else 0, .expand = .horizontal, .min_size_content = .{ .h = Design.Size.action }, .padding = .{}, .margin = .{}, .background = false }).override(opts));
    defer row.deinit();
    dvui.tabIndexSet(row.data().id, row.data().options.tab_index, row.data().rectScale().r);
    const changed = enabled and dvui.clicked(row.data(), .{});
    if (row.data().accesskit_node()) |node| {
        dvui.AccessKit.nodeSetToggled(node, if (current) dvui.AccessKit.Toggled.ak_true else dvui.AccessKit.Toggled.ak_false);
        if (enabled) {
            dvui.AccessKit.nodeAddAction(node, dvui.AccessKit.Action.focus);
            dvui.AccessKit.nodeAddAction(node, dvui.AccessKit.Action.click);
        } else dvui.AccessKit.nodeSetDisabled(node);
    }
    {
        var labels = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .gravity_y = 0.5, .padding = .{}, .margin = .{}, .role = .none });
        defer labels.deinit();
        dvui.labelNoFmt(@src(), label, .{ .ellipsize = true, .align_y = 0.5 }, .{ .expand = if (detail == null) .horizontal else .none, .gravity_y = 0.5, .padding = .{}, .margin = .{}, .font = opts.font orelse Theme.font(.control), .color_text = .{ .color = if (enabled) C.text else C.muted }, .role = .none });
        if (detail) |status| {
            dvui.labelNoFmt(@src(), status.text, .{ .ellipsize = true, .align_y = 0.5 }, .{ .expand = .horizontal, .gravity_y = 0.5, .padding = .{}, .margin = .{ .x = Design.Space.small }, .font = Theme.font(.caption), .color_text = .{ .color = status.color }, .role = .none });
        }
    }
    const inset = Design.Size.switch_inset;
    const thumb_size = Design.Size.switch_height - 2 * inset;
    const track_color = if (!enabled) C.border else if (current) Theme.surfaceColor(Theme.basePalette().accent) else C.switch_track;
    var track = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = Design.Size.switch_width - 2 * inset, .h = thumb_size }, .max_size_content = .{ .w = Design.Size.switch_width - 2 * inset, .h = thumb_size }, .gravity_y = 0.5, .margin = .{ .x = Design.Space.medium }, .padding = .all(inset), .border = .{}, .corners = .all(Design.Size.switch_height / 2), .background = true, .color_fill = .{ .color = track_color }, .role = .none });
    defer track.deinit();
    var thumb = dvui.box(@src(), .{}, .{ .rect = .{ .x = if (current) Design.Size.switch_width - Design.Size.switch_height else 0, .w = thumb_size, .h = thumb_size }, .padding = .{}, .margin = .{}, .corners = .all(thumb_size / 2), .background = true, .color_fill = .{ .color = Theme.surfaceColor(if (!enabled) Theme.basePalette().muted else if (current) Theme.basePalette().on_accent else Theme.basePalette().text) }, .role = .none });
    thumb.deinit();
    if (enabled and dvui.focusedWidgetId() == row.data().id) track.data().focusBorder();
    return if (changed) !current else null;
}

pub fn slider(
    src: std.builtin.SourceLocation,
    comptime label_fmt: ?[]const u8,
    init_opts: dvui.SliderEntryInitOptions,
    opts: dvui.Options,
) bool {
    // Native unbounded sliders use exponential motion and intentionally have no
    // normalized handle. Keep that behavior instead of inventing a value mapping.
    const lower = init_opts.min orelse return dvui.sliderEntry(src, label_fmt, init_opts, opts);
    const upper = init_opts.max orelse return dvui.sliderEntry(src, label_fmt, init_opts, opts);
    if (!std.math.isFinite(lower) or !std.math.isFinite(upper) or
        upper <= lower or !std.math.isFinite(upper - lower))
    {
        return dvui.sliderEntry(src, label_fmt, init_opts, opts);
    }

    // Only this outer box participates in the caller's layout. Keep rect, expand,
    // gravity, id_extra, margins, padding and size constraints here. The explicit
    // child rect must not report another minimum size or consume packed space.
    var outer_opts = opts;
    const default_min = dvui.slider_entry_defaults.min_sizeM(10, 1).min_size_content.?;
    const requested_min = opts.min_size_content orelse default_min;
    outer_opts.min_size_content = .{
        .w = requested_min.w,
        .h = @max(Design.Size.slider_height, requested_min.h),
    };
    outer_opts.role = .none;
    outer_opts.label = null;
    outer_opts.tag = null;
    outer_opts.data_out = null;
    outer_opts.tab_index = 0;
    outer_opts.name = "DesignSliderLayout";
    outer_opts.background = false;
    outer_opts.border = .{};
    outer_opts.box_shadow = null;
    outer_opts.ninepatch_fill = &dvui.Ninepatch.none;
    outer_opts.ninepatch_hover = &dvui.Ninepatch.none;
    outer_opts.ninepatch_press = &dvui.Ninepatch.none;

    var outer: dvui.BoxWidget = undefined;
    outer.init(src, .{ .dir = .horizontal }, outer_opts);
    defer outer.deinit();

    var native_opts = opts;
    native_opts.rect = outer.data().contentRect().justSize();
    native_opts.expand = .none;
    native_opts.gravity_x = 0;
    native_opts.gravity_y = 0;
    native_opts.margin = .{};
    native_opts.border = .{};
    native_opts.padding = .{};
    native_opts.min_size_content = .{};
    native_opts.max_size_content = .size(native_opts.rect.?.size());
    native_opts.background = false;
    native_opts.box_shadow = null;
    native_opts.ninepatch_fill = &dvui.Ninepatch.none;
    native_opts.ninepatch_hover = &dvui.Ninepatch.none;
    native_opts.ninepatch_press = &dvui.Ninepatch.none;
    native_opts.corners = opts.corners orelse .all(radii.control);
    native_opts.color_text = .{ .color = C.text };
    native_opts.color_text_hover = .{ .color = C.text };
    native_opts.color_text_press = .{ .color = C.text };
    native_opts.color_border = .{ .color = C.border };
    // role, label, tab_index, tag, id_extra, font and theme stay native.

    // Exactly WidgetData.init's identity path: parent.extendId(src, opts.idExtra()).
    // This calls Id.extendId itself, including source pointers, line, column and
    // id_extra; no guessed hashes, test-only tags or allocated key strings.
    const native_id = outer.widget().extendId(src, native_opts.idExtra());
    const text_before = dvui.dataGet(null, native_id, "_text_mode", bool) orelse false;
    native_opts.color_fill = .{ .color = if (text_before) C.input else dvui.Color.transparent };
    native_opts.color_fill_hover = .{ .color = if (text_before) C.raised else dvui.Color.transparent };
    native_opts.color_fill_press = .{ .color = if (text_before) Theme.surfaceColor(Theme.basePalette().accent) else dvui.Color.transparent };

    // Obtain actual registered native geometry (also respects DVUI debug overrides).
    var native_data: dvui.WidgetData = undefined;
    native_opts.data_out = &native_data;
    var native_init = init_opts;
    native_init.label = ""; // Only hides the slider's drawn value; opts.label is untouched.
    const changed = dvui.sliderEntry(src, label_fmt, native_init, native_opts);
    if (opts.data_out) |out| out.* = native_data;

    const text_after = dvui.dataGet(null, native_id, "_text_mode", bool) orelse false;
    // On commit, escape or focus loss native already drew its text entry even
    // though text_after is false. Never paint across that last visible entry.
    // On entry, native schedules a refresh and draws the entry next frame.
    if (text_before or text_after or !native_data.visible()) return changed;
    if (!std.math.isFinite(init_opts.value.*)) return changed;

    sliderTrack(&native_data, std.math.clamp((init_opts.value.* - lower) / (upper - lower), 0, 1), true, lower >= 0);
    // Native focusBorder() remains enabled; it queues its stroke with after=true.
    return changed;
}

/// Shares the native hit mapping between editable and read-only sliders.
pub fn sliderTrack(data: *const dvui.WidgetData, fraction_raw: f32, enabled: bool, fill_track: bool) void {
    if (!data.visible() or !std.math.isFinite(fraction_raw)) return;
    const br = data.contentRect();
    const knob_size = @min(br.w, br.h);
    const travel = br.w - knob_size;
    if (knob_size <= 0 or travel <= 0) return;
    const fraction = std.math.clamp(fraction_raw, 0, 1);
    const rs = data.contentRectScale();
    const center_x = knob_size / 2 + travel * fraction;
    const center_y = br.h / 2;
    const track = rs.rectToRectScale(.{ .x = knob_size / 2, .y = center_y - Design.Size.track / 2, .w = travel, .h = Design.Size.track });
    track.r.fill(.round(Design.Size.track * rs.s / 2), .{ .color = .{ .color = C.track }, .fade = 1.0 });
    if (fill_track and fraction > 0) {
        var filled = track.r;
        filled.w *= fraction;
        filled.fill(.round(Design.Size.track * rs.s / 2), .{ .color = .{ .color = if (enabled) Theme.surfaceColor(Theme.basePalette().accent) else C.border }, .fade = 1.0 });
    }
    const thumb = rs.rectToRectScale(.{ .x = center_x - Design.Size.thumb / 2, .y = center_y - Design.Size.thumb / 2, .w = Design.Size.thumb, .h = Design.Size.thumb });
    thumb.r.fill(.round(Design.Size.thumb * rs.s / 2), .{ .color = .{ .color = if (enabled) Theme.surfaceColor(Theme.basePalette().accent) else C.border }, .fade = 1.0 });
    const inner_size = Design.Size.thumb - 2 * Design.Size.thumb_border;
    const inner = rs.rectToRectScale(.{ .x = center_x - inner_size / 2, .y = center_y - inner_size / 2, .w = inner_size, .h = inner_size });
    inner.r.fill(.round(inner_size * rs.s / 2), .{ .color = .{ .color = if (enabled) C.slider_thumb else Theme.surfaceColor(Theme.basePalette().muted) }, .fade = 1.0 });
}

pub fn menuItem(src: std.builtin.SourceLocation, init_opts: dvui.MenuItemWidget.InitOptions, opts: dvui.Options) *dvui.MenuItemWidget {
    const previous_fade = dvui.hover_fade_secs;
    dvui.hover_fade_secs = 0;
    defer dvui.hover_fade_secs = previous_fade;
    const colors: dvui.Options = .{ .color_fill = .{ .color = C.surface }, .color_fill_hover = .{ .color = C.raised } };
    const options = colors.override(opts);
    const item = dvui.widgetAlloc(dvui.MenuItemWidget);
    // init() already paints background; drawBackground() paints state again.
    // Defer the fill to the state pass so translucent surfaces are composited once.
    item.init(src, init_opts, options.override(.{ .background = false }));
    item.data().options.background = options.background;
    item.processEvents();
    item.drawBackground();
    return item;
}

/// The standard Bar menu surface, shared with desktop context menus.
pub fn menuSurfaceOptions(opts: dvui.Options) dvui.Options {
    return @as(dvui.Options, .{ .background = true, .color_fill = .{ .color = C.surface }, .padding = .all(7), .border = .all(1), .color_border = .{ .color = C.border }, .margin = .{}, .corners = .all(radii.popup) }).override(opts);
}

pub const MenuRow = struct {
    icon: ?[]const u8 = null,
    enabled: bool = true,
    height: f32 = 40,
    align_x: f32 = 0,
    left_click_only: bool = false,
};

/// Standard Bar menu row; callers provide content and actions, not paint passes.
pub fn menuRow(src: std.builtin.SourceLocation, name: []const u8, config: MenuRow, opts: dvui.Options) bool {
    const color = if (config.enabled) C.text else C.muted;
    const options = @as(dvui.Options, .{
        .tab_index = if (config.enabled and !config.left_click_only) null else 0,
        .expand = .horizontal,
        .padding = .all(6),
        .margin = .{},
        .corners = .all(radii.control),
        .min_size_content = .{ .h = @max(0, config.height - 12) },
        .label = .{ .text = name },
        .color_text = .{ .color = color },
    }).override(opts);
    var pointer_button: dvui.ButtonWidget = undefined;
    const item = if (config.left_click_only) null else menuItem(src, .{ .highlight_only = !config.enabled }, options);
    defer if (item) |widget| widget.deinit() else pointer_button.deinit();
    const activated = if (item) |widget| blk: {
        if (!config.enabled) if (widget.data().accesskit_node()) |node| dvui.AccessKit.nodeSetDisabled(node);
        break :blk widget.activeRect() != null;
    } else blk: {
        pointer_button.init(src, .{ .draw_focus = false, .grayed = !config.enabled }, @as(dvui.Options, .{ .border = .{}, .color_fill_hover = .{ .color = C.raised } }).override(options));
        if (config.enabled) {
            if (dvui.clickedEx(pointer_button.data(), .{ .hovered = &pointer_button.hover })) |event| {
                pointer_button.click = event == .mouse and event.mouse.button == .left;
            }
        } else if (pointer_button.data().accesskit_node()) |node| {
            dvui.AccessKit.nodeSetDisabled(node);
        }
        pointer_button.drawBackground();
        break :blk pointer_button.clicked();
    };
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .gravity_y = 0.5 });
    defer row.deinit();
    if (config.icon) |bytes| dvui.icon(@src(), name, bytes, .{}, .{ .min_size_content = .{ .w = 16, .h = 16 }, .max_size_content = .{ .w = 16, .h = 16 }, .gravity_y = 0.5, .padding = .{}, .margin = .{ .w = 8 }, .color_text = .{ .color = color }, .role = .none });
    dvui.labelNoFmt(@src(), name, .{ .align_x = config.align_x, .align_y = 0.5 }, .{ .expand = .horizontal, .min_size_content = .{ .h = 20 }, .font = opts.font orelse Theme.font(.control), .padding = .{}, .color_text = .{ .color = color } });
    return config.enabled and activated;
}

pub fn iconTile(src: std.builtin.SourceLocation, icon: []const u8, selected: bool) void {
    var tile = dvui.box(src, .{ .dir = .horizontal }, .{ .min_size_content = .all(Design.Size.icon_tile), .max_size_content = .all(Design.Size.icon_tile), .gravity_y = 0.5, .padding = .{}, .margin = .{ .w = Design.Space.medium }, .background = true, .color_fill = .{ .color = if (selected) C.selected_icon else C.raised }, .corners = .all(radii.control), .role = .none });
    defer tile.deinit();
    dvui.icon(@src(), "设备", icon, .{}, .{ .min_size_content = .{ .w = 16, .h = 16 }, .max_size_content = .{ .w = 16, .h = 16 }, .gravity_x = 0.5, .gravity_y = 0.5, .padding = .{}, .margin = .{}, .color_text = .{ .color = if (selected) C.accent else C.muted }, .role = .none });
}

pub fn deviceRow(src: std.builtin.SourceLocation, id: usize, name: []const u8, detail: []const u8, icon: []const u8, trailing_icon: ?[]const u8, selected: bool, enabled: bool, opts: dvui.Options) bool {
    var widget: dvui.ButtonWidget = undefined;
    widget.init(src, .{}, @as(dvui.Options, .{ .id_extra = id, .expand = .horizontal, .tab_index = if (enabled) null else 0, .label = .{ .text = name }, .min_size_content = .{ .h = Design.Size.list_row }, .padding = .{ .x = Design.Space.small, .w = Design.Space.small }, .margin = .{}, .border = .{}, .corners = .all(radii.control), .background = true, .color_fill = .{ .color = if (selected) C.selected else C.surface }, .color_fill_hover = .{ .color = if (selected) C.selected else C.raised }, .color_fill_press = .{ .color = C.raised } }).override(opts));
    defer widget.deinit();
    if (enabled) widget.processEvents();
    if (widget.data().accesskit_node()) |node| {
        dvui.AccessKit.nodeSetSelected(node, selected);
        if (!enabled) dvui.AccessKit.nodeSetDisabled(node);
    }
    widget.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both, .min_size_content = .height(Design.Size.icon_tile), .padding = .{}, .margin = .{}, .role = .none });
        defer row.deinit();
        iconTile(@src(), icon, selected);
        {
            var labels = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .gravity_y = 0.5, .padding = .{}, .margin = .{}, .role = .none });
            defer labels.deinit();
            dvui.labelNoFmt(@src(), name, .{ .ellipsize = true }, .{ .expand = .horizontal, .font = Theme.font(.body).withWeight(if (selected) .bold else .normal), .color_text = .{ .color = if (enabled) C.text else C.muted }, .padding = .{}, .margin = .{}, .role = .none });
            dvui.labelNoFmt(@src(), detail, .{ .ellipsize = true }, .{ .expand = .horizontal, .font = Theme.font(.caption), .color_text = .{ .color = if (selected and enabled) C.text else C.muted }, .padding = .{}, .margin = .{}, .role = .none });
        }
        if (trailing_icon) |indicator| dvui.icon(@src(), if (selected) "已连接" else "详情", indicator, .{}, .{ .min_size_content = .all(16), .max_size_content = .all(16), .gravity_y = 0.5, .margin = .{ .x = Design.Space.small }, .padding = .{}, .color_text = .{ .color = if (selected and enabled) C.accent else C.muted }, .role = .none });
    }
    widget.drawFocus();
    return enabled and widget.clicked();
}

const DialogFrameHarness = struct {
    var active: *DialogFrameHarness = undefined;
    message: []const u8 = "Unable to read the configuration.",

    fn frame() !dvui.App.Result {
        Theme.install(.{}, true);
        _ = messageDialog(@src(), .{
            .title = "Configuration error",
            .message = active.message,
            .actions = &.{.{ .label = "Close" }},
            .tag = "shared-message-dialog",
        });
        return .ok;
    }

    fn expectCentered() !dvui.Rect.Physical {
        const tag = try dvui.testing.tagGet("shared-message-dialog");
        try std.testing.expect(tag.visible);
        const expected = dvui.windowRectPixels().center();
        const actual = tag.rect.center();
        try std.testing.expectApproxEqAbs(expected.x, actual.x, 1);
        try std.testing.expectApproxEqAbs(expected.y, actual.y, 1);
        return tag.rect;
    }
};

test "shared message dialog remains centered and cannot be dragged" {
    if (dvui.Backend.kind != .testing) return error.SkipZigTest;
    var t = try dvui.testing.init(.{ .window_size = .{ .w = 640, .h = 480 } });
    defer t.deinit();
    var harness: DialogFrameHarness = .{};
    DialogFrameHarness.active = &harness;
    try dvui.testing.settle(DialogFrameHarness.frame);
    const initial = try DialogFrameHarness.expectCentered();

    // Press in the dialog's top padding away from its controls and sizing corners.
    const window = dvui.currentWindow();
    const start: dvui.Point.Physical = .{ .x = initial.center().x, .y = initial.y + 16 };
    _ = try window.addEventMouseMotion(.{ .pt = start });
    _ = try window.addEventMouseButton(.left, .press);
    _ = try dvui.testing.step(DialogFrameHarness.frame);
    try std.testing.expect(window.capture == null);
    _ = try window.addEventMouseMotion(.{ .pt = .{ .x = start.x + 64, .y = start.y + 48 } });
    _ = try dvui.testing.step(DialogFrameHarness.frame);
    try std.testing.expectEqual(initial, try DialogFrameHarness.expectCentered());
    _ = try window.addEventMouseButton(.left, .release);

    harness.message = "Unable to read the configuration from storage. Check that the file exists and that its contents are valid, then try again.";
    t.backend.size = .{ .w = 320, .h = 360 };
    t.backend.size_pixels = .{ .w = 640, .h = 720 };
    _ = try dvui.testing.step(DialogFrameHarness.frame);
    try dvui.testing.settle(DialogFrameHarness.frame);
    const resized = try DialogFrameHarness.expectCentered();
    try std.testing.expect(resized.w < initial.w);
    try std.testing.expect(resized.h > initial.h);
}

const MenuFrameHarness = struct {
    var active: *MenuFrameHarness = undefined;
    enabled: bool = true,
    activations: usize = 0,

    fn frame() !dvui.App.Result {
        const self = active;
        Theme.install(.{}, true);
        var root = dvui.box(@src(), .{ .dir = .vertical }, menuSurfaceOptions(.{ .expand = .both }));
        defer root.deinit();
        var menu = dvui.menu(@src(), .vertical, .{ .expand = .horizontal, .background = false, .padding = .{} });
        defer menu.deinit();
        if (menuRow(@src(), "Open", .{ .icon = dvui.entypo.grid, .enabled = self.enabled }, .{ .tag = "shared-menu-row" })) self.activations += 1;
        return .ok;
    }
};

test "design frame shared menu rows activate on release and block disabled mouse and keyboard input" {
    var t = try dvui.testing.init(.{ .allocator = std.testing.allocator, .window_size = .{ .w = 260, .h = 200 } });
    defer t.deinit();
    var harness: MenuFrameHarness = .{};
    MenuFrameHarness.active = &harness;
    try dvui.testing.settle(MenuFrameHarness.frame);
    const scale = t.backend.pixelSize().w / t.backend.windowSize().w;
    try std.testing.expectApproxEqAbs(40 * scale, (try dvui.testing.tagGet("shared-menu-row")).rect.h, 1);
    try dvui.testing.moveTo("shared-menu-row");
    _ = try dvui.currentWindow().addEventMouseButton(.left, .press);
    _ = try dvui.testing.step(MenuFrameHarness.frame);
    try std.testing.expectEqual(@as(usize, 0), harness.activations);
    _ = try dvui.currentWindow().addEventMouseButton(.left, .release);
    _ = try dvui.testing.step(MenuFrameHarness.frame);
    try std.testing.expectEqual(@as(usize, 1), harness.activations);
    harness.enabled = false;
    try dvui.testing.settle(MenuFrameHarness.frame);
    try dvui.testing.moveTo("shared-menu-row");
    try dvui.testing.click(.left);
    _ = try dvui.testing.step(MenuFrameHarness.frame);
    try dvui.testing.pressKey(.enter, .none);
    _ = try dvui.testing.step(MenuFrameHarness.frame);
    try std.testing.expectEqual(@as(usize, 1), harness.activations);
}

const FrameHarness = struct {
    var active: *FrameHarness = undefined;
    enabled: bool = true,
    toggled: bool = false,
    button_clicked: bool = false,
    device_clicked: bool = false,
    switch_changed: ?bool = null,
    value: f32 = 50,
    paints: std.ArrayList(dvui.RenderCommand) = .empty,
    accent_surfaces: usize = 0,
    thumb_surfaces: usize = 0,
    icon_surfaces: usize = 0,
    switch_track_size: dvui.Size.Physical = .{},
    device_text: [2]dvui.Rect.Physical = @splat(.{}),
    device_text_count: usize = 0,
    primary_text: ?dvui.Color = null,

    fn frame() !dvui.App.Result {
        const self = active;
        Theme.install(.{ .opacity = 72, .background_opacity = 21, .surface_opacity = 37, .foreground_opacity = 83 }, true);
        // Deferred commands and their payloads belong to the current frame arena.
        self.paints = .empty;
        const window = dvui.currentWindow();
        const previous_commands = window.defer_render_cmds;
        const previous_after = window.defer_render_cmds_after;
        const previous_rendering = window.render_target.rendering;
        window.defer_render_cmds = &self.paints;
        window.defer_render_cmds_after = &self.paints;
        window.render_target.rendering = false;
        {
            defer {
                window.defer_render_cmds = previous_commands;
                window.defer_render_cmds_after = previous_after;
                window.render_target.rendering = previous_rendering;
            }
            var root = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(16), .background = false });
            defer root.deinit();
            self.button_clicked = button(@src(), "Apply", .{ .tone = .primary, .enabled = self.enabled }, .{ .tag = "shared-button", .expand = .horizontal });
            self.switch_changed = switchRow(@src(), "Wireless", self.toggled, self.enabled, .{ .tag = "shared-switch" });
            _ = slider(@src(), "{d:.0}", .{ .value = &self.value, .min = 0, .max = 100 }, .{ .expand = .horizontal });
            self.device_clicked = deviceRow(@src(), 1, "A deliberately long device name that cannot fit", "A long device detail that must remain on its own line", dvui.entypo.sound, dvui.entypo.check, true, self.enabled, .{ .tag = "shared-device" });
        }
        self.accent_surfaces = 0;
        self.thumb_surfaces = 0;
        self.icon_surfaces = 0;
        self.device_text_count = 0;
        self.primary_text = null;
        self.switch_track_size = .{};
        for (self.paints.items) |paint| {
            try std.testing.expectApproxEqAbs(@as(f32, 0.72), paint.alpha, 0.001);
            switch (paint.cmd) {
                .pathFillConvex => |fill| {
                    const color = fill.opts.color.toColor();
                    if (std.meta.eql(color, Theme.surfaceColor(Theme.basePalette().accent))) self.accent_surfaces += 1;
                    if (std.meta.eql(color, C.slider_thumb)) self.thumb_surfaces += 1;
                    if (std.meta.eql(color, C.selected_icon)) self.icon_surfaces += 1;
                    const switch_color = if (!self.enabled) C.border else if (self.toggled) Theme.surfaceColor(Theme.basePalette().accent) else C.switch_track;
                    if (std.meta.eql(color, switch_color)) {
                        var left: f32 = std.math.inf(f32);
                        var top: f32 = std.math.inf(f32);
                        var right: f32 = 0;
                        var bottom: f32 = 0;
                        for (fill.path.points) |point| {
                            left = @min(left, point.x);
                            top = @min(top, point.y);
                            right = @max(right, point.x);
                            bottom = @max(bottom, point.y);
                        }
                        if (bottom - top > self.switch_track_size.h) self.switch_track_size = .{ .w = right - left, .h = bottom - top };
                    }
                },
                .text => |value| {
                    if (std.mem.eql(u8, value.text, "Apply")) self.primary_text = value.color;
                    const row = dvui.tagGet("shared-device").?.rect;
                    // Native ellipsized labels draw the prefix and ellipsis separately.
                    if (std.mem.startsWith(u8, value.text, "A ") and value.rs.r.y >= row.y and value.rs.r.y < row.y + row.h and self.device_text_count < self.device_text.len) {
                        self.device_text[self.device_text_count] = value.rs.r;
                        self.device_text_count += 1;
                    }
                },
                else => {},
            }
        }
        return .ok;
    }

    fn click(tag: []const u8) !void {
        try dvui.testing.moveTo(tag);
        try dvui.testing.click(.left);
        _ = try dvui.testing.step(frame);
    }
};

test "design frame shared controls honor draft geometry layer alpha and disabled intent" {
    var t = try dvui.testing.init(.{ .allocator = std.testing.allocator, .window_size = .{ .w = 260, .h = 400 } });
    defer t.deinit();
    var harness: FrameHarness = .{};
    FrameHarness.active = &harness;
    for (0..4) |_| _ = try dvui.testing.step(FrameHarness.frame);
    const scale = t.backend.pixelSize().w / t.backend.windowSize().w;
    try std.testing.expectApproxEqAbs(36 * scale, (try dvui.testing.tagGet("shared-button")).rect.h, 1);
    try std.testing.expectApproxEqAbs(36 * scale, harness.switch_track_size.w, 1);
    try std.testing.expectApproxEqAbs(20 * scale, harness.switch_track_size.h, 1);
    try std.testing.expect(harness.accent_surfaces >= 2);
    try std.testing.expectEqual(@as(usize, 1), harness.thumb_surfaces);
    try std.testing.expectEqual(@as(usize, 1), harness.icon_surfaces);
    try std.testing.expectEqualDeep(Theme.foregroundColor(Theme.basePalette().on_accent), harness.primary_text.?);
    const row = (try dvui.testing.tagGet("shared-device")).rect;
    try std.testing.expect(row.h >= 48 * scale);
    try std.testing.expectApproxEqAbs(228 * scale, row.w, 1);
    try std.testing.expectEqual(@as(usize, 2), harness.device_text_count);
    try std.testing.expect(harness.device_text[0].y + harness.device_text[0].h <= harness.device_text[1].y + 1);
    for (harness.device_text) |line| {
        try std.testing.expect(line.x >= row.x);
        try std.testing.expect(line.x + line.w <= row.x + row.w + 1);
        try std.testing.expect(line.y + line.h <= row.y + row.h + 1);
    }
    try FrameHarness.click("shared-button");
    try std.testing.expect(harness.button_clicked);
    try FrameHarness.click("shared-switch");
    try std.testing.expectEqual(@as(?bool, true), harness.switch_changed);
    harness.toggled = harness.switch_changed.?;
    try FrameHarness.click("shared-device");
    try std.testing.expect(harness.device_clicked);
    harness.enabled = false;
    _ = try dvui.testing.step(FrameHarness.frame);
    for ([_][]const u8{ "shared-button", "shared-switch", "shared-device" }) |tag| {
        try FrameHarness.click(tag);
        try std.testing.expect(!harness.button_clicked);
        try std.testing.expect(!harness.device_clicked);
        try std.testing.expectEqual(@as(?bool, null), harness.switch_changed);
    }
}
