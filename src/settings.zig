// HTTP/2 SETTINGS frame handling (RFC 7540 Section 6.5)
// Manages connection-level parameters

const std = @import("std");
const Error = @import("root.zig").Error;
const SettingId = @import("frame.zig").SettingId;

pub const Settings = struct {
    header_table_size: u32 = 4096,
    enable_push: bool = true,
    max_concurrent_streams: u32 = std.math.maxInt(u31),
    initial_window_size: u32 = 65535,
    max_frame_size: u32 = 16384,
    max_header_list_size: u32 = std.math.maxInt(u32),

    pub fn init() Settings {
        return Settings{};
    }

    pub fn apply(self: *Settings, setting_id: SettingId, value: u32) Error!void {
        switch (setting_id) {
            .HEADER_TABLE_SIZE => {
                self.header_table_size = value;
            },
            .ENABLE_PUSH => {
                if (value > 1) return Error.ProtocolError;
                self.enable_push = value == 1;
            },
            .MAX_CONCURRENT_STREAMS => {
                self.max_concurrent_streams = value;
            },
            .INITIAL_WINDOW_SIZE => {
                if (value > 0x7FFFFFFF) return Error.FlowControlError;
                self.initial_window_size = value;
            },
            .MAX_FRAME_SIZE => {
                if (value < 16384 or value > 16777215) return Error.ProtocolError;
                self.max_frame_size = value;
            },
            .MAX_HEADER_LIST_SIZE => {
                self.max_header_list_size = value;
            },
            _ => {
                // Unknown settings - ignore per spec
            },
        }
    }

    pub fn validate(self: Settings) Error!void {
        if (self.initial_window_size > 0x7FFFFFFF) return Error.FlowControlError;
        if (self.max_frame_size < 16384 or self.max_frame_size > 16777215) return Error.ProtocolError;
    }
};

// Settings ack tracking
pub const SettingsAck = struct {
    sent: std.AutoHashMap(SettingId, u32),
    received: std.AutoHashMap(SettingId, u32),
    pending: bool = false,

    pub fn init(allocator: std.mem.Allocator) SettingsAck {
        return SettingsAck{
            .sent = std.AutoHashMap(SettingId, u32).init(allocator),
            .received = std.AutoHashMap(SettingId, u32).init(allocator),
        };
    }

    pub fn deinit(self: *SettingsAck) void {
        self.sent.deinit();
        self.received.deinit();
    }

    pub fn send(self: *SettingsAck, settings: Settings) !void {
        try self.sent.put(SettingId.HEADER_TABLE_SIZE, settings.header_table_size);
        try self.sent.put(SettingId.ENABLE_PUSH, if (settings.enable_push) 1 else 0);
        try self.sent.put(SettingId.MAX_CONCURRENT_STREAMS, settings.max_concurrent_streams);
        try self.sent.put(SettingId.INITIAL_WINDOW_SIZE, settings.initial_window_size);
        try self.sent.put(SettingId.MAX_FRAME_SIZE, settings.max_frame_size);
        try self.sent.put(SettingId.MAX_HEADER_LIST_SIZE, settings.max_header_list_size);
        self.pending = true;
    }

    pub fn ack(self: *SettingsAck, received_settings: Settings) !void {
        try self.received.put(SettingId.HEADER_TABLE_SIZE, received_settings.header_table_size);
        try self.received.put(SettingId.ENABLE_PUSH, if (received_settings.enable_push) 1 else 0);
        try self.received.put(SettingId.MAX_CONCURRENT_STREAMS, received_settings.max_concurrent_streams);
        try self.received.put(SettingId.INITIAL_WINDOW_SIZE, received_settings.initial_window_size);
        try self.received.put(SettingId.MAX_FRAME_SIZE, received_settings.max_frame_size);
        try self.received.put(SettingId.MAX_HEADER_LIST_SIZE, received_settings.max_header_list_size);
        self.pending = false;
    }

    pub fn isAcknowledged(self: SettingsAck) bool {
        return !self.pending;
    }
};

test "settings apply valid values" {
    var settings = Settings.init();
    
    try settings.apply(SettingId.HEADER_TABLE_SIZE, 8192);
    try std.testing.expectEqual(@as(u32, 8192), settings.header_table_size);
    
    try settings.apply(SettingId.ENABLE_PUSH, 0);
    try std.testing.expectEqual(false, settings.enable_push);
}

test "settings reject invalid window size" {
    var settings = Settings.init();
    
    const result = settings.apply(SettingId.INITIAL_WINDOW_SIZE, 0x80000000);
    try std.testing.expectError(Error.FlowControlError, result);
}

test "settings reject invalid frame size" {
    var settings = Settings.init();
    
    const result = settings.apply(SettingId.MAX_FRAME_SIZE, 1000);
    try std.testing.expectError(Error.ProtocolError, result);
}
