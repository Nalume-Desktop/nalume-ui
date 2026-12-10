//! Session-wide invalidation of the shared on-disk appearance. Every writer
//! may broadcast after commit. No service name or long-lived publisher is needed.
const std = @import("std");
const dbus = @import("libdbus");

pub const path = "/org/nalume/Settings1";
pub const interface = "org.nalume.Settings1";
pub const member = "AppearanceChanged";

/// Uses a private connection and flushes before closing so short-lived writers
/// can exit immediately. Call after a successful commit, off the UI thread.
pub fn publish(io: std.Io) !void {
    try dbus.Connection.initThreads();
    var detail = try dbus.Error.init();
    defer detail.deinit();
    var conn = try dbus.Connection.connect(io, .session, &detail);
    defer conn.deinit();
    var message = try dbus.Message.signal(path, interface, member);
    defer message.deinit();
    _ = try conn.send(&message);
    dbus.c.dbus_connection_flush(conn.raw());
    if (!conn.isConnected()) return error.Disconnected;
}

pub const Wake = struct {
    context: *anyopaque,
    /// Runs on the listener task. Only wake the event loop here.
    notify: *const fn (*anyopaque) void,
};

pub const Subscriber = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    wake: Wake,
    address: ?[:0]u8,
    changed: std.atomic.Value(bool) = .init(false),
    stop_pipe: [2]std.c.fd_t,
    task: std.Io.Future(void) = undefined,

    pub fn create(gpa: std.mem.Allocator, io: std.Io, wake: Wake) !*Subscriber {
        try dbus.Connection.initThreads();
        const address: ?[:0]u8 = sessionAddress(gpa) catch |err| switch (err) {
            error.MissingSessionBus => null,
            else => return err,
        };
        errdefer if (address) |value| gpa.free(value);
        var pipe: [2]std.c.fd_t = undefined;
        if (std.c.pipe2(&pipe, .{ .CLOEXEC = true }) != 0) return error.OpenStopPipe;
        errdefer _ = std.c.close(pipe[0]);
        errdefer _ = std.c.close(pipe[1]);
        const self = try gpa.create(Subscriber);
        errdefer gpa.destroy(self);
        self.* = .{ .gpa = gpa, .io = io, .wake = wake, .address = address, .stop_pipe = pipe };
        self.task = try io.concurrent(listen, .{self});
        return self;
    }

    /// Interrupt either the bus wait or the retry delay and join before freeing Wake.
    pub fn destroy(self: *Subscriber) void {
        _ = std.c.close(self.stop_pipe[1]);
        self.task.cancel(self.io);
        _ = std.c.close(self.stop_pipe[0]);
        if (self.address) |value| self.gpa.free(value);
        self.gpa.destroy(self);
    }

    /// Consume on the UI thread before reloading the shared file and redrawing.
    pub fn takeChanged(self: *Subscriber) bool {
        return self.changed.swap(false, .acq_rel);
    }

    fn invalidate(self: *Subscriber) void {
        if (!self.changed.swap(true, .acq_rel)) self.wake.notify(self.wake.context);
    }

    fn listen(self: *Subscriber) void {
        while (true) {
            self.listenOnce() catch |err| switch (err) {
                error.Canceled => return,
                error.MissingSessionBus => {
                    std.log.warn("appearance bus unavailable: {s}", .{@errorName(err)});
                    return;
                },
                else => std.log.warn("appearance bus listener error, retrying: {s}", .{@errorName(err)}),
            };
            self.io.sleep(.fromSeconds(1), .awake) catch return;
        }
    }

    fn listenOnce(self: *Subscriber) !void {
        // Register explicitly: Connection.connect performs a synchronous Hello and
        // could otherwise hold up shutdown when a local broker stops responding.
        const address = self.address orelse return error.MissingSessionBus;
        var detail = try dbus.Error.init();
        defer detail.deinit();
        var conn = try dbus.Connection.open(self.io, address, false, &detail);
        defer conn.deinit();
        try self.busRequest(&conn, "Hello", null);
        const match: dbus.SignalMatch = .{ .path = path, .interface = interface, .member = member };
        const rule = try match.ruleAlloc(self.gpa);
        defer self.gpa.free(rule);
        try self.busRequest(&conn, "AddMatch", rule);
        self.invalidate(); // Subscription acknowledged. Catch up after every (re)connect.

        var bus_fd: c_int = undefined;
        if (dbus.c.dbus_connection_get_unix_fd(conn.raw(), &bus_fd) == 0) return error.MissingBusFd;
        var fds = [_]std.c.pollfd{
            .{ .fd = bus_fd, .events = std.c.POLL.IN, .revents = 0 },
            .{ .fd = self.stop_pipe[0], .events = std.c.POLL.IN, .revents = 0 },
        };
        while (conn.isConnected()) {
            // Registration can already have buffered signals. Drain them before sleeping.
            while (pop(&conn)) |owned| {
                var message = owned;
                defer message.deinit();
                try self.io.checkCancel();
                if (match.matches(&message, null) and message.signature().bytes.len == 0) self.invalidate();
            }
            switch (std.c.errno(std.c.poll(&fds, fds.len, -1))) {
                .SUCCESS => {},
                .INTR => continue,
                else => return error.BusPoll,
            }
            if (fds[1].revents != 0) return error.Canceled;
            if (dbus.c.dbus_connection_read_write(conn.raw(), 0) == 0) return error.Disconnected;
        }
    }

    fn busRequest(self: *Subscriber, conn: *dbus.Connection, method: [:0]const u8, argument: ?[:0]const u8) !void {
        var request = try dbus.Message.methodCall(.{
            .destination = "org.freedesktop.DBus",
            .path = "/org/freedesktop/DBus",
            .interface = "org.freedesktop.DBus",
            .member = method,
        });
        defer request.deinit();
        if (argument) |text| {
            var body = request.writer();
            try body.write(dbus.String{ .bytes = text });
            try body.finish();
        }
        const serial = try conn.send(&request);
        const start = std.Io.Clock.awake.now(self.io);
        while (start.durationTo(std.Io.Clock.awake.now(self.io)).toMilliseconds() < 3000) {
            try self.io.checkCancel();
            // During authentication libdbus controls both read and write readiness.
            // Bound this wait only during setup. The subscribed connection waits indefinitely.
            if (dbus.c.dbus_connection_read_write(conn.raw(), 50) == 0) return error.Disconnected;
            while (pop(conn)) |owned| {
                var reply = owned;
                defer reply.deinit();
                try self.io.checkCancel();
                if (reply.replySerial() != serial) continue;
                if (reply.kind() != .method_return) return error.BusRequestRejected;
                return;
            }
        }
        return error.BusRequestTimeout;
    }
};

fn pop(conn: *dbus.Connection) ?dbus.Message {
    return dbus.Message.adopt(dbus.c.dbus_connection_pop_message(conn.raw()) orelse return null);
}

fn sessionAddress(gpa: std.mem.Allocator) ![:0]u8 {
    if (std.c.getenv("DBUS_SESSION_BUS_ADDRESS")) |value| {
        if (value[0] != 0) return gpa.dupeSentinel(u8, std.mem.span(value), 0);
    }
    const runtime = std.c.getenv("XDG_RUNTIME_DIR") orelse return error.MissingSessionBus;
    if (runtime[0] == 0) return error.MissingSessionBus;
    const escaped = dbus.c.dbus_address_escape_value(runtime) orelse return error.OutOfMemory;
    defer dbus.c.dbus_free(escaped);
    return gpa.printSentinel("unix:path={s}/bus", .{std.mem.span(escaped)}, 0);
}
