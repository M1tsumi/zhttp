const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Add OpenSSL-zig as dependency for TLS support
    const openssl = b.dependency("openssl", .{
        .url = "https://github.com/kassane/openssl-zig/archive/refs/tags/v0.0.1.tar.gz",
    });
    b.modules.openssl = openssl.module("openssl");

    // Create the library module
    const lib = b.addStaticLibrary(.{
        .name = "zhttp",
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    b.installArtifact(lib);

    // Create tests
    const lib_tests = b.addTest(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const run_lib_tests = b.addRunArtifact(lib_tests);
    const test_step = b.step("test", "Run library tests");
    test_step.dependOn(&run_lib_tests.step);

    // Create example executable
    const exe = b.addExecutable(.{
        .name = "example",
        .root_source_file = b.path("examples/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    b.installArtifact(exe);

    const run_exe = b.addRunArtifact(exe);
    const run_step = b.step("run", "Run the example");
    run_step.dependOn(&run_exe.step);

    // Create test client executable
    const test_client = b.addExecutable(.{
        .name = "test_client",
        .root_source_file = b.path("examples/test_client.zig"),
        .target = target,
        .optimize = optimize,
    });

    b.installArtifact(test_client);

    const run_test_client = b.addRunArtifact(test_client);
    const test_client_step = b.step("test-client", "Run test client");
    test_client_step.dependOn(&run_test_client.step);

    // Create test server executable
    const test_server = b.addExecutable(.{
        .name = "test_server",
        .root_source_file = b.path("examples/test_server.zig"),
        .target = target,
        .optimize = optimize,
    });

    b.installArtifact(test_server);

    const run_test_server = b.addRunArtifact(test_server);
    const test_server_step = b.step("test-server", "Run test server");
    test_server_step.dependOn(&run_test_server.step);
}
