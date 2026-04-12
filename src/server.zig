// HTTP/2 Server implementation
// High-level API for handling HTTP/2 connections and requests

const std = @import("std");
const Error = @import("root.zig").Error;
const Connection = @import("connection.zig").Connection;
const Stream = @import("stream.zig").Stream;
const Frame = @import("frame.zig").Frame;
const Header = @import("hpack.zig").Header;

pub const Server = struct {
    allocator: std.mem.Allocator,
    address: std.net.Address,
    listener: ?std.net.Server,
    handler: HandlerFn,

    const HandlerFn = fn (*Request) Error!Response;

    pub fn init(allocator: std.mem.Allocator, address: std.net.Address, handler: HandlerFn) Server {
        return Server{
            .allocator = allocator,
            .address = address,
            .listener = null,
            .handler = handler,
        };
    }

    pub fn deinit(self: *Server) void {
        if (self.listener) |l| {
            l.close();
        }
    }

    pub fn start(self: *Server) Error!void {
        self.listener = try self.address.listen(.{ .reuse_address = true });
    }

    pub fn accept(self: *Server) Error!ClientConnection {
        const listener = self.listener orelse return Error.ConnectionError;
        const connection = try listener.accept();
        
        return ClientConnection{
            .server = self,
            .connection = Connection.init(self.allocator, true),
            .stream = connection.stream,
        };
    }
};

pub const ClientConnection = struct {
    server: *Server,
    connection: Connection,
    stream: std.net.Stream,

    pub fn deinit(self: *ClientConnection) void {
        self.connection.deinit();
        self.stream.close();
    }

    pub fn handle(self: *ClientConnection) Error!void {
        // Receive preface
        var preface_buf: [24]u8 = undefined;
        _ = try self.stream.readAll(&preface_buf);
        try self.connection.receivePreface(&preface_buf);
        
        // Handle settings exchange
        var frame_parser = @import("frame.zig").FrameParser.init(self.server.allocator);
        defer frame_parser.deinit();
        
        var buffer: [1024]u8 = undefined;
        const bytes_read = try self.stream.read(&buffer);
        
        frame_parser.feed(buffer[0..bytes_read]);
        
        while (try frame_parser.tryParse(self.server.allocator)) |frame| {
            if (frame == .SETTINGS) {
                try self.connection.receiveSettings(frame, 0x01);
            }
        }
        
        // Send server settings
        const settings = try self.connection.sendSettings();
        defer self.server.allocator.free(settings);
        try self.stream.writeAll(settings);
        
        // Process requests
        while (try frame_parser.tryParse(self.server.allocator)) |frame| {
            if (frame == .HEADERS) {
                const payload = frame.HEADERS;
                const decoder = @import("hpack.zig").Decoder.init(self.server.allocator, 4096);
                defer decoder.deinit();
                
                const headers = try decoder.decode(payload.header_block_fragment);
                defer {
                    for (headers.items) |h| {
                        self.server.allocator.free(h.name);
                        self.server.allocator.free(h.value);
                    }
                    headers.deinit();
                }
                
                var method: []const u8 = "";
                var path: []const u8 = "";
                for (headers.items) |h| {
                    if (std.mem.eql(u8, h.name, ":method")) method = h.value;
                    if (std.mem.eql(u8, h.name, ":path")) path = h.value;
                }
                
                var request = Request{
                    .method = method,
                    .path = path,
                    .headers = headers.items,
                    .body = &[_]u8{},
                };
                
                const response = try self.server.handler(&request);
                
                // Send response
                const response_headers = try self.connection.hpack_encoder.encode(&[_]@import("hpack.zig").Header{
                    .{ .name = ":status", .value = try std.fmt.allocPrint(self.server.allocator, "{d}", .{response.status_code}) },
                }]);
                defer self.server.allocator.free(response_headers.items);
                
                const response_frame = @import("frame.zig").Frame{
                    .HEADERS = .{
                        .pad_len = null,
                        .priority = null,
                        .header_block_fragment = response_headers.items,
                    },
                };
                
                const serialized = try @import("frame.zig").FrameSerializer.serialize(response_frame, 1, 0x04, self.server.allocator);
                defer self.server.allocator.free(serialized);
                
                try self.stream.writeAll(serialized);
            }
        }
    }
};

pub const Request = struct {
    method: []const u8,
    path: []const u8,
    headers: []const Header,
    body: []const u8,
};

pub const Response = struct {
    status_code: u16,
    headers: []const Header,
    body: []const u8,
};

test "server initialization" {
    const allocator = std.testing.allocator;
    
    const address = try std.net.Address.parseIp("127.0.0.1", 8080);
    const handler = struct {
        fn handler(req: *Request) Error!Response {
            _ = req;
            return Response{
                .status_code = 200,
                .headers = &[_]Header{},
                .body = "Hello, World!",
            };
        }
    }.handler;
    
    var server = Server.init(allocator, address, handler);
    defer server.deinit();
    
    try std.testing.expectEqual(@as(u16, 8080), server.address.getPort());
}
