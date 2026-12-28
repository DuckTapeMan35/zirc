const std = @import("std");
const popup = @import("popup.zig");
const icons = @import("icons.zig");

extern fn hw_lcd_init() void;
extern fn hw_lcd_draw(x: c_int, y: c_int, w: c_int, h: c_int, pixels: [*]const u16) void;

pub const width = 240;
pub const height = 135;
pub const cols = width / glyph_width;
pub const rows = height / glyph_height;

const glyph_width = 6;
const glyph_height = 12;

/// The zimanight colours, in the byte order the screen expects.
pub const Color = enum(u16) {
    bg = rgb(0x070b15),
    bar = rgb(0x182340),
    text = rgb(0xd4d6e0),
    dim = rgb(0x7a82a0),
    blue = rgb(0x5bc2e7),
    green = rgb(0xb6dd87),
    orange = rgb(0xff8c42),
    purple = rgb(0xeb99e6),
    teal = rgb(0x51d2c7),
    red = rgb(0xe06c75),
    sky = rgb(0x65bcff),
    cyan = rgb(0x86e1fc),

    fn rgb(hex: u24) u16 {
        const r: u16 = hex >> 19;
        const g: u16 = (hex >> 10) & 0x3f;
        const b: u16 = (hex >> 3) & 0x1f;
        return @byteSwap(r << 11 | g << 5 | b);
    }
};

pub const Style = struct {
    color: Color = .text,
    background: Color = .bg,
    bold: bool = false,
    italic: bool = false,
    underline: bool = false,
    strike: bool = false,
    spoiler: bool = false,
};

pub const Cell = struct { char: u21, style: Style };

/// A growing list of styled characters. What doesn't fit is dropped.
pub const Cells = struct {
    buffer: []Cell,
    len: usize = 0,

    pub fn put(self: *Cells, char: u21, style: Style) void {
        if (self.len == self.buffer.len) return;
        self.buffer[self.len] = .{ .char = char, .style = style };
        self.len += 1;
    }

    /// Adds UTF-8 text. Bad bytes become '?'.
    pub fn write(self: *Cells, bytes: []const u8, style: Style) void {
        var i: usize = 0;
        while (i < bytes.len) {
            const len = char_len(bytes[i..]);
            self.put(std.unicode.utf8Decode(bytes[i..][0..len]) catch '?', style);
            i += len;
        }
    }

    pub fn items(self: Cells) []const Cell {
        return self.buffer[0..self.len];
    }
};

/// How many bytes the first character takes. A broken one counts as 1.
pub fn char_len(bytes: []const u8) usize {
    const len = std.unicode.utf8ByteSequenceLength(bytes[0]) catch return 1;
    if (len > bytes.len) return 1;
    _ = std.unicode.utf8Decode(bytes[0..len]) catch return 1;
    return len;
}

// One row of characters. The hardware reads it directly, so it can't be const.
var pixels: [width * glyph_height]u16 align(4) = undefined;

pub fn init() void {
    hw_lcd_init();
    @memset(&pixels, @backingInt(Color.bg));
    var y: usize = 0;
    while (y < height) : (y += glyph_height) {
        const h = @min(glyph_height, height - y);
        hw_lcd_draw(0, @intCast(y), width, @intCast(h), &pixels);
    }
}

/// Replaces a whole row, with `background` after the last cell.
pub fn draw(row: usize, cells: []const Cell, background: Color) void {
    var visible: [cols]Cell = @splat(.{ .char = ' ', .style = .{ .background = background } });
    const len = @min(cells.len, cols);
    @memcpy(visible[0..len], cells[0..len]);
    popup.cover(row, &visible);
    for (visible, 0..) |cell, col| draw_cell(col, cell);
    hw_lcd_draw(0, @intCast(row * glyph_height), width, glyph_height, &pixels);
}

fn draw_cell(col: usize, cell: Cell) void {
    const style = cell.style;
    for (glyph(cell.char), 0..) |font_bits, y| {
        var bits = font_bits;
        if (style.italic and y < 5) bits >>= 1;
        // Thicken to the right, but keep the gaps that make letters readable.
        if (style.bold) bits |= bits >> 1 & ~(bits << 1);
        if (style.underline and y == 11) bits = 0xff;
        if (style.strike and y == 6) bits = 0xff;
        if (style.spoiler) bits = if (y > 1 and y < 11) 0xff else 0;

        for (0..glyph_width) |x| {
            const on = bits & (@as(u8, 0x80) >> @intCast(x)) != 0;
            const color = if (on) style.color else style.background;
            pixels[y * width + col * glyph_width + x] = @backingInt(color);
        }
    }
}

const Glyph = [glyph_height]u8;

/// Where a character is in the font, or null if it's not there.
fn glyph_index(char: u21) ?usize {
    return switch (char) {
        0x20...0xff => char - 0x20, // enough for western European languages
        0x2500...0x257f => char - 0x2500 + 0xe0, // lines and corners for borders
        else => null,
    };
}

fn glyph(char: u21) *const Glyph {
    if (char >= icons.first_char and char <= icons.last_char) return &icons.glyphs[char - icons.first_char];
    return &font[glyph_index(char) orelse glyph_index('?').?];
}

/// The font, read from its text file while compiling.
const font: [0xe0 + 0x80]Glyph = blk: {
    @setEvalBranchQuota(5_000_000);
    var glyphs: [0xe0 + 0x80]Glyph = @splat(@splat(0));
    var index: ?usize = null;
    var row: usize = glyph_height;

    var lines = std.mem.splitScalar(u8, @embedFile("spleen-6x12.bdf"), '\n');
    while (lines.next()) |text| {
        if (std.mem.startsWith(u8, text, "ENCODING ")) {
            index = glyph_index(std.fmt.parseInt(u21, text["ENCODING ".len..], 10) catch unreachable);
        } else if (std.mem.startsWith(u8, text, "BITMAP")) {
            row = 0;
        } else if (row < glyph_height) {
            if (index) |i| glyphs[i][row] = std.fmt.parseInt(u8, text, 16) catch unreachable;
            row += 1;
        }
    }
    break :blk glyphs;
};
