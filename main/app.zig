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
const editor = @import("editor.zig");
const battery = @import("battery.zig");
const icons = @import("icons.zig");

extern fn printf(format: [*:0]const u8, ...) c_int;
extern fn hw_delay_ms(ms: u32) void;

export fn zig_main() void {
    screen.init();
    keyboard.init();

    wifi.init();
    settings.init();
    if (settings.picked) irc.connect();
    draw_bar();
    chat.refresh();
    draw_input();

    while (true) : (hw_delay_ms(10)) {
        const wifi_changed = wifi.update();
        if (irc.update() or wifi_changed) {
            draw_bar();
            chat.refresh();
            draw_input();
        }
        if (battery.update()) draw_bar();
        const key = keyboard.poll() orelse continue;
        if (popup.is_open) {
            popup.on_key(key);
        } else if (editor.is_open) {
            editor.handle(key);
        } else {
            handle(key);
        }
        draw_bar();
        draw_input();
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

    var end_buffer: [16]screen.Cell = undefined;
    var end: screen.Cells = .{ .buffer = &end_buffer };
    battery.write(&end);
    end.write(icons.wifi, .{ .background = .bar, .color = switch (wifi.state) {
        .connected => .green,
        .connecting => .orange,
        else => .dim,
    } });
    end.put(' ', .{ .background = .bar });

    bar.len = @min(bar.len, screen.cols - end.len - 1); // cut a long channel short
    while (bar.len < screen.cols - end.len) bar.put(' ', .{ .background = .bar });
    for (end.items()) |cell| bar.put(cell.char, cell.style);
    screen.draw(0, bar.items(), .bar);
}

fn handle(key: keyboard.Key) void {
    switch (key) {
        .up => chat.scroll_up(),
        .down => chat.scroll_down(),
        else => if (input.handle(key)) |text| send(text),
    }
}

fn draw_input() void {
    if (editor.is_open) editor.draw() else input.draw();
}

fn send(text: []const u8) void {
    if (text.len == 0) return;
    if (chat.is_code_start(text)) return editor.open(std.mem.trim(u8, text["@code".len..], " "));
    if (!command.run(text)) {
        if (irc.say(text)) {
            chat.add(irc.nick(), text);
        } else {
            input.set(text); // it wasn't sent, so keep it
        }
    }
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
