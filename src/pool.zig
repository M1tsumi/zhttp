// Connection pooling for HTTP/2 clients
// Manages reusable connections to improve performance

const std = @import("std");
const Error = @import("root.zig").Error;
const Connection = @import("connection.zig").Connection;

pub const Pool = struct {
    allocator: std.mem.Allocator,
    connections: std.ArrayListUnmanaged(*Connection),
    max_connections: usize,
    max_idle: usize,

    pub fn init(allocator: std.mem.Allocator, max_connections: usize, max_idle: usize) Pool {
        return Pool{
            .allocator = allocator,
            .connections = std.ArrayListUnmanaged(*Connection).empty,
            .max_connections = max_connections,
            .max_idle = max_idle,
        };
    }

    pub fn deinit(self: *Pool) void {
        for (self.connections.items) |conn| {
            conn.deinit();
            self.allocator.destroy(conn);
        }
        self.connections.deinit(self.allocator);
    }

    pub fn acquire(self: *Pool, host: []const u8, port: u16) Error!*Connection {
        // Try to find an existing idle connection
        for (self.connections.items) |conn| {
            if (try self.isUsable(conn)) {
                return conn;
            }
        }

        // Create new connection if under limit
        if (self.connections.items.len < self.max_connections) {
            const conn = try self.allocator.create(Connection);
            conn.* = Connection.init(self.allocator, false);
            try self.connections.append(self.allocator, conn);
            return conn;
        }

        return Error.ConnectionError;
    }

    pub fn release(self: *Pool, conn: *Connection) void {
        // If too many idle connections, close the oldest
        if (self.connections.items.len > self.max_idle) {
            const oldest = self.connections.orderedRemove(0);
            oldest.deinit();
            self.allocator.destroy(oldest);
        }
    }

    fn isUsable(self: *Pool, conn: *Connection) Error!bool {
        _ = self;
        // Check if connection is still valid and not closed
        if (conn.state == .closed) return false;
        if (conn.state == .closing) return false;
        return true;
    }
};

pub const PoolConfig = struct {
    max_connections: usize = 10,
    max_idle: usize = 5,
};
