const std = @import("std");
const screen = @import("screen.zig");
const norg = @import("norg.zig");
const code = @import("code.zig");

const max_text = 450; // about as much as fits in one IRC message
const max_nick = 32;
const top = 1;
const bottom = screen.rows - 1;

/// Info is from zirc itself.
const Kind = enum { text, code_start, code, code_end, info };

const Message = struct {
    kind: Kind,
    nick_len: u8,
    text_len: u16,
    nick_bytes: [max_nick]u8,
    text_bytes: [max_text]u8,
    language: ?*const code.Language, // only for code
    state: code.State,

    fn nick(self: *const Message) []const u8 {
        return self.nick_bytes[0..self.nick_len];
    }

    fn text(self: *const Message) []const u8 {
        return self.text_bytes[0..self.text_len];
    }
};

// The newest messages. Older ones get overwritten.
var messages: [64]Message = undefined;
pub var total: usize = 0;
var scroll: usize = 0; // rows up from the newest

// Big buffers live out here, as the stack is small.
var info_buffer: [512]u8 = undefined;

var cell_buffer: [max_text + max_nick + 8]screen.Cell = undefined;

pub fn add(nick: []const u8, text: []const u8) void {
    const message = &messages[total % messages.len];
    const block = open_block(nick);
    message.language = if (block) |open| open.language else null;
    message.state = if (block) |open| open.state else .normal;

    message.kind = if (block != null)
        (if (std.mem.eql(u8, std.mem.trim(u8, text, " "), "@end")) .code_end else .code)
    else if (is_code_start(text))
        .code_start
    else
        .text;

    store(message, nick, text);
}

pub fn is_code_start(text: []const u8) bool {
    return std.mem.eql(u8, text, "@code") or std.mem.startsWith(u8, text, "@code ");
}

/// Adds a line from zirc itself.
pub fn info(comptime fmt: []const u8, args: anytype) void {
    const message = &messages[total % messages.len];
    message.kind = .info;
    message.language = null;
    message.state = .normal;
    store(message, "", std.fmt.bufPrint(&info_buffer, fmt, args) catch "(too long to show)");
}

fn store(message: *Message, nick: []const u8, text: []const u8) void {
    message.nick_len = @intCast(@min(nick.len, max_nick));
    message.text_len = @intCast(@min(text.len, max_text));
    @memcpy(message.nick_bytes[0..message.nick_len], nick[0..message.nick_len]);
    @memcpy(message.text_bytes[0..message.text_len], text[0..message.text_len]);
    total += 1;
}

/// The language of a code block, and what its next line starts inside of.
pub const Block = struct { language: ?*const code.Language, state: code.State };

/// This person's code block, if they have one open. People can overlap, so
/// only their own last message counts.
pub fn open_block(nick: []const u8) ?Block {
    var back: usize = 1;
    while (get(back)) |message| : (back += 1) {
        if (!std.mem.eql(u8, message.nick(), nick)) continue;
        return switch (message.kind) {
            .code_start => .{ .language = code.find(language_name(message)), .state = .normal },
            .code => .{
                .language = message.language,
                .state = code.line(null, message.text(), message.language, message.state),
            },
            .text, .code_end, .info => null,
        };
    }
    return null;
}

/// Calls `send` with every line of the code block this person just finished.
pub fn finished_block(nick: []const u8, send: *const fn ([]const u8) bool) void {
    var back: usize = 1;
    while (get(back)) |message| : (back += 1) {
        if (message.kind == .code_start and std.mem.eql(u8, message.nick(), nick)) break;
    } else return info("That's too much code to send at once.", .{});

    // Stopping halfway adds a message, so look at them by their place in all.
    const end = total;
    for (end - back..end) |index| {
        const message = &messages[index % messages.len];
        if (std.mem.eql(u8, message.nick(), nick) and !send(message.text())) return;
    }
}

/// Removes the last line of your open code block, so you can edit it again.
pub fn take_back(nick: []const u8) ?[]const u8 {
    const message = get(1) orelse return null;
    if (open_block(nick) == null or !std.mem.eql(u8, message.nick(), nick)) return null;
    total -= 1;
    return message.text();
}

fn language_name(message: *const Message) []const u8 {
    return std.mem.trim(u8, message.text()["@code".len..], " ");
}

/// The message `back` places from the end, starting at 1.
fn get(back: usize) ?*const Message {
    if (back > @min(total, messages.len)) return null;
    return &messages[(total - back) % messages.len];
}

pub fn scroll_up() void {
    scroll += 1;
    if (!draw()) scroll_down(); // already at the oldest message
}

pub fn scroll_down() void {
    scroll -|= 1;
    _ = draw();
}

pub fn scroll_to_end() void {
    scroll = 0;
    refresh();
}

/// Redraws after something new came in.
pub fn refresh() void {
    _ = draw();
}

/// Draws from the bottom up. Returns false if there was room left at the top.
fn draw() bool {
    var row: usize = bottom;
    var skip = scroll;
    var back: usize = 1;
    while (get(back)) |message| : (back += 1) {
        if (message.kind == .code_end) continue;

        var cells: screen.Cells = .{ .buffer = &cell_buffer };
        const background = layout(&cells, message);

        // Where each row of this message starts.
        var starts: [64]usize = undefined;
        var count: usize = 0;
        var start: usize = 0;
        while (count == 0 or (start < cells.len and count < starts.len)) {
            starts[count] = start;
            count += 1;
            start += row_len(cells.items()[start..], words(message));
        }

        while (count > 0) {
            count -= 1;
            const rest = cells.items()[starts[count]..];
            if (skip > 0) {
                skip -= 1;
                continue;
            }
            row -= 1;
            screen.draw(row, rest[0..row_len(rest, words(message))], background);
            if (row == top) return true;
        }
    }
    while (row > top) {
        row -= 1;
        screen.draw(row, &.{}, .bg);
    }
    return false;
}

/// Code breaks anywhere, and the rest between words.
fn words(message: *const Message) bool {
    return message.kind == .text or message.kind == .info;
}

/// Fills in the cells for a message, and returns the colour behind them.
fn layout(cells: *screen.Cells, message: *const Message) screen.Color {
    switch (message.kind) {
        .text => {
            write_nick(cells, message.nick(), .bg);
            norg.line(cells, message.text(), .{}, .hide);
            return .bg;
        },
        .info => {
            cells.write("- ", .{ .color = .orange });
            cells.write(message.text(), .{ .color = .dim });
            return .bg;
        },
        .code_start => {
            write_nick(cells, message.nick(), .bar);
            const name = language_name(message);
            cells.write(if (name.len > 0) name else "code", .{ .color = .dim, .background = .bar });
            return .bar;
        },
        .code, .code_end => {
            _ = code.line(cells, message.text(), message.language, message.state);
            return .bar;
        },
    }
}

fn write_nick(cells: *screen.Cells, nick: []const u8, background: screen.Color) void {
    const colors = [_]screen.Color{ .green, .purple, .blue, .orange, .teal };
    var sum: usize = 0;
    for (nick) |byte| sum += byte;
    const color = colors[sum % colors.len];

    cells.put('<', .{ .color = .dim, .background = background });
    cells.write(nick, .{ .color = color, .background = background });
    cells.write("> ", .{ .color = .dim, .background = background });
}

/// How many cells go on this row. Text breaks after a space if it can.
fn row_len(cells: []const screen.Cell, by_word: bool) usize {
    if (cells.len <= screen.cols) return cells.len;
    if (by_word) {
        var len: usize = screen.cols;
        while (len > screen.cols / 2) : (len -= 1) {
            if (cells[len - 1].char == ' ') return len;
        }
    }
    return screen.cols;
}
