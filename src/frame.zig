//! HTTP/2 Frame Parsing and Serialization
//!
//! Implements RFC 7540 Section 4: Frame Format
//! Frame format: 9-byte header + payload
//!   Length: 24 bits (3 bytes)
//!   Type: 8 bits (1 byte)
//!   Flags: 8 bits (1 byte)
//!   Stream Identifier: 31 bits (4 bytes, MSB reserved)

const std = @import("std");
const builtin = @import("builtin");

const Error = @import("root.zig").Error;

// ============================================================================
// Frame Types (RFC 7540 Section 6.1)
// ============================================================================

pub const FrameType = enum(u8) {
    DATA = 0x0,
    HEADERS = 0x1,
    PRIORITY = 0x2,
    RST_STREAM = 0x3,
    SETTINGS = 0x4,
    PUSH_PROMISE = 0x5,
    PING = 0x6,
    GOAWAY = 0x7,
    WINDOW_UPDATE = 0x8,
    CONTINUATION = 0x9,
    _,
};

pub fn frameTypeFromInt(value: u8) Error!FrameType {
    return std.meta.intToEnum(FrameType, value) catch return Error.UnsupportedFrameType;
}

// ============================================================================
// Frame Flags (RFC 7540 Section 6.x)
// ============================================================================

pub const DataFlags = packed struct(u8) {
    END_STREAM: bool = false,
    _reserved: u7 = 0,
};

pub const HeadersFlags = packed struct(u8) {
    END_STREAM: bool = false,
    END_HEADERS: bool = false,
    PADDED: bool = false,
    PRIORITY: bool = false,
    _reserved: u4 = 0,
};

pub const SettingsFlags = packed struct(u8) {
    ACK: bool = false,
    _reserved: u7 = 0,
};

pub const PingFlags = packed struct(u8) {
    ACK: bool = false,
    _reserved: u7 = 0,
};

pub const ContinuationFlags = packed struct(u8) {
    END_HEADERS: bool = false,
    _reserved: u7 = 0,
};

// ============================================================================
// Settings Identifier (RFC 7540 Section 6.5.2)
// ============================================================================

pub const SettingId = enum(u16) {
    HEADER_TABLE_SIZE = 0x1,
    ENABLE_PUSH = 0x2,
    MAX_CONCURRENT_STREAMS = 0x3,
    INITIAL_WINDOW_SIZE = 0x4,
    MAX_FRAME_SIZE = 0x5,
    MAX_HEADER_LIST_SIZE = 0x6,
    _,
};

// ============================================================================
// Frame Header
// ============================================================================

pub const FrameHeader = struct {
    length: u24,
    type: FrameType,
    flags: u8,
    stream_id: u31,

    pub fn fromBytes(bytes: [9]u8) Error!FrameHeader {
        if (bytes.len != 9) return Error.InvalidFrameFormat;
        
        const length = std.mem.readInt(u24, bytes[0..3], .big);
        const type_val = bytes[3];
        const flags = bytes[4];
        const stream_id_raw = std.mem.readInt(u32, bytes[5..9], .big);
        
        // Stream ID is 31 bits, MSB must be 0
        if (stream_id_raw & 0x80000000 != 0) return Error.InvalidFrameFormat;
        
        const stream_id = @intCast(u31, stream_id_raw);
        const frame_type = try frameTypeFromInt(type_val);
        
        return FrameHeader{
            .length = length,
            .type = frame_type,
            .flags = flags,
            .stream_id = stream_id,
        };
    }

    pub fn toBytes(self: FrameHeader) [9]u8 {
        var bytes: [9]u8 = undefined;
        
        std.mem.writeInt(u24, bytes[0..3], self.length, .big);
        bytes[3] = @intFromEnum(self.type);
        bytes[4] = self.flags;
        std.mem.writeInt(u32, bytes[5..9], self.stream_id, .big);
        
        return bytes;
    }
};

// ============================================================================
// Frame Payloads
// ============================================================================

pub const DataPayload = struct {
    pad_len: ?u8 = null,
    data: []const u8,

    pub fn fromBytes(bytes: []const u8, flags: u8, allocator: std.mem.Allocator) Error!DataPayload {
        const data_flags = @bitCast(DataFlags, flags);
        
        if (data_flags.PADDED) {
            if (bytes.len == 0) return Error.InvalidFrameFormat;
            const pad_len = bytes[0];
            if (pad_len >= bytes.len) return Error.InvalidFrameFormat;
            
            const data_end = bytes.len - pad_len;
            const data = try allocator.dupe(u8, bytes[1..data_end]);
            
            return DataPayload{
                .pad_len = pad_len,
                .data = data,
            };
        } else {
            const data = try allocator.dupe(u8, bytes);
            return DataPayload{
                .pad_len = null,
                .data = data,
            };
        }
    }
};

pub const SettingsPayload = struct {
    settings: std.ArrayListUnmanaged(Setting),

    pub fn init(allocator: std.mem.Allocator) SettingsPayload {
        return SettingsPayload{
            .settings = std.ArrayListUnmanaged(Setting).empty,
        };
    }

    pub fn deinit(self: *SettingsPayload, allocator: std.mem.Allocator) void {
        self.settings.deinit(allocator);
    }

    pub fn fromBytes(bytes: []const u8, allocator: std.mem.Allocator) Error!SettingsPayload {
        var payload = SettingsPayload.init(allocator);
        errdefer payload.deinit(allocator);
        
        var i: usize = 0;
        while (i + 4 <= bytes.len) : (i += 6) {
            const id_raw = std.mem.readInt(u16, bytes[i..i+2], .big);
            const value = std.mem.readInt(u32, bytes[i+2..i+6], .big);
            
            const setting_id = std.meta.intToEnum(SettingId, id_raw) catch continue; // Skip unknown settings
            try payload.settings.append(allocator, Setting{
                .id = setting_id,
                .value = value,
            });
        }
        
        return payload;
    }

    pub fn toBytes(self: SettingsPayload, allocator: std.mem.Allocator) Error![]u8 {
        const bytes = try allocator.alloc(u8, self.settings.items.len * 6);
        errdefer allocator.free(bytes);
        
        for (self.settings.items, 0..) |setting, i| {
            const offset = i * 6;
            std.mem.writeInt(u16, bytes[offset..offset+2], @intFromEnum(setting.id), .big);
            std.mem.writeInt(u32, bytes[offset+2..offset+6], setting.value, .big);
        }
        
        return bytes;
    }
};

pub const Setting = struct {
    id: SettingId,
    value: u32,
};

pub const RstStreamPayload = struct {
    error_code: u32,

    pub fn fromBytes(bytes: []const u8) Error!RstStreamPayload {
        if (bytes.len != 4) return Error.InvalidFrameFormat;
        const error_code = std.mem.readInt(u32, bytes[0..4], .big);
        return RstStreamPayload{ .error_code = error_code };
    }

    pub fn toBytes(self: RstStreamPayload) [4]u8 {
        var bytes: [4]u8 = undefined;
        std.mem.writeInt(u32, bytes[0..4], self.error_code, .big);
        return bytes;
    }
};

pub const PingPayload = struct {
    opaque_data: [8]u8,

    pub fn init(opaque_data: [8]u8) PingPayload {
        return PingPayload{ .opaque_data = opaque_data };
    }

    pub fn fromBytes(bytes: []const u8) Error!PingPayload {
        if (bytes.len != 8) return Error.InvalidFrameFormat;
        var opaque_data: [8]u8 = undefined;
        @memcpy(&opaque_data, bytes[0..8]);
        return PingPayload{ .opaque_data = opaque_data };
    }

    pub fn toBytes(self: PingPayload) [8]u8 {
        return self.opaque_data;
    }
};

pub const GoawayPayload = struct {
    last_stream_id: u31,
    error_code: u32,
    debug_data: []const u8,

    pub fn fromBytes(bytes: []const u8, allocator: std.mem.Allocator) Error!GoawayPayload {
        if (bytes.len < 8) return Error.InvalidFrameFormat;
        
        const last_stream_id_raw = std.mem.readInt(u32, bytes[0..4], .big);
        if (last_stream_id_raw & 0x80000000 != 0) return Error.InvalidFrameFormat;
        
        const last_stream_id = @intCast(u31, last_stream_id_raw);
        const error_code = std.mem.readInt(u32, bytes[4..8], .big);
        
        const debug_data = if (bytes.len > 8) try allocator.dupe(u8, bytes[8..]) else try allocator.alloc(u8, 0);
        
        return GoawayPayload{
            .last_stream_id = last_stream_id,
            .error_code = error_code,
            .debug_data = debug_data,
        };
    }
};

pub const WindowUpdatePayload = struct {
    window_size_increment: u31,

    pub fn fromBytes(bytes: []const u8) Error!WindowUpdatePayload {
        if (bytes.len != 4) return Error.InvalidFrameFormat;
        const increment_raw = std.mem.readInt(u32, bytes[0..4], .big);
        if (increment_raw & 0x80000000 != 0) return Error.InvalidFrameFormat;
        const window_size_increment = @intCast(u31, increment_raw);
        
        if (window_size_increment == 0) return Error.ProtocolError;
        
        return WindowUpdatePayload{ .window_size_increment = window_size_increment };
    }

    pub fn toBytes(self: WindowUpdatePayload) [4]u8 {
        var bytes: [4]u8 = undefined;
        std.mem.writeInt(u32, bytes[0..4], self.window_size_increment, .big);
        return bytes;
    }
};

pub const PriorityPayload = struct {
    stream_dependency: u31,
    weight: u8,
    exclusive: bool,

    pub fn fromBytes(bytes: []const u8) Error!PriorityPayload {
        if (bytes.len != 5) return Error.InvalidFrameFormat;
        
        const dependency_raw = std.mem.readInt(u32, bytes[0..4], .big);
        const exclusive = (dependency_raw & 0x80000000) != 0;
        const stream_dependency = @intCast(u31, dependency_raw & 0x7FFFFFFF);
        const weight = bytes[4];
        
        return PriorityPayload{
            .stream_dependency = stream_dependency,
            .weight = weight,
            .exclusive = exclusive,
        };
    }

    pub fn toBytes(self: PriorityPayload) [5]u8 {
        var bytes: [5]u8 = undefined;
        
        var dependency: u32 = self.stream_dependency;
        if (self.exclusive) dependency |= 0x80000000;
        
        std.mem.writeInt(u32, bytes[0..4], dependency, .big);
        bytes[4] = self.weight;
        
        return bytes;
    }
};

pub const PushPromisePayload = struct {
    pad_len: ?u8 = null,
    promised_stream_id: u31,
    header_block_fragment: []const u8,

    pub fn fromBytes(bytes: []const u8, flags: u8, allocator: std.mem.Allocator) Error!PushPromisePayload {
        const push_flags = @bitCast(struct { PADDED: bool, _reserved: u7 }, flags);
        
        var pos: usize = 0;
        var pad_len: ?u8 = null;
        
        if (push_flags.PADDED) {
            if (bytes.len == 0) return Error.InvalidFrameFormat;
            pad_len = bytes[0];
            pos += 1;
        }
        
        if (pos + 4 > bytes.len) return Error.InvalidFrameFormat;
        
        const promised_stream_id_raw = std.mem.readInt(u32, bytes[pos..pos+4], .big);
        if (promised_stream_id_raw & 0x80000000 != 0) return Error.InvalidFrameFormat;
        const promised_stream_id = @intCast(u31, promised_stream_id_raw);
        pos += 4;
        
        var data_end = bytes.len;
        if (pad_len) |pl| {
            if (pl >= bytes.len - pos) return Error.InvalidFrameFormat;
            data_end = bytes.len - pl;
        }
        
        const header_block = try allocator.dupe(u8, bytes[pos..data_end]);
        
        return PushPromisePayload{
            .pad_len = pad_len,
            .promised_stream_id = promised_stream_id,
            .header_block_fragment = header_block,
        };
    }
};

// ============================================================================
// Frame Union
// ============================================================================

pub const Frame = union(FrameType) {
    DATA: DataPayload,
    HEADERS: struct {
        pad_len: ?u8 = null,
        priority: ?PriorityPayload = null,
        header_block_fragment: []const u8,
    },
    PRIORITY: PriorityPayload,
    RST_STREAM: RstStreamPayload,
    SETTINGS: SettingsPayload,
    PUSH_PROMISE: PushPromisePayload,
    PING: PingPayload,
    GOAWAY: GoawayPayload,
    WINDOW_UPDATE: WindowUpdatePayload,
    CONTINUATION: struct {
        header_block_fragment: []const u8,
    },
};

// ============================================================================
// Frame Parser
// ============================================================================

pub const FrameParser = struct {
    buffer: std.ArrayList(u8),
    state: enum {
        reading_header,
        reading_payload,
    },
    current_header: ?FrameHeader,
    bytes_needed: usize,

    pub fn init(allocator: std.mem.Allocator) FrameParser {
        return FrameParser{
            .buffer = std.ArrayList(u8).init(allocator),
            .state = .reading_header,
            .current_header = null,
            .bytes_needed = 9,
        };
    }

    pub fn deinit(self: *FrameParser) void {
        self.buffer.deinit();
    }

    pub fn feed(self: *FrameParser, bytes: []const u8) void {
        self.buffer.appendSlice(bytes) catch return;
    }

    pub fn tryParse(self: *FrameParser, allocator: std.mem.Allocator) Error!?Frame {
        while (self.buffer.items.len >= self.bytes_needed) {
            switch (self.state) {
                .reading_header => {
                    var header_bytes: [9]u8 = undefined;
                    @memcpy(&header_bytes, self.buffer.items[0..9]);
                    
                    const header = try FrameHeader.fromBytes(header_bytes);
                    self.current_header = header;
                    self.state = .reading_payload;
                    self.bytes_needed = header.length;
                    
                    // Discard header bytes
                    std.mem.copyForwards(u8, self.buffer.items, self.buffer.items[9..]);
                    self.buffer.shrinkRetainingCapacity(self.buffer.items.len - 9);
                },
                .reading_payload => {
                    const header = self.current_header.?;
                    
                    if (header.length == 0) {
                        // Empty payload frame
                        const frame = try self.parseFrame(header, &[_]u8{}, allocator);
                        self.reset();
                        return frame;
                    }
                    
                    if (self.buffer.items.len >= header.length) {
                        const payload = self.buffer.items[0..header.length];
                        const frame = try self.parseFrame(header, payload, allocator);
                        
                        // Discard payload bytes
                        std.mem.copyForwards(u8, self.buffer.items, self.buffer.items[header.length..]);
                        self.buffer.shrinkRetainingCapacity(self.buffer.items.len - header.length);
                        
                        self.reset();
                        return frame;
                    }
                    
                    return null; // Need more data
                },
            }
        }
        
        return null;
    }

    fn parseFrame(self: *FrameParser, header: FrameHeader, payload: []const u8, allocator: std.mem.Allocator) Error!Frame {
        return switch (header.type) {
            .DATA => Frame{
                .DATA = try DataPayload.fromBytes(payload, header.flags, allocator),
            },
            .RST_STREAM => Frame{
                .RST_STREAM = try RstStreamPayload.fromBytes(payload),
            },
            .SETTINGS => Frame{
                .SETTINGS = try SettingsPayload.fromBytes(payload, allocator),
            },
            .PING => Frame{
                .PING = try PingPayload.fromBytes(payload),
            },
            .GOAWAY => Frame{
                .GOAWAY = try GoawayPayload.fromBytes(payload, allocator),
            },
            .WINDOW_UPDATE => Frame{
                .WINDOW_UPDATE = try WindowUpdatePayload.fromBytes(payload),
            },
            .PRIORITY => Frame{
                .PRIORITY = try PriorityPayload.fromBytes(payload),
            },
            .PUSH_PROMISE => Frame{
                .PUSH_PROMISE = try PushPromisePayload.fromBytes(payload, header.flags, allocator),
            },
            else => return Error.UnsupportedFrameType,
        };
    }

    fn reset(self: *FrameParser) void {
        self.state = .reading_header;
        self.current_header = null;
        self.bytes_needed = 9;
    }
};

// ============================================================================
// Frame Serializer
// ============================================================================

pub const FrameSerializer = struct {
    buffer: std.ArrayList(u8),

    pub fn init(allocator: std.mem.Allocator) FrameSerializer {
        return FrameSerializer{
            .buffer = std.ArrayList(u8).init(allocator),
        };
    }

    pub fn deinit(self: *FrameSerializer) void {
        self.buffer.deinit();
    }

    pub fn serialize(self: *FrameSerializer, frame: Frame, stream_id: u31, flags: u8, allocator: std.mem.Allocator) Error![]const u8 {
        self.buffer.clearRetainingCapacity();
        
        // First, serialize payload to get length
        const payload = try self.serializePayload(frame, allocator);
        defer allocator.free(payload);
        
        const length: u24 = @intCast(payload.len);
        
        const header = FrameHeader{
            .length = length,
            .type = frame,
            .flags = flags,
            .stream_id = stream_id,
        };
        
        const header_bytes = header.toBytes();
        try self.buffer.appendSlice(&header_bytes);
        try self.buffer.appendSlice(payload);
        
        return self.buffer.toOwnedSlice();
    }

    fn serializePayload(self: *FrameSerializer, frame: Frame, allocator: std.mem.Allocator) Error![]u8 {
        return switch (frame) {
            .RST_STREAM => |payload| {
                const bytes = payload.toBytes();
                const copy = try allocator.alloc(u8, bytes.len);
                @memcpy(copy, &bytes);
                return copy;
            },
            .PING => |payload| {
                const bytes = payload.toBytes();
                const copy = try allocator.alloc(u8, bytes.len);
                @memcpy(copy, &bytes);
                return copy;
            },
            .WINDOW_UPDATE => |payload| {
                const bytes = payload.toBytes();
                const copy = try allocator.alloc(u8, bytes.len);
                @memcpy(copy, &bytes);
                return copy;
            },
            .SETTINGS => |payload| {
                return payload.toBytes(allocator);
            },
            else => return Error.UnsupportedFrameType,
        };
    }
};

// ============================================================================
// Tests
// ============================================================================

test "frame header roundtrip" {
    const original = FrameHeader{
        .length = 42,
        .type = .DATA,
        .flags = 0x01,
        .stream_id = 1,
    };
    
    const bytes = original.toBytes();
    const parsed = try FrameHeader.fromBytes(bytes);
    
    try std.testing.expectEqual(original.length, parsed.length);
    try std.testing.expectEqual(original.type, parsed.type);
    try std.testing.expectEqual(original.flags, parsed.flags);
    try std.testing.expectEqual(original.stream_id, parsed.stream_id);
}

test "parse settings frame" {
    const allocator = std.testing.allocator;
    
    // SETTINGS frame with HEADER_TABLE_SIZE and MAX_CONCURRENT_STREAMS
    const bytes = [_]u8{
        0x00, 0x01, 0x00, 0x00, 0x10, 0x00, // HEADER_TABLE_SIZE = 4096
        0x00, 0x03, 0x00, 0x00, 0x00, 0x64, // MAX_CONCURRENT_STREAMS = 100
    };
    
    const payload = try SettingsPayload.fromBytes(&bytes, allocator);
    defer payload.deinit(allocator);
    
    try std.testing.expectEqual(@as(usize, 2), payload.settings.items.len);
    try std.testing.expectEqual(SettingId.HEADER_TABLE_SIZE, payload.settings.items[0].id);
    try std.testing.expectEqual(@as(u32, 4096), payload.settings.items[0].value);
}

test "parse rst_stream frame" {
    const bytes = [_]u8{0x00, 0x00, 0x00, 0x08}; // CANCEL error code
    
    const payload = try RstStreamPayload.fromBytes(&bytes);
    try std.testing.expectEqual(@as(u32, 8), payload.error_code);
}
