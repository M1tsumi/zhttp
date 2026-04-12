// HTTP/2 Stream state machine (RFC 7540 Section 5.1)
// Manages individual stream lifecycle and state transitions

const std = @import("std");
const Error = @import("root.zig").Error;

pub const StreamState = enum {
    idle,
    open,
    half_closed_local,
    half_closed_remote,
    closed,
};

pub const Stream = struct {
    id: u31,
    state: StreamState,
    send_window: u32,
    recv_window: u32,
    headers: std.ArrayList(@import("hpack.zig").Header),
    data: std.ArrayList(u8),

    pub fn init(allocator: std.mem.Allocator, id: u31, initial_window: u32) Stream {
        return Stream{
            .id = id,
            .state = .idle,
            .send_window = initial_window,
            .recv_window = initial_window,
            .headers = std.ArrayList(@import("hpack.zig").Header).init(allocator),
            .data = std.ArrayList(u8).init(allocator),
        };
    }

    pub fn deinit(self: *Stream) void {
        self.headers.deinit();
        self.data.deinit();
    }

    pub fn sendHeaders(self: *Stream, headers: []const @import("hpack.zig").Header) Error!void {
        if (self.state == .closed) return Error.StreamClosed;
        try self.headers.appendSlice(headers);
        if (self.state == .idle) self.state = .open;
    }

    pub fn sendData(self: *Stream, data: []const u8) Error!void {
        if (self.state == .closed or self.state == .half_closed_local) return Error.StreamClosed;
        if (self.send_window < data.len) return Error.FlowControlError;
        
        try self.data.appendSlice(data);
        self.send_window -= @intCast(data.len);
    }

    pub fn endStream(self: *Stream) void {
        switch (self.state) {
            .open => self.state = .half_closed_local,
            .half_closed_remote => self.state = .closed,
            else => {},
        }
    }

    pub fn receiveHeaders(self: *Stream, headers: []const @import("hpack.zig").Header) Error!void {
        if (self.state == .closed) return Error.StreamClosed;
        try self.headers.appendSlice(headers);
        if (self.state == .idle) self.state = .open;
    }

    pub fn receiveData(self: *Stream, data: []const u8) Error!void {
        if (self.state == .closed or self.state == .half_closed_remote) return Error.StreamClosed;
        if (self.recv_window < data.len) return Error.FlowControlError;
        
        try self.data.appendSlice(data);
        self.recv_window -= @intCast(data.len);
    }

    pub fn receiveEndStream(self: *Stream) void {
        switch (self.state) {
            .open => self.state = .half_closed_remote,
            .half_closed_local => self.state = .closed,
            else => {},
        }
    }

    pub fn reset(self: *Stream) void {
        self.state = .closed;
    }

    pub fn updateSendWindow(self: *Stream, increment: u31) Error!void {
        const new_window = self.send_window + increment;
        if (new_window > 0x7FFFFFFF) return Error.FlowControlError;
        self.send_window = new_window;
    }

    pub fn updateRecvWindow(self: *Stream, increment: u31) Error!void {
        const new_window = self.recv_window + increment;
        if (new_window > 0x7FFFFFFF) return Error.FlowControlError;
        self.recv_window = new_window;
    }
};

test "stream state transitions" {
    const allocator = std.testing.allocator;
    var stream = Stream.init(allocator, 1, 65535);
    defer stream.deinit();

    try std.testing.expectEqual(StreamState.idle, stream.state);

    const header = @import("hpack.zig").Header{ .name = ":method", .value = "GET" };
    try stream.sendHeaders(&[_]@import("hpack.zig").Header{header});
    try std.testing.expectEqual(StreamState.open, stream.state);

    stream.endStream();
    try std.testing.expectEqual(StreamState.half_closed_local, stream.state);
}
