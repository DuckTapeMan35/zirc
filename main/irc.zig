const std = @import("std");
const chat = @import("chat.zig");
const settings = @import("settings.zig");
const wifi = @import("wifi.zig");
const lists = @import("lists.zig");

extern fn hw_time_ms() u64;
extern fn hw_irc_connect(address: [*:0]const u8, port: u16, tls: bool, trusted: ?*const settings.Fingerprint) bool;
extern fn hw_irc_certificate(out: *settings.Fingerprint) void;
extern fn hw_irc_close() void;
extern fn hw_irc_state() c_int;
extern fn hw_irc_error() c_int;
extern fn hw_irc_read(out: [*]u8, size: usize) usize;
extern fn hw_irc_write(data: [*]const u8, len: usize) bool;

const Link = enum(c_int) { off, connecting, connected, _ };

/// Waiting is for the Wi-Fi, or to try again.
pub const State = enum { off, waiting, connecting, logging_in, online };

pub var state: State = .off;

/// A copy, so that editing the list doesn't change it while connected.
var server: settings.Server = undefined;
var nick_text: settings.Text(32) = .{};
/// The channel to be in, even while disconnected.
var channel_text: settings.Text(settings.max_channel) = .{};
var joined = false;

const first_wait = 5_000;
const longest_wait = 120_000;
var wait: u64 = first_wait;
var try_at: u64 = 0;
/// Whether it already said what's wrong, so that it doesn't every time.
var complained = false;
/// Whether it stopped because of the certificate.
var refused = false;

const Totals = struct { channels: u32 = 0, users: u32 = 0 };
var total: Totals = .{};
/// Which filters the server has for its list of channels.
var filters: settings.Text(8) = .{};

var heard_at: u64 = 0;
var pinged = false;

// Big buffers live out here, as the stack is small.
var line_buffer: [512]u8 = undefined;
var line_len: usize = 0;
var clean_buffer: [line_buffer.len]u8 = undefined;
var send_buffer: [512]u8 = undefined;
var read_buffer: [256]u8 = undefined;

// Servers disconnect you for sending too fast, so lines wait here.
var queue: [8192]u8 = undefined;
var queue_len: usize = 0;
var send_at: u64 = 0;
const line_time = 1_000;
const burst = 4;

/// The nick you have on the server, or the one you'll ask for.
pub fn nick() []const u8 {
    return if (state == .online) nick_text.get() else settings.nick();
}

/// The server and channel for the top bar.
pub fn server_name() []const u8 {
    if (state != .off or refused) return server.name.get();
    return if (settings.server()) |next| next.name.get() else "no server";
}

pub fn channel() []const u8 {
    return if (joined) channel_text.get() else "";
}

/// Connects to the chosen server, again if it's connected already.
pub fn connect() void {
    const chosen = settings.server() orelse
        return chat.info("Add a server first: /add_server name address", .{});
    lists.give_up();
    hw_irc_close();
    server = chosen.*;
    channel_text = server.channel;
    joined = false;
    state = .waiting;
    complained = false;
    refused = false;
    wait = first_wait;
    try_at = hw_time_ms();
    chat.info("Connecting to {s}...", .{server.name.get()});
}

pub fn disconnect() void {
    if (state == .off) return chat.info("Not connected.", .{});
    if (state == .online) _ = send_now("QUIT :zirc", .{});
    lists.give_up();
    hw_irc_close();
    state = .off;
    joined = false;
    chat.info("Disconnected from {s}.", .{server.name.get()});
}

pub fn join(name: []const u8) void {
    if (name.len < 2 or std.mem.indexOfScalar(u8, "#&+!", name[0]) == null) {
        return chat.info("Usage: /join #channel", .{});
    }
    if (name.len > settings.max_channel) return chat.info("That channel name is too long.", .{});
    if (state != .online) return chat.info("Connect to a server first, with /servers.", .{});
    _ = send_now("JOIN {s}", .{name});
}

pub fn part() void {
    if (!joined) return chat.info("You're not in a channel.", .{});
    _ = send_now("PART {s}", .{channel()});
}

const Certificate = struct { fingerprint: settings.Fingerprint, changed: bool };

/// The certificate that stopped it from connecting.
pub fn refused_certificate() ?Certificate {
    if (!refused) return null;
    var certificate: Certificate = .{ .fingerprint = undefined, .changed = server.trusted != null };
    hw_irc_certificate(&certificate.fingerprint);
    return certificate;
}

/// Accepts that certificate from now on, and connects.
pub fn trust_certificate() void {
    const certificate = refused_certificate() orelse return;
    settings.trust(server.name.get(), certificate.fingerprint);
    connect();
}

/// How many channels and users the server has, or 0 if it didn't say.
pub fn totals() Totals {
    return total;
}

/// Asks for the channels with this in their name, or the big ones.
pub fn ask_channels(search: []const u8) bool {
    if (state != .online) {
        chat.info("Connect to a server first, with /servers.", .{});
        return false;
    }
    if (search.len > settings.max_channel or std.mem.indexOfAny(u8, search, " ,*?") != null) {
        chat.info("Usage: /channels part-of-a-name", .{});
        return false;
    }
    if (search.len > 0 and has_filter('M')) return send_now("LIST *{s}*", .{search});
    if (search.len == 0 and has_filter('U') and total.channels > 500) return send_now("LIST >9", .{});
    return send_now("LIST", .{});
}

pub fn ask_users(name: []const u8) bool {
    if (state != .online) {
        chat.info("Connect to a server first, with /servers.", .{});
        return false;
    }
    if (name.len < 2 or name.len > settings.max_channel or std.mem.indexOfAny(u8, name, " ,") != null) {
        chat.info("Usage: /users #channel", .{});
        return false;
    }
    return send_now("NAMES {s}", .{name});
}

fn has_filter(letter: u8) bool {
    return std.mem.indexOfScalar(u8, filters.get(), letter) != null;
}

/// Asks for a new nick. The server says if you can have it.
pub fn change_nick(new: []const u8) void {
    if (state == .online) _ = send_now("NICK {s}", .{new});
}

/// Whether there's room to send this many lines and bytes. Says why if not.
pub fn can_say(lines: usize, bytes: usize) bool {
    if (!joined) {
        chat.info("You're not in a channel. To join one: /join #channel", .{});
        return false;
    }
    const around = "PRIVMSG  : \r\n".len + channel().len;
    if (queue_len + bytes + lines * around <= queue.len) return true;
    chat.info("Still sending, try again in a moment.", .{});
    return false;
}

/// Sends to the channel. Returns false if there isn't one.
pub fn say(text: []const u8) bool {
    if (!joined) {
        chat.info("You're not in a channel. To join one: /join #channel", .{});
        return false;
    }
    // Empty messages aren't allowed, but code can have empty lines.
    return message(channel(), if (text.len == 0) " " else text);
}

pub fn message(to: []const u8, text: []const u8) bool {
    if (state != .online) {
        chat.info("Connect to a server first, with /servers.", .{});
        return false;
    }
    const line = std.fmt.bufPrint(queue[queue_len..], "PRIVMSG {s} :{s}\r\n", .{ to, text }) catch {
        chat.info("Still sending, try again in a moment.", .{});
        return false;
    };
    queue_len += line.len;
    return true;
}

/// Call often. Returns true when something changed.
pub fn update() bool {
    if (state == .off) return false;
    const old_state = state;
    const old_total = chat.total;
    const old_joined = joined;
    const now = hw_time_ms();
    // This comes first, so that what was sent before it closed gets read.
    const link: Link = @fromBackingInt(@intCast(hw_irc_state()));

    switch (state) {
        .off => {},
        .waiting => if (link == .off and now >= try_at and wifi.state == .connected) {
            line_len = 0;
            queue_len = 0;
            total = .{};
            filters = .{};
            var address: [settings.max_address + 1]u8 = @splat(0);
            @memcpy(address[0..server.address.len], server.address.get());
            if (hw_irc_connect(
                @ptrCast(&address),
                server.port,
                server.tls,
                if (server.trusted) |*trusted| trusted else null,
            )) {
                state = .connecting;
            } else {
                failed("not enough memory", .{});
            }
        },
        .connecting => switch (link) {
            .connected => {
                state = .logging_in;
                heard_at = now;
                pinged = false;
                send_at = now;
                nick_text = .from(settings.nick());
                _ = send_now("NICK {s}", .{settings.nick()});
                _ = send_now("USER zirc 0 * :zirc", .{});
            },
            .off => switch (hw_irc_error()) {
                1 => failed("can't find {s}", .{server.address.get()}),
                // Trying again won't help, so wait for you to decide.
                3 => {
                    chat.info("{s}: its certificate isn't trusted. To look at it: /trust", .{server.name.get()});
                    refused = true;
                    state = .off;
                },
                4 => failed("TLS didn't work on port {d}", .{server.port}),
                else => failed("no answer on port {d}", .{server.port}),
            },
            else => {},
        },
        .logging_in, .online => {
            const more = read();
            // Reading can end it, when the server says why.
            if (state != .waiting and !more) {
                if (link == .off) failed("disconnected", .{}) else check_alive(now);
            }
            send_queue(now);
        },
    }
    if (wifi.state != .connected and state != .waiting and state != .off) {
        failed("no Wi-Fi", .{});
        try_at = now;
    }
    return state != old_state or chat.total != old_total or joined != old_joined;
}

fn failed(comptime why: []const u8, args: anytype) void {
    if (!complained) chat.info("{s}: " ++ why ++ ", trying again...", .{server.name.get()} ++ args);
    complained = true;
    lists.give_up();
    hw_irc_close();
    state = .waiting;
    joined = false;
    try_at = hw_time_ms() + wait;
    wait = @min(wait * 2, longest_wait);
}

/// A lost connection can stay silent, so ask if the server is still there.
fn check_alive(now: u64) void {
    const silence = now -| heard_at; // something may have come in since `now`
    if (silence > 180_000) {
        failed("it stopped answering", .{});
    } else if (silence > 120_000 and !pinged) {
        pinged = send_now("PING :zirc", .{});
    }
}

fn send_queue(now: u64) void {
    if (state != .online) return;
    while (queue_len > 0 and send_at <= now + (burst - 1) * line_time) {
        const len = std.mem.indexOfScalar(u8, queue[0..queue_len], '\n').? + 1;
        if (!hw_irc_write(&queue, len)) return;
        std.mem.copyForwards(u8, queue[0 .. queue_len - len], queue[len..queue_len]);
        queue_len -= len;
        send_at = @max(send_at, now) + line_time;
    }
}

/// Sends a line without waiting for the ones in the queue.
fn send_now(comptime fmt: []const u8, args: anytype) bool {
    const line = std.fmt.bufPrint(&send_buffer, fmt ++ "\r\n", args) catch return false;
    return hw_irc_write(line.ptr, line.len);
}

/// Returns whether there may be more.
fn read() bool {
    // Not everything at once, so that the keyboard still works.
    for (0..8) |_| {
        const len = hw_irc_read(&read_buffer, read_buffer.len);
        if (len == 0) return false;
        heard_at = hw_time_ms();
        pinged = false;
        for (read_buffer[0..len]) |char| {
            if (char == '\n') {
                handle(std.mem.trimEnd(u8, line_buffer[0..line_len], "\r"));
                line_len = 0;
                if (state == .waiting) return false;
            } else if (line_len < line_buffer.len) {
                line_buffer[line_len] = char;
                line_len += 1;
            }
        }
    }
    return true;
}

/// `:from!user@host COMMAND one two :the rest`
const Line = struct {
    from: []const u8 = "",
    /// Whether it's from a person or a service, and not the server itself.
    from_user: bool = false,
    command: []const u8 = "",
    params: [15][]const u8 = @splat(""),
    count: usize = 0,

    fn parse(text: []const u8) Line {
        var line: Line = .{};
        var rest = text;
        if (std.mem.startsWith(u8, rest, "@")) _ = next(&rest); // extra details we don't ask for
        if (std.mem.startsWith(u8, rest, ":")) {
            const prefix = next(&rest)[1..];
            const end = std.mem.indexOfScalar(u8, prefix, '!');
            line.from = prefix[0 .. end orelse prefix.len];
            line.from_user = end != null;
        }
        line.command = next(&rest);
        while (rest.len > 0 and line.count < line.params.len) : (line.count += 1) {
            if (rest[0] == ':') {
                line.params[line.count] = rest[1..];
                rest = "";
            } else {
                line.params[line.count] = next(&rest);
            }
        }
        return line;
    }

    fn next(rest: *[]const u8) []const u8 {
        const end = std.mem.indexOfScalar(u8, rest.*, ' ') orelse rest.len;
        const word = rest.*[0..end];
        rest.* = std.mem.trimStart(u8, rest.*[end..], " ");
        return word;
    }

    fn last(self: *const Line) []const u8 {
        return if (self.count == 0) "" else self.params[self.count - 1];
    }
};

const Command = enum { PING, PRIVMSG, NOTICE, JOIN, PART, KICK, NICK, TOPIC, ERROR };

fn handle(text: []const u8) void {
    const line: Line = .parse(text);
    if (line.command.len == 3 and std.ascii.isDigit(line.command[0])) {
        return handle_reply(&line, std.fmt.parseInt(u16, line.command, 10) catch return);
    }
    const from_me = same(line.from, nick_text.get());
    const about_channel = joined and same(line.params[0], channel());

    switch (std.meta.stringToEnum(Command, line.command) orelse return) {
        .PING => _ = send_now("PONG :{s}", .{line.last()}),
        .PRIVMSG => handle_message(&line, about_channel),
        .NOTICE => if (line.from_user) chat.info("{s}: {s}", .{ line.from, without_colors(line.last()) }),
        .JOIN => if (from_me) {
            const new = line.params[0];
            // One channel at a time, so leave the old one.
            if (joined and !same(new, channel())) _ = send_now("PART {s}", .{channel()});
            joined = true;
            channel_text = .from(new);
            settings.save_channel(server.name.get(), new);
            chat.info("You're in {s}.", .{new});
        },
        .PART => if (from_me and about_channel) {
            chat.info("You left {s}.", .{channel()});
            forget_channel();
        },
        .KICK => if (about_channel and same(line.params[1], nick_text.get())) {
            chat.info("{s} kicked you from {s}: {s}", .{ line.from, channel(), line.last() });
            forget_channel();
        },
        .NICK => if (from_me) {
            nick_text = .from(line.params[0]);
            chat.info("You're now {s}.", .{nick_text.get()});
        },
        .TOPIC => if (about_channel) chat.info("Topic: {s}", .{line.last()}),
        .ERROR => failed("{s}", .{line.last()}),
    }
}

fn handle_message(line: *const Line, about_channel: bool) void {
    var text = line.last();

    // Programs talk to each other between \x01, except for /me.
    const action = std.mem.startsWith(u8, text, "\x01ACTION ");
    if (!action and std.mem.startsWith(u8, text, "\x01")) return;
    if (action) text = std.mem.trimEnd(u8, text["\x01ACTION ".len..], "\x01");
    text = without_colors(text);

    if (!about_channel) {
        chat.info("{s}, only to you: {s}", .{ line.from, text });
    } else if (action) {
        chat.info("{s} {s}", .{ line.from, text });
    } else {
        chat.add(line.from, text);
    }
}

fn handle_reply(line: *const Line, code: u16) void {
    switch (code) {
        // Welcome
        1 => {
            state = .online;
            complained = false;
            wait = first_wait;
            nick_text = .from(line.params[0]);
            chat.info("Connected to {s} as {s}.", .{ server.name.get(), nick() });
            if (channel_text.len > 0) {
                _ = send_now("JOIN {s}", .{channel_text.get()});
            } else {
                chat.info("To join a channel: /join #channel", .{});
            }
        },
        // What the server can do
        5 => for (line.params[0..line.count]) |param| {
            const start = "ELIST=";
            if (std.mem.startsWith(u8, param, start)) filters = .from(param[start.len..]);
        },
        254 => total.channels = number(line.params[1]),
        251 => total.users = users_in(line.last()),
        266 => total.users = @max(total.users, number(line.params[1])),
        263 => {
            chat.info("{s} is busy, try again in a minute.", .{server.name.get()});
            lists.give_up();
        },
        // The lists of channels and users
        322 => lists.add_channel(line.params[1], number(line.params[2])),
        323 => lists.channels_done(),
        353 => lists.add_users(line.params[2], line.last()),
        366 => lists.users_done(line.params[1]),
        332 => chat.info("Topic: {s}", .{line.last()}),
        // The nick is taken
        433 => if (state == .online) {
            chat.info("Someone else is {s}.", .{line.params[1]});
        } else {
            // Ask for it with a _ at the end, or in place of the last letter.
            var buffer: [settings.max_nick]u8 = undefined;
            const old = nick_text.get();
            const new = std.fmt.bufPrint(&buffer, "{s}_", .{old[0..@min(old.len, buffer.len - 1)]}) catch unreachable;
            if (same(new, old)) return failed("your nick is taken, pick another with /nick", .{});
            nick_text = .from(new);
            _ = send_now("NICK {s}", .{new});
        },
        422 => {}, // it has no welcome text
        400...421, 423...432, 434...599 => {
            if (line.count > 2) {
                chat.info("{s}: {s}", .{ line.params[line.count - 2], line.last() });
            } else {
                chat.info("{s}", .{line.last()});
            }
            lists.give_up();
        },
        else => {},
    }
}

fn number(text: []const u8) u32 {
    return std.fmt.parseInt(u32, text, 10) catch 0;
}

/// Adds up `There are 60 users and 31000 invisible on 25 servers`.
fn users_in(text: []const u8) u32 {
    var sum: u32 = 0;
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    while (words.next()) |word| {
        if (std.mem.eql(u8, word, "on")) break;
        sum +|= number(word);
    }
    return sum;
}

fn forget_channel() void {
    joined = false;
    channel_text = .{};
    settings.save_channel(server.name.get(), "");
}

fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}

/// Leaves out the characters that other programs use for colours and bold.
fn without_colors(text: []const u8) []const u8 {
    var len: usize = 0;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] >= ' ') {
            clean_buffer[len] = text[i];
            len += 1;
        } else if (text[i] == 0x03) {
            // Up to two digits for the text, and two more behind a comma.
            i += digits(text[i + 1 ..]);
            if (i + 1 < text.len and text[i + 1] == ',') {
                const behind = digits(text[i + 2 ..]);
                if (behind > 0) i += 1 + behind;
            }
        }
    }
    return clean_buffer[0..len];
}

fn digits(text: []const u8) usize {
    var len: usize = 0;
    while (len < @min(text.len, 2) and std.ascii.isDigit(text[len])) len += 1;
    return len;
}
