const std = @import("std");
const chat = @import("chat.zig");
const code = @import("code.zig");
const input = @import("input.zig");
const irc = @import("irc.zig");
const keyboard = @import("keyboard.zig");
const screen = @import("screen.zig");
const settings = @import("settings.zig");

pub var is_open = false;

var language: settings.Text(16) = .{};

// All the lines, with a \n between them. The keyboard only types ASCII, so one
// byte is one character here.
var buffer: [3000]u8 = undefined;
var len: usize = 0;
var cursor: usize = 0;
/// The column that up and down try to stay in.
var column: usize = 0;

const indent = 2; // the screen is narrow
const max_line = input.cell_buffer.len - 1; // what fits in one IRC message
const max_lines = 60; // the chat keeps 64 messages
const max_rows = 8; // so that you still see some of the chat

/// The first line on the screen.
var first_line: usize = 0;

/// Starts a code block, or goes back to the one you didn't finish.
pub fn open(new_language: []const u8) void {
    is_open = true;
    if (len == 0 or new_language.len > 0) language = .from(new_language);
}

fn close() void {
    is_open = false;
    chat.bottom = screen.rows - 1;
    chat.refresh();
}

pub fn handle(key: keyboard.Key) void {
    const start = line_start(cursor);
    const end = line_end(cursor);
    switch (key) {
        .up => return if (start > 0) move_to_line(line_start(start - 1)),
        .down => return if (end < len) move_to_line(end + 1),
        .left => cursor -|= 1,
        .right => cursor = @min(cursor + 1, len),
        .char => |char| insert(char),
        .tab => for (0..indent) |_| insert(' '),
        .enter => {
            if (std.mem.eql(u8, std.mem.trim(u8, buffer[start..end], " "), "@end")) {
                // It may be empty, and then there's nothing to send.
                if (len > end - start and !irc.can_say(line_count() + 2, len + 32)) {
                    chat.info("Your code is kept. To send it: @code, then Enter", .{});
                    return close();
                }
                cursor = end;
                delete(end - start);
                if (cursor > 0) delete(1) else if (len > 0) delete_next();
                return send();
            }
            new_line();
        },
        .backspace => {
            if (len == 0) return close();
            // Inside indentation, go back a whole step.
            const before = cursor - start;
            // Don't join two lines that are too long together.
            if (before == 0 and start > 0 and end - line_start(start - 1) > max_line) return;
            const indented = before > 0 and std.mem.allEqual(u8, buffer[start..cursor], ' ');
            delete(if (indented) (before - 1) % indent + 1 else @min(cursor, 1));
        },
        .ctrl => |char| switch (char) {
            'a' => cursor = start,
            'e' => cursor = end,
            'u' => {
                cursor = end;
                delete(end - start);
            },
            else => return,
        },
        .escape => {
            if (len > 0) chat.info("Your code is kept. To go back to it: @code", .{});
            return close();
        },
    }
    column = cursor - line_start(cursor);
}

fn line_count() usize {
    return std.mem.count(u8, buffer[0..len], "\n") + 1;
}

fn send() void {
    if (len > 0) {
        var start: [32]u8 = undefined;
        say(std.fmt.bufPrint(&start, "@code {s}", .{language.get()}) catch unreachable);
        var lines = std.mem.splitScalar(u8, buffer[0..len], '\n');
        while (lines.next()) |line| say(line);
        say("@end");
    }
    len = 0;
    cursor = 0;
    column = 0;
    close();
}

fn say(text: []const u8) void {
    if (irc.say(text)) chat.add(irc.nick(), text);
}

fn insert(char: u8) void {
    if (len == buffer.len) return;
    if (char != '\n' and line_end(cursor) - line_start(cursor) == max_line) return;
    std.mem.copyBackwards(u8, buffer[cursor + 1 .. len + 1], buffer[cursor..len]);
    buffer[cursor] = char;
    cursor += 1;
    len += 1;
}

/// Starts a line as far in as this one, or further after `{`.
fn new_line() void {
    if (std.mem.count(u8, buffer[0..len], "\n") + 1 == max_lines) {
        chat.info("A code block can have up to {d} lines.", .{max_lines});
        return chat.refresh();
    }
    const before = buffer[line_start(cursor)..cursor];
    const spaces = std.mem.indexOfNone(u8, before, " ") orelse before.len;
    const opens = before.len > 0 and std.mem.indexOfScalar(u8, "{([:", before[before.len - 1]) != null;
    insert('\n');
    for (0..spaces + if (opens) @as(usize, indent) else 0) |_| insert(' ');
}

/// Deletes what's before the cursor.
fn delete(count: usize) void {
    std.mem.copyForwards(u8, buffer[cursor - count .. len - count], buffer[cursor..len]);
    cursor -= count;
    len -= count;
}

fn delete_next() void {
    cursor += 1;
    delete(1);
}

fn move_to_line(start: usize) void {
    cursor = @min(start + column, line_end(start));
}

fn line_start(index: usize) usize {
    return if (std.mem.lastIndexOfScalar(u8, buffer[0..index], '\n')) |before| before + 1 else 0;
}

fn line_end(index: usize) usize {
    return std.mem.indexOfScalarPos(u8, buffer[0..len], index, '\n') orelse len;
}

pub fn draw() void {
    const count = std.mem.count(u8, buffer[0..len], "\n") + 1;
    const current = std.mem.count(u8, buffer[0..cursor], "\n");

    // The first row says what this is.
    const rows: usize = @min(count, max_rows - 1);
    const top = screen.rows - rows;
    if (chat.bottom != top - 1) {
        chat.bottom = top - 1;
        chat.refresh();
    }
    draw_title(top - 1, current + 1, count);

    // Only move the lines when the cursor would leave the screen.
    first_line = @min(first_line, count - rows, current);
    first_line = @max(first_line, (current + 1) -| rows);

    const in_line = cursor - line_start(cursor);
    const first_column = (in_line + 1) -| screen.cols;

    const known = code.find(language.get());
    var state: code.State = .normal;
    var lines = std.mem.splitScalar(u8, buffer[0..len], '\n');
    var index: usize = 0;
    while (lines.next()) |line| : (index += 1) {
        if (index == first_line + rows) break;
        var cells: screen.Cells = .{ .buffer = &input.cell_buffer };
        state = code.line(&cells, line, known, state);
        if (index < first_line) continue;

        cells.put(' ', .{ .background = .bar });
        if (index == current) {
            const under = &input.cell_buffer[in_line].style;
            under.background = under.color;
            under.color = .bg;
        }
        const visible = cells.items()[@min(first_column, cells.len)..];
        screen.draw(top + index - first_line, visible, .bar);
    }
}

fn draw_title(row: usize, line: usize, count: usize) void {
    var row_buffer: [screen.cols]screen.Cell = undefined;
    var cells: screen.Cells = .{ .buffer = &row_buffer };
    cells.write("@code ", .{ .color = .orange, .background = .bar });
    cells.write(language.get(), .{ .color = .orange, .background = .bar });

    var end_buffer: [32]u8 = undefined;
    const end = std.fmt.bufPrint(&end_buffer, " {d}/{d}, @end sends ", .{ line, count }) catch unreachable;
    while (cells.len < screen.cols - end.len) cells.put(' ', .{ .background = .bar });
    cells.write(end, .{ .color = .dim, .background = .bar });
    screen.draw(row, cells.items(), .bar);
}
