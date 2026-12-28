const std = @import("std");
const chat = @import("chat.zig");
const input = @import("input.zig");
const irc = @import("irc.zig");
const keyboard = @import("keyboard.zig");
const popup = @import("popup.zig");
const screen = @import("screen.zig");
const settings = @import("settings.zig");

/// Which list is on the screen.
var shown: enum { none, channels, users } = .none;
/// How many channels there have to be before drawing them again.
var redraw_at: usize = 0;

var title: [popup.cols]u8 = undefined;
var hint: [popup.cols]u8 = undefined;

const Channel = struct { name: settings.Text(settings.max_channel), users: u32 };

// Libera has thousands, so this keeps the biggest ones, in order.
var channels: [64]Channel = undefined;
var channel_count: usize = 0;
var channels_found: usize = 0;
var channels_coming = false;
var selected_channel: usize = 0;
var search: settings.Text(settings.max_channel) = .{};

// The users of one channel, with zeros between them.
var names: [4096]u8 = undefined;
var names_len: usize = 0;
var name_starts: [400]u16 = undefined;
var user_count: usize = 0;
var users_found: usize = 0;
var users_coming = false;
var users_of: settings.Text(settings.max_channel) = .{};
var selected_user: usize = 0;
/// Whether Esc goes back to the channels.
var from_channels = false;

/// Lists the channels on the server, or the ones with this in their name.
pub fn open_channels(text: []const u8) void {
    // Asking twice makes the server stop, so wait for the first one.
    if (!channels_coming) {
        if (!irc.ask_channels(text)) return;
        channel_count = 0;
        channels_found = 0;
        selected_channel = 0;
        search = .from(text);
        channels_coming = true;
    }
    show(.channels);
}

/// Lists the users in a channel.
pub fn open_users(channel: []const u8) void {
    if (!irc.ask_users(channel)) return;
    names_len = 0;
    user_count = 0;
    users_found = 0;
    selected_user = 0;
    users_of = .from(channel);
    users_coming = true;
    from_channels = shown == .channels;
    show(.users);
}

pub fn add_channel(name: []const u8, users: u32) void {
    if (!channels_coming or name.len > settings.max_channel) return;
    if (std.ascii.findIgnoreCase(name, search.get()) == null) return;
    channels_found += 1;

    var index = channel_count;
    while (index > 0 and channels[index - 1].users < users) index -= 1;
    if (index < channels.len) {
        channel_count = @min(channel_count + 1, channels.len);
        std.mem.copyBackwards(Channel, channels[index + 1 .. channel_count], channels[index .. channel_count - 1]);
        channels[index] = .{ .name = .from(name), .users = users };
    }
    if (shown == .channels) redraw_sometimes(channels_found);
}

pub fn channels_done() void {
    channels_coming = false;
    if (shown == .channels) draw();
}

/// Adds the users from one line, like `@alice +bob carol`.
pub fn add_users(channel: []const u8, text: []const u8) void {
    if (!users_coming or !std.ascii.eqlIgnoreCase(channel, users_of.get())) return;
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    while (words.next()) |name| {
        users_found += 1;
        if (user_count == name_starts.len or names_len + name.len + 1 > names.len) continue;
        name_starts[user_count] = @intCast(names_len);
        user_count += 1;
        @memcpy(names[names_len..][0..name.len], name);
        names[names_len + name.len] = 0;
        names_len += name.len + 1;
    }
}

pub fn users_done(channel: []const u8) void {
    if (!users_coming or !std.ascii.eqlIgnoreCase(channel, users_of.get())) return;
    users_coming = false;
    std.sort.heap(u16, name_starts[0..user_count], {}, comes_first);
    if (shown == .users) draw();
}

/// Call when the server won't answer.
pub fn give_up() void {
    if (channels_coming or users_coming) close();
    channels_coming = false;
    users_coming = false;
}

fn show(list: @TypeOf(shown)) void {
    shown = list;
    redraw_at = 0;
    popup.on_key = handle;
    draw();
}

fn close() void {
    if (shown == .none) return;
    shown = .none;
    popup.close();
    chat.refresh();
}

fn handle(key: keyboard.Key) void {
    const selected, const count = switch (shown) {
        .none => return,
        .channels => .{ &selected_channel, channel_count },
        .users => .{ &selected_user, user_count },
    };
    if (popup.navigate(selected, count, key)) |other| switch (other) {
        .enter => {
            if (count == 0) return close();
            if (shown == .channels) {
                const name = channels[selected.*].name.get();
                if (is_hidden(name)) {
                    chat.info("It's private. If you know its name: /join #name", .{});
                } else {
                    irc.join(name);
                }
            } else {
                var buffer: [64]u8 = undefined;
                const nick = without_rank(user(selected.*));
                input.set(std.fmt.bufPrint(&buffer, "/msg {s} ", .{nick}) catch "/msg ");
            }
            return close();
        },
        .escape => if (shown == .users and from_channels) {
            return show(.channels);
        } else return close(),
        .char => |char| if (char == 'u' and shown == .channels and count > 0) {
            if (is_hidden(channels[selected.*].name.get())) return;
            return open_users(channels[selected.*].name.get());
        } else return,
        else => return,
    };
    draw();
}

/// Drawing takes longer than reading a line, so don't do it for every one.
fn redraw_sometimes(found: usize) void {
    if (found < redraw_at) return;
    redraw_at = found + 100;
    draw();
}

fn draw() void {
    switch (shown) {
        .none => return,
        .channels => draw_channels(),
        .users => draw_users(),
    }
    chat.refresh();
}

fn draw_channels() void {
    const total = irc.totals();
    popup.open(
        if (total.channels > 0 and search.len == 0)
            print(&title, "{d} channels, {d} users", .{ total.channels, total.users })
        else
            print(&title, "Channels {s}", .{search.get()}),
        if (channels_coming)
            print(&hint, "Loading, {d} so far", .{channels_found})
        else
            "Enter joins, u shows users",
    );
    if (channel_count == 0) return draw_empty(if (channels_coming) "Loading..." else "No channels found.");

    const first = popup.first_shown(selected_channel);
    for (channels[first..channel_count], first..) |*channel, i| {
        if (i == first + popup.max_lines) break;
        const background: screen.Color = if (i == selected_channel) .bar else .bg;
        const line = popup.add_line(background);
        const name = channel.name.get();
        line.write(if (is_hidden(name)) "(private)" else name, .{
            .color = if (is_hidden(name)) .dim else if (std.ascii.eqlIgnoreCase(name, irc.channel())) .green else .text,
            .background = background,
        });
        var buffer: [12]u8 = undefined;
        const users = print(&buffer, " {d}", .{channel.users});
        line.len = @min(line.len, popup.cols - users.len);
        while (line.len < popup.cols - users.len) line.put(' ', .{ .background = background });
        line.write(users, .{ .color = .dim, .background = background });
    }
}

/// Some servers list private channels as `*`, to only show how many there are.
fn is_hidden(name: []const u8) bool {
    return std.mem.eql(u8, name, "*");
}

fn draw_users() void {
    popup.open(
        print(&title, "{s}: {d} users", .{ users_of.get()[0..@min(users_of.len, 16)], users_found }),
        "Enter writes to them",
    );
    if (user_count == 0) return draw_empty(if (users_coming) "Loading..." else "It doesn't show any users.");

    const first = popup.first_shown(selected_user);
    for (first..user_count) |i| {
        if (i == first + popup.max_lines) break;
        const background: screen.Color = if (i == selected_user) .bar else .bg;
        const line = popup.add_line(background);
        const name = user(i);
        const nick = without_rank(name);
        line.write(name[0 .. name.len - nick.len], .{ .color = .orange, .background = background });
        line.write(nick, .{
            .color = if (std.ascii.eqlIgnoreCase(nick, irc.nick())) .green else .text,
            .background = background,
        });
    }
}

fn draw_empty(text: []const u8) void {
    popup.add_line(.bg).write(text, .{ .color = .dim });
}

fn print(buffer: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buffer, fmt, args) catch buffer; // cut short
}

fn user(index: usize) []const u8 {
    return std.mem.sliceTo(names[name_starts[index]..], 0);
}

// Owners, admins, operators, half-operators, and people who may always speak.
const ranks = "~&@%+";

fn without_rank(name: []const u8) []const u8 {
    return std.mem.trimStart(u8, name, ranks);
}

/// Sorts by rank, then by name.
fn comes_first(_: void, a_start: u16, b_start: u16) bool {
    const a = std.mem.sliceTo(names[a_start..], 0);
    const b = std.mem.sliceTo(names[b_start..], 0);
    const a_rank = std.mem.indexOfScalar(u8, ranks, a[0]) orelse ranks.len;
    const b_rank = std.mem.indexOfScalar(u8, ranks, b[0]) orelse ranks.len;
    if (a_rank != b_rank) return a_rank < b_rank;
    return std.ascii.lessThanIgnoreCase(a, b);
}
