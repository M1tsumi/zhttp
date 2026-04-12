// HPACK header compression (RFC 7541)
// Handles static/dynamic tables and Huffman coding

const std = @import("std");
const Error = @import("root.zig").Error;
const HuffmanEncoder = @import("huffman.zig").Encoder;
const HuffmanDecoder = @import("huffman.zig").Decoder;

// Static table from RFC 7541 Appendix B
const static_table = [_]struct { []const u8, []const u8 }{
    .{ ":authority", "" },
    .{ ":method", "GET" },
    .{ ":method", "POST" },
    .{ ":path", "/" },
    .{ ":path", "/index.html" },
    .{ ":scheme", "http" },
    .{ ":scheme", "https" },
    .{ ":status", "200" },
    .{ ":status", "204" },
    .{ ":status", "206" },
    .{ ":status", "304" },
    .{ ":status", "400" },
    .{ ":status", "404" },
    .{ ":status", "500" },
    .{ "accept-charset", "" },
    .{ "accept-encoding", "gzip, deflate" },
    .{ "accept-language", "" },
    .{ "accept-ranges", "" },
    .{ "accept", "" },
    .{ "access-control-allow-origin", "" },
    .{ "age", "" },
    .{ "allow", "" },
    .{ "authorization", "" },
    .{ "cache-control", "" },
    .{ "content-disposition", "" },
    .{ "content-encoding", "" },
    .{ "content-language", "" },
    .{ "content-length", "" },
    .{ "content-location", "" },
    .{ "content-range", "" },
    .{ "content-type", "" },
    .{ "cookie", "" },
    .{ "date", "" },
    .{ "etag", "" },
    .{ "expect", "" },
    .{ "expires", "" },
    .{ "from", "" },
    .{ "host", "" },
    .{ "if-match", "" },
    .{ "if-modified-since", "" },
    .{ "if-none-match", "" },
    .{ "if-range", "" },
    .{ "if-unmodified-since", "" },
    .{ "last-modified", "" },
    .{ "link", "" },
    .{ "location", "" },
    .{ "max-forwards", "" },
    .{ "proxy-authenticate", "" },
    .{ "proxy-authorization", "" },
    .{ "range", "" },
    .{ "referer", "" },
    .{ "refresh", "" },
    .{ "retry-after", "" },
    .{ "server", "" },
    .{ "set-cookie", "" },
    .{ "strict-transport-security", "" },
    .{ "transfer-encoding", "" },
    .{ "user-agent", "" },
    .{ "vary", "" },
    .{ "via", "" },
    .{ "www-authenticate", "" },
};

pub const Header = struct {
    name: []const u8,
    value: []const u8,
};

// Dynamic table entry
const DynamicEntry = struct {
    name: []const u8,
    value: []const u8,
};

// Decoder - decompresses HPACK data
pub const Decoder = struct {
    dynamic_table: std.ArrayListUnmanaged(DynamicEntry),
    max_table_size: u32,
    current_table_size: u32,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, max_table_size: u32) Decoder {
        return Decoder{
            .dynamic_table = std.ArrayListUnmanaged(DynamicEntry).empty,
            .max_table_size = max_table_size,
            .current_table_size = 0,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Decoder) void {
        for (self.dynamic_table.items) |entry| {
            self.allocator.free(entry.name);
            self.allocator.free(entry.value);
        }
        self.dynamic_table.deinit(self.allocator);
    }

    pub fn decode(self: *Decoder, data: []const u8) Error!std.ArrayList(Header) {
        var result = std.ArrayList(Header).init(self.allocator);
        var pos: usize = 0;

        while (pos < data.len) {
            const first_byte = data[pos];
            
            // Indexed header field (1xxxxxxx)
            if (first_byte & 0x80 == 0x80) {
                const index = try decodeInteger(data[pos..], 7);
                pos += index.bytes_read;
                const header = try getHeader(self, index.value);
                try result.append(header);
            }
            // Literal header field with incremental indexing (01xxxxxx)
            else if (first_byte & 0xC0 == 0x40) {
                const index = try decodeInteger(data[pos..], 6);
                pos += index.bytes_read;
                
                const name = if (index.value == 0) {
                    // Literal name
                    const len = try decodeInteger(data[pos..], 7);
                    pos += len.bytes_read;
                    const name_str = data[pos .. pos + len.value];
                    pos += len.value;
                    try self.allocator.dupe(u8, name_str);
                } else {
                    // Indexed name
                    const header = try getHeader(self, index.value);
                    try self.allocator.dupe(u8, header.name);
                };
                
                const value_len = try decodeInteger(data[pos..], 7);
                pos += value_len.bytes_read;
                const value = try self.allocator.dupe(u8, data[pos .. pos + value_len.value]);
                pos += value_len.value;
                
                try self.addToDynamicTable(name, value);
                try result.append(Header{ .name = name, .value = value });
            }
            // Literal header field without indexing (0000xxxx)
            else if (first_byte & 0xF0 == 0x00) {
                const index = try decodeInteger(data[pos..], 4);
                pos += index.bytes_read;
                
                const name = if (index.value == 0) {
                    const len = try decodeInteger(data[pos..], 7);
                    pos += len.bytes_read;
                    const name_str = data[pos .. pos + len.value];
                    pos += len.value;
                    try self.allocator.dupe(u8, name_str);
                } else {
                    const header = try getHeader(self, index.value);
                    try self.allocator.dupe(u8, header.name);
                };
                
                const value_len = try decodeInteger(data[pos..], 7);
                pos += value_len.bytes_read;
                const value = try self.allocator.dupe(u8, data[pos .. pos + value_len.value]);
                pos += value_len.value;
                
                try result.append(Header{ .name = name, .value = value });
            }
            // Literal header field never indexed (0001xxxx)
            else if (first_byte & 0xF0 == 0x10) {
                const index = try decodeInteger(data[pos..], 4);
                pos += index.bytes_read;
                
                const name = if (index.value == 0) {
                    const len = try decodeInteger(data[pos..], 7);
                    pos += len.bytes_read;
                    const name_str = data[pos .. pos + len.value];
                    pos += len.value;
                    try self.allocator.dupe(u8, name_str);
                } else {
                    const header = try getHeader(self, index.value);
                    try self.allocator.dupe(u8, header.name);
                };
                
                const value_len = try decodeInteger(data[pos..], 7);
                pos += value_len.bytes_read;
                const value = try self.allocator.dupe(u8, data[pos .. pos + value_len.value]);
                pos += value_len.value;
                
                try result.append(Header{ .name = name, .value = value });
            }
            // Dynamic table size update (001xxxxx)
            else if (first_byte & 0xE0 == 0x20) {
                const size = try decodeInteger(data[pos..], 5);
                pos += size.bytes_read;
                try self.setMaxTableSize(size.value);
            }
        }

        return result;
    }

    fn addToDynamicTable(self: *Decoder, name: []const u8, value: []const u8) Error!void {
        const entry_size: u32 = @intCast(32 + name.len + value.len);
        
        // Evict entries if needed
        while (self.current_table_size + entry_size > self.max_table_size and self.dynamic_table.items.len > 0) {
            const last = self.dynamic_table.pop();
            self.current_table_size -= @intCast(32 + last.name.len + last.value.len);
            self.allocator.free(last.name);
            self.allocator.free(last.value);
        }
        
        if (self.current_table_size + entry_size <= self.max_table_size) {
            const entry = DynamicEntry{ .name = name, .value = value };
            try self.dynamic_table.append(self.allocator, entry);
            self.current_table_size += entry_size;
        }
    }

    fn setMaxTableSize(self: *Decoder, new_size: u32) Error!void {
        if (new_size > self.max_table_size) return Error.HpackDecodingError;
        self.max_table_size = new_size;
        
        // Evict entries to fit new size
        while (self.current_table_size > self.max_table_size and self.dynamic_table.items.len > 0) {
            const last = self.dynamic_table.pop();
            self.current_table_size -= @intCast(32 + last.name.len + last.value.len);
            self.allocator.free(last.name);
            self.allocator.free(last.value);
        }
    }

    fn getHeader(self: *Decoder, index: u32) Error!Header {
        if (index == 0) return Error.HpackDecodingError;
        
        const idx = index - 1;
        
        // Static table
        if (idx < static_table.len) {
            return Header{
                .name = static_table[idx].@"0",
                .value = static_table[idx].@"1",
            };
        }
        
        // Dynamic table
        const dynamic_idx = idx - static_table.len;
        if (dynamic_idx < self.dynamic_table.items.len) {
            const entry = self.dynamic_table.items[self.dynamic_table.items.len - 1 - dynamic_idx];
            return Header{ .name = entry.name, .value = entry.value };
        }
        
        return Error.HpackDecodingError;
    }
};

// Encoder - compresses headers
pub const Encoder = struct {
    dynamic_table: std.ArrayListUnmanaged(DynamicEntry),
    max_table_size: u32,
    current_table_size: u32,
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator, max_table_size: u32) Encoder {
        return Encoder{
            .dynamic_table = std.ArrayListUnmanaged(DynamicEntry).empty,
            .max_table_size = max_table_size,
            .current_table_size = 0,
            .allocator = allocator,
        };
    }

    pub fn deinit(self: *Encoder) void {
        for (self.dynamic_table.items) |entry| {
            self.allocator.free(entry.name);
            self.allocator.free(entry.value);
        }
        self.dynamic_table.deinit(self.allocator);
    }

    pub fn encode(self: *Encoder, headers: []const Header) Error!std.ArrayList(u8) {
        var result = std.ArrayList(u8).init(self.allocator);
        
        for (headers) |header| {
            // Check if header is in static or dynamic table
            if (try self.findInTable(header)) |index| {
                // Indexed header field
                try encodeInteger(&result, index + 1, 7, 0x80);
            } else {
                // Literal with incremental indexing
                const name_index = try self.findName(header.name);
                
                if (name_index) |idx| {
                    try encodeInteger(&result, idx, 6, 0x40);
                } else {
                    try encodeInteger(&result, 0, 6, 0x40);
                    try encodeInteger(&result, header.name.len, 7, 0x00);
                    try result.appendSlice(header.name);
                }
                
                try encodeInteger(&result, header.value.len, 7, 0x00);
                try result.appendSlice(header.value);
                
                const name_copy = try self.allocator.dupe(u8, header.name);
                const value_copy = try self.allocator.dupe(u8, header.value);
                try self.addToDynamicTable(name_copy, value_copy);
            }
        }
        
        return result;
    }

    fn findInTable(self: *Encoder, header: Header) Error!?u32 {
        // Check static table
        for (static_table, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.@"0", header.name) and std.mem.eql(u8, entry.@"1", header.value)) {
                return @intCast(i + 1);
            }
        }
        
        // Check dynamic table (reverse order since newest is at end)
        var i: usize = 0;
        while (i < self.dynamic_table.items.len) : (i += 1) {
            const idx = self.dynamic_table.items.len - 1 - i;
            const entry = self.dynamic_table.items[idx];
            if (std.mem.eql(u8, entry.name, header.name) and std.mem.eql(u8, entry.value, header.value)) {
                return @intCast(static_table.len + idx + 1);
            }
        }
        
        return null;
    }

    fn findName(self: *Encoder, name: []const u8) Error!?u32 {
        // Check static table
        for (static_table, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.@"0", name)) {
                return @intCast(i + 1);
            }
        }
        
        // Check dynamic table
        var i: usize = 0;
        while (i < self.dynamic_table.items.len) : (i += 1) {
            const idx = self.dynamic_table.items.len - 1 - i;
            const entry = self.dynamic_table.items[idx];
            if (std.mem.eql(u8, entry.name, name)) {
                return @intCast(static_table.len + idx + 1);
            }
        }
        
        return null;
    }

    fn addToDynamicTable(self: *Encoder, name: []const u8, value: []const u8) Error!void {
        const entry_size: u32 = @intCast(32 + name.len + value.len);
        
        while (self.current_table_size + entry_size > self.max_table_size and self.dynamic_table.items.len > 0) {
            const last = self.dynamic_table.pop();
            self.current_table_size -= @intCast(32 + last.name.len + last.value.len);
            self.allocator.free(last.name);
            self.allocator.free(last.value);
        }
        
        if (self.current_table_size + entry_size <= self.max_table_size) {
            const entry = DynamicEntry{ .name = name, .value = value };
            try self.dynamic_table.append(self.allocator, entry);
            self.current_table_size += entry_size;
        }
    }
};

// Integer decoding (RFC 7541 Section 5.1)
const IntegerResult = struct {
    value: u32,
    bytes_read: usize,
};

fn decodeInteger(data: []const u8, prefix_bits: u8) Error!IntegerResult {
    if (data.len == 0) return Error.HpackDecodingError;
    
    const mask: u8 = @intCast((1 << prefix_bits) - 1);
    const first_byte = data[0];
    var value: u32 = first_byte & mask;
    
    if (value < mask) {
        return IntegerResult{ .value = value, .bytes_read = 1 };
    }
    
    var m: u32 = 1;
    var pos: usize = 1;
    
    while (pos < data.len) {
        const byte = data[pos];
        value += @as(u32, byte & 0x7F) * m;
        pos += 1;
        
        if (byte & 0x80 == 0) {
            return IntegerResult{ .value = value, .bytes_read = pos };
        }
        
        m *= 128;
        if (m > 0x10000000) return Error.HpackDecodingError;
    }
    
    return Error.HpackDecodingError;
}

// Integer encoding
fn encodeInteger(buffer: *std.ArrayList(u8), value: u32, prefix_bits: u8, prefix_mask: u8) Error!void {
    const mask: u8 = @intCast((1 << prefix_bits) - 1);
    
    if (value < mask) {
        try buffer.append(@intCast(prefix_mask | value));
        return;
    }
    
    try buffer.append(@intCast(prefix_mask | mask));
    var remaining = value - mask;
    
    while (remaining >= 128) {
        try buffer.append(@intCast((remaining % 128) + 128));
        remaining /= 128;
    }
    
    try buffer.append(@intCast(remaining));
}

// Huffman encoding (RFC 7541 Section 5.2)
pub fn encodeHuffman(buffer: *std.ArrayList(u8), data: []const u8, allocator: std.mem.Allocator) Error!void {
    var encoder = HuffmanEncoder.init(allocator);
    defer encoder.deinit();
    
    const encoded = try encoder.encode(data);
    defer allocator.free(encoded);
    
    try buffer.appendSlice(encoded);
}

// Huffman decoding
pub fn decodeHuffman(data: []const u8, allocator: std.mem.Allocator) Error![]u8 {
    var decoder = HuffmanDecoder.init(allocator);
    defer decoder.deinit();
    
    return decoder.decode(data);
}

test "decode indexed header" {
    const allocator = std.testing.allocator;
    var decoder = Decoder.init(allocator, 4096);
    defer decoder.deinit();
    
    // Index 2 = :method POST
    const data = [_]u8{0x82};
    const headers = try decoder.decode(&data);
    
    try std.testing.expectEqual(@as(usize, 1), headers.items.len);
    try std.testing.expectEqualStrings(":method", headers.items[0].name);
    try std.testing.expectEqualStrings("POST", headers.items[0].value);
}

test "encode simple header" {
    const allocator = std.testing.allocator;
    var encoder = Encoder.init(allocator, 4096);
    defer encoder.deinit();
    
    const header = Header{ .name = ":method", .value = "GET" };
    const encoded = try encoder.encode(&[_]Header{header});
    
    // Should encode as indexed (static table index 2)
    try std.testing.expectEqual(@as(usize, 1), encoded.items.len);
    try std.testing.expectEqual(@as(u8, 0x82), encoded.items[0]);
}
