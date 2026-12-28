const keyboard = @import("keyboard.zig");
const screen = @import("screen.zig");
const Style = screen.Style;

const width = 36;
const left = (screen.cols - width) / 2;
/// What fits between the borders.
pub const cols = width - 4;
pub const max_lines = 7;

pub var is_open = false;
/// Gets the keys while the window is open.
pub var on_key: *const fn (keyboard.Key) void = undefined;

var title: []const u8 = "";
var hint: []const u8 = "";
var buffers: [max_lines][cols]screen.Cell = undefined;
var lines: [max_lines]screen.Cells = undefined;
var backgrounds: [max_lines]screen.Color = undefined;
var count: usize = 0;

const border: Style = .{ .color = .blue };

/// Starts an empty window. The hint goes in the bottom border.
pub fn open(new_title: []const u8, new_hint: []const u8) void {
    title = new_title;
    hint = new_hint;
    count = 0;
    is_open = true;
}

pub fn close() void {
    is_open = false;
}

/// Adds a line to write on.
pub fn add_line(background: screen.Color) *screen.Cells {
    lines[count] = .{ .buffer = &buffers[count] };
    backgrounds[count] = background;
    count += 1;
    return &lines[count - 1];
}

/// Moves through a list with the arrows, which work without Fn here, or j and
/// k. Returns any other key.
pub fn navigate(selected: *usize, len: usize, key: keyboard.Key) ?keyboard.Key {
    const action: keyboard.Key = switch (key) {
        .char => |char| switch (char) {
            ';', 'k' => .up,
            '.', 'j' => .down,
            '`' => .escape,
            ',' => .left,
            '/' => .right,
            else => key,
        },
        else => key,
    };
    switch (action) {
        .up => selected.* -|= 1,
        .down => if (selected.* + 1 < len) {
            selected.* += 1;
        },
        // A whole window at a time.
        .left => selected.* -|= max_lines,
        .right => selected.* = @min(selected.* + max_lines, len -| 1),
        else => return action,
    }
    return null;
}

/// The first line of a long list to show, so that the selected one is visible.
pub fn first_shown(selected: usize) usize {
    return (selected + 1) -| max_lines;
}

/// Covers part of a row, if the window is open there.
pub fn cover(row: usize, cells: *[screen.cols]screen.Cell) void {
    if (!is_open) return;
    const height = count + 2;
    const top = (screen.rows - height) / 2;
    if (row < top or row >= top + height) return;

    var out: screen.Cells = .{ .buffer = cells[left..][0..width] };
    if (row == top) {
        draw_border(&out, "┌─ ", title, "┐");
    } else if (row == top + height - 1) {
        draw_border(&out, "└─ ", hint, "┘");
    } else {
        const i = row - top - 1;
        const inside: Style = .{ .background = backgrounds[i] };
        out.write("│", border);
        out.put(' ', inside);
        for (lines[i].items()) |cell| out.put(cell.char, cell.style);
        while (out.len < width - 1) out.put(' ', inside);
        out.write("│", border);
    }
}

fn draw_border(out: *screen.Cells, start: []const u8, text: []const u8, end: []const u8) void {
    out.write(start, border);
    out.write(text, .{ .color = .orange });
    out.len = @min(out.len, width - 3); // cut a long title short
    out.put(' ', border);
    while (out.len < width - 1) out.write("─", border);
    out.write(end, border);
}
