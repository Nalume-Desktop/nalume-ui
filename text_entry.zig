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

fn copyCommitted(dest: []u8, src: []const u8) []const u8 {
    const len = @min(src.len, dest.len);
    if (src.ptr != dest.ptr) {
        std.mem.copyForwards(u8, dest[0..len], src[0..len]);
    }
    @memset(dest[len..], 0);
    return dest[0..len];
}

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
                    if (step(self.widget.textGet(), direction, &scratch)) |text| {
                        self.widget.textSet(text, false);
                        event.handle(@src(), self.widget.data());
                    }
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
            !std.mem.eql(u8, text[0..@min(text.len, self.options.buffer.len)], std.mem.sliceTo(self.options.buffer, 0))
        else
            self.widget.text_changed;
        const enter_pressed = self.widget.enter_pressed;
        const is_composing = self.composing();
        if (wayland and self.options.password_char == null) {
            text = copyCommitted(self.options.buffer, text);
        }
        self.widget.deinit();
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
        .float => digits ++ "+-.eE",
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
        } else {
            result.changed = edited.changed;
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

test "copyCommitted handles aliasing, clamping, and NUL padding" {
    var buf: [6]u8 = .{ 'a', 'b', 'c', 'd', 'e', 'f' };
    try std.testing.expectEqualStrings("hi", copyCommitted(&buf, "hi"));
    try std.testing.expectEqualSlices(u8, &.{ 'h', 'i', 0, 0, 0, 0 }, &buf);

    // Clamping when source exceeds destination capacity.
    try std.testing.expectEqualStrings("123456", copyCommitted(&buf, "123456789"));
    try std.testing.expectEqualSlices(u8, "123456", &buf);

    // Aliasing: same pointer, shorter slice.
    try std.testing.expectEqualStrings("123", copyCommitted(&buf, buf[0..3]));
    try std.testing.expectEqualSlices(u8, &.{ '1', '2', '3', 0, 0, 0 }, &buf);

    // Overlapping subslice at a positive offset.
    @memcpy(&buf, "abcdef");
    try std.testing.expectEqualStrings("cde", copyCommitted(&buf, buf[2..5]));
    try std.testing.expectEqualSlices(u8, &.{ 'c', 'd', 'e', 0, 0, 0 }, &buf);

    // Empty destination buffer.
    var empty: [0]u8 = .{};
    try std.testing.expectEqualStrings("", copyCommitted(&empty, "abc"));
}

const StepHarness = struct {
    var active: *StepHarness = undefined;
    buf: [32]u8 = @splat(0),
    allow_step: bool = true,
    unhandled_up: usize = 0,
    last_text: []const u8 = "",

    fn stepFn(text: []const u8, direction: i32, scratch: []u8) ?[]const u8 {
        if (!active.allow_step) return null;
        const current = std.fmt.parseInt(i32, text, 10) catch 0;
        return std.fmt.bufPrint(scratch, "{d}", .{current + direction}) catch null;
    }

    fn frame() !dvui.App.Result {
        const self = active;
        const res = textEntry(@src(), .{ .buffer = &self.buf, .step = stepFn }, .{ .tag = "step-entry", .expand = .horizontal });
        self.last_text = res.text;
        for (dvui.events()) |*event| {
            if (!event.handled and event.evt == .key and event.evt.key.action == .down and event.evt.key.code == .up) {
                self.unhandled_up += 1;
            }
        }
        return .ok;
    }
};

test "textEntry step handles Up/Down only when callback returns a value" {
    if (dvui.Backend.kind != .testing) return error.SkipZigTest;
    var t = try dvui.testing.init(.{ .allocator = std.testing.allocator, .window_size = .{ .w = 320, .h = 120 } });
    defer t.deinit();
    var harness: StepHarness = .{};
    @memcpy(harness.buf[0..2], "10");
    StepHarness.active = &harness;
    try dvui.testing.settle(StepHarness.frame);
    try dvui.testing.moveTo("step-entry");
    try dvui.testing.click(.left);
    _ = try dvui.testing.step(StepHarness.frame);

    try dvui.testing.pressKey(.up, .none);
    _ = try dvui.testing.step(StepHarness.frame);
    try std.testing.expectEqualStrings("11", harness.last_text);
    try std.testing.expectEqual(@as(usize, 0), harness.unhandled_up);

    // Returning null must not swallow the Up key event.
    harness.allow_step = false;
    try dvui.testing.pressKey(.up, .none);
    _ = try dvui.testing.step(StepHarness.frame);
    try std.testing.expectEqualStrings("11", harness.last_text);
    try std.testing.expectEqual(@as(usize, 1), harness.unhandled_up);
}

const NumberHarness = struct {
    var active: *NumberHarness = undefined;
    unmanaged_result: dvui.TextEntryNumberResult(f64) = .{},
    managed_value: i32 = 5,
    managed_result: dvui.TextEntryNumberResult(i32) = .{},

    fn frame() !dvui.App.Result {
        const self = active;
        var root = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
        defer root.deinit();
        self.unmanaged_result = numberEntry(@src(), f64, .{}, .{ .tag = "float-entry", .expand = .horizontal });
        self.managed_result = numberEntry(@src(), i32, .{ .value = &self.managed_value, .min = 0, .max = 10 }, .{ .tag = "int-entry", .expand = .horizontal });
        return .ok;
    }
};

test "numberEntry supports uppercase E floats and reports changed when value is null" {
    if (dvui.Backend.kind != .testing) return error.SkipZigTest;
    var t = try dvui.testing.init(.{ .allocator = std.testing.allocator, .window_size = .{ .w = 320, .h = 200 } });
    defer t.deinit();
    var harness: NumberHarness = .{};
    NumberHarness.active = &harness;
    try dvui.testing.settle(NumberHarness.frame);

    try dvui.testing.moveTo("float-entry");
    try dvui.testing.click(.left);
    _ = try dvui.testing.step(NumberHarness.frame);
    try dvui.testing.writeText("1E2");
    _ = try dvui.testing.step(NumberHarness.frame);
    try std.testing.expect(harness.unmanaged_result.changed);
    switch (harness.unmanaged_result.value) {
        .Valid => |v| try std.testing.expectApproxEqAbs(@as(f64, 100.0), v, 1e-6),
        else => return error.ExpectedValidFloat,
    }
}
