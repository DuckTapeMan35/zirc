extern fn hw_keys_init() void;
extern fn hw_keys() u64;

pub const Key = union(enum) { char: u8, ctrl: u8, enter, backspace, tab, escape, up, down, left, right };

const row_len = 14;
const plain = "`1234567890-=\x08" ++ "\tqwertyuiop[]\\" ++ "\x00\x00asdfghjkl;'\n" ++ "\x00\x00\x00zxcvbnm,./ ";
const shifted = "~!@#$%^&*()_+\x08" ++ "\tQWERTYUIOP{}|" ++ "\x00\x00ASDFGHJKL:\"\n" ++ "\x00\x00\x00ZXCVBNM<>? ";

const fn_key = bit(2, 0);
const shift_key = bit(2, 1);
const ctrl_key = bit(3, 0);
const modifiers = fn_key | shift_key | ctrl_key | bit(3, 1) | bit(3, 2);

// In polls, so 10 ms each.
const repeat_delay = 40;
const repeat_every = 4;

var last_scan: u64 = 0;
var handled: u64 = 0; // keys that are down and already typed
var held: ?u6 = null; // the newest key, which repeats
var held_for: u32 = 0;

fn bit(row: u6, col: u6) u64 {
    return @as(u64, 1) << (row * row_len + col);
}

pub fn init() void {
    hw_keys_init();
}

/// Call every 10 ms. Returns at most one key.
pub fn poll() ?Key {
    const scan = hw_keys();
    // Contacts bounce, so only trust what two scans in a row agree on.
    const down = scan & last_scan;
    const maybe_down = scan | last_scan;
    last_scan = scan;

    handled &= maybe_down;
    if (held) |index| {
        if (handled & (@as(u64, 1) << index) == 0) held = null;
    }

    const new = down & ~handled & ~modifiers;
    if (new != 0) {
        const index: u6 = @intCast(@ctz(new));
        handled |= @as(u64, 1) << index;
        held = index;
        held_for = 0;
        return translate(index, down);
    }

    const index = held orelse return null;
    held_for += 1;
    if (held_for < repeat_delay or (held_for - repeat_delay) % repeat_every != 0) return null;
    return translate(index, down);
}

fn translate(index: u6, down: u64) ?Key {
    const char = plain[index];
    if (down & fn_key != 0) return switch (char) {
        '`' => .escape,
        ';' => .up,
        '.' => .down,
        ',' => .left,
        '/' => .right,
        else => null,
    };
    return switch (char) {
        '\n' => .enter,
        '\t' => .tab,
        0x08 => .backspace,
        else => if (down & ctrl_key != 0)
            .{ .ctrl = char }
        else
            .{ .char = if (down & shift_key != 0) shifted[index] else char },
    };
}
