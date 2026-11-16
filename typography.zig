//! Semantic typography. All sizes are logical em pixels, converted through the active system face.
const std = @import("std");
const dvui = @import("dvui");

pub const Role = enum { page, section, body, control, caption, workspace, brand, display, mono, clock, clock_date };
pub const Style = struct { pixels: f32, weight: dvui.Font.Weight = .normal };

pub fn style(role: Role) Style {
    return switch (role) {
        .page => .{ .pixels = 20, .weight = .bold },
        .section => .{ .pixels = 16, .weight = .bold },
        .body, .control, .mono => .{ .pixels = 14 },
        .caption => .{ .pixels = 13 },
        .workspace => .{ .pixels = 12 },
        .brand => .{ .pixels = 28, .weight = .bold },
        .display => .{ .pixels = 36 },
        .clock => .{ .pixels = 72 },
        .clock_date => .{ .pixels = 18 },
    };
}

/// Resolve a role using an already selected family. Requires an active DVUI frame.
pub fn resolve(base: dvui.Font, role: Role) dvui.Font {
    const spec = style(role);
    return sized(base.withWeight(spec.weight), spec.pixels);
}

pub fn font(role: Role) dvui.Font {
    return resolve(dvui.Font.theme(if (role == .mono) .mono else .body), role);
}

/// Geometric scaling for content such as launcher tiles and desktop previews.
pub fn scaled(role: Role, scale: f32) dvui.Font {
    const base = font(role);
    return base.withSize(base.size * scale);
}

/// Low-level escape hatch for a user-controlled font specimen, never a page style.
pub fn sized(base: dvui.Font, pixels: f32) dvui.Font {
    const scale = dvui.parentGet().screenRectScale(dvui.Rect{}).s;
    const entry = dvui.fontCacheGet(base.withSize(64 * scale)) catch return base.withSize(pixels);
    const em_pixels: f32 = if (comptime dvui.useFreeType)
        @floatFromInt(entry.face.*.size.*.metrics.y_ppem)
    else
        entry.scaleFactor / dvui.c.stbtt_ScaleForMappingEmToPixels(&entry.face, 1.0);
    if (!(em_pixels > 0 and entry.em_height > 0)) return base.withSize(pixels);
    return base.withSize(pixels * entry.em_height / em_pixels);
}

const TestFrame = struct {
    fn frame() !dvui.App.Result {
        const body = font(.body);
        try std.testing.expectEqual(body.size, font(.control).size);
        try std.testing.expect(font(.page).size > font(.section).size);
        try std.testing.expect(font(.section).size > body.size);
        try std.testing.expect(body.size > font(.caption).size);
        try std.testing.expectApproxEqAbs(body.size * 2, scaled(.body, 2).size, 0.001);
        return .ok;
    }
};
test "semantic typography follows the active font and geometric scaling" {
    var t = try dvui.testing.init(.{ .allocator = std.testing.allocator });
    defer t.deinit();
    _ = try dvui.testing.step(TestFrame.frame);
}
