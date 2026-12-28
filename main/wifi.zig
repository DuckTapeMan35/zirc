const std = @import("std");
const chat = @import("chat.zig");

pub const Network = extern struct {
    name: [33]u8,
    signal: i8,
    locked: bool,

    pub fn text(self: *const Network) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }
};

extern fn hw_net_init() bool;
extern fn hw_wifi_connect(name: [*:0]const u8, password: [*:0]const u8) void;
extern fn hw_wifi_state() c_int;
extern fn hw_wifi_error() c_int;
extern fn hw_wifi_address(out: [*]u8, size: usize) void;
extern fn hw_wifi_scan(out: [*]Network, max: c_int) c_int;
extern fn hw_setting_load(key: [*:0]const u8, out: [*]u8, size: usize) bool;
extern fn hw_setting_save(key: [*:0]const u8, value: [*:0]const u8) bool;

pub const State = enum(c_int) { off, connecting, connected, _ };

pub var state: State = .off;
var last_error: c_int = 0;
var unsaved = false;

var name: [33]u8 = @splat(0);
var password: [65]u8 = @splat(0);

pub fn init() void {
    if (!hw_net_init()) chat.info("Settings can't be saved on this device.", .{});

    if (hw_setting_load("wifi_name", &name, name.len)) {
        _ = hw_setting_load("wifi_password", &password, password.len);
        chat.info("Joining {s}...", .{text(&name)});
        hw_wifi_connect(@ptrCast(&name), @ptrCast(&password));
    } else {
        chat.info("Type /wifi to see the networks nearby.", .{});
    }
}

pub fn join(new_name: []const u8, new_password: []const u8) void {
    if (new_name.len >= name.len or new_password.len >= password.len) {
        return chat.info("That name or password is too long.", .{});
    }
    name = @splat(0);
    password = @splat(0);
    @memcpy(name[0..new_name.len], new_name);
    @memcpy(password[0..new_password.len], new_password);
    unsaved = true;
    last_error = 0;
    chat.info("Joining {s}...", .{new_name});
    hw_wifi_connect(@ptrCast(&name), @ptrCast(&password));
}

/// Finds the networks nearby, strongest first. Takes a few seconds.
pub fn scan(out: *[20]Network) []const Network {
    const found: usize = @intCast(hw_wifi_scan(out, out.len));
    var count: usize = 0;
    for (out[0..found]) |network| {
        // Hidden networks have no name, and big ones show up several times.
        if (network.text().len == 0) continue;
        const repeated = for (out[0..count]) |*other| {
            if (std.mem.eql(u8, other.text(), network.text())) break true;
        } else false;
        if (repeated) continue;
        out[count] = network;
        count += 1;
    }
    return out[0..count];
}

pub fn is_connected_to(network: []const u8) bool {
    return state == .connected and std.mem.eql(u8, text(&name), network);
}

/// Call often. Returns true when something changed.
pub fn update() bool {
    const new_state: State = @fromBackingInt(@intCast(hw_wifi_state()));
    const new_error = hw_wifi_error();
    if (new_state == state and new_error == last_error) return false;

    if (new_state == .connected and state != .connected) {
        var address: [16]u8 = @splat(0);
        hw_wifi_address(&address, address.len);
        chat.info("Connected to {s} as {s}", .{ text(&name), text(&address) });
        if (unsaved) {
            unsaved = false;
            // Only worth remembering once it has worked.
            if (!hw_setting_save("wifi_name", @ptrCast(&name)) or
                !hw_setting_save("wifi_password", @ptrCast(&password)))
            {
                chat.info("Couldn't save it for next time.", .{});
            }
        }
    } else if (state == .connected and new_state != .connected) {
        chat.info("Lost the Wi-Fi, reconnecting...", .{});
    } else if (new_error != last_error and new_error != 0) {
        switch (new_error) {
            // The codes are from ESP-IDF's esp_wifi_types_generic.h.
            2, 15, 202, 204 => chat.info("{s}: wrong password?", .{text(&name)}),
            201, 210, 211, 212 => chat.info("{s}: can't find that network", .{text(&name)}),
            else => chat.info("{s}: failed ({d}), retrying", .{ text(&name), new_error }),
        }
    }
    state = new_state;
    last_error = new_error;
    return true;
}

fn text(bytes: []const u8) []const u8 {
    return std.mem.sliceTo(bytes, 0);
}
