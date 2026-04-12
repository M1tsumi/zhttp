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
const TlsConfig = @import("root.zig").TlsConfig;
const TlsConnection = @import("root.zig").TlsConnection;
const connectTls = @import("root.zig").connectTls;

pub const Client = struct {
    allocator: std.mem.Allocator,
    connection: Connection,
    host: []const u8,
    port: u16,
    stream: ?std.net.Stream,
    tls_connection: ?TlsConnection,
    use_tls: bool,

    pub fn init(allocator: std.mem.Allocator, host: []const u8, port: u16) Client {
        return Client{
            .allocator = allocator,
            .connection = Connection.init(allocator, false),
            .host = host,
            .port = port,
            .stream = null,
            .tls_connection = null,
            .use_tls = false,
        };
    }

    pub fn initTls(allocator: std.mem.Allocator, host: []const u8, port: u16, config: TlsConfig) Client {
        return Client{
            .allocator = allocator,
            .connection = Connection.init(allocator, false),
            .host = host,
            .port = port,
            .stream = null,
            .tls_connection = null,
            .use_tls = true,
        };
    }

    pub fn deinit(self: *Client) void {
        if (self.tls_connection) |*tls| {
            tls.deinit();
        }
        if (self.stream) |s| {
            s.close();
        }
        self.connection.deinit();
    }

    pub fn connect(self: *Client) Error!void {
        const address = try std.net.Address.parseIp4(self.host, self.port);
        
        if (self.use_tls) {
            const tls_config = TlsConfig{
                .server_name = self.host,
                .verify = true,
                .min_version = .tls_1_2,
                .max_version = .tls_1_3,
            };
            
            self.tls_connection = try connectTls(self.allocator, address, tls_config);
            const tls_conn = &self.tls_connection.?;
            
            // Send preface
            const preface = try self.connection.sendPreface();
            defer self.allocator.free(preface);
            
            try tls_conn.writeAll(preface);
            
            // Send initial settings
            const settings = try self.connection.sendSettings();
            defer self.allocator.free(settings);
            
            try tls_conn.writeAll(settings);
        } else {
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
    }

    pub fn request(self: *Client, method: []const u8, path: []const u8, headers: []const Header, body: ?[]const u8) Error!Request {
        const stream = try self.connection.createStream();
        
        // Build headers
        var header_list = std.ArrayList(Header).init(self.allocator);
        defer header_list.deinit();
        
        const scheme = if (self.use_tls) "https" else "http";
        try header_list.append(Header{ .name = ":method", .value = method });
        try header_list.append(Header{ .name = ":path", .value = path });
        try header_list.append(Header{ .name = ":scheme", .value = scheme });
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
        
        if (self.use_tls) {
            const tls_conn = &self.tls_connection.?;
            try tls_conn.writeAll(serialized);
        } else {
            const tcp_stream = self.stream orelse return Error.ConnectionError;
            try tcp_stream.writeAll(serialized);
        }
        
        if (body) |b| {
            const data_frame = Frame{
                .DATA = .{
                    .pad_len = null,
                    .data = b,
                },
            };
            
            const data_serialized = try FrameSerializer.serialize(data_frame, stream.id, 0x01, self.allocator);
            defer self.allocator.free(data_serialized);
            
            if (self.use_tls) {
                const tls_conn = &self.tls_connection.?;
                try tls_conn.writeAll(data_serialized);
            } else {
                const tcp_stream = self.stream orelse return Error.ConnectionError;
                try tcp_stream.writeAll(data_serialized);
            }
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
        const bytes_read = if (self.client.use_tls) {
            const tls_conn = &self.client.tls_connection.?;
            try tls_conn.read(&header_buffer)
        } else {
            const tcp_stream = self.client.stream orelse return Error.ConnectionError;
            try tcp_stream.read(&header_buffer)
        };
        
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
