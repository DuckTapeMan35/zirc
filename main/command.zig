const std = @import("std");
const chat = @import("chat.zig");
const irc = @import("irc.zig");
const server_menu = @import("server_menu.zig");
const settings = @import("settings.zig");
const wifi_menu = @import("wifi_menu.zig");
const lists = @import("lists.zig");
const trust_menu = @import("trust_menu.zig");

const Command = enum { wifi, nick, servers, add_server, remove_server, connect, disconnect, join, part, msg, channels, users, trust };

/// Runs the text if it's a command. `/word/` is italic text instead.
pub fn run(text: []const u8) bool {
    if (text.len < 2 or text[0] != '/' or !std.ascii.isAlphabetic(text[1])) return false;
    const end = std.mem.indexOfScalar(u8, text, ' ') orelse text.len;
    const name = text[1..end];
    const rest = std.mem.trim(u8, text[end..], " ");
    if (std.mem.indexOfScalar(u8, name, '/') != null) return false;

    const command = std.meta.stringToEnum(Command, name) orelse {
        chat.info("There's no /{s} command.", .{name});
        return true;
    };
    switch (command) {
        .wifi => if (rest.len == 0) wifi_menu.open() else wifi_menu.open_hidden(rest),
        .nick => if (settings.set_nick(rest)) {
            if (irc.state == .online) irc.change_nick(rest) else chat.info("You're now {s}.", .{rest});
        },
        .servers => server_menu.open(),
        .add_server => add_server(rest),
        .remove_server => if (rest.len > 0)
            settings.remove_server(rest)
        else
            chat.info("Usage: /remove_server name", .{}),
        .connect => connect(rest),
        .disconnect => irc.disconnect(),
        .join => irc.join(rest),
        .part => irc.part(),
        .msg => msg(rest),
        .trust => trust_menu.open(),
        .channels => lists.open_channels(rest),
        .users => if (rest.len > 0)
            lists.open_users(rest)
        else if (irc.channel().len > 0)
            lists.open_users(irc.channel())
        else
            chat.info("Usage: /users #channel", .{}),
    }
    return true;
}

/// Connects to a server by its name, or to the last one.
fn connect(name: []const u8) void {
    if (name.len > 0) {
        settings.choose_server(settings.find(name) orelse
            return chat.info("There's no server called {s}.", .{name}));
    }
    irc.connect();
}

fn msg(rest: []const u8) void {
    const end = std.mem.indexOfScalar(u8, rest, ' ') orelse
        return chat.info("Usage: /msg nick text", .{});
    const to = rest[0..end];
    const text = std.mem.trim(u8, rest[end..], " ");
    if (!irc.message(to, text)) return;
    // Messages to services often have a password in them.
    const service = std.ascii.endsWithIgnoreCase(to, "serv");
    chat.info("To {s}: {s}", .{ to, if (service) "(sent)" else text });
}

fn add_server(rest: []const u8) void {
    var words = std.mem.tokenizeScalar(u8, rest, ' ');
    const name = words.next() orelse "";
    const address = words.next() orelse
        return chat.info("Usage: /add_server name address [port] [tls]", .{});
    const port = std.fmt.parseInt(u16, words.next() orelse "6697", 10) catch 0;
    if (port == 0) return chat.info("The port has to be a number up to 65535.", .{});
    const tls = !std.mem.eql(u8, words.next() orelse "true", "false");
    settings.add_server(name, address, port, tls);
}
