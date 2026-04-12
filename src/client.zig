// HTTP/2 Client implementation
// High-level API for making HTTP/2 requests

const std = @import("std");
const Error = @import("root.zig").Error;
const Connection = @import("connection.zig").Connection;
const Stream = @import("stream.zig").Stream;
const Frame = @import("frame.zig").Frame;
const FrameSerializer = @import("frame.zig").FrameSerializer;
const HpackEncoder = @import("hpack.zig").Encoder;
const Header = @import("hpack.zig").Header;

pub const Client = struct {
    allocator: std.mem.Allocator,
    connection: Connection,
    host: []const u8,
    port: u16,

    pub fn init(allocator: std.mem.Allocator, host: []const u8, port: u16) Client {
        return Client{
            .allocator = allocator,
            .connection = Connection.init(allocator, false),
            .host = host,
            .port = port,
        };
    }

    pub fn deinit(self: *Client) void {
        self.connection.deinit();
    }

    pub fn connect(self: *Client) Error!void {
        // Send preface
        const preface = try self.connection.sendPreface();
        defer self.allocator.free(preface);
        
        // TODO: Actually send preface over network
        _ = preface;
        
        // Send initial settings
        const settings = try self.connection.sendSettings();
        defer self.allocator.free(settings);
        
        // TODO: Actually send settings over network
        _ = settings;
    }

    pub fn request(self: *Client, method: []const u8, path: []const u8, headers: []const Header, body: ?[]const u8) Error!Request {
        const stream = try self.connection.createStream();
        
        // Build headers
        var header_list = std.ArrayList(Header).init(self.allocator);
        defer header_list.deinit();
        
        try header_list.append(Header{ .name = ":method", .value = method });
        try header_list.append(Header{ .name = ":path", .value = path });
        try header_list.append(Header{ .name = ":scheme", .value = "https" });
        try header_list.append(Header{ .name = ":authority", .value = self.host });
        
        for (headers) |h| {
            try header_list.append(h);
        }
        
        try stream.sendHeaders(header_list.items);
        
        if (body) |b| {
            try stream.sendData(b);
        }
        
        return Request{
            .client = self,
            .stream = stream,
        };
    }
};

pub const Request = struct {
    client: *Client,
    stream: *Stream,

    pub fn wait(self: *Request) Error!Response {
        // TODO: Wait for response
        return Response{
            .status_code = 200,
            .headers = &[_]Header{},
            .body = &[_]u8{},
        };
    }
};

pub const Response = struct {
    status_code: u16,
    headers: []const Header,
    body: []const u8,
};

test "client initialization" {
    const allocator = std.testing.allocator;
    var client = Client.init(allocator, "example.com", 443);
    defer client.deinit();
    
    try std.testing.expectEqualStrings("example.com", client.host);
    try std.testing.expectEqual(@as(u16, 443), client.port);
}
