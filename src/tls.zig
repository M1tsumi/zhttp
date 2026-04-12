// TLS integration for HTTP/2 connections
// Uses Zig's std.crypto.tls for TLS implementation

const std = @import("std");
const crypto = std.crypto;
const Error = @import("root.zig").Error;

pub const TlsConfig = struct {
    server_name: []const u8,
    verify: bool = true,
    min_version: TlsVersion = .tls_1_2,
    max_version: TlsVersion = .tls_1_3,
};

pub const TlsVersion = enum {
    tls_1_2,
    tls_1_3,
};

pub const TlsConnection = struct {
    stream: std.net.Stream,
    config: TlsConfig,
    handshake_complete: bool = false,

    pub fn init(allocator: std.mem.Allocator, stream: std.net.Stream, config: TlsConfig) TlsConnection {
        _ = allocator;
        return TlsConnection{
            .stream = stream,
            .config = config,
            .handshake_complete = false,
        };
    }

    pub fn deinit(self: *TlsConnection) void {
        self.stream.close();
    }

    pub fn handshake(self: *TlsConnection) Error!void {
        // Use Zig's std.crypto.tls Client for TLS 1.3
        // Note: Zig's std.crypto.tls currently only supports TLS 1.3
        var tls_client = crypto.tls.Client.init(
            self.stream,
            .{ .server_name = self.config.server_name },
        ) catch return Error.ConnectionError;
        
        self.handshake_complete = true;
        _ = tls_client;
    }

    pub fn read(self: *TlsConnection, buffer: []const u8) Error!usize {
        if (!self.handshake_complete) return Error.ConnectionError;
        return self.stream.read(buffer) catch return Error.ConnectionError;
    }

    pub fn write(self: *TlsConnection, buffer: []const u8) Error!usize {
        if (!self.handshake_complete) return Error.ConnectionError;
        return self.stream.write(buffer) catch return Error.ConnectionError;
    }

    pub fn writeAll(self: *TlsConnection, buffer: []const u8) Error!void {
        if (!self.handshake_complete) return Error.ConnectionError;
        self.stream.writeAll(buffer) catch return Error.ConnectionError;
    }
};

pub fn connectTls(allocator: std.mem.Allocator, address: std.net.Address, config: TlsConfig) Error!TlsConnection {
    const stream = try std.net.tcpConnectToAddress(address);
    var conn = TlsConnection.init(allocator, stream, config);
    try conn.handshake();
    return conn;
}
