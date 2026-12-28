const std = @import("std");
const chat = @import("chat.zig");
const irc = @import("irc.zig");
const keyboard = @import("keyboard.zig");
const popup = @import("popup.zig");

/// Shows the certificate that was refused, to decide if it's the right one.
pub fn open() void {
    const refused = irc.refused_certificate() orelse
        return chat.info("There's no certificate to look at.", .{});

    popup.open(irc.server_name(), "Enter trusts it, Esc doesn't");
    if (refused.changed) {
        popup.add_line(.bg).write("It isn't the one you trusted!", .{ .color = .red });
    } else {
        popup.add_line(.bg).write("No known company vouches for it.", .{});
    }
    popup.add_line(.bg).write("Its SHA-256 fingerprint is:", .{ .color = .dim });

    var hex: [64]u8 = undefined;
    _ = std.fmt.bufPrint(&hex, "{x}", .{&refused.fingerprint}) catch unreachable;
    popup.add_line(.bg).write(hex[0..32], .{ .color = .sky });
    popup.add_line(.bg).write(hex[32..], .{ .color = .sky });

    popup.on_key = handle;
    chat.refresh();
}

fn handle(key: keyboard.Key) void {
    switch (key) {
        .enter => irc.trust_certificate(),
        .escape => {},
        .char => |char| if (char != '`') return,
        else => return,
    }
    popup.close();
    chat.refresh();
}
