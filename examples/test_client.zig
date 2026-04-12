const std = @import("std");
const zhttp = @import("zhttp");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test with HTTP/2 cleartext (h2c) - using upgrade mechanism
    const host = "localhost";
    const port = 8080;

    std.debug.print("Testing HTTP/2 client with {s}:{d}\n", .{ host, port });
    std.debug.print("Note: This requires an HTTP/2 server running on the specified port\n");
    std.debug.print("You can test with: python -m http.server --bind 127.0.0.1 8080\n");

    // Create client
    var client = zhttp.Client.init(allocator, host, port);
    defer client.deinit();

    // Connect
    std.debug.print("Connecting...\n");
    try client.connect();
    std.debug.print("Connected successfully\n");

    // Make a simple request
    const headers = &[_]zhttp.Header{
        .{ .name = ":method", .value = "GET" },
        .{ .name = ":path", .value = "/" },
        .{ .name = ":scheme", .value = "http" },
        .{ .name = ":authority", .value = host },
    };

    std.debug.print("Sending request...\n");
    var request = try client.request("GET", "/", headers, null);
    defer request.deinit();

    std.debug.print("Request sent\n");

    // Wait for response
    const response = try request.wait();
    std.debug.print("Response received\n");
    std.debug.print("Status: {d}\n", .{response.status_code});
    std.debug.print("Headers: {d}\n", .{response.headers.len});
    std.debug.print("Body length: {d}\n", .{response.body.len});

    if (response.body.len > 0) {
        std.debug.print("Body: {s}\n", .{response.body});
    }

    std.debug.print("\nTest completed successfully!\n");
}
