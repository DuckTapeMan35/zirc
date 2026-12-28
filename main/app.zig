const std = @import("std");
const chat = @import("chat.zig");
const input = @import("input.zig");
const keyboard = @import("keyboard.zig");
const screen = @import("screen.zig");
const command = @import("command.zig");
const wifi = @import("wifi.zig");
const popup = @import("popup.zig");
const settings = @import("settings.zig");
const irc = @import("irc.zig");

extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn hw_delay_ms(ms: u32) void;

export fn zig_main() void {
    screen.init();
    keyboard.init();

    wifi.init();
    settings.init();
    draw_bar();
    chat.refresh();
    input.draw(irc.nick());

    while (true) : (hw_delay_ms(10)) {
        const wifi_changed = wifi.update();
        if (irc.update() or wifi_changed) {
            draw_bar();
            chat.refresh();
            input.draw(irc.nick());
        }
        const key = keyboard.poll() orelse continue;
        if (popup.is_open) popup.on_key(key) else handle(key);
        draw_bar();
        input.draw(irc.nick());
    }
}

fn handle(key: keyboard.Key) void {
    switch (key) {
        .up => chat.scroll_up(),
        .down => chat.scroll_down(),
        // Backspace on an empty line of code goes back to the line above.
        .backspace => if (!input.is_empty()) {
            _ = input.handle(key);
        } else if (chat.take_back(irc.nick())) |text| {
            input.set(text);
            chat.scroll_to_end();
        },
        else => if (input.handle(key)) |text| send(text),
    }
}

fn draw_bar() void {
    var buffer: [screen.cols]screen.Cell = undefined;
    var bar: screen.Cells = .{ .buffer = &buffer };
    bar.write(" zirc ", .{ .color = .orange, .background = .bar, .bold = true });
    bar.write(irc.server_name(), .{ .background = .bar, .color = switch (irc.state) {
        .online => .green,
        .off => .dim,
        else => .orange,
    } });
    bar.put(' ', .{ .background = .bar });
    bar.write(irc.channel(), .{ .color = .blue, .background = .bar });

    const status = "wifi ";
    bar.len = @min(bar.len, screen.cols - status.len - 1); // cut a long channel short
    while (bar.len < screen.cols - status.len) bar.put(' ', .{ .background = .bar });
    bar.write(status, .{ .background = .bar, .color = switch (wifi.state) {
        .connected => .green,
        .connecting => .orange,
        else => .dim,
    } });
    screen.draw(0, bar.items(), .bar);
}

fn send(text: []const u8) void {
    const nick = irc.nick();
    if (chat.open_block(nick) != null) {
        chat.add(nick, text);
        // Code goes out once it's finished, so you can still change it.
        if (chat.open_block(nick) == null) chat.finished_block(nick, irc.say);
    } else if (text.len == 0) {
        return;
    } else if (!command.run(text)) {
        if (chat.is_code_start(text) or irc.say(text)) {
            chat.add(nick, text);
        } else {
            input.set(text); // it wasn't sent, so keep it
        }
    }
    if (chat.open_block(nick) != null) input.indent_like(text);
    chat.scroll_to_end();
}

/// Prints to the USB console.
pub fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [256]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, fmt, args) catch "(line too long)\n";
    _ = printf("%.*s", @as(c_int, @intCast(text.len)), text.ptr);
}

pub const panic = std.debug.FullPanic(on_panic);

fn on_panic(message: []const u8, _: ?usize) noreturn {
    print("panic: {s}\n", .{message});
    while (true) hw_delay_ms(1000);
}
