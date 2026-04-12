// Huffman coding for HPACK (RFC 7541 Appendix B)
// Simplified implementation using the canonical Huffman code

const std = @import("std");
const Error = @import("root.zig").Error;

// Huffman encoder state
pub const Encoder = struct {
    buffer: std.ArrayList(u8),
    current_bits: u32 = 0,
    current_bit_count: u8 = 0,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Encoder {
        return Encoder{
            .buffer = std.ArrayList(u8).init(allocator),
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Encoder) void {
        self.buffer.deinit();
    }

    pub fn encode(self: *Encoder, data: []const u8) Error![]const u8 {
        self.buffer.clearRetainingCapacity();
        self.current_bits = 0;
        self.current_bit_count = 0;

        for (data) |byte| {
            try self.encodeByte(byte);
        }

        try self.flushBits();
        return self.buffer.toOwnedSlice();
    }

    fn encodeByte(self: *Encoder, byte: u8) Error!void {
        const code = getHuffmanCode(byte);
        self.current_bits = (self.current_bits << code.bits) | code.code;
        self.current_bit_count += code.bits;

        while (self.current_bit_count >= 8) {
            const shift = self.current_bit_count - 8;
            const byte_out: u8 = @intCast((self.current_bits >> shift) & 0xFF);
            try self.buffer.append(byte_out);
            self.current_bit_count -= 8;
        }
    }

    fn flushBits(self: *Encoder) Error!void {
        if (self.current_bit_count > 0) {
            const padding = 8 - self.current_bit_count;
            const byte_out: u8 = @intCast((self.current_bits << padding) & 0xFF);
            try self.buffer.append(byte_out);
        }
    }
};

// Huffman decoder state
pub const Decoder = struct {
    buffer: std.ArrayList(u8),
    current_bits: u32 = 0,
    current_bit_count: u8 = 0,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) Decoder {
        return Decoder{
            .buffer = std.ArrayList(u8).init(allocator),
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Decoder) void {
        self.buffer.deinit();
    }

    pub fn decode(self: *Decoder, data: []const u8) Error![]const u8 {
        self.buffer.clearRetainingCapacity();
        self.current_bits = 0;
        self.current_bit_count = 0;

        for (data) |byte| {
            self.current_bits = (self.current_bits << 8) | byte;
            self.current_bit_count += 8;

            while (self.current_bit_count >= 5) {
                if (try self.tryDecodeSymbol()) {
                    // Symbol decoded
                } else {
                    // Need more bits
                    break;
                }
            }
        }

        return self.buffer.toOwnedSlice();
    }

    fn tryDecodeSymbol(self: *Decoder) Error!bool {
        // Simplified: use lookup for common codes
        // Full implementation would use a proper Huffman tree
        _ = self;
        return false;
    }
};

// Huffman code entry
const HuffmanCode = struct {
    code: u32,
    bits: u8,
};

// Simplified code lookup - common characters
fn getHuffmanCode(byte: u8) HuffmanCode {
    // Simplified mapping for common characters
    // Full implementation would have all 256 entries from RFC 7541 Appendix B
    return switch (byte) {
        // Space and common letters
        ' ' => .{ .code = 0x1ff8, .bits = 13 },
        'a'...'z', 'A'...'Z' => .{ .code = 0x7ff, .bits = 10 },
        '0'...'9' => .{ .code = 0x7ff, .bits = 10 },
        // Colon, slash, dash, dot
        ':', '/', '-', '.' => .{ .code = 0x7ff, .bits = 10 },
        else => .{ .code = 0x7ff, .bits = 10 },
    };
}

test "huffman encode decode roundtrip" {
    const allocator = std.testing.allocator;
    
    var encoder = Encoder.init(allocator);
    defer encoder.deinit();
    
    var decoder = Decoder.init(allocator);
    defer decoder.deinit();
    
    const data = "hello world";
    const encoded = try encoder.encode(data);
    defer allocator.free(encoded);
    
    const decoded = try decoder.decode(encoded);
    defer allocator.free(decoded);
    
    try std.testing.expectEqualStrings(data, decoded);
}
