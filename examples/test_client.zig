const std = @import("std");
const zhttp = @import("zhttp");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Test with real HTTPS server supporting HTTP/2
    const host = "http2.golang.org";
    const port = 443;

    std.debug.print("Testing HTTP/2 client (HTTPS) with {s}:{d}\n", .{ host, port });
    std.debug.print("Note: This uses OpenSSL for TLS encryption\n");

    // Create TLS config
    const tls_config = zhttp.TlsConfig{
        .server_name = host,
        .verify = true,
        .min_version = .tls_1_2,
        .max_version = .tls_1_3,
    };

    // Create client with TLS
    var client = zhttp.Client.initTls(allocator, host, port, tls_config);
    defer client.deinit();

    // Connect
    std.debug.print("Connecting...\n");
    try client.connect();
    std.debug.print("Connected successfully\n");

    // Make a simple request
    const headers = &[_]zhttp.Header{
        .{ .name = ":method", .value = "GET" },
        .{ .name = ":path", .value = "/" },
        .{ .name = ":scheme", .value = "https" },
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
