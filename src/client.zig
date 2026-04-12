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
    stream: ?std.net.Stream,

    pub fn init(allocator: std.mem.Allocator, host: []const u8, port: u16) Client {
        return Client{
            .allocator = allocator,
            .connection = Connection.init(allocator, false),
            .host = host,
            .port = port,
            .stream = null,
        };
    }

    pub fn deinit(self: *Client) void {
        if (self.stream) |s| {
            s.close();
        }
        self.connection.deinit();
    }

    pub fn connect(self: *Client) Error!void {
        const address = try std.net.Address.parseIp4(self.host, self.port);
        const tcp_stream = try std.net.tcpConnectToAddress(address);
        self.stream = tcp_stream;
        
        // Send preface
        const preface = try self.connection.sendPreface();
        defer self.allocator.free(preface);
        
        try tcp_stream.writeAll(preface);
        
        // Send initial settings
        const settings = try self.connection.sendSettings();
        defer self.allocator.free(settings);
        
        try tcp_stream.writeAll(settings);
    }

    pub fn request(self: *Client, method: []const u8, path: []const u8, headers: []const Header, body: ?[]const u8) Error!Request {
        const tcp_stream = self.stream orelse return Error.ConnectionError;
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
        
        // Encode headers with HPACK
        var encoder = HpackEncoder.init(self.allocator, 4096);
        defer encoder.deinit();
        const encoded_headers = try encoder.encode(header_list.items);
        defer {
            for (encoded_headers.items) |h| {
                self.allocator.free(h.name);
                self.allocator.free(h.value);
            }
            encoded_headers.deinit();
        }
        
        // Serialize HEADERS frame
        const headers_frame = Frame{
            .HEADERS = .{
                .pad_len = null,
                .priority = null,
                .header_block_fragment = encoded_headers.items,
            },
        };
        
        const serialized = try FrameSerializer.serialize(headers_frame, stream.id, 0x05, self.allocator);
        defer self.allocator.free(serialized);
        
        try tcp_stream.writeAll(serialized);
        
        if (body) |b| {
            const data_frame = Frame{
                .DATA = .{
                    .pad_len = null,
                    .data = b,
                },
            };
            
            const data_serialized = try FrameSerializer.serialize(data_frame, stream.id, 0x01, self.allocator);
            defer self.allocator.free(data_serialized);
            
            try tcp_stream.writeAll(data_serialized);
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
        const tcp_stream = self.client.stream orelse return Error.ConnectionError;
        
        var frame_parser = FrameParser.init(self.client.allocator);
        defer frame_parser.deinit();
        
        var response_headers = std.ArrayList(Header).init(self.client.allocator);
        defer {
            for (response_headers.items) |h| {
                self.client.allocator.free(h.name);
                self.client.allocator.free(h.value);
            }
            response_headers.deinit();
        }
        
        var response_body = std.ArrayList(u8).init(self.client.allocator);
        defer response_body.deinit();
        
        var header_buffer: [1024]u8 = undefined;
        const bytes_read = try tcp_stream.read(&header_buffer);
        
        frame_parser.feed(header_buffer[0..bytes_read]);
        
        while (try frame_parser.tryParse(self.client.allocator)) |frame| {
            if (frame == .HEADERS) {
                const payload = frame.HEADERS;
                const decoder = HpackDecoder.init(self.client.allocator, 4096);
                defer decoder.deinit();
                
                const headers = try decoder.decode(payload.header_block_fragment);
                defer {
                    for (headers.items) |h| {
                        self.client.allocator.free(h.name);
                        self.client.allocator.free(h.value);
                    }
                    headers.deinit();
                }
                
                for (headers.items) |h| {
                    const name_copy = try self.client.allocator.dupe(u8, h.name);
                    const value_copy = try self.client.allocator.dupe(u8, h.value);
                    try response_headers.append(Header{ .name = name_copy, .value = value_copy });
                }
            } else if (frame == .DATA) {
                const payload = frame.DATA;
                try response_body.appendSlice(payload.data);
            }
        }
        
        var status_code: u16 = 200;
        for (response_headers.items) |h| {
            if (std.mem.eql(u8, h.name, ":status")) {
                status_code = try std.fmt.parseInt(u16, h.value, 10);
                break;
            }
        }
        
        return Response{
            .status_code = status_code,
            .headers = try response_headers.toOwnedSlice(),
            .body = try response_body.toOwnedSlice(),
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
