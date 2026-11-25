//! Shared GUI-owner font transactions for Nalume applications.
//! Discovery and file I/O run on the system service worker; poll never waits.
const std = @import("std");
const dvui = @import("dvui");
const system = @import("system_fonts");
const preferences_file = @import("system_fonts").preferences;
const views = @import("views");

const max_slots = 8;
const max_fallbacks = 16;
const max_pending = 3;
const max_retired = 2;

/// Each window leases a complete immutable registry. Sources borrow both blob
/// bytes and candidate variation strings, so the base and fallbacks outlive
/// DVUI retirement/discard (or Window.deinit), including failed transactions.
const Registry = struct {
    allocator: std.mem.Allocator,
    refs: usize = 1,
    id: u64,
    base: *system.Snapshot,
    fallbacks: []*system.PreparedFallback,
    aliases: [2][]const u8,
    sources: []dvui.Font.Source,

    fn create(a: std.mem.Allocator, id: u64, base: *system.Snapshot, previous: ?*Registry, addition: ?*system.PreparedFallback) !*Registry {
        const count = (if (previous) |old| old.fallbacks.len else @as(usize, 0)) + @intFromBool(addition != null);
        if (count > max_fallbacks) return error.FontFallbackBudgetExceeded;
        const self = try a.create(Registry);
        errdefer a.destroy(self);
        const body = try std.fmt.allocPrint(a, "nalume:g{d}:body", .{id});
        errdefer a.free(body);
        const mono = try std.fmt.allocPrint(a, "nalume:g{d}:mono", .{id});
        errdefer a.free(mono);
        const fallbacks = try a.alloc(*system.PreparedFallback, count);
        errdefer a.free(fallbacks);
        if (previous) |old| @memcpy(fallbacks[0..old.fallbacks.len], old.fallbacks);
        if (addition) |fallback| fallbacks[count - 1] = fallback;
        var buffer: [max_slots + max_fallbacks]dvui.Font.Source = undefined;
        var at: usize = 0;
        for (0..max_slots) |slot_index| {
            const slot: system.Slot = @fromBackingInt(@intCast(slot_index));
            const alias = if (slot.role() == .body) body else mono;
            // DVUI validates faces through M metrics. Keep the original
            // startup behavior for a primary without those metrics.
            const primary = if (base.primary(slot).candidate.covers('M')) source(base.primary(slot), slot, alias, id) else continue;
            if (!present(buffer[0..at], primary)) {
                buffer[at] = primary;
                at += 1;
            }
            // Preserve Fontconfig rank, independently of completion order.
            for (base.slots[slot_index].candidates, 0..) |_, candidate_index| {
                for (fallbacks) |fallback| {
                    if (fallback.slot != slot or fallback.candidate_index != candidate_index) continue;
                    const face = source(fallback.face, slot, alias, id);
                    if (present(buffer[0..at], face)) continue;
                    buffer[at] = face;
                    at += 1;
                }
            }
        }
        if (at == 0) return error.EmptyFontGeneration;
        const sources = try a.dupe(dvui.Font.Source, buffer[0..at]);
        for (fallbacks) |fallback| _ = fallback.retain();
        self.* = .{ .allocator = a, .id = id, .base = base.retain(), .fallbacks = fallbacks, .aliases = .{ body, mono }, .sources = sources };
        return self;
    }

    fn retain(self: *Registry) *Registry {
        self.refs += 1;
        return self;
    }

    fn release(self: *Registry) void {
        self.refs -= 1;
        if (self.refs != 0) return;
        for (self.fallbacks) |fallback| fallback.release();
        self.base.release();
        const a = self.allocator;
        a.free(self.sources);
        a.free(self.fallbacks);
        for (self.aliases) |alias| a.free(alias);
        a.destroy(self);
    }

    fn loaded(self: *const Registry, slot: system.Slot, index: usize) bool {
        if (&self.base.slots[@backingInt(slot)].candidates[index] == self.base.primary(slot).candidate) return true;
        for (self.fallbacks) |fallback| if (fallback.slot == slot and fallback.candidate_index == index) return true;
        return false;
    }
};

const Lease = struct {
    view: *views.View,
    active: ?*Registry = null,
    staged: ?*Registry = null,
    retired: [max_retired]?*Registry = @splat(null),

    fn freeSlot(self: *const Lease) ?usize {
        for (self.retired, 0..) |entry, index| if (entry == null) return index;
        return null;
    }

    fn release(self: *Lease) void {
        if (self.active) |registry| registry.release();
        if (self.staged) |registry| registry.release();
        for (self.retired) |entry| if (entry) |registry| registry.release();
    }
};

const Pending = struct {
    const Request = struct { id: u64, slot: system.Slot, index: usize };
    requests: [max_pending]?Request = @splat(null),

    fn count(self: *const Pending) usize {
        var n: usize = 0;
        for (self.requests) |request| n += @intFromBool(request != null);
        return n;
    }

    fn contains(self: *const Pending, slot: system.Slot, index: usize) bool {
        for (self.requests) |entry| if (entry) |request| {
            if (request.slot == slot and request.index == index) return true;
        };
        return false;
    }

    fn add(self: *Pending, id: u64, slot: system.Slot, index: usize) void {
        std.debug.assert(!self.contains(slot, index));
        for (&self.requests) |*entry| if (entry.* == null) {
            entry.* = .{ .id = id, .slot = slot, .index = index };
            return;
        };
        unreachable;
    }

    fn finish(self: *Pending, id: u64) void {
        for (&self.requests) |*entry| if (entry.*) |request| {
            if (request.id == id) {
                entry.* = null;
                return;
            }
        };
    }
};

const Publish = struct { fonts: *Fonts, registry: *Registry };

pub const Fonts = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    service: *system.Service,
    active: ?*Registry = null,
    leases: std.ArrayList(Lease) = .empty,
    next_generation: u64 = 1,
    pending_selection: ?u64 = null,
    observed_selection: u64 = 0,
    pending: Pending = .{},
    retry_coverage: bool = false,
    fallback_blocked: bool = false,
    ready: bool = false,
    config_path: ?[]const u8 = null,
    message: ?[]const u8 = null,

    pub fn create(allocator: std.mem.Allocator, io: std.Io, environ: *const std.process.Environ.Map, application: []const u8) !*Fonts {
        const path = preferences_file.configPath(allocator, environ, application) catch null;
        return createWithOwnedPath(allocator, io, path);
    }

    /// Store font preferences alongside the caller's other application settings.
    pub fn createInConfigDirectory(allocator: std.mem.Allocator, io: std.Io, config_dir: ?[]const u8) !*Fonts {
        const path = if (config_dir) |dir| try std.fs.path.join(allocator, &.{ dir, "fonts.json" }) else null;
        return createWithOwnedPath(allocator, io, path);
    }

    fn createWithOwnedPath(allocator: std.mem.Allocator, io: std.Io, path: ?[]const u8) !*Fonts {
        errdefer if (path) |value| allocator.free(value);
        const self = try allocator.create(Fonts);
        errdefer allocator.destroy(self);
        self.* = .{ .allocator = allocator, .io = io, .service = try system.Service.create(io, .{ .max_fallback_requests = max_pending }) };
        errdefer self.service.destroy();
        self.config_path = path;
        var initial = preferences_file.load(allocator, io, self.config_path) catch system.Preferences{};
        defer initial.deinit(allocator);
        const id = self.service.request(initial) catch {
            self.message = "字体服务不可用";
            return self;
        };
        self.pending_selection = id;
        self.observed_selection = id;
        return self;
    }

    /// All attached windows must have completed Window.deinit first.
    pub fn destroy(self: *Fonts) void {
        std.debug.assert(self.leases.items.len == 0);
        self.service.destroy();
        if (self.active) |registry| registry.release();
        self.leases.deinit(self.allocator);
        if (self.config_path) |path| self.allocator.free(path);
        const allocator = self.allocator;
        allocator.destroy(self);
    }

    pub fn hooks(self: *Fonts) views.FontHooks {
        return .{ .context = self, .attach = attach, .detached = detached };
    }

    pub fn status(self: *const Fonts) ?[]const u8 {
        return self.message;
    }

    pub fn bodyAlias(self: *const Fonts) []const u8 {
        return if (self.active) |registry| registry.aliases[0] else "";
    }

    pub fn monoAlias(self: *const Fonts) []const u8 {
        return if (self.active) |registry| registry.aliases[1] else "";
    }

    /// Apply the shared type scale after theme installation in an active frame.
    pub fn applyTheme(self: *const Fonts) void {
        if (self.bodyAlias().len == 0) return;
        var theme = dvui.themeGet();
        const typography = @import("typography.zig");
        theme.font_body = typography.resolve(theme.font_body.withFamily(self.bodyAlias()), .body);
        theme.font_title = typography.resolve(theme.font_body, .section);
        theme.font_heading = typography.resolve(theme.font_body, .page);
        theme.font_mono = typography.resolve(theme.font_mono.withFamily(self.monoAlias()), .mono);
        dvui.themeSet(theme);
    }

    /// Owner loop calls this outside View.begin/end, before testing renderReady.
    /// It only consumes available completions; there are no sleeps or worker waits.
    /// Late startup/fallback results remain eligible on every subsequent call.
    pub fn poll(self: *Fonts, view: *views.View) bool {
        // The hooks own the window leases; accepting a no-window sweep also
        // lets preparation finish before a window is attached.
        _ = view;
        self.retire();
        const observed = self.service.status();
        if (observed.newest_selection != self.observed_selection) {
            self.observed_selection = observed.newest_selection;
            self.pending_selection = observed.newest_selection;
            // Selection/automatic refresh cancels old fallback requests in Service.
            self.pending = .{};
            self.retry_coverage = true;
        }
        var changed = false;
        // Bound owner work even if the worker produces new results during staging.
        for (0..max_pending + 1) |_| {
            const completion = self.service.poll() orelse break;
            defer completion.deinit();
            switch (completion) {
                .prepared => |base| {
                    if (base.request_id != self.service.status().newest_selection) continue;
                    self.pending_selection = null;
                    self.observed_selection = base.request_id;
                    self.apply(base, null) catch |err| {
                        if (err != error.ObsoleteRequest) {
                            self.service.reportPublicationFailure(base.request_id, .selection, err);
                            self.failed(err);
                            changed = true;
                        }
                        continue;
                    };
                    self.pending = .{};
                    self.fallback_blocked = false;
                    self.retry_coverage = false;
                    self.message = null;
                    changed = true;
                },
                .failed => |failure| {
                    if (failure.request_id != self.service.status().newest_selection) continue;
                    self.pending_selection = null;
                    if (self.observed_selection != failure.request_id) self.pending = .{};
                    self.observed_selection = failure.request_id;
                    self.failed(failure.err);
                    changed = true;
                },
                .fallback => |fallback| {
                    self.pending.finish(fallback.request_id);
                    const registry = self.active orelse continue;
                    if (registry.base != fallback.base or self.service.status().pending_request != null) continue;
                    self.apply(fallback.base, fallback) catch |err| {
                        self.fallbackFailed(fallback.base, fallback.slot, fallback.candidate_index, system.Failure.init(fallback.request_id, .fallback, err));
                        changed = true;
                        continue;
                    };
                    self.message = null;
                    changed = true;
                },
                .fallback_failed => |failure| {
                    self.pending.finish(failure.failure.request_id);
                    self.fallbackFailed(failure.base, failure.slot, failure.candidate_index, failure.failure);
                    changed = true;
                },
            }
        }
        // Misses deferred at the queue bound are cached by DVUI. Release that
        // cache only once capacity returns (or once an invalid face is rejected).
        if (self.retry_coverage and self.pending.count() < max_pending and self.service.status().pending_request == null) {
            self.retry_coverage = false;
            for (self.leases.items) |lease| if (lease.active) |registry| {
                lease.view.dvui_view.retryFontCoverage(registry.id);
                lease.view.frame_deadline_ns = 0;
            };
            changed = true;
        }
        return changed;
    }

    /// Keep an owner-loop timeout/frame while preparation or publication is live.
    pub fn busy(self: *Fonts) bool {
        const observed = self.service.status();
        if (self.pending_selection != null or self.pending.count() != 0 or self.retry_coverage or
            observed.pending_request != null or observed.newest_selection != self.observed_selection) return true;
        for (self.leases.items) |lease| {
            if (lease.staged != null) return true;
            for (lease.retired) |registry| if (registry != null) return true;
        }
        return false;
    }

    fn attach(context: *anyopaque, view: *views.View) !void {
        const self: *Fonts = @ptrCast(@alignCast(context));
        try self.leases.ensureUnusedCapacity(self.allocator, 1);
        var lease: Lease = .{ .view = view };
        if (self.active) |registry| {
            // The backend has made the newly created window's context current.
            view.dvui_view.stageFontSources(registry.sources) catch |err| {
                self.failed(err);
                self.leases.appendAssumeCapacity(lease);
                return;
            };
            view.dvui_view.publishFontGeneration(registry.id, miss, self);
            lease.active = registry.retain();
        }
        self.leases.appendAssumeCapacity(lease);
    }

    fn detached(context: *anyopaque, view: *views.View) void {
        const self: *Fonts = @ptrCast(@alignCast(context));
        // Backend calls after Window.deinit: no DVUI borrow remains.
        for (self.leases.items, 0..) |*lease, index| if (lease.view == view) {
            lease.release();
            _ = self.leases.swapRemove(index);
            return;
        };
    }

    fn retire(self: *Fonts) void {
        for (self.leases.items) |*lease| {
            if (lease.staged == null and lease.retired[0] == null and lease.retired[1] == null) continue;
            lease.view.makeRenderContextCurrent() catch continue;
            if (lease.staged) |registry| {
                lease.view.dvui_view.discardFontGeneration(registry.id);
                lease.staged = null;
                registry.release();
            }
            for (&lease.retired) |*entry| if (entry.*) |registry| {
                lease.view.dvui_view.retireFontGeneration(registry.id);
                entry.* = null;
                registry.release();
            };
        }
    }

    fn stage(self: *Fonts, registry: *Registry) !void {
        for (self.leases.items) |lease| {
            if (lease.staged != null or (lease.active != null and lease.freeSlot() == null)) return error.FontRetirementPending;
        }
        // Even an EGL failure during rollback leaves an explicit staged lease.
        errdefer self.retire();
        for (self.leases.items) |*lease| {
            try lease.view.makeRenderContextCurrent();
            try lease.view.dvui_view.stageFontSources(registry.sources);
            lease.staged = registry.retain();
        }
    }

    fn publish(context: Publish) void {
        const self = context.fonts;
        for (self.leases.items) |*lease| {
            if (lease.active) |old| lease.retired[lease.freeSlot().?] = old;
            lease.active = context.registry.retain();
            lease.view.dvui_view.publishFontGeneration(context.registry.id, miss, self);
            if (lease.staged) |staged| staged.release();
            lease.staged = null;
            lease.view.frame_deadline_ns = 0;
        }
    }

    fn apply(self: *Fonts, base: *system.Snapshot, addition: ?*system.PreparedFallback) !void {
        if (self.next_generation == std.math.maxInt(u64)) return error.FontGenerationExhausted;
        const id = self.next_generation;
        self.next_generation += 1;
        const registry = try Registry.create(self.allocator, id, base, if (addition != null) self.active else null, addition);
        errdefer registry.release();
        try self.stage(registry);
        errdefer self.retire();
        const context: Publish = .{ .fonts = self, .registry = registry };
        if (addition) |fallback| {
            try self.service.commitFallback(fallback, context, publish);
        } else {
            try self.service.commitPrepared(base, context, publish);
        }
        if (self.active) |old| old.release();
        self.active = registry;
        self.ready = true;
        self.retire();
    }

    fn failed(self: *Fonts, err: anyerror) void {
        std.log.warn("font transaction failed: {s}", .{@errorName(err)});
        self.message = if (self.active != null) "字体加载失败，保留当前字体" else "字体加载失败，使用默认字体";
    }

    fn fallbackFailed(self: *Fonts, base: *system.Snapshot, slot: system.Slot, index: usize, failure: system.Failure) void {
        const registry = self.active orelse return;
        if (registry.base != base or failure.err == error.ObsoleteRequest or failure.err == error.ServiceStopped) return;
        self.failed(failure.err);
        switch (failure.err) {
            error.OutOfMemory, error.ResidencyBudgetExceeded, error.FontBudgetExceeded, error.FontFallbackBudgetExceeded, error.FontRetirementPending, error.EglMakeCurrentFailed => {
                // Resource pressure is not evidence that the font is invalid.
                // Stop new work for this base instead of creating a retry storm.
                self.fallback_blocked = true;
                self.service.reportPublicationFailure(failure.request_id, .fallback, failure.err);
            },
            else => if (self.service.rejectFallback(base, slot, index, failure)) {
                self.retry_coverage = true;
            },
        }
    }

    fn miss(context: ?*anyopaque, id: u64, family: []const u8, weight: dvui.Font.Weight, style: dvui.Font.Style, cluster: []const u8) void {
        const self: *Fonts = @ptrCast(@alignCast(context orelse return));
        const registry = self.active orelse return;
        if (registry.id != id or self.fallback_blocked) return;
        const role: system.Role = if (std.mem.eql(u8, family, registry.aliases[0])) .body else if (std.mem.eql(u8, family, registry.aliases[1])) .mono else return;
        const requested_style: system.Style = if (weight == .bold) (if (style == .italic) .bold_italic else .bold) else (if (style == .italic) .italic else .normal);
        const slot = system.Slot.init(role, requested_style);
        var codepoints: [64]u21 = undefined;
        const count = decodeCluster(cluster, &codepoints) orelse return;
        if (self.service.status().pending_request != null) {
            self.retry_coverage = true;
            return;
        }
        for (registry.base.slots[@backingInt(slot)].candidates, 0..) |*candidate, index| {
            if (candidate.fallback_rejected.load(.acquire) or !candidate.coversCluster(codepoints[0..count]) or registry.loaded(slot, index)) continue;
            if (self.pending.contains(slot, index)) return;
            if (self.pending.count() == max_pending or registry.fallbacks.len + self.pending.count() >= max_fallbacks) {
                self.retry_coverage = self.pending.count() != 0;
                return;
            }
            const request_id = self.service.requestFallback(registry.base, slot, index) catch |err| {
                if (err == error.ObsoleteRequest or err == error.FallbackQueueFull) self.retry_coverage = true else {
                    self.fallback_blocked = true;
                    self.failed(err);
                }
                return;
            };
            self.pending.add(request_id, slot, index);
            return;
        }
    }
};

fn decodeCluster(cluster: []const u8, codepoints: []u21) ?usize {
    var iterator = (std.unicode.Utf8View.init(cluster) catch return null).iterator();
    var count: usize = 0;
    while (iterator.nextCodepoint()) |cp| {
        if (count == codepoints.len) return null;
        codepoints[count] = cp;
        count += 1;
    }
    return if (count == 0) null else count;
}

fn present(sources: []const dvui.Font.Source, candidate: dvui.Font.Source) bool {
    for (sources) |prior| {
        if (prior.identity == candidate.identity and prior.weight == candidate.weight and
            prior.style == candidate.style and std.mem.eql(u8, prior.familyName(), candidate.familyName())) return true;
    }
    return false;
}

fn source(face: system.LoadedFace, slot: system.Slot, alias: []const u8, generation: u64) dvui.Font.Source {
    const candidate = face.candidate;
    const style = slot.style();
    var identity = std.hash.Wyhash.init(0);
    identity.update(&face.blob.identity);
    identity.update(std.mem.asBytes(&candidate.index));
    identity.update(candidate.variations);
    var rendering = std.hash.Wyhash.init(0);
    inline for (@typeInfo(system.Rendering).@"struct".field_names) |field_name| rendering.update(std.mem.asBytes(&@field(candidate.rendering, field_name)));
    return .{
        .family = dvui.Font.array(alias),
        .bytes = face.blob.bytes,
        .allocator = null,
        .identity = @max(identity.final(), 1),
        .generation = generation,
        .face_index = @intCast(candidate.index),
        .variations = candidate.variations,
        .weight = if (style == .bold or style == .bold_italic) .bold else .normal,
        .style = if (style == .italic or style == .bold_italic) .italic else .normal,
        .actual_weight = @intCast(std.math.clamp(candidate.weight, 0, std.math.maxInt(u16))),
        .actual_slant = candidate.slant,
        .embolden = candidate.rendering.embolden,
        .matrix = .{ candidate.rendering.matrix.xx, candidate.rendering.matrix.xy, candidate.rendering.matrix.yx, candidate.rendering.matrix.yy },
        .rendering_id = rendering.final(),
        .antialias = candidate.rendering.antialias,
        .hinting = candidate.rendering.hinting,
        .autohint = candidate.rendering.autohint,
        .embedded_bitmap = candidate.rendering.embedded_bitmap,
        .hint_style = candidate.rendering.hint_style,
    };
}

test "file fonts decode arbitrary complete clusters without locale probes" {
    var codepoints: [64]u21 = undefined;
    const cluster = "क्‍ष";
    const count = decodeCluster(cluster, &codepoints).?;
    try std.testing.expectEqual(@as(usize, 4), count);
    try std.testing.expectEqualSlices(u21, &.{ 0x915, 0x94d, 0x200d, 0x937 }, codepoints[0..count]);
    try std.testing.expectEqual(@as(?usize, null), decodeCluster("", &codepoints));
    try std.testing.expectEqual(@as(?usize, null), decodeCluster("\xff", &codepoints));
    try std.testing.expectEqual(@as(?usize, null), decodeCluster(cluster, codepoints[0..3]));
}

/// Private patterns and borrowed byte fixtures; no host fonts, worker, EGL or
/// native window is created. Service's queue/commit implementation is exercised.
const TestFixture = struct {
    const fc = @import("system_fonts").fc;
    const a = std.testing.allocator;

    fn candidate(index: i32, codepoints: []const u21) !system.Candidate {
        const pattern = fc.FcPatternCreate() orelse return error.OutOfMemory;
        errdefer fc.FcPatternDestroy(pattern);
        const charset = fc.FcCharSetCreate() orelse return error.OutOfMemory;
        defer fc.FcCharSetDestroy(charset);
        for (codepoints) |cp| if (fc.FcCharSetAddChar(charset, cp) == 0) return error.OutOfMemory;
        if (fc.FcPatternAddCharSet(pattern, "charset", charset) == 0) return error.OutOfMemory;
        return .{
            .path = "/fixture/unused.ttf",
            .family = "Fixture",
            .style_name = "Regular",
            .index = index,
            .weight = 80,
            .slant = 0,
            .variations = "",
            .variable = false,
            .named_instance = false,
            .color = false,
            .pattern = pattern,
            .charset = charset,
            .rendering = .{
                .antialias = true,
                .hinting = true,
                .autohint = false,
                .embedded_bitmap = true,
                .embolden = false,
                .rgba = 0,
                .hint_style = 3,
                .lcd_filter = 0,
                .dpi = 96,
                .scale = 1,
                .matrix = .{ .xx = 1, .xy = 0, .yx = 0, .yy = 1 },
            },
        };
    }

    fn snapshot(id: u64) !*system.Snapshot {
        const Budget = @typeInfo(@FieldType(system.Snapshot, "budget")).pointer.child;
        const budget = try a.create(Budget);
        budget.* = .{ .allocator = a, .options = .{}, .snapshots = .init(1) };
        const base = a.create(system.Snapshot) catch |err| {
            a.destroy(budget);
            return err;
        };
        const config = fc.FcConfigCreate() orelse {
            a.destroy(base);
            a.destroy(budget);
            return error.OutOfMemory;
        };
        base.* = .{ .allocator = a, .arena = .init(a), .budget = budget, .config = config, .request_id = id, .generation = id, .preferences = .{} };
        errdefer base.release();
        for (&base.slots, 0..) |*slot, slot_index| {
            const candidates = try base.arena.allocator().alloc(system.Candidate, 3);
            // Publish each initialized prefix so Snapshot.release owns all patterns.
            for (candidates, 0..) |*entry, index| {
                entry.* = try candidate(@intCast(index), switch (index) {
                    0 => &.{'M'},
                    1 => &.{0x915}, // Partial metadata must not satisfy the cluster.
                    else => &.{ 'M', 0x915, 0x94d, 0x937 },
                });
                slot.candidates = candidates[0 .. index + 1];
            }
            const bytes = try a.dupe(u8, "fixture bytes");
            const blob = a.create(system.Blob) catch |err| {
                a.free(bytes);
                return err;
            };
            blob.* = .{ .allocator = a, .budget = budget, .bytes = bytes, .identity = @splat(@intCast(slot_index + 1)) };
            _ = budget.refs.fetchAdd(1, .monotonic);
            _ = budget.bytes.fetchAdd(bytes.len, .monotonic);
            slot.primary = .{ .candidate = &candidates[0], .blob = blob, .alias = "fixture" };
        }
        return base;
    }

    fn service() system.Service {
        // No worker or Store operations run; only the real queue and guarded
        // commit functions touch this fixture. deinit below owns its live fields.
        return .{ .allocator = a, .io = std.testing.io, .options = .{ .max_fallback_requests = max_pending }, .store = undefined, .next_id = 1, .observed = .{ .newest_selection = 1, .pending_request = 1 } };
    }

    fn deinit(fonts: *Fonts) void {
        const svc = fonts.service;
        for (fonts.leases.items) |*lease| lease.release();
        fonts.leases.deinit(a);
        if (fonts.active) |registry| registry.release();
        if (svc.active) |base| base.release();
        if (svc.selection) |request| request.preferences.deinit(a);
        svc.requested.deinit(a);
        if (svc.completion) |completion| completion.deinit();
        for (svc.fallback_completions.items) |completion| completion.deinit();
        svc.fallback_completions.deinit(a);
        for (svc.fallbacks.items) |request| request.base.release();
        svc.fallbacks.deinit(a);
    }

    fn completeFallback(svc: *system.Service) !void {
        const pending = svc.fallbacks.orderedRemove(0);
        defer pending.base.release();
        const fallback = try a.create(system.PreparedFallback);
        errdefer a.destroy(fallback);
        const alias = try a.dupe(u8, "fixture-fallback");
        errdefer a.free(alias);
        try svc.fallback_completions.ensureUnusedCapacity(a, 1);
        fallback.* = .{
            .allocator = a,
            .request_id = pending.id,
            .generation = pending.id,
            .base = pending.base.retain(),
            .slot = pending.slot,
            .candidate_index = pending.candidate_index,
            .face = .{ .candidate = &pending.base.slots[@backingInt(pending.slot)].candidates[pending.candidate_index], .blob = pending.base.primary(pending.slot).blob.retain(), .alias = alias },
        };
        svc.fallback_completions.appendAssumeCapacity(.{ .fallback = fallback });
    }
};

test "file fonts late startup and actual cluster misses publish without waiting or duplicate requests" {
    const t = std.testing;
    var svc = TestFixture.service();
    var fonts: Fonts = .{ .allocator = t.allocator, .io = t.io, .service = &svc, .pending_selection = 1, .observed_selection = 1 };
    defer TestFixture.deinit(&fonts);
    var view: views.View = undefined; // No attached windows: never dereferenced.
    for (0..1001) |_| try t.expect(!fonts.poll(&view));
    try t.expect(fonts.busy());
    try t.expectEqualStrings("", fonts.bodyAlias());
    const base = try TestFixture.snapshot(1);
    defer base.release();
    svc.completion = .{ .prepared = base.retain() };
    try t.expect(fonts.poll(&view));
    try t.expect(!fonts.busy());
    const old = fonts.active.?.retain();
    defer old.release();
    Fonts.miss(&fonts, old.id + 1, old.aliases[0], .normal, .normal, "क्‍ष");
    Fonts.miss(&fonts, old.id, "unrelated", .normal, .normal, "क्‍ष");
    try t.expectEqual(@as(usize, 0), svc.fallbacks.items.len);
    for (0..20) |_| Fonts.miss(&fonts, old.id, old.aliases[0], .normal, .normal, "क्‍ष");
    try t.expectEqual(@as(usize, 1), svc.fallbacks.items.len);
    try t.expectEqual(@as(usize, 2), svc.fallbacks.items[0].candidate_index);
    Fonts.miss(&fonts, old.id, old.aliases[0], .bold, .normal, "क्‍ष");
    Fonts.miss(&fonts, old.id, old.aliases[1], .normal, .normal, "क्‍ष");
    Fonts.miss(&fonts, old.id, old.aliases[1], .bold, .normal, "क्‍ष");
    try t.expectEqual(@as(usize, max_pending), svc.fallbacks.items.len);
    try t.expect(fonts.retry_coverage);
    for (0..1001) |_| try t.expect(!fonts.poll(&view));
    try t.expect(fonts.busy());
    try TestFixture.completeFallback(&svc);
    try t.expect(fonts.poll(&view));
    try t.expect(fonts.active.?.id > old.id);
    try t.expect(!std.mem.eql(u8, fonts.bodyAlias(), old.aliases[0]));
    try t.expectEqual(@as(usize, 1), fonts.active.?.fallbacks.len);
    try t.expectEqualStrings("fixture bytes", old.sources[0].bytes);
    try t.expectEqualStrings("fixture bytes", fonts.active.?.fallbacks[0].face.blob.bytes);
    const queued = svc.fallbacks.items.len;
    Fonts.miss(&fonts, fonts.active.?.id, fonts.bodyAlias(), .normal, .normal, "क्‍ष");
    try t.expectEqual(queued, svc.fallbacks.items.len); // Already loaded.
}

test "file fonts failed refresh keeps usable generation and settles busy state" {
    const t = std.testing;
    var svc = TestFixture.service();
    var fonts: Fonts = .{ .allocator = t.allocator, .io = t.io, .service = &svc, .pending_selection = 1, .observed_selection = 1 };
    defer TestFixture.deinit(&fonts);
    var view: views.View = undefined;
    const base = try TestFixture.snapshot(1);
    defer base.release();
    svc.completion = .{ .prepared = base.retain() };
    try t.expect(fonts.poll(&view));
    const active = fonts.active.?;
    // An automatic refresh can finish between owner sweeps. A buffered failure
    // still counts as busy, then settles without replacing the live sources.
    svc.observed.newest_selection = 2;
    svc.observed.pending_request = null;
    svc.completion = .{ .failed = system.Failure.init(2, .automatic_refresh, error.FileNotFound) };
    try t.expect(fonts.busy());
    try t.expect(fonts.poll(&view));
    try t.expectEqual(active, fonts.active.?);
    try t.expect(fonts.status() != null);
    try t.expect(!fonts.busy());
    try t.expect(!fonts.poll(&view));
    svc.next_id = 2;
    Fonts.miss(&fonts, active.id, active.aliases[0], .normal, .normal, "क्‍ष");
    try t.expect(fonts.busy());
    const pending = svc.fallbacks.orderedRemove(0);
    svc.fallback_completions.appendAssumeCapacity(.{ .fallback_failed = .{
        .base = pending.base,
        .slot = pending.slot,
        .candidate_index = pending.candidate_index,
        .failure = system.Failure.init(pending.id, .fallback, error.InvalidFont),
    } });
    try t.expect(fonts.poll(&view));
    try t.expectEqual(active, fonts.active.?);
    try t.expect(base.slots[0].candidates[2].fallback_rejected.load(.acquire));
    try t.expect(!fonts.busy());
    Fonts.miss(&fonts, active.id, active.aliases[0], .normal, .normal, "क्‍ष");
    try t.expectEqual(@as(usize, 0), svc.fallbacks.items.len);
    try t.expect(!fonts.busy());
}

test "file fonts rejected publication does not block other fallback slots" {
    const t = std.testing;
    var svc = TestFixture.service();
    var fonts: Fonts = .{ .allocator = t.allocator, .io = t.io, .service = &svc, .pending_selection = 1, .observed_selection = 1 };
    defer TestFixture.deinit(&fonts);
    var view: views.View = undefined;
    const base = try TestFixture.snapshot(1);
    defer base.release();
    svc.completion = .{ .prepared = base.retain() };
    try t.expect(fonts.poll(&view));
    const original = fonts.active.?.retain();
    defer original.release();
    Fonts.miss(&fonts, original.id, original.aliases[0], .normal, .normal, "क्‍ष");
    const pending = svc.fallbacks.orderedRemove(0);
    defer pending.base.release();
    fonts.pending.finish(pending.id);
    // This is DVUI's publication error for an unsupported fixed-strike face.
    fonts.fallbackFailed(pending.base, pending.slot, pending.candidate_index, system.Failure.init(pending.id, .fallback, error.FontError));
    try t.expect(!fonts.fallback_blocked);
    try t.expectEqual(original, fonts.active.?);
    try t.expect(fonts.poll(&view));
    try t.expect(!fonts.busy());
    Fonts.miss(&fonts, original.id, original.aliases[0], .normal, .normal, "क्‍ष");
    try t.expectEqual(@as(usize, 0), svc.fallbacks.items.len);
    Fonts.miss(&fonts, original.id, original.aliases[0], .bold, .normal, "क्‍ष");
    try t.expectEqual(@as(usize, 1), svc.fallbacks.items.len);
    try TestFixture.completeFallback(&svc);
    try t.expect(fonts.poll(&view));
    try t.expect(fonts.active.?.id > original.id);
    try t.expectEqual(@as(usize, 1), fonts.active.?.fallbacks.len);
    try t.expect(fonts.status() == null);
    try t.expect(!fonts.busy());
}
