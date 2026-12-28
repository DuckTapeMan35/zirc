const chat = @import("chat.zig");
const input = @import("input.zig");
const keyboard = @import("keyboard.zig");
const popup = @import("popup.zig");
const screen = @import("screen.zig");
const settings = @import("settings.zig");
const std = @import("std");
const irc = @import("irc.zig");

var selected: usize = 0;

pub fn open() void {
    popup.on_key = handle;
    selected = 0;
    draw();
}

fn handle(key: keyboard.Key) void {
    const servers = settings.servers();
    if (popup.navigate(&selected, servers.len, key)) |other| switch (other) {
        .enter => {
            if (servers.len > 0) {
                settings.choose_server(selected);
                irc.connect();
            }
            return close();
        },
        .escape => return close(),
        .char => |char| switch (char) {
            'a' => {
                input.set("/add_server ");
                return close();
            },
            'e' => if (servers.len > 0) {
                const server = &servers[selected];
                var buffer: [128]u8 = undefined;
                input.set(std.fmt.bufPrint(&buffer, "/add_server {s} {s} {d} {}", .{
                    server.name.get(), server.address.get(), server.port, server.tls,
                }) catch unreachable);
                return close();
            },
            'd' => if (servers.len > 0) {
                settings.remove_server(servers[selected].name.get());
                selected = @min(selected, settings.servers().len -| 1);
            },
            else => return,
        },
        else => return,
    };
    draw();
}

fn close() void {
    popup.close();
    chat.refresh();
}

fn draw() void {
    popup.open("Servers", "a adds, e edits, d removes");
    const servers = settings.servers();
    if (servers.len == 0) popup.add_line(.bg).write("No servers yet.", .{ .color = .dim });

    const first = popup.first_shown(selected);
    for (servers[first..], first..) |*server, i| {
        if (i == first + popup.max_lines) break;
        const background: screen.Color = if (i == selected) .bar else .bg;
        const line = popup.add_line(background);
        line.write(server.name.get(), .{
            .color = if (server == settings.server()) .green else .text,
            .background = background,
        });
        line.put(' ', .{ .background = background });
        line.write(server.address.get(), .{ .color = .dim, .background = background });
        if (!server.tls) {
            const end = " plain";
            line.len = @min(line.len, popup.cols - end.len);
            while (line.len < popup.cols - end.len) line.put(' ', .{ .background = background });
            line.write(end, .{ .color = .orange, .background = background });
        }
    }
    chat.refresh();
}
