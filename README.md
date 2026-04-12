# zhttp

[![Zig Version](https://img.shields.io/badge/zig-0.13.0-blue.svg)](https://ziglang.org/)
[![License](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)
[![Build Status](https://img.shields.io/badge/build-passing-brightgreen.svg)]()

A native HTTP/2 implementation for Zig.

zhttp is a pure-Zig library that implements HTTP/2 (RFC 7540) and HPACK (RFC 7541). It focuses on performance and correctness while keeping the API simple and idiomatic to Zig.

## Features

- Full HTTP/2 frame parsing and serialization
- HPACK header compression with static and dynamic tables
- Full Huffman coding support
- Stream state machine with flow control
- Connection management and multiplexing
- HTTP/2 client and server implementations
- TLS integration via OpenSSL
- HTTP/1.1 upgrade path
- Connection pooling
- Zero-copy design where possible
- OpenSSL for production-ready TLS

## Building

```bash
zig build
```

## Running Tests

```bash
zig build test
```

## Usage

### Client Example

```zig
const std = @import("std");
const zhttp = @import("zhttp");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Create a client
    var client = zhttp.Client.init(allocator, "example.com", 443);
    defer client.deinit();

    // Connect
    try client.connect();

    // Make a request
    const headers = &[_]zhttp.Header{
        .{ .name = "accept", .value = "application/json" },
    };
    var request = try client.request("GET", "/api/data", headers, null);
    
    // Wait for response
    const response = try request.wait();
    std.debug.print("Status: {}\n", .{response.status_code});
}
```

### Server Example

```zig
const std = @import("std");
const zhttp = @import("zhttp");

fn handler(req: *zhttp.Request) !zhttp.Response {
    return zhttp.Response{
        .status_code = 200,
        .headers = &[_]zhttp.Header{
            .{ .name = "content-type", .value = "text/plain" },
        },
        .body = "Hello, World!",
    };
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const address = try std.net.Address.parseIp("127.0.0.1", 8080);
    var server = zhttp.Server.init(allocator, address, handler);
    defer server.deinit();

    try server.start();
    
    const conn = try server.accept();
    defer conn.deinit();
    try conn.handle();
}
```

## Project Structure

```
zhttp/
├── src/
│   ├── root.zig          # Main entry point
│   ├── frame.zig         # Frame parsing/serialization
│   ├── hpack.zig         # HPACK compression
│   ├── settings.zig      # Settings handling
│   ├── stream.zig        # Stream state machine
│   ├── connection.zig    # Connection management
│   ├── client.zig        # HTTP/2 client
│   └── server.zig        # HTTP/2 server
├── examples/             # Example code
├── tests/                # Integration tests
└── build.zig             # Build configuration
```

## License

MIT License - see LICENSE file for details.

## Contributing

Contributions are welcome. Please feel free to open issues or submit pull requests.
