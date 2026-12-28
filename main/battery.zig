const std = @import("std");
const screen = @import("screen.zig");
const icons = @import("icons.zig");

extern fn hw_time_ms() u64;
extern fn hw_battery_mv() c_int;
extern fn hw_usb_connected() bool;

var percent: ?u8 = null;
var plugged_in = false;

const read_every = 5_000;
var read_at: u64 = 0;

/// Call often. Returns true when something changed.
pub fn update() bool {
    const now = hw_time_ms();
    if (now < read_at) return false;
    read_at = now + read_every;

    const old_percent = percent;
    const old_plugged_in = plugged_in;
    plugged_in = hw_usb_connected();
    const new = from_voltage(hw_battery_mv());
    // It moves up and down a little, so ignore small changes.
    if (percent == null or new == null or @abs(@as(i16, percent.?) - new.?) > 2 or plugged_in != old_plugged_in) {
        percent = new;
    }
    return percent != old_percent or plugged_in != old_plugged_in;
}

/// Writes it for the top bar, with a bolt when it's plugged into a computer.
pub fn write(cells: *screen.Cells) void {
    const known = percent orelse return;
    const style: screen.Style = .{ .background = .bar, .color = if (plugged_in or known > 30)
        .green
    else if (known > 15)
        .orange
    else
        .red };

    if (plugged_in) cells.write(icons.bolt, style);
    cells.write(icons.battery(known), style);
    var buffer: [8]u8 = undefined;
    cells.write(std.fmt.bufPrint(&buffer, " {d}% ", .{known}) catch unreachable, style);
}

const Point = struct { mv: c_int, percent: c_int };

// Lithium batteries drop fast at both ends, and slowly in the middle.
const curve = [_]Point{
    .{ .mv = 3300, .percent = 0 },
    .{ .mv = 3600, .percent = 7 },
    .{ .mv = 3700, .percent = 15 },
    .{ .mv = 3750, .percent = 25 },
    .{ .mv = 3800, .percent = 42 },
    .{ .mv = 3850, .percent = 57 },
    .{ .mv = 3950, .percent = 75 },
    .{ .mv = 4050, .percent = 89 },
    .{ .mv = 4150, .percent = 100 },
};

fn from_voltage(mv: c_int) ?u8 {
    if (mv < 2500) return null; // there's no battery
    if (mv <= curve[0].mv) return 0;
    for (curve[0 .. curve.len - 1], curve[1..]) |low, high| {
        if (mv > high.mv) continue;
        return @intCast(low.percent + @divTrunc((mv - low.mv) * (high.percent - low.percent), high.mv - low.mv));
    }
    return 100;
}
