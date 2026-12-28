const std = @import("std");
const chat = @import("chat.zig");

extern fn hw_setting_load(key: [*:0]const u8, out: [*]u8, size: usize) bool;
extern fn hw_setting_save(key: [*:0]const u8, value: [*:0]const u8) bool;
extern fn hw_random() u32;

/// Text with a limit on how long it can be.
pub fn Text(comptime max: usize) type {
    return struct {
        bytes: [max]u8 = undefined,
        len: u8 = 0,

        const Self = @This();

        pub fn from(text: []const u8) Self {
            var new: Self = .{ .len = @intCast(@min(text.len, max)) };
            @memcpy(new.bytes[0..new.len], text[0..new.len]);
            return new;
        }

        pub fn get(self: *const Self) []const u8 {
            return self.bytes[0..self.len];
        }
    };
}

pub const max_nick = 16;
const max_name = 16;
pub const max_address = 64;
pub const max_channel = 50;

/// The SHA-256 of a certificate.
pub const Fingerprint = [32]u8;

pub const Server = struct {
    name: Text(max_name),
    address: Text(max_address),
    port: u16,
    tls: bool,
    channel: Text(max_channel) = .{},
    /// A certificate you accepted, that no known company signed.
    trusted: ?Fingerprint = null,
};

var nick_text: Text(max_nick) = .{};

var list: [16]Server = undefined;
var count: usize = 0;
/// The server to connect to.
var chosen: usize = 0;
/// Whether you picked one before, so that it connects by itself.
pub var picked = false;

// Every server as a line: name, address, port, tls or plain, channel, and
// the certificate to trust. A - stands for no channel.
const max_line = max_name + max_address + max_channel + 64 + "  65535 plain  \n".len;
var saved: [list.len * max_line + 1]u8 = undefined;

/// Call after the Wi-Fi has started, which opens the saved settings.
pub fn init() void {
    var buffer: [@max(max_nick, max_name) + 1]u8 = undefined;
    if (load("nick", &buffer)) |text| {
        nick_text = .from(text);
    } else {
        // Two people can't have the same nick, so everyone starts with their own.
        const new = std.fmt.bufPrint(&buffer, "zirc{d}", .{1000 + hw_random() % 9000}) catch unreachable;
        nick_text = .from(new);
        save("nick", nick());
        chat.info("You're {s}. To change it: /nick name", .{nick()});
    }

    var lines = std.mem.splitScalar(u8, load("servers", &saved) orelse
        \\Libera irc.libera.chat 6697 tls
        \\OFTC irc.oftc.net 6697 tls
    , '\n');
    while (lines.next()) |line| {
        var words = std.mem.tokenizeScalar(u8, line, ' ');
        if (count == list.len) break;
        list[count] = .{
            .name = .from(words.next() orelse continue),
            .address = .from(words.next() orelse continue),
            .port = std.fmt.parseInt(u16, words.next() orelse continue, 10) catch continue,
            .tls = std.mem.eql(u8, words.next() orelse "tls", "tls"),
        };
        const channel = words.next() orelse "-";
        if (!std.mem.eql(u8, channel, "-")) list[count].channel = .from(channel);
        if (words.next()) |hex| {
            var fingerprint: Fingerprint = undefined;
            if (std.fmt.hexToBytes(&fingerprint, hex)) |bytes| {
                if (bytes.len == fingerprint.len) list[count].trusted = fingerprint;
            } else |_| {}
        }
        count += 1;
    }

    if (load("server", &buffer)) |name| {
        if (find(name)) |index| {
            chosen = index;
            picked = true;
        }
    }
}

pub fn nick() []const u8 {
    return nick_text.get();
}

/// Returns whether it changed.
pub fn set_nick(new: []const u8) bool {
    if (new.len == 0) return refuse("You're {s}. To change it: /nick name", .{nick()});
    if (new.len > max_nick) return refuse("Nicks can be up to {d} characters.", .{max_nick});
    if (std.ascii.isDigit(new[0]) or new[0] == '-') return refuse("Nicks can't start with a number or -.", .{});
    for (new) |char| {
        if (std.ascii.isAlphanumeric(char) or std.mem.indexOfScalar(u8, "[]\\`_^{|}-", char) != null) continue;
        return refuse("Nicks can't have {c} in them.", .{char});
    }
    nick_text = .from(new);
    save("nick", new);
    return true;
}

fn refuse(comptime fmt: []const u8, args: anytype) bool {
    chat.info(fmt, args);
    return false;
}

pub fn servers() []const Server {
    return list[0..count];
}

pub fn server() ?*const Server {
    return if (chosen < count) &list[chosen] else null;
}

pub fn choose_server(index: usize) void {
    picked = true;
    chosen = index;
    save("server", list[index].name.get());
}

/// Remembers the channel to join on a server.
pub fn save_channel(name: []const u8, channel: []const u8) void {
    const index = find(name) orelse return;
    if (std.mem.eql(u8, list[index].channel.get(), channel)) return;
    list[index].channel = .from(channel);
    save_servers();
}

/// Accepts this certificate from a server from now on.
pub fn trust(name: []const u8, fingerprint: Fingerprint) void {
    const index = find(name) orelse return;
    list[index].trusted = fingerprint;
    save_servers();
}

/// Adds a server, or changes the one that already has this name.
pub fn add_server(name: []const u8, address: []const u8, port: u16, tls: bool) void {
    if (name.len > max_name) return chat.info("Names can be up to {d} characters.", .{max_name});
    if (address.len > max_address) return chat.info("That address is too long.", .{});
    const index = find(name) orelse count;
    if (index == list.len) return chat.info("There's only room for {d} servers.", .{list.len});

    var new: Server = .{ .name = .from(name), .address = .from(address), .port = port, .tls = tls };
    if (index < count) {
        const old = &list[index];
        new.channel = old.channel;
        // Another address means another certificate.
        if (std.ascii.eqlIgnoreCase(old.address.get(), address)) new.trusted = old.trusted;
    }
    list[index] = new;
    if (index == count) {
        count += 1;
        chat.info("Added {s}.", .{name});
    } else {
        chat.info("Changed {s}.", .{name});
    }
    save_servers();
}

pub fn remove_server(name: []const u8) void {
    const index = find(name) orelse return chat.info("There's no server called {s}.", .{name});
    chat.info("Removed {s}.", .{list[index].name.get()});
    std.mem.copyForwards(Server, list[index .. count - 1], list[index + 1 .. count]);
    count -= 1;
    if (index < chosen) chosen -= 1 else if (index == chosen) chosen = 0;
    save_servers();
    if (server()) |new| save("server", new.name.get());
}

pub fn find(name: []const u8) ?usize {
    for (servers(), 0..) |*known, i| {
        if (std.ascii.eqlIgnoreCase(known.name.get(), name)) return i;
    }
    return null;
}

fn save_servers() void {
    var len: usize = 0;
    for (servers()) |*known| {
        var hex: [64]u8 = undefined;
        const trusted = if (known.trusted) |*bytes| std.fmt.bufPrint(&hex, "{x}", .{bytes}) catch unreachable else "";
        const channel = if (known.channel.len > 0) known.channel.get() else "-";
        const line = std.fmt.bufPrint(saved[len..], "{s} {s} {d} {s} {s} {s}\n", .{
            known.name.get(), known.address.get(), known.port, if (known.tls) "tls" else "plain", channel, trusted,
        }) catch unreachable;
        len += line.len;
    }
    save("servers", saved[0..len]);
}

fn load(key: [*:0]const u8, buffer: []u8) ?[]const u8 {
    if (!hw_setting_load(key, buffer.ptr, buffer.len)) return null;
    return std.mem.sliceTo(buffer, 0);
}

fn save(key: [*:0]const u8, text: []const u8) void {
    // C wants a zero at the end. Moving the server list onto itself is fine.
    std.mem.copyForwards(u8, saved[0..text.len], text);
    saved[text.len] = 0;
    if (!hw_setting_save(key, saved[0..text.len :0])) chat.info("Couldn't save it for next time.", .{});
}
