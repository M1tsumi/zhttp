const std = @import("std");
const zhttp = @import("zhttp");

test "connection preface roundtrip" {
    const allocator = std.testing.allocator;
    
    var conn = zhttp.Connection.init(allocator, false);
    defer conn.deinit();
    
    const preface = try conn.sendPreface();
    defer allocator.free(preface);
    
    try std.testing.expectEqual(@as(usize, 24), preface.len);
    try std.testing.expectEqualStrings(zhttp.CONNECTION_PREFACE, preface);
}

test "settings frame roundtrip" {
    const allocator = std.testing.allocator;
    
    var conn = zhttp.Connection.init(allocator, true);
    defer conn.deinit();
    
    const settings = try conn.sendSettings();
    defer allocator.free(settings);
    
    try std.testing.expect(settings.len > 0);
}

test "stream creation and lifecycle" {
    const allocator = std.testing.allocator;
    
    var conn = zhttp.Connection.init(allocator, true);
    defer conn.deinit();
    
    const stream = try conn.createStream();
    try std.testing.expectEqual(zhttp.StreamState.idle, stream.state);
    
    const header = zhttp.Header{ .name = ":method", .value = "GET" };
    try stream.sendHeaders(&[_]zhttp.Header{header});
    try std.testing.expectEqual(zhttp.StreamState.open, stream.state);
    
    stream.endStream();
    try std.testing.expectEqual(zhttp.StreamState.half_closed_local, stream.state);
}

test "hpack encode decode roundtrip" {
    const allocator = std.testing.allocator;
    
    var encoder = zhttp.HpackEncoder.init(allocator, 4096);
    defer encoder.deinit();
    
    var decoder = zhttp.HpackDecoder.init(allocator, 4096);
    defer decoder.deinit();
    
    const headers = &[_]zhttp.Header{
        .{ .name = ":method", .value = "GET" },
        .{ .name = ":path", .value = "/" },
        .{ .name = ":scheme", .value = "https" },
        .{ .name = ":authority", .value = "example.com" },
    };
    
    const encoded = try encoder.encode(headers);
    defer encoded.deinit();
    
    const decoded = try decoder.decode(encoded.items);
    defer {
        for (decoded.items) |h| {
            allocator.free(h.name);
            allocator.free(h.value);
        }
        decoded.deinit();
    }
    
    try std.testing.expectEqual(headers.len, decoded.items.len);
    for (headers, 0..) |expected, i| {
        try std.testing.expectEqualStrings(expected.name, decoded.items[i].name);
        try std.testing.expectEqualStrings(expected.value, decoded.items[i].value);
    }
}

test "frame header roundtrip" {
    const original = zhttp.FrameHeader{
        .length = 42,
        .type = .DATA,
        .flags = 0x01,
        .stream_id = 1,
    };
    
    const bytes = original.toBytes();
    const parsed = try zhttp.FrameHeader.fromBytes(bytes);
    
    try std.testing.expectEqual(original.length, parsed.length);
    try std.testing.expectEqual(original.type, parsed.type);
    try std.testing.expectEqual(original.flags, parsed.flags);
    try std.testing.expectEqual(original.stream_id, parsed.stream_id);
}

test "priority payload roundtrip" {
    const original = zhttp.PriorityPayload{
        .stream_dependency = 3,
        .weight = 16,
        .exclusive = true,
    };
    
    const bytes = original.toBytes();
    const parsed = try zhttp.PriorityPayload.fromBytes(&bytes);
    
    try std.testing.expectEqual(original.stream_dependency, parsed.stream_dependency);
    try std.testing.expectEqual(original.weight, parsed.weight);
    try std.testing.expectEqual(original.exclusive, parsed.exclusive);
}

test "error code strings" {
    try std.testing.expectEqualStrings("NO_ERROR", zhttp.errorCodeToString(.NO_ERROR));
    try std.testing.expectEqualStrings("PROTOCOL_ERROR", zhttp.errorCodeToString(.PROTOCOL_ERROR));
    try std.testing.expectEqualStrings("FLOW_CONTROL_ERROR", zhttp.errorCodeToString(.FLOW_CONTROL_ERROR));
}
