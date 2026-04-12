# zhttp

A native HTTP/2 implementation for Zig.

zhttp is a pure-Zig library that implements HTTP/2 (RFC 7540) and HPACK (RFC 7541). It focuses on performance and correctness while keeping the API simple and idiomatic to Zig.

## Features

- Full HTTP/2 frame parsing and serialization
- HPACK header compression with static and dynamic tables
- Stream state machine with flow control
- Connection management and multiplexing
- HTTP/2 client and server implementations
- Zero-copy design where possible
- No external dependencies (Zig stdlib only)

## Status

This is an initial release (v0.1.0). The core HTTP/2 functionality is implemented, but some features are still in progress:

- ✅ Frame parsing/serialization
- ✅ HPACK compression
- ✅ Stream management
- ✅ Connection handling
- ✅ Basic client/server APIs
- ⏳ Full Huffman coding (simplified for now)
- ⏳ TLS integration
- ⏳ HTTP/1.1 upgrade path
- ⏳ Connection pooling

## Building

```bash
zig build
```

## Running Tests

```bash
zig build test
```

## Example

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

See LICENSE file for details.

## Contributing

Contributions are welcome. Please feel free to open issues or submit pull requests.
