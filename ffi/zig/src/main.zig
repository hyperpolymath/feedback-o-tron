// SPDX-License-Identifier: MPL-2.0
// Copyright (c) Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
//
// C ABI for three small pieces of the engine: the report hash, submission ids
// and the HTTPS check.
//
// NOT WIRED: nothing in the engine calls this library yet. The Elixir modules
// named below are what runs. This file builds, is tested through its C ABI in
// CI, and is the place the Idris2 form contract (src/abi) would cross if full
// FFI enforcement is ever built. See ABI-FFI-README.adoc.
//
// Strings returned here are allocated with malloc and must be given back to
// feedback_o_tron_free_string exactly once. No function keeps state, so all of
// them may be called from any thread.

const std = @import("std");

const version = "1.0.0";

// In glibc, musl, macOS and the BSDs; std.c does not declare it for Linux.
extern "c" fn getentropy(buffer: [*]u8, len: usize) c_int;

/// Library version. Static storage: do not free.
export fn feedback_o_tron_version() [*:0]const u8 {
    return version;
}

/// First 16 lowercase hex digits of the SHA-256 of `len` bytes at `input`:
/// the last step of FeedbackATron.Deduplicator's compute_hash/2, which first
/// joins the normalised title and body with ":".
/// Null if `input` is null or memory runs out.
export fn feedback_o_tron_compute_hash(input: ?[*]const u8, len: usize) ?[*:0]u8 {
    const bytes = (input orelse return null)[0..len];
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest[0..8].*, .lower);
    return copy(&hex);
}

/// Eleven URL-safe characters holding 64 random bits, as made by
/// FeedbackATron.Submitter's generate_id/0.
/// Null if the system has no randomness to give or memory runs out.
export fn feedback_o_tron_generate_id() ?[*:0]u8 {
    var random: [8]u8 = undefined;
    if (getentropy(&random, random.len) != 0) return null;
    var id: [11]u8 = undefined;
    return copy(std.base64.url_safe_no_pad.Encoder.encode(&id, &random));
}

/// 1 if the `len` bytes at `url` start with "https://" and go on, else 0.
/// Every channel makes the same check before it sends a credential.
export fn feedback_o_tron_validate_https(url: ?[*]const u8, len: usize) u32 {
    const text = (url orelse return 0)[0..len];
    const scheme = "https://";
    return @intFromBool(text.len > scheme.len and std.mem.startsWith(u8, text, scheme));
}

/// Give back a string returned by this library. Null is allowed.
export fn feedback_o_tron_free_string(string: ?[*:0]u8) void {
    std.c.free(string);
}

fn copy(text: []const u8) ?[*:0]u8 {
    const memory: [*]u8 = @ptrCast(std.c.malloc(text.len + 1) orelse return null);
    @memcpy(memory[0..text.len], text);
    memory[text.len] = 0;
    return memory[0..text.len :0];
}
