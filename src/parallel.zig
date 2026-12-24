// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2024-2025 CodePros

//! Parallel URI operations using thread-pool flat task submission.
//!
//! Provides high-performance parallel implementations for batch URI
//! parsing, validation, normalization, and resolution.
//!
//! ## Overview
//!
//! This module enables parallel processing of URI operations
//! using the thread-pool library with submitBatch/WaitGroup. Operations
//! automatically fall back to sequential processing when thread-pool is
//! disabled or input sizes are below thresholds.
//!
//! ## Build Configuration
//!
//! Enable parallel processing with `-Dthread-pool=true` (default: enabled).
//! Disable with `-Dthread-pool=false` for sequential-only execution.
//!
//! ## Usage Example
//!
//! ```zig
//! const parallel = @import("parallel.zig");
//!
//! // Parse multiple URIs in parallel
//! var inputs: [64][]const u8 = undefined;
//! var results: [64]parallel.ParseResult = undefined;
//!
//! // Initialize inputs with URI strings...
//! parallel.parseUris(&inputs, &results);
//!
//! // Normalize multiple URIs
//! var norm_results: [64]parallel.NormalizeResult = undefined;
//! parallel.normalizeUris(allocator, &inputs, &norm_results);
//!
//! // Cleanup: call deinitPool() when done
//! parallel.deinitPool();
//! ```
//!
//! ## Performance Thresholds
//!
//! | Operation        | Threshold   | Sequential Below |
//! |------------------|-------------|------------------|
//! | URI Parse        | 16 URIs     | Yes              |
//! | URI Validate     | 16 URIs     | Yes              |
//! | URI Normalize    | 8 URIs      | Yes              |
//! | URI Resolve      | 8 URIs      | Yes              |

const std = @import("std");
const uri_mod = @import("uri.zig");
const tp = @import("thread_pool");

// ============================================================================
// Global Thread Pool
// ============================================================================

// Thread pool uses `page_allocator` for internal allocations. This is
// thread-safe by design (each allocation is a direct `mmap`/`munmap`
// syscall) and requires no additional synchronization. The tradeoff is
// higher per-allocation overhead compared to a userspace allocator such
// as `GeneralPurposeAllocator` or `smp_allocator`. For the thread pool's
// infrequent, large allocations this is acceptable; switching to a
// faster allocator would reduce syscall overhead but add complexity
// and an additional dependency.
var global_pool: ?tp.ThreadPool = null;
var pool_mutex: tp.sync.Mutex = .{};

/// Atomic flag indicating whether `global_pool` has been initialized.
/// Used as a fast-path check to avoid acquiring `pool_mutex` on every
/// call to `getPool()` after the pool is already running.
var pool_initialized: bool = false;

/// Return a pointer to the lazily-initialized global thread pool.
///
/// Uses double-checked locking so that, after the first initialization,
/// subsequent calls only perform an atomic load (no mutex acquisition).
///
/// Thread safety: safe to call concurrently from any number of threads.
pub fn getPool() *tp.ThreadPool {
    // Fast path: pool already initialized -- atomic load avoids mutex.
    if (@atomicLoad(bool, &pool_initialized, .acquire)) {
        return &global_pool.?;
    }

    // Slow path: acquire the mutex and initialize if still needed.
    pool_mutex.lock();
    defer pool_mutex.unlock();

    if (global_pool == null) {
        global_pool = tp.ThreadPool.init(std.heap.page_allocator, .{}) catch
            @panic("thread-pool: init failed");
        @atomicStore(bool, &pool_initialized, true, .release);
    }
    return &global_pool.?;
}

/// Tear down the global thread pool and release its resources.
///
/// **Lifecycle constraint:** This function must NOT be called while any
/// parallel operations (e.g., `parseUris`, `validateUris`, `normalizeUris`)
/// are still in flight. Callers must ensure that every batch operation has
/// returned before calling `deinitPool()`. Violating this invariant causes
/// undefined behavior (use-after-free on the pool).
///
/// After `deinitPool()` returns, a subsequent call to `getPool()` will
/// transparently re-initialize a fresh pool.
pub fn deinitPool() void {
    pool_mutex.lock();
    defer pool_mutex.unlock();

    if (global_pool) |*pool| {
        @atomicStore(bool, &pool_initialized, false, .release);
        pool.deinit();
        global_pool = null;
    }
}

// ============================================================================
// URI Component Types
// ============================================================================

/// Parsed URI components
pub const UriComponents = struct {
    scheme: ?[]const u8,
    userinfo: ?[]const u8,
    host: ?[]const u8,
    port: ?u16,
    path: []const u8,
    query: ?[]const u8,
    fragment: ?[]const u8,
};

/// Result of URI parsing
pub const ParseResult = struct {
    /// Parsed components (if successful)
    components: ?UriComponents,
    /// Whether parsing succeeded
    success: bool,
    /// Error message (null on success)
    error_msg: ?[]const u8,
};

// ============================================================================
// Parallel URI Parsing
// ============================================================================

const MAX_CHUNKS = 64;

/// Run every task once and return when all are done. The pool may accept
/// none or only the first part of a batch, and drops waiting tasks when it is
/// cancelled; the calling thread runs those. The tasks of this file do not
/// use their `TaskContext`.
fn runBatch(pool: *tp.ThreadPool, tasks: []const tp.BatchTask) void {
    const Tracked = struct {
        task: tp.BatchTask,
        done: bool = false,

        fn run(ctx: *anyopaque, runtime: *tp.TaskContext) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.task.task_fn(self.task.ctx, runtime);
            self.done = true;
        }
    };
    var tracked: [MAX_CHUNKS]Tracked = undefined;
    var batch: [MAX_CHUNKS]tp.BatchTask = undefined;
    for (tasks, tracked[0..tasks.len], batch[0..tasks.len]) |task, *t, *b| {
        t.* = .{ .task = task };
        b.* = .{ .task_fn = Tracked.run, .ctx = t };
    }
    // Not `pool.waitGroup()`, which asserts that the pool still runs.
    var wg: tp.WaitGroup = .{};
    const accepted = if (pool.submitBatch(batch[0..tasks.len], .{ .wait_group = &wg })) |result| result.submitted else |_| 0;
    var unused: tp.TaskContext = undefined;
    for (tracked[accepted..tasks.len]) |*t| Tracked.run(t, &unused);
    wg.wait();
    for (tracked[0..accepted]) |*t| if (!t.done) Tracked.run(t, &unused);
}

const ParseChunk = struct {
    inputs: []const []const u8,
    results: []ParseResult,
};

fn parseChunkTask(ctx_ptr: *anyopaque, _: *tp.TaskContext) void {
    const chunk: *ParseChunk = @ptrCast(@alignCast(ctx_ptr));
    for (chunk.inputs, 0..) |input, i| {
        chunk.results[i] = parseUri(input);
    }
}

/// Parse multiple URI strings in parallel.
///
/// Extracts scheme, authority, path, query, and fragment components.
///
/// Parameters:
/// - inputs: Array of URI strings
/// - results: Array to store parsing results
///
/// Threshold: Uses parallel processing for 16+ URIs
pub fn parseUris(
    inputs: []const []const u8,
    results: []ParseResult,
) void {
    std.debug.assert(inputs.len == results.len);

    if (inputs.len < 16) {
        for (inputs, 0..) |input, i| {
            results[i] = parseUri(input);
        }
        return;
    }

    const pool = getPool();
    const chunk_size = @max(8, (inputs.len + MAX_CHUNKS - 1) / MAX_CHUNKS);
    var chunks: [MAX_CHUNKS]ParseChunk = undefined;
    var batch: [MAX_CHUNKS]tp.BatchTask = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < inputs.len and n < MAX_CHUNKS) {
        const end = @min(i + chunk_size, inputs.len);
        chunks[n] = .{ .inputs = inputs[i..end], .results = results[i..end] };
        batch[n] = .{ .task_fn = &parseChunkTask, .ctx = @ptrCast(&chunks[n]) };
        n += 1;
        i = end;
    }

    runBatch(pool, batch[0..n]);
}

/// Parse a single URI by delegating to the core uri.zig parser.
fn parseUri(input: []const u8) ParseResult {
    const parsed = uri_mod.parse(input) catch |err| {
        return .{
            .components = null,
            .success = false,
            .error_msg = parseErrorMessage(err),
        };
    };

    return .{
        .components = .{
            .scheme = parsed.scheme,
            .userinfo = parsed.userinfo,
            .host = parsed.host,
            .port = parsed.port,
            .path = parsed.path,
            .query = parsed.query,
            .fragment = parsed.fragment,
        },
        .success = true,
        .error_msg = null,
    };
}

/// Convert a ParseError to a human-readable error message.
fn parseErrorMessage(err: uri_mod.ParseError) []const u8 {
    return switch (err) {
        error.InvalidCharacter => "Invalid character in URI",
        error.InvalidPercentEncoding => "Invalid percent encoding",
        error.InvalidScheme => "Invalid scheme",
        error.InvalidPort => "Invalid port number",
        error.PortOutOfRange => "Port number out of range (0-65535)",
        error.InvalidHost => "Invalid host format",
        error.UnclosedIPv6Bracket => "Unclosed bracket in IPv6 address",
        error.OutOfMemory => "Out of memory",
        error.InputTooLong => "Input exceeds maximum allowed length",
    };
}

// ============================================================================
// Validation Types
// ============================================================================

/// Result of URI validation
pub const ValidateResult = struct {
    /// Whether URI is valid
    valid: bool,
    /// Error description (null when valid)
    error_msg: ?[]const u8,
};

// ============================================================================
// Parallel URI Validation
// ============================================================================

const ValidateChunk = struct {
    inputs: []const []const u8,
    results: []ValidateResult,
};

fn validateChunkTask(ctx_ptr: *anyopaque, _: *tp.TaskContext) void {
    const chunk: *ValidateChunk = @ptrCast(@alignCast(ctx_ptr));
    for (chunk.inputs, 0..) |input, i| {
        chunk.results[i] = validateUri(input);
    }
}

/// Validate multiple URI strings in parallel.
///
/// Checks for valid URI syntax per RFC 3986.
///
/// Parameters:
/// - inputs: Array of URI strings
/// - results: Array to store validation results
///
/// Threshold: Uses parallel processing for 16+ URIs
pub fn validateUris(
    inputs: []const []const u8,
    results: []ValidateResult,
) void {
    std.debug.assert(inputs.len == results.len);

    if (inputs.len < 16) {
        for (inputs, 0..) |input, i| {
            results[i] = validateUri(input);
        }
        return;
    }

    const pool = getPool();
    const chunk_size = @max(8, (inputs.len + MAX_CHUNKS - 1) / MAX_CHUNKS);
    var chunks: [MAX_CHUNKS]ValidateChunk = undefined;
    var batch: [MAX_CHUNKS]tp.BatchTask = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < inputs.len and n < MAX_CHUNKS) {
        const end = @min(i + chunk_size, inputs.len);
        chunks[n] = .{ .inputs = inputs[i..end], .results = results[i..end] };
        batch[n] = .{ .task_fn = &validateChunkTask, .ctx = @ptrCast(&chunks[n]) };
        n += 1;
        i = end;
    }

    runBatch(pool, batch[0..n]);
}

/// Validate a single URI by delegating to the core uri.zig parser.
fn validateUri(input: []const u8) ValidateResult {
    _ = uri_mod.parse(input) catch |err| {
        return .{
            .valid = false,
            .error_msg = parseErrorMessage(err),
        };
    };

    return .{ .valid = true, .error_msg = null };
}

// ============================================================================
// Normalization Types
// ============================================================================

/// Result of URI normalization
pub const NormalizeResult = struct {
    /// Normalized URI string (owned by caller's allocator)
    normalized: ?[]u8,
    /// Whether normalization succeeded
    success: bool,
    /// Error message (null on success)
    error_msg: ?[]const u8,
};

// ============================================================================
// Parallel URI Normalization
// ============================================================================

const NormalizeChunk = struct {
    allocator: std.mem.Allocator,
    inputs: []const []const u8,
    results: []NormalizeResult,
};

fn normalizeChunkTask(ctx_ptr: *anyopaque, _: *tp.TaskContext) void {
    const chunk: *NormalizeChunk = @ptrCast(@alignCast(ctx_ptr));
    for (chunk.inputs, 0..) |input, i| {
        chunk.results[i] = normalizeUri(chunk.allocator, input);
    }
}

/// Normalize multiple URIs in parallel.
///
/// Applies RFC 3986 normalization: lowercase scheme/host,
/// normalize percent-encoding, remove dot segments.
///
/// Parameters:
/// - allocator: Memory allocator for normalized strings.
///   **Thread-safety requirement:** When thread-pool is enabled and the input
///   length meets the parallel threshold (>= 8), this allocator is used
///   concurrently from multiple worker threads. It **must** be thread-safe.
///   Suitable allocators include `std.heap.page_allocator` and
///   `std.heap.GeneralPurposeAllocator` (thread-safe by default). An
///   allocator that is NOT thread-safe (e.g., a bare `ArenaAllocator` or
///   `FixedBufferAllocator`) will cause data races.
/// - inputs: Array of URI strings
/// - results: Array to store normalization results
///
/// Threshold: Uses parallel processing for 8+ URIs
pub fn normalizeUris(
    allocator: std.mem.Allocator,
    inputs: []const []const u8,
    results: []NormalizeResult,
) void {
    std.debug.assert(inputs.len == results.len);

    if (inputs.len < 8) {
        for (inputs, 0..) |input, i| {
            results[i] = normalizeUri(allocator, input);
        }
        return;
    }

    const pool = getPool();
    const chunk_size = @max(4, (inputs.len + MAX_CHUNKS - 1) / MAX_CHUNKS);
    var chunks: [MAX_CHUNKS]NormalizeChunk = undefined;
    var batch: [MAX_CHUNKS]tp.BatchTask = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < inputs.len and n < MAX_CHUNKS) {
        const end = @min(i + chunk_size, inputs.len);
        chunks[n] = .{
            .allocator = allocator,
            .inputs = inputs[i..end],
            .results = results[i..end],
        };
        batch[n] = .{ .task_fn = &normalizeChunkTask, .ctx = @ptrCast(&chunks[n]) };
        n += 1;
        i = end;
    }

    runBatch(pool, batch[0..n]);
}

/// Normalize a single URI by delegating to the core uri.zig parser and normalizer.
fn normalizeUri(allocator: std.mem.Allocator, input: []const u8) NormalizeResult {
    const parsed = uri_mod.parse(input) catch |err| {
        return .{
            .normalized = null,
            .success = false,
            .error_msg = parseErrorMessage(err),
        };
    };

    var normalized = uri_mod.normalize(allocator, parsed) catch |err| {
        return .{
            .normalized = null,
            .success = false,
            .error_msg = switch (err) {
                error.OutOfMemory => "Out of memory",
                else => parseErrorMessage(err),
            },
        };
    };
    defer normalized.deinit(allocator);

    // normalize() already produced the canonical serialization in `raw`; reuse
    // it instead of formatting the whole URI a second time.
    const slice = allocator.dupe(u8, normalized.raw) catch {
        return .{ .normalized = null, .success = false, .error_msg = "Out of memory" };
    };
    return .{
        .normalized = slice,
        .success = true,
        .error_msg = null,
    };
}

// ============================================================================
// Tests
// ============================================================================

test "parse uri - full" {
    const inputs = [_][]const u8{"https://user:pass@example.com:8080/path?query=1#frag"};
    var results: [1]ParseResult = undefined;

    parseUris(&inputs, &results);

    try std.testing.expect(results[0].success);
    const c = results[0].components.?;
    try std.testing.expectEqualStrings("https", c.scheme.?);
    try std.testing.expectEqualStrings("user:pass", c.userinfo.?);
    try std.testing.expectEqualStrings("example.com", c.host.?);
    try std.testing.expectEqual(@as(?u16, 8080), c.port);
    try std.testing.expectEqualStrings("/path", c.path);
    try std.testing.expectEqualStrings("query=1", c.query.?);
    try std.testing.expectEqualStrings("frag", c.fragment.?);
}

test "parse uri - simple" {
    const inputs = [_][]const u8{"http://example.com/path"};
    var results: [1]ParseResult = undefined;

    parseUris(&inputs, &results);

    try std.testing.expect(results[0].success);
    const c = results[0].components.?;
    try std.testing.expectEqualStrings("http", c.scheme.?);
    try std.testing.expectEqualStrings("example.com", c.host.?);
    try std.testing.expectEqualStrings("/path", c.path);
}

test "parse uri - relative" {
    const inputs = [_][]const u8{"/path/to/resource"};
    var results: [1]ParseResult = undefined;

    parseUris(&inputs, &results);

    try std.testing.expect(results[0].success);
    const c = results[0].components.?;
    try std.testing.expect(c.scheme == null);
    try std.testing.expectEqualStrings("/path/to/resource", c.path);
}

test "parse uri - ipv6" {
    const inputs = [_][]const u8{"http://[::1]:8080/path"};
    var results: [1]ParseResult = undefined;

    parseUris(&inputs, &results);

    try std.testing.expect(results[0].success);
    const c = results[0].components.?;
    try std.testing.expectEqualStrings("[::1]", c.host.?);
    try std.testing.expectEqual(@as(?u16, 8080), c.port);
}

test "parse uri - error has descriptive message" {
    const inputs = [_][]const u8{"http://example.com/%GG"};
    var results: [1]ParseResult = undefined;

    parseUris(&inputs, &results);

    try std.testing.expect(!results[0].success);
    try std.testing.expect(results[0].error_msg != null);
    try std.testing.expectEqualStrings("Invalid percent encoding", results[0].error_msg.?);
}

test "validate uri - valid" {
    const inputs = [_][]const u8{
        "https://example.com",
        "ftp://files.example.com/file.txt",
        "/relative/path",
    };
    var results: [3]ValidateResult = undefined;

    validateUris(&inputs, &results);

    for (results) |result| {
        try std.testing.expect(result.valid);
    }
}

test "validate uri - invalid percent encoding" {
    const inputs = [_][]const u8{"http://example.com/%GG"};
    var results: [1]ValidateResult = undefined;

    validateUris(&inputs, &results);

    try std.testing.expect(!results[0].valid);
    try std.testing.expect(results[0].error_msg != null);
    try std.testing.expectEqualStrings("Invalid percent encoding", results[0].error_msg.?);
}

test "normalize uri - lowercase" {
    const allocator = std.testing.allocator;
    const inputs = [_][]const u8{"HTTP://EXAMPLE.COM/Path"};
    var results: [1]NormalizeResult = undefined;

    normalizeUris(allocator, &inputs, &results);

    try std.testing.expect(results[0].success);
    try std.testing.expectEqualStrings("http://example.com/Path", results[0].normalized.?);
    allocator.free(results[0].normalized.?);
}

test "normalize uri - remove default port" {
    const allocator = std.testing.allocator;
    const inputs = [_][]const u8{"http://example.com:80/path"};
    var results: [1]NormalizeResult = undefined;

    normalizeUris(allocator, &inputs, &results);

    try std.testing.expect(results[0].success);
    // RFC 3986 Section 6.2.3: default port 80 is removed for http scheme
    try std.testing.expectEqualStrings("http://example.com/path", results[0].normalized.?);
    allocator.free(results[0].normalized.?);
}

test "normalize uri - keep non-default port" {
    const allocator = std.testing.allocator;
    const inputs = [_][]const u8{"http://example.com:8080/path"};
    var results: [1]NormalizeResult = undefined;

    normalizeUris(allocator, &inputs, &results);

    try std.testing.expect(results[0].success);
    try std.testing.expectEqualStrings("http://example.com:8080/path", results[0].normalized.?);
    allocator.free(results[0].normalized.?);
}

test "parallel parse - large batch" {
    var inputs: [32][]const u8 = undefined;
    for (&inputs) |*input| {
        input.* = "https://example.com/path";
    }
    var results: [32]ParseResult = undefined;

    parseUris(&inputs, &results);

    for (results) |result| {
        try std.testing.expect(result.success);
    }
}

test "parallel validate - large batch" {
    var inputs: [32][]const u8 = undefined;
    for (&inputs) |*input| {
        input.* = "https://example.com/path?query=value";
    }
    var results: [32]ValidateResult = undefined;

    validateUris(&inputs, &results);

    for (results) |result| {
        try std.testing.expect(result.valid);
    }
}

test "parallel normalize - large batch" {
    const allocator = std.testing.allocator;
    var inputs: [16][]const u8 = undefined;
    for (&inputs) |*input| {
        input.* = "HTTP://EXAMPLE.COM/path";
    }
    var results: [16]NormalizeResult = undefined;

    normalizeUris(allocator, &inputs, &results);

    for (results) |result| {
        try std.testing.expect(result.success);
        try std.testing.expectEqualStrings("http://example.com/path", result.normalized.?);
        allocator.free(result.normalized.?);
    }
}

test "parseUris covers all inputs for large batches (no tail-drop)" {
    const allocator = std.testing.allocator;
    const n = 1000;
    const inputs = try allocator.alloc([]const u8, n);
    defer allocator.free(inputs);
    for (inputs) |*p| p.* = "https://example.com/path";
    const results = try allocator.alloc(ParseResult, n);
    defer allocator.free(results);
    for (results) |*r| r.* = .{ .components = null, .success = false, .error_msg = "UNWRITTEN" };
    parseUris(inputs, results);
    defer deinitPool();
    for (results) |r| {
        try std.testing.expect(r.success);
    }
}

test "validateUris covers all inputs for large batches (no tail-drop)" {
    const allocator = std.testing.allocator;
    const n = 1000;
    const inputs = try allocator.alloc([]const u8, n);
    defer allocator.free(inputs);
    for (inputs) |*p| p.* = "https://example.com/path";
    const results = try allocator.alloc(ValidateResult, n);
    defer allocator.free(results);
    for (results) |*r| r.* = .{ .valid = false, .error_msg = "UNWRITTEN" };
    validateUris(inputs, results);
    defer deinitPool();
    for (results) |r| {
        try std.testing.expect(r.valid);
    }
}

test "normalizeUris covers all inputs for large batches (no tail-drop)" {
    const allocator = std.testing.allocator;
    const n = 1000;
    const inputs = try allocator.alloc([]const u8, n);
    defer allocator.free(inputs);
    for (inputs) |*p| p.* = "https://example.com/a/b/../c";
    const results = try allocator.alloc(NormalizeResult, n);
    defer allocator.free(results);
    for (results) |*r| r.* = .{ .normalized = null, .success = false, .error_msg = "UNWRITTEN" };
    normalizeUris(allocator, inputs, results);
    defer deinitPool();
    for (results) |r| {
        try std.testing.expect(r.success);
        if (r.normalized) |s| allocator.free(s);
    }
}

// Every item is processed exactly once, whatever the pool does with a batch.

const max_items = 1025;
const item_counts = [_]usize{ 1, 63, 64, 65, 127, 129, 1000, max_items };

/// Keeps the only worker of a test pool busy until the batch under test was
/// submitted or, with `cancelled`, until it was cancelled.
const Gate = struct {
    pool: *tp.ThreadPool,
    cancelled: bool,
    entered: std.atomic.Value(bool) = .init(false),

    fn hold(ctx_ptr: *anyopaque, _: *tp.TaskContext) void {
        const self: *Gate = @ptrCast(@alignCast(ctx_ptr));
        self.entered.store(true, .release);
        while (true) {
            const stats = self.pool.statsSnapshot();
            if (if (self.cancelled) stats.cancelled > 0 else stats.submitted > 1) return;
            std.Thread.yield() catch {};
        }
    }

    fn cancel(self: *Gate) void {
        while (self.pool.statsSnapshot().submitted < 2) std.Thread.yield() catch {};
        self.pool.shutdown(.cancel_pending, null) catch {};
    }
};

/// Runs `check` with every item count, then with a pool that takes only one
/// task of the batch, one that cancels the batch and one that is shut down.
fn checkEveryItem(check: *const fn (len: usize) anyerror!void) !void {
    defer deinitPool();
    for (item_counts) |len| {
        errdefer std.debug.print("item count {d}\n", .{len});
        try check(len);
    }
    for ([_]bool{ false, true }) |cancelled| {
        errdefer std.debug.print("batch cancelled: {}\n", .{cancelled});
        deinitPool();
        global_pool = try tp.ThreadPool.init(std.heap.page_allocator, .{
            .min_threads = 1,
            .max_threads = 1,
            .queue_capacity = if (cancelled) 128 else 2,
        });
        @atomicStore(bool, &pool_initialized, true, .release);
        const pool = getPool();
        var gate: Gate = .{ .pool = pool, .cancelled = cancelled };
        _ = try pool.submit(Gate.hold, &gate, .{});
        while (!gate.entered.load(.acquire)) std.Thread.yield() catch {};
        const canceller = if (cancelled) try std.Thread.spawn(.{}, Gate.cancel, .{&gate}) else null;
        defer if (canceller) |t| t.join();
        try check(max_items);
    }
    errdefer std.debug.print("pool shut down\n", .{});
    try check(max_items);
}

/// The URI `i` has the port `i`.
fn testInputs(buffer: *[max_items][16]u8, inputs: *[max_items][]const u8) !void {
    for (buffer, inputs, 0..) |*text, *input, i| input.* = try std.fmt.bufPrint(text, "HTTP://H:{d}/", .{i});
}

fn checkParse(len: usize) !void {
    var buffer: [max_items][16]u8 = undefined;
    var inputs: [max_items][]const u8 = undefined;
    try testInputs(&buffer, &inputs);
    var results: [max_items]ParseResult = undefined;
    @memset(&results, .{ .components = null, .success = false, .error_msg = null });
    parseUris(inputs[0..len], results[0..len]);
    for (results[0..len], 0..) |result, i| {
        try std.testing.expectEqual(i, (result.components orelse return error.NoResult).port.?);
    }
}

test "parseUris parses every URI" {
    try checkEveryItem(checkParse);
}

fn checkValidate(len: usize) !void {
    var inputs: [max_items][]const u8 = undefined;
    var results: [max_items]ValidateResult = undefined;
    for (&inputs, &results, 0..) |*input, *result, i| {
        input.* = if (i % 2 == 0) "http://h:1/" else "http://h:x/";
        result.* = .{ .valid = i % 2 != 0, .error_msg = null };
    }
    validateUris(inputs[0..len], results[0..len]);
    for (results[0..len], 0..) |result, i| {
        try std.testing.expectEqual(i % 2 == 0, result.valid);
        try std.testing.expectEqual(i % 2 == 0, result.error_msg == null);
    }
}

test "validateUris validates every URI" {
    try checkEveryItem(checkValidate);
}

fn checkNormalize(len: usize) !void {
    var buffer: [max_items][16]u8 = undefined;
    var inputs: [max_items][]const u8 = undefined;
    try testInputs(&buffer, &inputs);
    var results: [max_items]NormalizeResult = undefined;
    @memset(&results, .{ .normalized = null, .success = false, .error_msg = null });
    // A URI normalized twice would leak its first result.
    normalizeUris(std.testing.allocator, inputs[0..len], results[0..len]);
    defer for (results[0..len]) |result| if (result.normalized) |text| std.testing.allocator.free(text);
    for (results[0..len], 0..) |result, i| {
        if (i == 80) continue; // The default port is removed.
        var expected: [16]u8 = undefined;
        try std.testing.expectEqualStrings(
            try std.fmt.bufPrint(&expected, "http://h:{d}/", .{i}),
            result.normalized orelse return error.NoResult,
        );
    }
}

test "normalizeUris normalizes every URI once" {
    try checkEveryItem(checkNormalize);
}
