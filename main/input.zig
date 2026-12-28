const std = @import("std");
const chat = @import("chat.zig");
const code = @import("code.zig");
const keyboard = @import("keyboard.zig");
const norg = @import("norg.zig");
const screen = @import("screen.zig");

// The keyboard only types ASCII, so one byte is one character here.
var buffer: [400]u8 = undefined;
var len: usize = 0;
var cursor: usize = 0;

const indent = 2; // the screen is narrow

var cell_buffer: [buffer.len + 1]screen.Cell = undefined;

/// Handles a key. Returns the text when Enter sends it, good until the next key.
pub fn handle(key: keyboard.Key) ?[]const u8 {
    switch (key) {
        .char => |char| insert(char),
        .tab => for (0..indent) |_| insert(' '),
        .backspace => {
            // Inside indentation, go back a whole step.
            const indented = cursor > 0 and std.mem.allEqual(u8, buffer[0..cursor], ' ');
            const count = if (indented) (cursor - 1) % indent + 1 else @min(cursor, 1);
            std.mem.copyForwards(u8, buffer[cursor - count .. len - count], buffer[cursor..len]);
            cursor -= count;
            len -= count;
        },
        .left => cursor -|= 1,
        .right => cursor = @min(cursor + 1, len),
        .ctrl => |char| switch (char) {
            'a' => cursor = 0,
            'e' => cursor = len,
            'u' => {
                len = 0;
                cursor = 0;
            },
            else => {},
        },
        .enter => {
            const text = buffer[0..len];
            len = 0;
            cursor = 0;
            return text;
        },
        .up, .down, .escape => {},
    }
    return null;
}

pub fn is_empty() bool {
    return len == 0;
}

/// Replaces what's typed.
pub fn set(text: []const u8) void {
    len = @min(text.len, buffer.len);
    cursor = len;
    std.mem.copyForwards(u8, buffer[0..len], text[0..len]);
}

/// Starts a new line of code as far in as the last one, or further after `{`.
pub fn indent_like(last: []const u8) void {
    const spaces = std.mem.indexOfNone(u8, last, " ") orelse last.len;
    const opens = last.len > 0 and std.mem.indexOfScalar(u8, "{([:", last[last.len - 1]) != null;
    const total = spaces + if (opens) @as(usize, indent) else 0;
    for (0..total) |_| insert(' ');
}

fn insert(char: u8) void {
    if (len == buffer.len) return;
    std.mem.copyBackwards(u8, buffer[cursor + 1 .. len + 1], buffer[cursor..len]);
    buffer[cursor] = char;
    cursor += 1;
    len += 1;
}

pub fn draw(nick: []const u8) void {
    var cells: screen.Cells = .{ .buffer = &cell_buffer };
    const text = buffer[0..len];
    if (chat.open_block(nick)) |block| {
        _ = code.line(&cells, text, block.language, block.state);
    } else {
        norg.line(&cells, text, .{ .background = .bar }, .show);
    }
    cells.put(' ', .{ .background = .bar });

    const under = &cell_buffer[cursor].style;
    under.background = under.color;
    under.color = .bg;

    // Long lines slide so that the cursor stays visible.
    const prompt = "> ";
    const room = screen.cols - prompt.len;
    const first = if (cursor < room) 0 else cursor - room + 1;

    var row_buffer: [screen.cols]screen.Cell = undefined;
    var row: screen.Cells = .{ .buffer = &row_buffer };
    row.write(prompt, .{ .color = .orange, .background = .bar });
    for (cells.items()[first..]) |cell| row.put(cell.char, cell.style);
    screen.draw(screen.rows - 1, row.items(), .bar);
}
