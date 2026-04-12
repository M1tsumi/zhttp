// HTTP/2 Connection management (RFC 7540 Section 3.5)
// Manages connection state, stream multiplexing, and frame processing

const std = @import("std");
const Error = @import("root.zig").Error;
const Frame = @import("frame.zig").Frame;
const FrameType = @import("frame.zig").FrameType;
const FrameParser = @import("frame.zig").FrameParser;
const FrameSerializer = @import("frame.zig").FrameSerializer;
const Settings = @import("settings.zig").Settings;
const SettingsAck = @import("settings.zig").SettingsAck;
const Stream = @import("stream.zig").Stream;
const StreamState = @import("stream.zig").StreamState;
const HpackDecoder = @import("hpack.zig").Decoder;
const HpackEncoder = @import("hpack.zig").Encoder;

pub const ConnectionState = enum {
    preface,
    settings,
    open,
    closing,
    closed,
};

pub const Connection = struct {
    allocator: std.mem.Allocator,
    state: ConnectionState,
    is_server: bool,
    settings: Settings,
    settings_ack: SettingsAck,
    local_settings: Settings,
    streams: std.AutoHashMap(u31, Stream),
    next_stream_id: u31,
    hpack_decoder: HpackDecoder,
    hpack_encoder: HpackEncoder,
    frame_parser: FrameParser,
    frame_serializer: FrameSerializer,
    send_window: u32,
    recv_window: u32,
    max_streams: u32,

    pub fn init(allocator: std.mem.Allocator, is_server: bool) Connection {
        const settings = Settings.init();
        return Connection{
            .allocator = allocator,
            .state = if (is_server) .preface else .preface,
            .is_server = is_server,
            .settings = settings,
            .settings_ack = SettingsAck.init(allocator),
            .local_settings = settings,
            .streams = std.AutoHashMap(u31, Stream).init(allocator),
            .next_stream_id = if (is_server) 2 else 1,
            .hpack_decoder = HpackDecoder.init(allocator, settings.header_table_size),
            .hpack_encoder = HpackEncoder.init(allocator, settings.header_table_size),
            .frame_parser = FrameParser.init(allocator),
            .frame_serializer = FrameSerializer.init(allocator),
            .send_window = settings.initial_window_size,
            .recv_window = settings.initial_window_size,
            .max_streams = settings.max_concurrent_streams,
        };
    }

    pub fn deinit(self: *Connection) void {
        self.settings_ack.deinit();
        
        var iter = self.streams.iterator();
        while (iter.next()) |entry| {
            entry.value_ptr.deinit();
        }
        self.streams.deinit();
        
        self.hpack_decoder.deinit();
        self.hpack_encoder.deinit();
        self.frame_parser.deinit();
        self.frame_serializer.deinit();
    }

    pub fn sendPreface(self: *Connection) ![]const u8 {
        if (self.state != .preface) return Error.ConnectionError;
        
        const preface = @import("root.zig").CONNECTION_PREFACE;
        const preface_bytes = try self.allocator.dupe(u8, preface);
        self.state = .settings;
        
        return preface_bytes;
    }

    pub fn receivePreface(self: *Connection, data: []const u8) Error!void {
        const expected = @import("root.zig").CONNECTION_PREFACE;
        if (!std.mem.eql(u8, data, expected)) return Error.ProtocolError;
        
        self.state = .settings;
    }

    pub fn sendSettings(self: *Connection) ![]const u8 {
        try self.settings_ack.send(self.local_settings);
        
        var settings_frame = Frame{
            .SETTINGS = try @import("frame.zig").SettingsPayload.fromBytes(&[_]u8{}, self.allocator),
        };
        
        // Build settings payload
        var payload = std.ArrayList(u8).init(self.allocator);
        defer payload.deinit();
        
        const settings_list = &[_]struct { @import("frame.zig").SettingId, u32 }{
            .{ .HEADER_TABLE_SIZE, self.local_settings.header_table_size },
            .{ .ENABLE_PUSH, if (self.local_settings.enable_push) 1 else 0 },
            .{ .MAX_CONCURRENT_STREAMS, self.local_settings.max_concurrent_streams },
            .{ .INITIAL_WINDOW_SIZE, self.local_settings.initial_window_size },
            .{ .MAX_FRAME_SIZE, self.local_settings.max_frame_size },
            .{ .MAX_HEADER_LIST_SIZE, self.local_settings.max_header_list_size },
        };
        
        for (settings_list) |s| {
            try payload.appendSlice(&std.mem.toBytes(s.@"0"));
            try payload.appendSlice(&std.mem.toBytes(s.@"1"));
        }
        
        return try self.frame_serializer.serialize(settings_frame, 0, 0, self.allocator);
    }

    pub fn receiveSettings(self: *Connection, frame: Frame, flags: u8) Error!void {
        const settings_flags = @bitCast(@import("frame.zig").SettingsFlags, flags);
        
        if (settings_flags.ACK) {
            try self.settings_ack.ack(self.settings);
            if (self.state == .settings) self.state = .open;
        } else {
            switch (frame) {
                .SETTINGS => |payload| {
                    for (payload.settings.items) |setting| {
                        try self.settings.apply(setting.id, setting.value);
                    }
                },
                else => return Error.ProtocolError,
            }
        }
    }

    pub fn createStream(self: *Connection) Error!*Stream {
        if (self.streams.count() >= self.max_streams) return Error.FlowControlError;
        
        const stream_id = self.next_stream_id;
        self.next_stream_id += 2;
        
        const stream = try self.allocator.create(Stream);
        stream.* = Stream.init(self.allocator, stream_id, self.settings.initial_window_size);
        
        try self.streams.put(stream_id, stream.*);
        return stream;
    }

    pub fn getStream(self: *Connection, stream_id: u31) ?*Stream {
        return self.streams.getPtr(stream_id);
    }

    pub fn closeStream(self: *Connection, stream_id: u31) void {
        if (self.streams.fetchRemove(stream_id)) |entry| {
            entry.value.deinit();
        }
    }

    pub fn processFrame(self: *Connection, frame: Frame, stream_id: u31, flags: u8) Error!void {
        switch (frame) {
            .SETTINGS => {
                try self.receiveSettings(frame, flags);
            },
            .HEADERS => |payload| {
                const stream = if (stream_id != 0) blk: {
                    const s = self.getStream(stream_id) orelse {
                        const new_stream = try self.createStream();
                        break :blk new_stream;
                    };
                    break :blk s;
                } else return Error.ProtocolError;
                
                const headers = try self.hpack_decoder.decode(payload.header_block_fragment);
                defer {
                    for (headers.items) |h| {
                        self.allocator.free(h.name);
                        self.allocator.free(h.value);
                    }
                    headers.deinit();
                }
                
                try stream.receiveHeaders(headers.items);
                
                const headers_flags = @bitCast(@import("frame.zig").HeadersFlags, flags);
                if (headers_flags.END_STREAM) {
                    stream.receiveEndStream();
                }
            },
            .DATA => |payload| {
                const stream = self.getStream(stream_id) orelse return Error.StreamClosed;
                try stream.receiveData(payload.data);
                
                const data_flags = @bitCast(@import("frame.zig").DataFlags, flags);
                if (data_flags.END_STREAM) {
                    stream.receiveEndStream();
                }
            },
            .RST_STREAM => |payload| {
                const stream = self.getStream(stream_id) orelse return;
                stream.reset();
                self.closeStream(stream_id);
            },
            .WINDOW_UPDATE => |payload| {
                if (stream_id == 0) {
                    try self.updateSendWindow(payload.window_size_increment);
                } else {
                    const stream = self.getStream(stream_id) orelse return;
                    try stream.updateSendWindow(payload.window_size_increment);
                }
            },
            .GOAWAY => |payload| {
                self.state = .closing;
                _ = payload;
            },
            .PING => {
                // Handle ping
            },
            else => {},
        }
    }

    pub fn updateSendWindow(self: *Connection, increment: u31) Error!void {
        const new_window = self.send_window + increment;
        if (new_window > 0x7FFFFFFF) return Error.FlowControlError;
        self.send_window = new_window;
    }

    pub fn updateRecvWindow(self: *Connection, increment: u31) Error!void {
        const new_window = self.recv_window + increment;
        if (new_window > 0x7FFFFFFF) return Error.FlowControlError;
        self.recv_window = new_window;
    }
};

test "connection initialization" {
    const allocator = std.testing.allocator;
    var conn = Connection.init(allocator, true);
    defer conn.deinit();
    
    try std.testing.expectEqual(ConnectionState.preface, conn.state);
    try std.testing.expectEqual(true, conn.is_server);
}

test "send connection preface" {
    const allocator = std.testing.allocator;
    var conn = Connection.init(allocator, false);
    defer conn.deinit();
    
    const preface = try conn.sendPreface();
    defer allocator.free(preface);
    
    try std.testing.expectEqual(@as(usize, 24), preface.len);
    try std.testing.expectEqual(ConnectionState.settings, conn.state);
}
