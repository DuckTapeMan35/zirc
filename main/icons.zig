pub const wifi = "\u{e000}\u{e001}";
pub const lock = "\u{e002}";
pub const bolt = "\u{e004}";

/// A battery that's this full, from 0 to 100.
pub fn battery(percent: u8) []const u8 {
    // Every step is one column of pixels. It's only empty at 0.
    const step = (@as(usize, percent) * battery_steps + 99) / 100;
    return batteries[@min(step, battery_steps)];
}

const battery_steps = 7;
const batteries: [battery_steps + 1][]const u8 = .{
    "\u{e006}\u{e007}", "\u{e008}\u{e009}", "\u{e00a}\u{e00b}", "\u{e00c}\u{e00d}",
    "\u{e00e}\u{e00f}", "\u{e010}\u{e011}", "\u{e012}\u{e013}", "\u{e014}\u{e015}",
};

pub const first_char = 0xe000;
pub const last_char = first_char + glyphs.len - 1;

/// Every icon is two characters wide, so two of these.
pub const glyphs: [(3 + batteries.len) * 2][12]u8 = blk: {
    @setEvalBranchQuota(20_000);
    var all: [(3 + batteries.len) * 2][12]u8 = @splat(@splat(0));
    for ([_][12][]const u8{ wifi_picture, lock_picture, bolt_picture }, 0..) |picture, i| {
        for (picture, 0..) |row, y| {
            for (row, 0..) |pixel, x| {
                if (pixel == '#') all[i * 2 + x / 6][y] |= 0x80 >> (x % 6);
            }
        }
    }
    for (0..batteries.len) |step| {
        for (battery_picture, 0..) |row, y| {
            for (row, 0..) |pixel, x| {
                // The digits say how full it is when that pixel is on.
                const on = pixel == '#' or (pixel >= '1' and pixel - '0' <= step);
                if (on) all[(3 + step) * 2 + x / 6][y] |= 0x80 >> (x % 6);
            }
        }
    }
    break :blk all;
};

const wifi_picture = [12][]const u8{
    "            ",
    "            ",
    "  #######   ",
    " #       #  ",
    "#  #####  # ",
    "  #     #   ",
    "    ###     ",
    "   #   #    ",
    "            ",
    "     #      ",
    "            ",
    "            ",
};

const lock_picture = [12][]const u8{
    "            ",
    "            ",
    " ###        ",
    "#   #       ",
    "#   #       ",
    "#####       ",
    "#####       ",
    "## ##       ",
    "#####       ",
    "#####       ",
    "            ",
    "            ",
};

const bolt_picture = [12][]const u8{
    "            ",
    "            ",
    "   #        ",
    "  ##        ",
    " ##         ",
    "#####       ",
    "  ##        ",
    " ##         ",
    " #          ",
    "            ",
    "            ",
    "            ",
};

const battery_picture = [12][]const u8{
    "            ",
    "            ",
    "            ",
    "########### ",
    "#         # ",
    "# 1234567 ##",
    "# 1234567 ##",
    "# 1234567 ##",
    "#         # ",
    "########### ",
    "            ",
    "            ",
};
