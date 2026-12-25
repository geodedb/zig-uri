//! RFC 3986 Test Vectors
//!
//! This file contains test vectors from RFC 3986 and additional comprehensive
//! tests for URI parsing compliance.
//!
//! Reference: https://www.rfc-editor.org/rfc/rfc3986

const std = @import("std");
const uri = @import("uri");

// =============================================================================
// RFC 3986 Section 1.1.2 - Example URIs
// =============================================================================

test "RFC 3986 Section 1.1.2 - Example URIs" {
    // ftp://ftp.is.co.za/rfc/rfc1808.txt
    {
        const parsed = try uri.parse("ftp://ftp.is.co.za/rfc/rfc1808.txt");
        try std.testing.expectEqualStrings("ftp", parsed.scheme.?);
        try std.testing.expectEqualStrings("ftp.is.co.za", parsed.host.?);
        try std.testing.expectEqualStrings("/rfc/rfc1808.txt", parsed.path);
    }

    // http://www.ietf.org/rfc/rfc2396.txt
    {
        const parsed = try uri.parse("http://www.ietf.org/rfc/rfc2396.txt");
        try std.testing.expectEqualStrings("http", parsed.scheme.?);
        try std.testing.expectEqualStrings("www.ietf.org", parsed.host.?);
        try std.testing.expectEqualStrings("/rfc/rfc2396.txt", parsed.path);
    }

    // ldap://[2001:db8::7]/c=GB?objectClass?one
    {
        const parsed = try uri.parse("ldap://[2001:db8::7]/c=GB?objectClass?one");
        try std.testing.expectEqualStrings("ldap", parsed.scheme.?);
        try std.testing.expectEqualStrings("[2001:db8::7]", parsed.host.?);
        try std.testing.expectEqualStrings("/c=GB", parsed.path);
        try std.testing.expectEqualStrings("objectClass?one", parsed.query.?);
    }

    // mailto:John.Doe@example.com
    {
        const parsed = try uri.parse("mailto:John.Doe@example.com");
        try std.testing.expectEqualStrings("mailto", parsed.scheme.?);
        try std.testing.expectEqualStrings("John.Doe@example.com", parsed.path);
    }

    // news:comp.infosystems.www.servers.unix
    {
        const parsed = try uri.parse("news:comp.infosystems.www.servers.unix");
        try std.testing.expectEqualStrings("news", parsed.scheme.?);
        try std.testing.expectEqualStrings("comp.infosystems.www.servers.unix", parsed.path);
    }

    // tel:+1-816-555-1212
    {
        const parsed = try uri.parse("tel:+1-816-555-1212");
        try std.testing.expectEqualStrings("tel", parsed.scheme.?);
        try std.testing.expectEqualStrings("+1-816-555-1212", parsed.path);
    }

    // telnet://192.0.2.16:80/
    {
        const parsed = try uri.parse("telnet://192.0.2.16:80/");
        try std.testing.expectEqualStrings("telnet", parsed.scheme.?);
        try std.testing.expectEqualStrings("192.0.2.16", parsed.host.?);
        try std.testing.expectEqual(@as(u16, 80), parsed.port.?);
        try std.testing.expectEqualStrings("/", parsed.path);
    }

    // urn:oasis:names:specification:docbook:dtd:xml:4.1.2
    {
        const parsed = try uri.parse("urn:oasis:names:specification:docbook:dtd:xml:4.1.2");
        try std.testing.expectEqualStrings("urn", parsed.scheme.?);
        try std.testing.expectEqualStrings("oasis:names:specification:docbook:dtd:xml:4.1.2", parsed.path);
    }
}

// =============================================================================
// RFC 3986 Section 3 - Syntax Components
// =============================================================================

test "RFC 3986 Section 3 - URI with all components" {
    // foo://example.com:8042/over/there?name=ferret#nose
    const parsed = try uri.parse("foo://example.com:8042/over/there?name=ferret#nose");
    try std.testing.expectEqualStrings("foo", parsed.scheme.?);
    try std.testing.expectEqualStrings("example.com", parsed.host.?);
    try std.testing.expectEqual(@as(u16, 8042), parsed.port.?);
    try std.testing.expectEqualStrings("/over/there", parsed.path);
    try std.testing.expectEqualStrings("name=ferret", parsed.query.?);
    try std.testing.expectEqualStrings("nose", parsed.fragment.?);
}

test "RFC 3986 Section 3 - URN example" {
    // urn:example:animal:ferret:nose
    const parsed = try uri.parse("urn:example:animal:ferret:nose");
    try std.testing.expectEqualStrings("urn", parsed.scheme.?);
    try std.testing.expectEqualStrings("example:animal:ferret:nose", parsed.path);
}

// =============================================================================
// RFC 3986 Section 3.1 - Scheme
// =============================================================================

test "RFC 3986 Section 3.1 - Valid schemes" {
    // scheme = ALPHA *( ALPHA / DIGIT / "+" / "-" / "." )
    const valid_schemes = [_][]const u8{
        "http://example.com",
        "HTTP://example.com", // Schemes are case-insensitive
        "h123://example.com",
        "scheme+plus://example.com",
        "scheme-minus://example.com",
        "scheme.dot://example.com",
        "a://example.com", // Single letter
        "A1b2C3://example.com",
    };

    for (valid_schemes) |test_uri| {
        const parsed = try uri.parse(test_uri);
        try std.testing.expect(parsed.scheme != null);
    }
}

// =============================================================================
// RFC 3986 Section 3.2 - Authority
// =============================================================================

test "RFC 3986 Section 3.2 - Authority parsing" {
    // With userinfo
    {
        const parsed = try uri.parse("http://user@host.com/path");
        try std.testing.expectEqualStrings("user", parsed.userinfo.?);
        try std.testing.expectEqualStrings("host.com", parsed.host.?);
    }

    // With userinfo containing password
    {
        const parsed = try uri.parse("http://user:password@host.com/path");
        try std.testing.expectEqualStrings("user:password", parsed.userinfo.?);
        try std.testing.expectEqualStrings("host.com", parsed.host.?);
    }

    // Host only
    {
        const parsed = try uri.parse("http://host.com/path");
        try std.testing.expect(parsed.userinfo == null);
        try std.testing.expectEqualStrings("host.com", parsed.host.?);
    }

    // With port
    {
        const parsed = try uri.parse("http://host.com:8080/path");
        try std.testing.expectEqualStrings("host.com", parsed.host.?);
        try std.testing.expectEqual(@as(u16, 8080), parsed.port.?);
    }

    // Full authority
    {
        const parsed = try uri.parse("http://user:pass@host.com:8080/path");
        try std.testing.expectEqualStrings("user:pass", parsed.userinfo.?);
        try std.testing.expectEqualStrings("host.com", parsed.host.?);
        try std.testing.expectEqual(@as(u16, 8080), parsed.port.?);
    }
}

// =============================================================================
// RFC 3986 Section 3.2.2 - Host
// =============================================================================

test "RFC 3986 Section 3.2.2 - IPv4 hosts" {
    const ipv4_uris = [_][]const u8{
        "http://192.168.1.1/path",
        "http://10.0.0.1:8080/",
        "http://127.0.0.1/",
        "http://255.255.255.255/",
    };

    for (ipv4_uris) |test_uri| {
        const parsed = try uri.parse(test_uri);
        try std.testing.expect(parsed.host != null);
    }
}

test "RFC 3986 Section 3.2.2 - IPv6 hosts" {
    const ipv6_uris = [_]struct { input: []const u8, expected_host: []const u8 }{
        .{ .input = "http://[::1]/path", .expected_host = "[::1]" },
        .{ .input = "http://[2001:db8::1]/", .expected_host = "[2001:db8::1]" },
        .{ .input = "http://[::ffff:192.168.1.1]/", .expected_host = "[::ffff:192.168.1.1]" },
        .{ .input = "http://[fe80::1%25eth0]/", .expected_host = "[fe80::1%25eth0]" }, // Zone ID
        .{ .input = "http://[::1]:8080/path", .expected_host = "[::1]" },
    };

    for (ipv6_uris) |tc| {
        const parsed = try uri.parse(tc.input);
        try std.testing.expectEqualStrings(tc.expected_host, parsed.host.?);
    }
}

test "RFC 3986 Section 3.2.2 - Registered names" {
    const registered_names = [_][]const u8{
        "http://example.com/",
        "http://www.example.org/",
        "http://sub.domain.example.co.uk/",
        "http://localhost/",
        "http://myhost/",
    };

    for (registered_names) |test_uri| {
        const parsed = try uri.parse(test_uri);
        try std.testing.expect(parsed.host != null);
    }
}

// =============================================================================
// RFC 3986 Section 3.3 - Path
// =============================================================================

test "RFC 3986 Section 3.3 - Path variants" {
    // path-abempty (begins with "/" or is empty)
    {
        const parsed = try uri.parse("http://example.com");
        try std.testing.expectEqualStrings("", parsed.path);
    }
    {
        const parsed = try uri.parse("http://example.com/");
        try std.testing.expectEqualStrings("/", parsed.path);
    }
    {
        const parsed = try uri.parse("http://example.com/a/b/c");
        try std.testing.expectEqualStrings("/a/b/c", parsed.path);
    }

    // path-absolute (begins with "/" but not "//")
    {
        const parsed = try uri.parse("/path/to/resource");
        try std.testing.expectEqualStrings("/path/to/resource", parsed.path);
    }

    // path-rootless (begins with a segment)
    {
        const parsed = try uri.parse("mailto:user@example.com");
        try std.testing.expectEqualStrings("user@example.com", parsed.path);
    }

    // path-empty
    {
        const parsed = try uri.parse("http://example.com?query");
        try std.testing.expectEqualStrings("", parsed.path);
    }
}

// =============================================================================
// RFC 3986 Section 3.4 - Query
// =============================================================================

test "RFC 3986 Section 3.4 - Query component" {
    {
        const parsed = try uri.parse("http://example.com?query");
        try std.testing.expectEqualStrings("query", parsed.query.?);
    }
    {
        const parsed = try uri.parse("http://example.com?key=value");
        try std.testing.expectEqualStrings("key=value", parsed.query.?);
    }
    {
        const parsed = try uri.parse("http://example.com?key1=value1&key2=value2");
        try std.testing.expectEqualStrings("key1=value1&key2=value2", parsed.query.?);
    }
    {
        const parsed = try uri.parse("http://example.com?");
        try std.testing.expectEqualStrings("", parsed.query.?);
    }
}

// =============================================================================
// RFC 3986 Section 3.5 - Fragment
// =============================================================================

test "RFC 3986 Section 3.5 - Fragment component" {
    {
        const parsed = try uri.parse("http://example.com#fragment");
        try std.testing.expectEqualStrings("fragment", parsed.fragment.?);
    }
    {
        const parsed = try uri.parse("http://example.com/path#section1");
        try std.testing.expectEqualStrings("section1", parsed.fragment.?);
    }
    {
        const parsed = try uri.parse("http://example.com?query#frag");
        try std.testing.expectEqualStrings("frag", parsed.fragment.?);
    }
    {
        const parsed = try uri.parse("http://example.com#");
        try std.testing.expectEqualStrings("", parsed.fragment.?);
    }
}

// =============================================================================
// RFC 3986 Section 5.4 - Reference Resolution Examples
// =============================================================================

test "RFC 3986 Section 5.4.1 - Normal examples" {
    const allocator = std.testing.allocator;

    // Base URI: "http://a/b/c/d;p?q"
    const base = try uri.parse("http://a/b/c/d;p?q");

    const test_cases = [_]struct { reference: []const u8, expected_path: []const u8 }{
        // Normal examples
        .{ .reference = "g:h", .expected_path = "h" }, // Different scheme
        .{ .reference = "g", .expected_path = "/b/c/g" },
        .{ .reference = "./g", .expected_path = "/b/c/g" },
        .{ .reference = "g/", .expected_path = "/b/c/g/" },
        .{ .reference = "/g", .expected_path = "/g" },
        .{ .reference = "//g", .expected_path = "" }, // Authority change
        .{ .reference = "?y", .expected_path = "/b/c/d;p" },
        .{ .reference = "g?y", .expected_path = "/b/c/g" },
        .{ .reference = "#s", .expected_path = "/b/c/d;p" },
        .{ .reference = "g#s", .expected_path = "/b/c/g" },
        .{ .reference = "g?y#s", .expected_path = "/b/c/g" },
        .{ .reference = ";x", .expected_path = "/b/c/;x" },
        .{ .reference = "g;x", .expected_path = "/b/c/g;x" },
        .{ .reference = "g;x?y#s", .expected_path = "/b/c/g;x" },
        .{ .reference = "", .expected_path = "/b/c/d;p" },
        .{ .reference = ".", .expected_path = "/b/c/" },
        .{ .reference = "./", .expected_path = "/b/c/" },
        .{ .reference = "..", .expected_path = "/b/" },
        .{ .reference = "../", .expected_path = "/b/" },
        .{ .reference = "../g", .expected_path = "/b/g" },
        .{ .reference = "../..", .expected_path = "/" },
        .{ .reference = "../../", .expected_path = "/" },
        .{ .reference = "../../g", .expected_path = "/g" },
    };

    for (test_cases) |tc| {
        const ref = try uri.parse(tc.reference);
        var resolved = try uri.resolve(allocator, base, ref);
        defer resolved.deinit(allocator);
        try std.testing.expectEqualStrings(tc.expected_path, resolved.path);
    }
}

test "RFC 3986 Section 5.4.2 - Abnormal examples" {
    const allocator = std.testing.allocator;

    // Base URI: "http://a/b/c/d;p?q"
    const base = try uri.parse("http://a/b/c/d;p?q");

    const test_cases = [_]struct { reference: []const u8, expected_path: []const u8 }{
        // Abnormal examples - going above root
        .{ .reference = "../../../g", .expected_path = "/g" },
        .{ .reference = "../../../../g", .expected_path = "/g" },
        // Abnormal examples - removing dot segments
        .{ .reference = "/./g", .expected_path = "/g" },
        .{ .reference = "/../g", .expected_path = "/g" },
        .{ .reference = "g.", .expected_path = "/b/c/g." },
        .{ .reference = ".g", .expected_path = "/b/c/.g" },
        .{ .reference = "g..", .expected_path = "/b/c/g.." },
        .{ .reference = "..g", .expected_path = "/b/c/..g" },
    };

    for (test_cases) |tc| {
        const ref = try uri.parse(tc.reference);
        var resolved = try uri.resolve(allocator, base, ref);
        defer resolved.deinit(allocator);
        try std.testing.expectEqualStrings(tc.expected_path, resolved.path);
    }
}

// =============================================================================
// Additional Comprehensive Tests
// =============================================================================

test "Edge case - empty components" {
    // Empty query
    {
        const parsed = try uri.parse("http://example.com?");
        try std.testing.expectEqualStrings("", parsed.query.?);
    }
    // Empty fragment
    {
        const parsed = try uri.parse("http://example.com#");
        try std.testing.expectEqualStrings("", parsed.fragment.?);
    }
    // Empty path with query
    {
        const parsed = try uri.parse("http://example.com?query");
        try std.testing.expectEqualStrings("", parsed.path);
    }
}

test "Edge case - special characters in query and fragment" {
    // These characters are allowed in query/fragment without encoding
    {
        const parsed = try uri.parse("http://example.com?a=b&c=d");
        try std.testing.expectEqualStrings("a=b&c=d", parsed.query.?);
    }
    {
        const parsed = try uri.parse("http://example.com#section/subsection");
        try std.testing.expectEqualStrings("section/subsection", parsed.fragment.?);
    }
}

test "Edge case - multiple colons in path" {
    const parsed = try uri.parse("urn:isbn:0451450523");
    try std.testing.expectEqualStrings("urn", parsed.scheme.?);
    try std.testing.expectEqualStrings("isbn:0451450523", parsed.path);
}

test "Common web URIs" {
    // HTTPS with path and query
    {
        const parsed = try uri.parse("https://www.example.com/search?q=zig+language");
        try std.testing.expectEqualStrings("https", parsed.scheme.?);
        try std.testing.expectEqualStrings("www.example.com", parsed.host.?);
        try std.testing.expectEqualStrings("/search", parsed.path);
        try std.testing.expectEqualStrings("q=zig+language", parsed.query.?);
    }

    // File URI (host is empty string for file:///)
    {
        const parsed = try uri.parse("file:///home/user/document.txt");
        try std.testing.expectEqualStrings("file", parsed.scheme.?);
        // file:/// has empty authority, so host may be null or empty
        // depending on implementation
        try std.testing.expectEqualStrings("/home/user/document.txt", parsed.path);
    }

    // Data URI
    {
        const parsed = try uri.parse("data:text/plain;base64,SGVsbG8gV29ybGQh");
        try std.testing.expectEqualStrings("data", parsed.scheme.?);
        try std.testing.expectEqualStrings("text/plain;base64,SGVsbG8gV29ybGQh", parsed.path);
    }
}

test "Port boundary values" {
    // Minimum port
    {
        const parsed = try uri.parse("http://example.com:0/");
        try std.testing.expectEqual(@as(u16, 0), parsed.port.?);
    }
    // Maximum port
    {
        const parsed = try uri.parse("http://example.com:65535/");
        try std.testing.expectEqual(@as(u16, 65535), parsed.port.?);
    }
    // Common ports
    {
        const parsed = try uri.parse("http://example.com:80/");
        try std.testing.expectEqual(@as(u16, 80), parsed.port.?);
    }
    {
        const parsed = try uri.parse("https://example.com:443/");
        try std.testing.expectEqual(@as(u16, 443), parsed.port.?);
    }
}

test "Uri.format reconstructs URI correctly" {
    const test_uris = [_][]const u8{
        "http://example.com",
        "http://example.com/",
        "http://example.com/path",
        "http://example.com/path?query",
        "http://example.com/path?query#frag",
        "http://user@example.com/",
        "http://user:pass@example.com/",
        "http://example.com:8080/",
        "https://user:pass@example.com:8080/path/to/resource?key=value#section",
    };

    var buf: [512]u8 = undefined;
    for (test_uris) |test_uri| {
        const parsed = try uri.parse(test_uri);
        const formatted = try std.fmt.bufPrint(&buf, "{f}", .{parsed});
        try std.testing.expectEqualStrings(test_uri, formatted);
    }
}

// =============================================================================
// Resolution and recomposition (RFC 3986 Sections 5.2 - 5.4)
// =============================================================================

const Resolution = struct { base: []const u8, reference: []const u8, expected: []const u8 };

fn expectResolutions(cases: []const Resolution) !void {
    const allocator = std.testing.allocator;
    for (cases) |case| {
        errdefer std.debug.print("base '{s}', reference '{s}'\n", .{ case.base, case.reference });
        const base = try uri.parse(case.base);
        const reference = try uri.parse(case.reference);
        var resolved = try uri.resolve(allocator, base, reference);
        defer resolved.deinit(allocator);
        try std.testing.expectEqualStrings(case.expected, resolved.raw);
        // Where the target can be parsed at all, it has the same authority.
        const again = uri.parse(resolved.raw) catch continue;
        try std.testing.expectEqual(resolved.hasAuthority(), again.hasAuthority());
        try std.testing.expectEqualDeep(resolved.authority(), again.authority());
    }
}

test "RFC 3986 Section 5.4 - every example" {
    const base = "http://a/b/c/d;p?q";
    const examples = [_][2][]const u8{
        // 5.4.1 Normal examples
        .{ "g:h", "g:h" },
        .{ "g", "http://a/b/c/g" },
        .{ "./g", "http://a/b/c/g" },
        .{ "g/", "http://a/b/c/g/" },
        .{ "/g", "http://a/g" },
        .{ "//g", "http://g" },
        .{ "?y", "http://a/b/c/d;p?y" },
        .{ "g?y", "http://a/b/c/g?y" },
        .{ "#s", "http://a/b/c/d;p?q#s" },
        .{ "g#s", "http://a/b/c/g#s" },
        .{ "g?y#s", "http://a/b/c/g?y#s" },
        .{ ";x", "http://a/b/c/;x" },
        .{ "g;x", "http://a/b/c/g;x" },
        .{ "g;x?y#s", "http://a/b/c/g;x?y#s" },
        .{ "", "http://a/b/c/d;p?q" },
        .{ ".", "http://a/b/c/" },
        .{ "./", "http://a/b/c/" },
        .{ "..", "http://a/b/" },
        .{ "../", "http://a/b/" },
        .{ "../g", "http://a/b/g" },
        .{ "../..", "http://a/" },
        .{ "../../", "http://a/" },
        .{ "../../g", "http://a/g" },
        // 5.4.2 Abnormal examples
        .{ "../../../g", "http://a/g" },
        .{ "../../../../g", "http://a/g" },
        .{ "/./g", "http://a/g" },
        .{ "/../g", "http://a/g" },
        .{ "g.", "http://a/b/c/g." },
        .{ ".g", "http://a/b/c/.g" },
        .{ "g..", "http://a/b/c/g.." },
        .{ "..g", "http://a/b/c/..g" },
        .{ "./../g", "http://a/b/g" },
        .{ "./g/.", "http://a/b/c/g/" },
        .{ "g/./h", "http://a/b/c/g/h" },
        .{ "g/../h", "http://a/b/c/h" },
        .{ "g;x=1/./y", "http://a/b/c/g;x=1/y" },
        .{ "g;x=1/../y", "http://a/b/c/y" },
        .{ "g?y/./x", "http://a/b/c/g?y/./x" },
        .{ "g?y/../x", "http://a/b/c/g?y/../x" },
        .{ "g#s/./x", "http://a/b/c/g#s/./x" },
        .{ "g#s/../x", "http://a/b/c/g#s/../x" },
        .{ "http:g", "http:g" },
    };
    for (examples) |example| {
        try expectResolutions(&.{.{ .base = base, .reference = example[0], .expected = example[1] }});
    }
}

test "RFC 3986 Section 5.3 - an empty authority is not a missing one" {
    try expectResolutions(&.{
        .{ .base = "file:///a/b", .reference = "c", .expected = "file:///a/c" },
        .{ .base = "file:///a/b", .reference = "/c", .expected = "file:///c" },
        .{ .base = "file:///a/b", .reference = "?q", .expected = "file:///a/b?q" },
        .{ .base = "file:///a/b", .reference = "", .expected = "file:///a/b" },
        .{ .base = "file://", .reference = "c", .expected = "file:///c" },
        .{ .base = "http://h/x", .reference = "///a", .expected = "http:///a" },
        .{ .base = "http://h/x", .reference = "//", .expected = "http://" },
        .{ .base = "http://h/x", .reference = "//:80", .expected = "http://:80" },
        .{ .base = "http://h/x", .reference = "//u@/p", .expected = "http://u@/p" },
        .{ .base = "http://h/x", .reference = "file:///a", .expected = "file:///a" },
    });

    const allocator = std.testing.allocator;
    const empty = try uri.parse("http://u@:80/p");
    // A caller that requires a host still finds none.
    try std.testing.expect(empty.host == null);
    try std.testing.expect(empty.hasAuthority());
    try std.testing.expectEqualStrings("u@:80", empty.authority().?);
    try std.testing.expectEqualStrings("", (try uri.parse("file:///a")).authority().?);
    try std.testing.expect(!(try uri.parse("file:/a")).hasAuthority());
    try std.testing.expect((try uri.parse("file:/a")).authority() == null);

    var copy = try empty.dupe(allocator);
    defer copy.deinit(allocator);
    try std.testing.expect(copy.hasAuthority());

    for ([_][2][]const u8{
        .{ "FILE:///a/./b", "file:///a/b" },
        .{ "file://", "file:///" },
        .{ "http://:80/", "http:///" },
        .{ "http://u@/", "http://u@/" },
    }) |case| {
        var normalized = try uri.normalize(allocator, try uri.parse(case[0]));
        defer normalized.deinit(allocator);
        try std.testing.expectEqualStrings(case[1], normalized.raw);
    }
}

test "RFC 3986 Section 5.2.2 - an empty reference keeps the base path" {
    try expectResolutions(&.{
        .{ .base = "http://h/a/../b", .reference = "", .expected = "http://h/a/../b" },
        .{ .base = "http://h/a/./b?x", .reference = "?y", .expected = "http://h/a/./b?y" },
        .{ .base = "http://h/a/./b?x", .reference = "#f", .expected = "http://h/a/./b?x#f" },
        .{ .base = "http://h/a/../b", .reference = "c", .expected = "http://h/c" },
    });
}

test "RFC 3986 Section 3.3 - a path never becomes an authority or a scheme" {
    try expectResolutions(&.{
        .{ .base = "a:b", .reference = "../..//", .expected = "a:/" },
        .{ .base = "x:y", .reference = "a:b/../..//", .expected = "a:/.//" },
        .{ .base = "a:/x", .reference = "/.//h/p", .expected = "a:/.//h/p" },
        .{ .base = "a:/x", .reference = "/..//h/p", .expected = "a:/.//h/p" },
        // With an authority, the path may start with "//".
        .{ .base = "http://a/x", .reference = "/.//h/p", .expected = "http://a//h/p" },
        .{ .base = "file:///x", .reference = "/.//h/p", .expected = "file:////h/p" },
        .{ .base = "/x", .reference = "/.//h/p", .expected = "/.//h/p" },
        .{ .base = "x", .reference = "./a:b", .expected = "./a:b" },
    });

    const allocator = std.testing.allocator;
    for ([_][2][]const u8{
        .{ "a:b/../..//h", "a:/.//h" },
        .{ "a:/.//h", "a:/.//h" },
        .{ "/.//h/p", "/.//h/p" },
        .{ "./a:b", "./a:b" },
        .{ "x/../a:b", "/a:b" },
        .{ "./a/b:c", "a/b:c" },
        .{ "./1:b", "1:b" },
    }) |case| {
        errdefer std.debug.print("input '{s}'\n", .{case[0]});
        var once = try uri.normalize(allocator, try uri.parse(case[0]));
        defer once.deinit(allocator);
        try std.testing.expectEqualStrings(case[1], once.raw);
        var twice = try uri.normalize(allocator, try uri.parse(once.raw));
        defer twice.deinit(allocator);
        try std.testing.expectEqualStrings(case[1], twice.raw);
    }
}

test "RFC 8141 - the path of a URN ends before its query and fragment" {
    const parsed = try uri.parse("urn:example:a?+r?=q#f");
    try std.testing.expectEqualStrings("example:a", parsed.path);
    try std.testing.expectEqualStrings("+r?=q", parsed.query.?);
    try std.testing.expectEqualStrings("f", parsed.fragment.?);
    try std.testing.expectEqualStrings("a", parsed.urn.?.nss.?);
    try std.testing.expectEqualStrings("r", parsed.urn.?.r_component.?);
    try std.testing.expectEqualStrings("q", parsed.urn.?.q_component.?);
    try std.testing.expectEqualStrings("f", parsed.urn.?.f_component.?);

    try expectResolutions(&.{
        .{ .base = "urn:ab:c?x", .reference = "?q", .expected = "urn:ab:c?q" },
        .{ .base = "urn:ab:c?x#f", .reference = "#g", .expected = "urn:ab:c?x#g" },
        .{ .base = "urn:ab:c?x#f", .reference = "", .expected = "urn:ab:c?x" },
        .{ .base = "http://h/", .reference = "urn:ab:c?=/a/../b", .expected = "urn:ab:c?=/a/../b" },
        .{ .base = "urn:ab:c", .reference = "//h/p", .expected = "urn://h/p" },
    });

    const allocator = std.testing.allocator;
    var normalized = try uri.normalize(allocator, try uri.parse("urn:ab:c?=/a/../b"));
    defer normalized.deinit(allocator);
    try std.testing.expectEqualStrings("urn:ab:c?=/a/../b", normalized.raw);

    // A namespace identifier has at least two characters: letters, digits, "-".
    try std.testing.expectEqualStrings("ab", (try uri.parse("urn:ab:c")).urn.?.nid.?);
    for ([_][]const u8{ "urn:a:b", "urn://h", "urn://h:80", "urn://h/a:b", "urn:a?b:c" }) |input| {
        try std.testing.expectError(error.InvalidScheme, uri.parse(input));
    }
}
