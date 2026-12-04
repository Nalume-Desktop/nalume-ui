const std = @import("std");
const bus = @import("appearance_bus");

const Receiver = struct {
    event: std.Io.Event = .unset,
    wakes: std.atomic.Value(usize) = .init(0),

    fn notify(context: *anyopaque) void {
        const self: *Receiver = @ptrCast(@alignCast(context));
        _ = self.wakes.fetchAdd(1, .monotonic);
        self.event.set(std.testing.io);
    }

    fn expectChange(self: *Receiver, subscriber: *bus.Subscriber) !void {
        try self.event.waitTimeout(std.testing.io, .{ .duration = .{ .raw = .fromSeconds(5), .clock = .awake } });
        self.event.reset();
        try std.testing.expect(subscriber.takeChanged());
        try std.testing.expect(!subscriber.takeChanged());
    }
};

fn startBroker() !std.process.Child {
    const io = std.testing.io;
    const address = std.mem.span(std.c.getenv("DBUS_SESSION_BUS_ADDRESS") orelse return error.MissingTestBus);
    if (!std.mem.startsWith(u8, address, "unix:abstract=nalume-appearance-test-")) return error.ExpectedPrivateTestBus;
    const arg = try std.testing.allocator.print("--address={s}", .{address});
    defer std.testing.allocator.free(arg);
    var child = try std.process.spawn(io, .{ .argv = &.{ "dbus-daemon", "--session", "--nofork", "--nopidfile", "--print-address=1", arg }, .stdout = .pipe });
    errdefer child.kill(io);
    var buffer: [256]u8 = undefined;
    var reader = child.stdout.?.readerStreaming(io, &buffer);
    _ = try reader.interface.takeDelimiterInclusive('\n');
    return child;
}

test "short-lived publishers wake two clients and coalesce while a change is pending" {
    const io = std.testing.io;
    var broker = try startBroker();
    defer broker.kill(io);
    try bus.publish(io);
    var first: Receiver = .{};
    const a = try bus.Subscriber.create(std.testing.allocator, io, .{ .context = &first, .notify = Receiver.notify });
    defer a.destroy();
    var second: Receiver = .{};
    const b = try bus.Subscriber.create(std.testing.allocator, io, .{ .context = &second, .notify = Receiver.notify });
    defer b.destroy();
    try first.expectChange(a);
    try second.expectChange(b);
    // Consume every signal on the first client and leave the second client pending.
    for (0..12) |_| {
        try bus.publish(io);
        try first.expectChange(a);
    }
    // Keep the second latch set even if its worker is still draining the burst.
    try second.event.waitTimeout(io, .{ .duration = .{ .raw = .fromSeconds(5), .clock = .awake } });
    try std.testing.expectEqual(2, second.wakes.load(.monotonic));
}

test "replacing the broker wakes the subscriber before another publish" {
    const io = std.testing.io;
    var broker = try startBroker();
    defer broker.kill(io);
    var receiver: Receiver = .{};
    const subscriber = try bus.Subscriber.create(std.testing.allocator, io, .{ .context = &receiver, .notify = Receiver.notify });
    defer subscriber.destroy();
    try receiver.expectChange(subscriber);
    broker.kill(io);
    broker = try startBroker();
    try receiver.expectChange(subscriber); // Catch up without receiving a signal.
    try bus.publish(io);
    try receiver.expectChange(subscriber);
}

test "shutdown interrupts registration with an unresponsive broker" {
    const io = std.testing.io;
    var broker = try startBroker();
    defer broker.kill(io);
    const linux = std.os.linux;
    try std.testing.expectEqual(linux.E.SUCCESS, linux.errno(linux.kill(broker.id.?, .STOP)));
    defer _ = linux.kill(broker.id.?, .CONT);
    var receiver: Receiver = .{};
    const subscriber = try bus.Subscriber.create(std.testing.allocator, io, .{ .context = &receiver, .notify = Receiver.notify });
    io.sleep(.fromMilliseconds(50), .awake) catch unreachable;
    const start = std.Io.Clock.awake.now(io);
    subscriber.destroy();
    try std.testing.expect(start.durationTo(std.Io.Clock.awake.now(io)).toMilliseconds() < 900);
    try std.testing.expectEqual(0, receiver.wakes.load(.monotonic));
}

test "shutdown interrupts the retry delay when the session bus is offline" {
    const io = std.testing.io;
    var receiver: Receiver = .{};
    const subscriber = try bus.Subscriber.create(std.testing.allocator, io, .{ .context = &receiver, .notify = Receiver.notify });
    io.sleep(.fromMilliseconds(50), .awake) catch unreachable;
    const start = std.Io.Clock.awake.now(io);
    subscriber.destroy();
    try std.testing.expect(start.durationTo(std.Io.Clock.awake.now(io)).toMilliseconds() < 900);
    try std.testing.expectEqual(0, receiver.wakes.load(.monotonic));
}
