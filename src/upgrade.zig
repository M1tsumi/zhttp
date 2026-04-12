// HTTP/1.1 to HTTP/2 upgrade path (RFC 7540 Section 3.2)
// Handles upgrading existing HTTP/1.1 connections to HTTP/2

const std = @import("std");
const Error = @import("root.zig").Error;
const Connection = @import("connection.zig").Connection;

pub const UpgradeRequest = struct {
    host: []const u8,
    headers: std.ArrayListUnmanaged([]const u8),

    pub fn init(allocator: std.mem.Allocator) UpgradeRequest {
        return UpgradeRequest{
            .host = "",
            .headers = std.ArrayListUnmanaged([]const u8).empty,
        };
    }

    pub fn deinit(self: *UpgradeRequest, allocator: std.mem.Allocator) void {
        for (self.headers.items) |header| {
            allocator.free(header);
        }
        self.headers.deinit(allocator);
    }

    pub fn addHeader(self: *UpgradeRequest, allocator: std.mem.Allocator, header: []const u8) !void {
        const copy = try allocator.dupe(u8, header);
        try self.headers.append(allocator, copy);
    }
};

pub const UpgradeResponse = struct {
    accepted: bool,
    http2_settings: []const u8,
};

pub fn prepareUpgradeRequest(allocator: std.mem.Allocator, host: []const u8) Error!UpgradeRequest {
    var request = UpgradeRequest.init(allocator);
    errdefer request.deinit(allocator);
    
    request.host = try allocator.dupe(u8, host);
    
    // Add HTTP/2-Settings header with base64-encoded settings
    try request.addHeader(allocator, "HTTP2-Settings: AAMAAABkAAQAAP__AAUAAE");
    try request.addHeader(allocator, "Connection: Upgrade, HTTP2-Settings");
    try request.addHeader(allocator, "Upgrade: h2c");
    
    return request;
}

pub fn parseUpgradeResponse(response: []const u8) Error!UpgradeResponse {
    // Check for 101 Switching Protocols response
    if (!std.mem.startsWith(u8, response, "HTTP/1.1 101")) {
        return UpgradeResponse{
            .accepted = false,
            .http2_settings = &[_]u8{},
        };
    }

    // Parse HTTP/2-Settings header
    var settings_start: ?usize = null;
    var lines = std.mem.splitScalar(u8, response, '\n');
    
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, "HTTP2-Settings:")) |_| {
            const colon = std.mem.indexOfScalar(u8, line, ':').?;
            settings_start = colon + 2;
            break;
        }
    }

    const settings = if (settings_start) |start| response[start..] else &[_]u8{};

    return UpgradeResponse{
        .accepted = true,
        .http2_settings = settings,
    };
}

pub fn performUpgrade(conn: *Connection, settings: []const u8) Error!void {
    // Send HTTP/2 connection preface
    const preface = try conn.sendPreface();
    defer conn.allocator.free(preface);
    
    // Send initial settings
    const settings_frame = try conn.sendSettings();
    defer conn.allocator.free(settings_frame);
    
    _ = settings;
}

pub fn upgradeConnection(stream: std.net.Stream, allocator: std.mem.Allocator, host: []const u8) Error!*Connection {
    const request = try prepareUpgradeRequest(allocator, host);
    defer request.deinit(allocator);

    // Send upgrade request
    const upgrade_line = "GET / HTTP/1.1\r\n";
    const host_line = try std.fmt.allocPrint(allocator, "Host: {s}\r\n", .{host});
    defer allocator.free(host_line);
    
    try stream.writeAll(upgrade_line);
    try stream.writeAll(host_line);
    
    for (request.headers.items) |header| {
        try stream.writeAll(header);
        try stream.writeAll("\r\n");
    }
    
    try stream.writeAll("\r\n");

    // Read response
    var response_buffer: [1024]u8 = undefined;
    const bytes_read = try stream.read(&response_buffer);
    const response = response_buffer[0..bytes_read];

    const upgrade_response = parseUpgradeResponse(response);
    
    if (!upgrade_response.accepted) {
        return Error.ConnectionError;
    }

    // Create HTTP/2 connection
    const conn = try allocator.create(Connection);
    conn.* = Connection.init(allocator, false);
    
    try performUpgrade(conn, upgrade_response.http2_settings);
    
    return conn;
}
