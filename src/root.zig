//! zhttp - Native Async HTTP/2 Library for Zig
//! 
//! A high-performance, zero-copy-first HTTP/2 client + server library.
//! Implements RFC 7540 (HTTP/2) and RFC 7541 (HPACK).
//!
//! Architecture:
//! - Frame parsing/serialization (low-level)
//! - HPACK header compression
//! - Connection and stream management
//! - Flow control
//! - High-level client/server APIs

const std = @import("std");

// ============================================================================
// Public API
// ============================================================================

pub const Frame = @import("frame.zig").Frame;
pub const FrameType = @import("frame.zig").FrameType;
pub const FrameParser = @import("frame.zig").FrameParser;
pub const FrameSerializer = @import("frame.zig").FrameSerializer;

pub const Hpack = @import("hpack.zig");
pub const HpackDecoder = Hpack.Decoder;
pub const HpackEncoder = Hpack.Encoder;

pub const Connection = @import("connection.zig").Connection;
pub const Stream = @import("stream.zig").Stream;
pub const Settings = @import("settings.zig").Settings;

pub const Client = @import("client.zig").Client;
pub const Server = @import("server.zig").Server;

pub const TlsConfig = @import("tls.zig").TlsConfig;
pub const TlsConnection = @import("tls.zig").TlsConnection;
pub const TlsVersion = @import("tls.zig").TlsVersion;

pub const Pool = @import("pool.zig").Pool;
pub const PoolConfig = @import("pool.zig").PoolConfig;

pub const UpgradeRequest = @import("upgrade.zig").UpgradeRequest;
pub const UpgradeResponse = @import("upgrade.zig").UpgradeResponse;
pub const prepareUpgradeRequest = @import("upgrade.zig").prepareUpgradeRequest;
pub const parseUpgradeResponse = @import("upgrade.zig").parseUpgradeResponse;
pub const upgradeConnection = @import("upgrade.zig").upgradeConnection;

// ============================================================================
// Error Types
// ============================================================================

pub const Error = error{
    /// Invalid HTTP/2 frame format
    InvalidFrameFormat,
    /// Invalid frame size (exceeds max allowed)
    InvalidFrameSize,
    /// Unsupported frame type
    UnsupportedFrameType,
    /// Protocol error (RFC 7540 Section 5.4.1)
    ProtocolError,
    /// Internal error
    InternalError,
    /// Flow control error
    FlowControlError,
    /// Settings timeout
    SettingsTimeout,
    /// Stream closed
    StreamClosed,
    /// Invalid stream identifier
    InvalidStreamId,
    /// HPACK decoding error
    HpackDecodingError,
    /// HPACK encoding error
    HpackEncodingError,
    /// Insufficient buffer space
    InsufficientBuffer,
    /// Connection error
    ConnectionError,
};

// HTTP/2 Error Codes (RFC 7540 Section 7)
pub const ErrorCode = enum(u32) {
    NO_ERROR = 0x0,
    PROTOCOL_ERROR = 0x1,
    INTERNAL_ERROR = 0x2,
    FLOW_CONTROL_ERROR = 0x3,
    SETTINGS_TIMEOUT = 0x4,
    STREAM_CLOSED = 0x5,
    FRAME_SIZE_ERROR = 0x6,
    REFUSED_STREAM = 0x7,
    CANCEL = 0x8,
    COMPRESSION_ERROR = 0x9,
    CONNECT_ERROR = 0xa,
    ENHANCE_YOUR_CALM = 0xb,
    INADEQUATE_SECURITY = 0xc,
    HTTP_1_1_REQUIRED = 0xd,
};

pub fn errorCodeToString(code: ErrorCode) []const u8 {
    return switch (code) {
        .NO_ERROR => "NO_ERROR",
        .PROTOCOL_ERROR => "PROTOCOL_ERROR",
        .INTERNAL_ERROR => "INTERNAL_ERROR",
        .FLOW_CONTROL_ERROR => "FLOW_CONTROL_ERROR",
        .SETTINGS_TIMEOUT => "SETTINGS_TIMEOUT",
        .STREAM_CLOSED => "STREAM_CLOSED",
        .FRAME_SIZE_ERROR => "FRAME_SIZE_ERROR",
        .REFUSED_STREAM => "REFUSED_STREAM",
        .CANCEL => "CANCEL",
        .COMPRESSION_ERROR => "COMPRESSION_ERROR",
        .CONNECT_ERROR => "CONNECT_ERROR",
        .ENHANCE_YOUR_CALM => "ENHANCE_YOUR_CALM",
        .INADEQUATE_SECURITY => "INADEQUATE_SECURITY",
        .HTTP_1_1_REQUIRED => "HTTP_1_1_REQUIRED",
    };
}

// ============================================================================
// Constants (RFC 7540)
// ============================================================================

/// HTTP/2 protocol version string (connection preface)
pub const CONNECTION_PREFACE = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";

/// Default maximum frame size (2^14 - 1)
pub const DEFAULT_MAX_FRAME_SIZE = 16384;

/// Maximum frame size allowed (2^24 - 1)
pub const MAX_MAX_FRAME_SIZE = 16777215;

/// Default flow control window size
pub const DEFAULT_WINDOW_SIZE = 65535;

/// Maximum concurrent streams (default unlimited)
pub const DEFAULT_MAX_CONCURRENT_STREAMS = std.math.maxInt(u31);

/// Header table size for HPACK
pub const DEFAULT_HEADER_TABLE_SIZE = 4096;

/// Maximum header list size
pub const DEFAULT_MAX_HEADER_LIST_SIZE = std.math.maxInt(u32);

// ============================================================================
// Utility Functions
// ============================================================================

/// Check if a stream identifier is valid (non-zero for initiated streams)
pub fn isValidStreamId(stream_id: u31) bool {
    return stream_id != 0;
}

/// Check if a stream identifier is for client-initiated streams (odd)
pub fn isClientInitiatedStream(stream_id: u31) bool {
    return stream_id % 2 == 1;
}

/// Check if a stream identifier is for server-initiated streams (even)
pub fn isServerInitiatedStream(stream_id: u31) bool {
    return stream_id % 2 == 0 and stream_id != 0;
}

test {
    _ = @import("frame.zig");
    _ = @import("hpack.zig");
    _ = @import("huffman.zig");
    _ = @import("connection.zig");
    _ = @import("stream.zig");
    _ = @import("settings.zig");
    _ = @import("tls.zig");
    _ = @import("pool.zig");
    _ = @import("upgrade.zig");
}
