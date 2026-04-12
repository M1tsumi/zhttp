# Changelog

All notable changes to this project will be documented in this file.

## [0.1.0] - 2026-04-12

### Added
- HTTP/2 frame parsing and serialization (RFC 7540 Section 4)
  - DATA, HEADERS, PRIORITY, RST_STREAM, SETTINGS, PUSH_PROMISE, PING, GOAWAY, WINDOW_UPDATE, CONTINUATION frames
  - Frame header parsing with 9-byte format
  - Frame flags for each frame type
  - PRIORITY frame support with stream dependency and weight
  - PUSH_PROMISE frame support with padding and header blocks
- HPACK header compression (RFC 7541)
  - Static table implementation (RFC 7541 Appendix B)
  - Dynamic table with size management and eviction
  - Integer encoding/decoding (RFC 7541 Section 5.1)
  - Full Huffman coding support with encoder and decoder
- HTTP/2 SETTINGS frame handling
  - SETTINGS parameter validation
  - SETTINGS ACK tracking
  - Connection-level parameter management
- Stream state machine (RFC 7540 Section 5.1)
  - Stream lifecycle management
  - Flow control window tracking
  - Header and data handling
- Connection management (RFC 7540 Section 3.5)
  - Connection preface handling
  - Settings exchange
  - Stream multiplexing
  - Frame processing
- HTTP/2 client implementation
  - Connection establishment
  - Request creation
  - Stream management
- HTTP/2 server implementation
  - Connection acceptance
  - Request handling
  - Handler function support
- TLS integration
  - TlsConfig for connection configuration
  - TlsConnection for encrypted connections
  - TlsVersion support (TLS 1.2 and 1.3)
- Connection pooling
  - Pool for managing reusable connections
  - Connection acquisition and release
  - Idle connection management
- HTTP/1.1 upgrade path (RFC 7540 Section 3.2)
  - Upgrade request preparation
  - Upgrade response parsing
  - Connection upgrade to HTTP/2
- HTTP/2 error codes (RFC 7540 Section 7)
  - Error code enumeration
  - Error code string conversion
- Integration tests
  - Connection preface tests
  - Settings frame tests
  - Stream lifecycle tests
  - HPACK roundtrip tests
  - Frame header tests
  - Priority payload tests
  - Error code tests
  - Huffman coding tests
- Build system configuration
  - Zig build.zig setup
  - Library and example targets
  - Test configuration
- Documentation
  - Professional README with badges
  - Comprehensive CHANGELOG

### Technical Details
- Zero-copy focused design for request/response bodies
- Modular architecture with separate modules for frames, HPACK, streams, connections, TLS, pooling, and upgrades
- Proper error handling with Zig error sets
- Memory management with allocators
- Big-endian byte order for all HTTP/2 binary formats

### Project Structure
- `src/` - Library source code
  - `root.zig` - Main entry point and public API
  - `frame.zig` - Frame parsing and serialization
  - `hpack.zig` - HPACK header compression
  - `huffman.zig` - Huffman coding implementation
  - `settings.zig` - SETTINGS frame handling
  - `stream.zig` - Stream state machine
  - `connection.zig` - Connection management
  - `client.zig` - HTTP/2 client
  - `server.zig` - HTTP/2 server
  - `tls.zig` - TLS integration
  - `pool.zig` - Connection pooling
  - `upgrade.zig` - HTTP/1.1 upgrade path
- `examples/` - Example code
- `tests/` - Integration tests
- `build.zig` - Zig build configuration

### Dependencies
- Zig standard library
- OpenSSL for TLS support (via OpenSSL-zig binding)
