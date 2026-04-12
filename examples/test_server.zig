const std = @import("std");
const zhttp = @import("zhttp");

fn handler(req: *zhttp.Request) !zhttp.Response {
    std.debug.print("Received request: {s} {s}\n", .{ 
        req.method, 
        req.path 
    });
    
    for (req.headers) |h| {
        std.debug.print("  {s}: {s}\n", .{ h.name, h.value });
    }
    
    const body = "Hello from zhttp HTTP/2 server!";
    
    return zhttp.Response{
        .status_code = 200,
        .headers = &[_]zhttp.Header{
            .{ .name = "content-type", .value = "text/plain" },
            .{ .name = "content-length", .value = body },
        },
        .body = body,
    };
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const address = try std.net.Address.parseIp("127.0.0.1", 8080);
    
    std.debug.print("Starting HTTP/2 server on 127.0.0.1:8080\n");
    
    var server = zhttp.Server.init(allocator, address, handler);
    defer server.deinit();
    
    try server.start();
    std.debug.print("Server started successfully\n");
    
    std.debug.print("Waiting for connection...\n");
    const conn = try server.accept();
    defer conn.deinit();
    
    std.debug.print("Connection accepted\n");
    try conn.handle();
    
    std.debug.print("Request handled\n");
}
