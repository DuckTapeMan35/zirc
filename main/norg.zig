const std = @import("std");
const screen = @import("screen.zig");
const Cells = screen.Cells;
const Color = screen.Color;
const Style = screen.Style;

/// Messages hide the markup characters. While typing they stay, in grey.
pub const Markers = enum { hide, show };

pub fn line(out: *Cells, bytes: []const u8, base: Style, markers: Markers) void {
    const mark = with(base, .{ .color = .dim });
    const depth = detached(bytes) orelse return markup(out, bytes, base, markers);
    const rest = bytes[depth + 1 ..];

    switch (bytes[0]) {
        '*' => {
            const colors = [_]Color{ .orange, .blue, .green, .purple, .teal, .red };
            const color = colors[@min(depth, colors.len) - 1];
            out.write(bytes[0 .. depth + 1], mark);
            markup(out, rest, with(base, .{ .color = color, .bold = true }), markers);
        },
        '-' => {
            if (markers == .show) {
                out.write(bytes[0 .. depth + 1], mark);
            } else {
                for (0..(depth - 1) * 2) |_| out.put(' ', base);
                out.write("· ", with(base, .{ .color = .orange, .bold = true }));
            }
            markup(out, rest, base, markers);
        },
        else => {
            if (markers == .show) {
                out.write(bytes[0 .. depth + 1], mark);
            } else {
                for (0..depth) |_| out.put('|', with(base, .{ .color = .blue }));
                out.put(' ', base);
            }
            markup(out, rest, with(base, .{ .color = .dim, .italic = true }), markers);
        },
    }
}

/// The length of a `*`, `-` or `>` prefix that's followed by a space.
fn detached(bytes: []const u8) ?usize {
    if (bytes.len == 0 or std.mem.indexOfScalar(u8, "*->", bytes[0]) == null) return null;
    const len = std.mem.indexOfNone(u8, bytes, bytes[0..1]) orelse return null;
    return if (bytes[len] == ' ') len else null;
}

fn markup(out: *Cells, s: []const u8, style: Style, markers: Markers) void {
    const mark = with(style, .{ .color = .dim, .underline = false, .strike = false });
    // Once a modifier has nothing to close it, later ones don't either, so
    // don't keep looking. It matters on long lines.
    var unclosed: std.StaticBitSet(256) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        const close = if (opens(s, i) and !unclosed.isSet(s[i])) closing(s, i) else null;
        if (close == null and opens(s, i)) unclosed.set(s[i]);

        if (s[i] == '\\' and i + 1 < s.len) {
            if (markers == .show) out.put('\\', mark);
            const len = screen.char_len(s[i + 1 ..]);
            out.write(s[i + 1 ..][0..len], style);
            i += 1 + len;
        } else if (link(s[i..])) |found| {
            const text = with(style, .{ .color = .blue, .underline = true });
            switch (markers) {
                .show => out.write(s[i..][0..found.len], text),
                .hide => if (found.label) |label| markup(out, label, text, .hide) else out.write(found.target, text),
            }
            i += found.len;
        } else if (close) |end| {
            const inner = s[i + 1 .. end];
            if (markers == .show) out.put(s[i], mark);
            if (s[i] == '`') {
                const behind: Color = if (style.background == .bar) .bg else .bar;
                out.write(inner, with(style, .{ .color = .green, .background = behind }));
            } else {
                markup(out, inner, applied(s[i], style), markers);
            }
            if (markers == .show) out.put(s[i], mark);
            i = end + 1;
        } else {
            const len = screen.char_len(s[i..]);
            out.write(s[i..][0..len], style);
            i += len;
        }
    }
}

fn applied(modifier: u8, style: Style) Style {
    return switch (modifier) {
        '*' => with(style, .{ .bold = true }),
        '/' => with(style, .{ .italic = true }),
        '_' => with(style, .{ .underline = true }),
        '-' => with(style, .{ .strike = true }),
        '!' => with(style, .{ .spoiler = true, .color = .dim }),
        else => unreachable,
    };
}

/// Whether markup can start here.
fn opens(s: []const u8, i: usize) bool {
    if (std.mem.indexOfScalar(u8, "*/_-!`", s[i]) == null or doubled(s, i)) return false;
    if (i > 0 and !boundary(s[i - 1])) return false;
    return i + 1 < s.len and !std.ascii.isWhitespace(s[i + 1]);
}

/// Finds where markup that opens at `start` closes.
fn closing(s: []const u8, start: usize) ?usize {
    const modifier = s[start];
    var code_closes = true;
    var i = start + 1;
    while (i < s.len) : (i += 1) {
        if (modifier != '`') {
            if (s[i] == '\\') {
                i += 1;
                continue;
            }
            // Code comes first, so markup can't close inside it.
            if (s[i] == '`') {
                if (code_closes and opens(s, i)) {
                    if (closing(s, i)) |end| i = end else code_closes = false;
                }
                continue;
            }
        }
        if (s[i] != modifier or i == start + 1 or doubled(s, i)) continue;
        if (std.ascii.isWhitespace(s[i - 1])) continue;
        if (i + 1 < s.len and !boundary(s[i + 1])) continue;
        return i;
    }
    return null;
}

/// Norg treats `**` and the like as plain text.
fn doubled(s: []const u8, i: usize) bool {
    return (i > 0 and s[i - 1] == s[i]) or (i + 1 < s.len and s[i + 1] == s[i]);
}

fn boundary(char: u8) bool {
    return char < 0x80 and !std.ascii.isAlphanumeric(char);
}

const Link = struct { target: []const u8, label: ?[]const u8 = null, len: usize };

/// `{target}` or `{target}[text]`.
fn link(s: []const u8) ?Link {
    if (s[0] != '{') return null;
    const end = std.mem.indexOfScalar(u8, s, '}') orelse return null;
    if (end == 1) return null;
    const target = s[1..end];
    if (end + 1 < s.len and s[end + 1] == '[') {
        if (std.mem.indexOfScalarPos(u8, s, end, ']')) |last| {
            if (last > end + 2) return .{ .target = target, .label = s[end + 2 .. last], .len = last + 1 };
        }
    }
    return .{ .target = target, .len = end + 1 };
}

/// A copy of `style` with some fields changed.
fn with(style: Style, changes: anytype) Style {
    var new = style;
    inline for (comptime std.meta.fieldNames(@TypeOf(changes))) |name| {
        @field(new, name) = @field(changes, name);
    }
    return new;
}
