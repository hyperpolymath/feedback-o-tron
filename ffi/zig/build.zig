// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
//
// Zig 0.16.0 (the version the estate pins).
//   zig build        libraries and header into zig-out/
//   zig build test   call the shared library from a C program

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const shared = library(b, target, optimize, .dynamic);
    const static = library(b, target, optimize, .static);
    shared.installHeader(b.path("include/feedback_o_tron.h"), "feedback_o_tron.h");
    b.installArtifact(shared);
    b.installArtifact(static);

    const caller = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    caller.addCSourceFile(.{
        .file = b.path("test/call_from_c.c"),
        .flags = &.{ "-Wall", "-Wextra", "-Werror" },
    });
    caller.linkLibrary(shared);
    const program = b.addExecutable(.{ .name = "call_from_c", .root_module = caller });

    const run = b.addRunArtifact(program);
    run.expectExitCode(0);
    b.step("test", "Call the shared library from C").dependOn(&run.step);
}

fn library(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    linkage: std.builtin.LinkMode,
) *std.Build.Step.Compile {
    return b.addLibrary(.{
        .name = "feedback_o_tron",
        .linkage = linkage,
        .version = .{ .major = 1, .minor = 0, .patch = 0 },
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }),
    });
}
