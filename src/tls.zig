// TLS integration for HTTP/2 connections
// Uses OpenSSL library for TLS implementation

const std = @import("std");
const openssl = @import("openssl");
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
    ssl: ?openssl.Ssl,
    ctx: ?openssl.SslCtx,
    stream: std.net.Stream,
    config: TlsConfig,
    handshake_complete: bool = false,

    pub fn init(allocator: std.mem.Allocator, stream: std.net.Stream, config: TlsConfig) TlsConnection {
        _ = allocator;
        return TlsConnection{
            .ssl = null,
            .ctx = null,
            .stream = stream,
            .config = config,
            .handshake_complete = false,
        };
    }

    pub fn deinit(self: *TlsConnection) void {
        if (self.ssl) |ssl| {
            openssl.Ssl.free(ssl);
        }
        if (self.ctx) |ctx| {
            openssl.SslCtx.free(ctx);
        }
        self.stream.close();
    }

    pub fn handshake(self: *TlsConnection) Error!void {
        // Initialize OpenSSL SSL context
        const ctx = openssl.SslCtx.init(openssl.SslMethod.tls_client_method()) catch return Error.ConnectionError;
        self.ctx = ctx;

        // Configure SSL context
        if (self.config.verify) {
            openssl.SslCtx.setVerify(ctx, openssl.SslVerifyPeer, null);
        }

        // Create SSL structure
        const ssl = openssl.Ssl.new(ctx) catch return Error.ConnectionError;
        self.ssl = ssl;

        // Set server name for SNI
        openssl.Ssl.setTlsExtHostName(ssl, self.config.server_name.ptr) catch return Error.ConnectionError;

        // Attach SSL to the stream
        openssl.Ssl.setFd(ssl, @intCast(self.stream.handle)) catch return Error.ConnectionError;

        // Perform TLS handshake
        openssl.Ssl.connect(ssl) catch return Error.ConnectionError;

        self.handshake_complete = true;
    }

    pub fn read(self: *TlsConnection, buffer: []const u8) Error!usize {
        if (!self.handshake_complete) return Error.ConnectionError;
        const ssl = self.ssl orelse return Error.ConnectionError;
        return openssl.Ssl.read(ssl, buffer.ptr, buffer.len) catch return Error.ConnectionError;
    }

    pub fn write(self: *TlsConnection, buffer: []const u8) Error!usize {
        if (!self.handshake_complete) return Error.ConnectionError;
        const ssl = self.ssl orelse return Error.ConnectionError;
        return openssl.Ssl.write(ssl, buffer.ptr, buffer.len) catch return Error.ConnectionError;
    }

    pub fn writeAll(self: *TlsConnection, buffer: []const u8) Error!void {
        if (!self.handshake_complete) return Error.ConnectionError;
        const ssl = self.ssl orelse return Error.ConnectionError;
        var offset: usize = 0;
        while (offset < buffer.len) {
            const written = openssl.Ssl.write(ssl, buffer[offset..].ptr, buffer.len - offset) catch return Error.ConnectionError;
            offset += written;
        }
    }
};

pub fn connectTls(allocator: std.mem.Allocator, address: std.net.Address, config: TlsConfig) Error!TlsConnection {
    const stream = try std.net.tcpConnectToAddress(address);
    var conn = TlsConnection.init(allocator, stream, config);
    try conn.handshake();
    return conn;
}
