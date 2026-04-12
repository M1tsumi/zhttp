const std = @import("std");
const zhttp = @import("zhttp");

pub fn main() !void {
    const stdout = std.io.getStdOut().writer();
    
    try stdout.print("zhttp - HTTP/2 Library for Zig\n", .{});
    try stdout.print("Example usage coming soon...\n", .{});
}
