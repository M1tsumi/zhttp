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
        
        // TODO: Handle settings exchange and request processing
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
