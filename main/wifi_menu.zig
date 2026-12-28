const std = @import("std");
const chat = @import("chat.zig");
const keyboard = @import("keyboard.zig");
const popup = @import("popup.zig");
const screen = @import("screen.zig");
const wifi = @import("wifi.zig");
const icons = @import("icons.zig");

var buffer: [20]wifi.Network = undefined;
var networks: []const wifi.Network = &.{};
var selected: usize = 0;

/// The network whose password is being typed, or null in the list.
var joining: ?[]const u8 = null;
var password: [63]u8 = undefined; // the longest there is
var password_len: usize = 0;
const min_password = 8;

/// Looks for networks and lists them. Takes a few seconds.
pub fn open() void {
    popup.on_key = handle;
    popup.open("Wi-Fi", "");
    popup.add_line(.bg).write("Looking for networks...", .{ .color = .dim });
    chat.refresh();

    networks = wifi.scan(&buffer);
    selected = 0;
    joining = null;
    draw();
}

/// Asks for the password of a network that isn't in the list.
pub fn open_hidden(name: []const u8) void {
    popup.on_key = handle;
    networks = &.{};
    // The name is in the line you typed, which doesn't last.
    const network = &buffer[0];
    const len = @min(name.len, network.name.len - 1);
    network.name = @splat(0);
    @memcpy(network.name[0..len], name[0..len]);
    ask_password(network.text());
}

fn handle(key: keyboard.Key) void {
    if (joining) |name| handle_password(name, key) else handle_list(key);
}

fn handle_list(key: keyboard.Key) void {
    if (popup.navigate(&selected, networks.len, key)) |other| switch (other) {
        .enter => {
            if (networks.len == 0) return close();
            const network = &networks[selected];
            if (network.locked) return ask_password(network.text());
            wifi.join(network.text(), "");
            return close();
        },
        .escape => return close(),
        else => return,
    };
    draw();
}

fn ask_password(name: []const u8) void {
    joining = name;
    password_len = 0;
    draw();
}

fn handle_password(name: []const u8, key: keyboard.Key) void {
    switch (key) {
        .char => |char| if (password_len < password.len) {
            password[password_len] = char;
            password_len += 1;
        },
        .backspace => password_len -|= 1,
        .ctrl => |char| if (char == 'u') {
            password_len = 0;
        },
        .enter => if (password_len >= min_password) {
            wifi.join(name, password[0..password_len]);
            return close();
        },
        .escape => {
            joining = null;
            if (networks.len == 0) return close();
        },
        else => return,
    }
    draw();
}

fn close() void {
    joining = null;
    popup.close();
    chat.refresh();
}

fn draw() void {
    if (joining) |name| draw_password(name) else draw_list();
    chat.refresh();
}

fn draw_list() void {
    if (networks.len == 0) {
        popup.open("Wi-Fi", "Enter closes");
        popup.add_line(.bg).write("No networks found.", .{ .color = .dim });
        return;
    }
    popup.open("Wi-Fi", "Enter joins, Esc closes");

    const first = popup.first_shown(selected);
    for (networks[first..], first..) |*network, i| {
        if (i == first + popup.max_lines) break;
        const background: screen.Color = if (i == selected) .bar else .bg;
        const line = popup.add_line(background);

        var end_buffer: [16]u8 = undefined;
        const end = std.fmt.bufPrint(&end_buffer, " {d} ", .{network.signal}) catch unreachable;

        line.write(network.text(), .{
            .color = if (wifi.is_connected_to(network.text())) .green else .text,
            .background = background,
        });
        const room = popup.cols - end.len - 1;
        line.len = @min(line.len, room);
        while (line.len < room) line.put(' ', .{ .background = background });
        line.write(end, .{ .color = .dim, .background = background });
        line.write(if (network.locked) icons.lock else " ", .{ .color = .orange, .background = background });
    }
}

fn draw_password(name: []const u8) void {
    popup.open(name, if (password_len < min_password) "at least 8 characters" else "Enter joins, Esc goes back");
    const line = popup.add_line(.bg);
    line.write("Password: ", .{ .color = .dim });
    const room = popup.cols - line.len - 1;
    for (0..@min(password_len, room)) |_| line.put('*', .{});
    line.put(' ', .{ .background = .text }); // the cursor
}
