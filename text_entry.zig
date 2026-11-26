const std = @import("std");
const dvui = @import("dvui");
const views = @import("views");
const native_types = @import("nalume_ui_options").native_types;
const Native = if (native_types) views.Native else void;
const wayland = native_types and @FieldType(dvui.Backend, "impl") == *Native;

/// Optional caller-owned state for fields that need to clear their editor immediately.
pub const State = if (native_types) views.ImeEntry.State else struct {
    pub fn deinit(_: *@This(), _: std.mem.Allocator) void {}
};

pub const Options = struct {
    buffer: []u8,
    placeholder: ?[]const u8 = null,
    multiline: bool = false,
    password_char: ?[]const u8 = null,
    state: ?*State = null,
    /// Arrow-key step for custom fields. Return null to leave the value unchanged.
    step: ?*const fn (text: []const u8, direction: i32, scratch: []u8) ?[]const u8 = null,
};

pub const Result = struct {
    /// Committed text in the caller's buffer (or private editor state for passwords).
    text: []const u8,
    changed: bool,
    enter_pressed: bool,
    composing: bool,
};

const Frame = struct {
    widget: *dvui.TextEntryWidget,
    options: Options,
    state: ?*State = null,

    fn init(src: std.builtin.SourceLocation, options: Options, style: dvui.Options) Frame {
        const init_opts: dvui.TextEntryWidget.InitOptions = .{
            .text = .{ .buffer = options.buffer },
            .placeholder = options.placeholder,
            .multiline = options.multiline,
            .password_char = options.password_char,
        };
        if (wayland) {
            const id = dvui.parentGet().extendId(src, style.idExtra());
            const native = dvui.currentWindow().backend.impl;
            const state = options.state orelse storedState(id, native.gpa);
            return .{ .widget = state.initEntry(native, src, init_opts, style), .options = options, .state = state };
        }
        const widget = dvui.widgetAlloc(dvui.TextEntryWidget);
        widget.init(src, init_opts, style);
        return .{ .widget = widget, .options = options };
    }

    const Stored = struct {
        state: State = .{},
        allocator: std.mem.Allocator,

        fn deinit(data: *anyopaque) void {
            const self: *Stored = @ptrCast(@alignCast(data));
            self.state.deinit(self.allocator);
        }
    };

    fn storedState(id: dvui.Id, allocator: std.mem.Allocator) *State {
        const key = "nalume-ui-text-entry";
        const stored = dvui.dataGetPtrDefault(null, id, key, Stored, .{ .allocator = allocator });
        dvui.dataSetDeinitFunction(null, id, key, Stored.deinit);
        return &stored.state;
    }

    fn process(self: Frame) void {
        if (self.options.step) |step| {
            if (!self.composing()) {
                for (dvui.events()) |*event| {
                    if (!dvui.eventMatchSimple(event, self.widget.data()) or event.evt != .key or event.evt.key.action == .up) continue;
                    const direction: i32 = switch (event.evt.key.code) {
                        .up => 1,
                        .down => -1,
                        else => continue,
                    };
                    var scratch: [64]u8 = undefined;
                    if (step(self.widget.textGet(), direction, &scratch)) |text| self.widget.textSet(text, false);
                    event.handle(@src(), self.widget.data());
                }
            }
        }
        if (wayland) {
            self.state.?.processEvents(dvui.currentWindow().backend.impl, self.widget, self.nativeSettings());
        } else {
            self.widget.processEvents();
        }
    }

    fn nativeSettings(self: Frame) views.ImeEntry.Settings {
        return .{ .sensitive = self.options.password_char != null };
    }

    fn composing(self: Frame) bool {
        return if (wayland) self.state.?.composing() else false;
    }

    fn draw(self: Frame) void {
        if (wayland) {
            self.state.?.drawEntry(dvui.currentWindow().backend.impl, self.widget, self.nativeSettings());
        } else {
            self.widget.draw();
        }
    }

    fn finish(self: Frame) Result {
        var text: []const u8 = if (wayland) self.state.?.committedText(self.widget) else self.widget.textGet();
        const changed = if (wayland and self.options.password_char == null)
            !std.mem.eql(u8, text, std.mem.sliceTo(self.options.buffer, 0))
        else
            self.widget.text_changed;
        const enter_pressed = self.widget.enter_pressed;
        const is_composing = self.composing();
        self.widget.deinit();
        if (wayland and self.options.password_char == null) {
            @memcpy(self.options.buffer[0..text.len], text);
            @memset(self.options.buffer[text.len..], 0);
            text = self.options.buffer[0..text.len];
        }
        return .{ .text = text, .changed = changed, .enter_pressed = enter_pressed, .composing = is_composing };
    }
};

pub fn textEntry(src: std.builtin.SourceLocation, options: Options, style: dvui.Options) Result {
    const frame = Frame.init(src, options, style);
    frame.process();
    frame.draw();
    return frame.finish();
}

pub fn NumberOptions(comptime T: type) type {
    return struct {
        value: ?*T = null,
        min: ?T = null,
        max: ?T = null,
    };
}

pub fn numberEntry(src: std.builtin.SourceLocation, comptime T: type, options: NumberOptions(T), style: dvui.Options) dvui.TextEntryNumberResult(T) {
    const digits = "0123456789";
    const filter = switch (@typeInfo(T)) {
        .int => |int| if (int.signedness == .signed) digits ++ "+-" else digits ++ "+",
        .float => digits ++ "+-.e",
        else => @compileError("numberEntry requires an integer or float"),
    };
    const id = dvui.parentGet().extendId(src, style.idExtra()).update(@typeName(T));
    const slot = dvui.dataGetPtrDefault(null, id, "nalume-ui-number-buffer", [30]u8, @splat(0));
    if (options.value) |value| {
        const previous = dvui.dataGet(null, id, "nalume-ui-number-value", T);
        if (previous == null or previous.? != value.*) {
            dvui.dataSet(null, id, "nalume-ui-number-value", value.*);
            @memset(slot, 0);
            _ = std.fmt.bufPrint(slot, "{d}", .{value.*}) catch {
                @memset(slot, 0);
                if (@typeInfo(T) == .float) _ = std.fmt.bufPrint(slot, "{e}", .{value.*}) catch {};
            };
        }
    }

    const frame = Frame.init(src, .{ .buffer = slot }, @as(dvui.Options, .{ .role = .number_input }).override(style));
    frame.process();
    if (!frame.composing()) frame.widget.filterIn(filter);
    frame.draw();
    const rect = frame.widget.data().borderRectScale();
    const corners = frame.widget.data().options.cornersGet();
    const access_node = frame.widget.data().accesskit_node();
    const edited = frame.finish();

    var result: dvui.TextEntryNumberResult(T) = .{ .enter_pressed = edited.enter_pressed };
    const num: ?T = switch (@typeInfo(T)) {
        .int => std.fmt.parseInt(T, edited.text, 10) catch null,
        .float => std.fmt.parseFloat(T, edited.text) catch null,
        else => unreachable,
    };
    result.value = if (edited.text.len == 0)
        .Empty
    else if (num == null)
        .Invalid
    else if (options.min != null and num.? < options.min.?)
        .TooSmall
    else if (options.max != null and num.? > options.max.?)
        .TooBig
    else
        .{ .Valid = num.? };
    if (result.value == .Valid) {
        if (options.value) |value| {
            if ((edited.changed or edited.enter_pressed) and value.* != num.?) {
                dvui.dataSet(null, id, "nalume-ui-number-value", num.?);
                value.* = num.?;
                result.changed = true;
            }
        }
    } else if (options.value != null or result.value != .Empty) {
        rect.r.outsetAll(1).stroke(corners.scale(rect.s, dvui.CornerRect.Physical), .{
            .thickness = 3 * rect.s,
            .color = .{ .color = dvui.themeGet().err.fill orelse .red },
            .after = true,
        });
    }
    if (access_node) |node| {
        dvui.AccessKit.nodeClearValue(node);
        if (options.min) |min| dvui.AccessKit.nodeSetMinNumericValue(node, asFloat(T, min));
        if (options.max) |max| dvui.AccessKit.nodeSetMaxNumericValue(node, asFloat(T, max));
        if (result.value == .Valid) {
            dvui.AccessKit.nodeClearInvalid(node);
            dvui.AccessKit.nodeSetNumericValue(node, asFloat(T, num.?));
        } else {
            dvui.AccessKit.nodeSetInvalid(node, dvui.AccessKit.Invalid.ak_true);
            dvui.AccessKit.nodeSetNumericValue(node, 0);
        }
    }
    return result;
}

fn asFloat(comptime T: type, value: T) f64 {
    return if (@typeInfo(T) == .int) @floatFromInt(value) else @floatCast(value);
}
