const std = @import("std");
const screen = @import("screen.zig");
const Style = screen.Style;

/// What a line starts inside of, when something spans several lines.
pub const State = enum { normal, comment, string };

const Pair = struct { []const u8, []const u8 };

pub const Language = struct {
    names: []const []const u8,
    keywords: []const []const u8,
    types: []const []const u8 = &.{},
    constants: []const []const u8 = &.{ "true", "false", "null" },
    comment: []const u8,
    block_comment: ?Pair = null,
    quotes: []const u8 = "\"'",
    block_string: ?Pair = null,
    /// The rest of the line is a string after this.
    string_line: ?[]const u8 = null,
    /// Quill's effects, which only mean something after `:` or `->`.
    effects: []const []const u8 = &.{},
    /// Whether `.red` and `error.NotFound` are values.
    dot_values: bool = false,
    /// Words can start with this, like `@import` or `#include`.
    prefix: u8 = 0,
};

const c_block: Pair = .{ "/*", "*/" };

const languages = [_]Language{ .{
    .names = &.{"zig"},
    .keywords = &.{
        "align",
        "and",
        "asm",
        "break",
        "callconv",
        "catch",
        "comptime",
        "const",
        "continue",
        "defer",
        "else",
        "enum",
        "errdefer",
        "error",
        "export",
        "extern",
        "fn",
        "for",
        "if",
        "inline",
        "opaque",
        "or",
        "orelse",
        "packed",
        "pub",
        "return",
        "struct",
        "switch",
        "test",
        "threadlocal",
        "try",
        "union",
        "unreachable",
        "var",
        "volatile",
        "while",
    },
    .types = &.{
        "anyerror",
        "anyopaque",
        "anytype",
        "bool",
        "comptime_int",
        "f16",
        "f32",
        "f64",
        "i8",
        "i16",
        "i32",
        "i64",
        "isize",
        "noreturn",
        "type",
        "u8",
        "u16",
        "u32",
        "u64",
        "usize",
        "void",
    },
    .constants = &.{ "true", "false", "null", "undefined" },
    .comment = "//",
    .string_line = "\\\\",
    .dot_values = true,
    .prefix = '@',
}, .{
    .names = &.{ "quill", "qu" },
    .keywords = &.{
        "break",
        "catch",
        "const",
        "continue",
        "else",
        "enum",
        "error",
        "extern",
        "fn",
        "for",
        "if",
        "mut",
        "orelse",
        "pub",
        "return",
        "self",
        "states",
        "struct",
        "switch",
        "trait",
        "try",
        "union",
        "while",
    },
    .types = &.{ "bool", "c_int", "f32", "f64", "i16", "i32", "i64", "i8", "isize", "type", "u16", "u32", "u64", "u8", "usize", "void" },
    .constants = &.{ "true", "false", "null", "undefined" },
    .comment = "//",
    .effects = &.{
        "arena",
        "effect",
        "fails",
        "frees",
        "fresh",
        "from",
        "has",
        "into",
        "io",
        "irrevocable",
        "keeps",
        "moves",
        "nullable",
        "out",
        "own",
        "ref",
        "refmut",
        "snapshot",
        "staged",
        "suspends",
        "undo",
    },
    .dot_values = true,
    .prefix = '@',
}, .{
    .names = &.{ "c", "h", "cpp", "c++" },
    .keywords = &.{
        "break",
        "case",
        "class",
        "const",
        "continue",
        "default",
        "delete",
        "do",
        "else",
        "enum",
        "extern",
        "for",
        "goto",
        "if",
        "inline",
        "namespace",
        "new",
        "private",
        "public",
        "return",
        "sizeof",
        "static",
        "struct",
        "switch",
        "template",
        "typedef",
        "union",
        "using",
        "virtual",
        "volatile",
        "while",
    },
    .types = &.{
        "auto",
        "bool",
        "char",
        "double",
        "float",
        "int",
        "int8_t",
        "int16_t",
        "int32_t",
        "int64_t",
        "long",
        "short",
        "signed",
        "size_t",
        "uint8_t",
        "uint16_t",
        "uint32_t",
        "uint64_t",
        "unsigned",
        "void",
    },
    .constants = &.{ "true", "false", "NULL", "nullptr" },
    .comment = "//",
    .block_comment = c_block,
    .prefix = '#',
}, .{
    .names = &.{ "rust", "rs" },
    .keywords = &.{
        "as",
        "async",
        "await",
        "break",
        "const",
        "continue",
        "crate",
        "else",
        "enum",
        "extern",
        "fn",
        "for",
        "if",
        "impl",
        "in",
        "let",
        "loop",
        "match",
        "mod",
        "move",
        "mut",
        "pub",
        "ref",
        "return",
        "self",
        "static",
        "struct",
        "super",
        "trait",
        "type",
        "unsafe",
        "use",
        "where",
        "while",
    },
    .types = &.{
        "bool",
        "char",
        "f32",
        "f64",
        "i8",
        "i16",
        "i32",
        "i64",
        "isize",
        "str",
        "u8",
        "u16",
        "u32",
        "u64",
        "usize",
    },
    .constants = &.{ "true", "false", "None" },
    .comment = "//",
    .block_comment = c_block,
}, .{
    .names = &.{ "js", "javascript", "ts", "typescript", "astro" },
    .keywords = &.{
        "as",
        "async",
        "await",
        "break",
        "case",
        "catch",
        "class",
        "const",
        "continue",
        "default",
        "delete",
        "do",
        "else",
        "export",
        "extends",
        "finally",
        "for",
        "from",
        "function",
        "if",
        "import",
        "in",
        "instanceof",
        "interface",
        "let",
        "new",
        "of",
        "return",
        "switch",
        "this",
        "throw",
        "try",
        "type",
        "typeof",
        "var",
        "while",
        "yield",
    },
    .types = &.{ "any", "boolean", "never", "number", "string", "unknown", "void" },
    .constants = &.{ "true", "false", "null", "undefined" },
    .comment = "//",
    .block_comment = c_block,
    .block_string = .{ "`", "`" },
}, .{
    .names = &.{"lua"},
    .keywords = &.{
        "and",
        "break",
        "do",
        "else",
        "elseif",
        "end",
        "for",
        "function",
        "goto",
        "if",
        "in",
        "local",
        "not",
        "or",
        "repeat",
        "return",
        "then",
        "until",
        "while",
    },
    .constants = &.{ "true", "false", "nil" },
    .comment = "--",
    .block_comment = .{ "--[[", "]]" },
    .block_string = .{ "[[", "]]" },
}, .{
    .names = &.{ "python", "py" },
    .keywords = &.{
        "and",
        "as",
        "assert",
        "async",
        "await",
        "break",
        "class",
        "continue",
        "def",
        "del",
        "elif",
        "else",
        "except",
        "finally",
        "for",
        "from",
        "global",
        "if",
        "import",
        "in",
        "is",
        "lambda",
        "not",
        "or",
        "pass",
        "raise",
        "return",
        "self",
        "try",
        "while",
        "with",
        "yield",
    },
    .types = &.{ "bool", "bytes", "dict", "float", "int", "list", "set", "str", "tuple" },
    .constants = &.{ "True", "False", "None" },
    .comment = "#",
    .block_string = .{ "\"\"\"", "\"\"\"" },
    .prefix = '@',
}, .{
    .names = &.{"nix"},
    .keywords = &.{ "assert", "else", "if", "in", "inherit", "let", "or", "rec", "then", "with" },
    .comment = "#",
    .block_comment = c_block,
    .quotes = "\"",
    .block_string = .{ "''", "''" },
}, .{
    .names = &.{ "sh", "bash", "fish", "nu" },
    .keywords = &.{
        "alias",
        "begin",
        "break",
        "case",
        "def",
        "do",
        "done",
        "elif",
        "else",
        "end",
        "esac",
        "export",
        "fi",
        "for",
        "function",
        "if",
        "in",
        "let",
        "local",
        "match",
        "mut",
        "return",
        "set",
        "then",
        "while",
    },
    .comment = "#",
    .prefix = '$',
} };

/// Finds a language by the name after `@code`.
pub fn find(name: []const u8) ?*const Language {
    for (&languages) |*language| {
        for (language.names) |known| {
            if (std.ascii.eqlIgnoreCase(known, name)) return language;
        }
    }
    return null;
}

/// Colours a line and returns the state the next one starts in. Without `out`
/// it only works out the state.
pub fn line(out: ?*screen.Cells, s: []const u8, maybe_language: ?*const Language, start: State) State {
    const language = maybe_language orelse {
        write(out, s, .{ .color = .green });
        return .normal;
    };

    var i: usize = 0;
    var state = start;
    var effects: ?usize = null;
    while (i < s.len) {
        const rest = s[i..];
        const len, const style: Style = switch (state) {
            .comment => .{ block_end(rest, 0, language.block_comment.?, &state), comment },
            .string => .{ block_end(rest, 0, language.block_string.?, &state), string },
            .normal => token(language, s, i, &state, effects != null),
        };
        if (language.effects.len > 0) effects = follow_effects(s, i, effects);
        write(out, rest[0..len], style);
        i += len;
    }
    return state;
}

const comment: Style = .{ .color = .dim, .italic = true };
const string: Style = .{ .color = .green };
const plain: Style = .{};

const Token = struct { usize, Style };

/// Says how many brackets deep `s[i]` leaves us inside effects, or null
/// outside them. They go from `:` or `->` to the end of the declaration.
fn follow_effects(s: []const u8, i: usize, now: ?usize) ?usize {
    const depth = now orelse {
        const arrow = s[i] == '>' and i > 0 and s[i - 1] == '-';
        // `while (x) : (step)` has a colon too.
        const colon = s[i] == ':' and !std.mem.startsWith(u8, std.mem.trimStart(u8, s[i + 1 ..], " "), "(");
        return if (arrow or colon) 0 else null;
    };
    return switch (s[i]) {
        '[', '(', '<' => depth + 1,
        ']', ')' => if (depth == 0) null else depth - 1,
        '>' => if (s[i - 1] == '-') depth else if (depth == 0) null else depth - 1,
        ',' => if (depth == 0) null else depth,
        '=', ';', '{' => null,
        else => depth,
    };
}

fn token(language: *const Language, s: []const u8, i: usize, state: *State, in_effects: bool) Token {
    const rest = s[i..];
    if (language.block_comment) |pair| {
        if (std.mem.startsWith(u8, rest, pair[0])) {
            state.* = .comment;
            return .{ block_end(rest, pair[0].len, pair, state), comment };
        }
    }
    if (std.mem.startsWith(u8, rest, language.comment)) {
        // `#` inside a word, like `$#` or `.#fmt`, isn't a comment.
        if (language.comment[0] != '#' or i == 0 or s[i - 1] == ' ') return .{ rest.len, comment };
    }
    if (language.block_string) |pair| {
        if (std.mem.startsWith(u8, rest, pair[0])) {
            state.* = .string;
            return .{ block_end(rest, pair[0].len, pair, state), string };
        }
    }
    if (language.string_line) |prefix| {
        if (std.mem.startsWith(u8, rest, prefix)) return .{ rest.len, string };
    }
    if (std.mem.indexOfScalar(u8, language.quotes, rest[0]) != null) {
        if (quoted(rest)) |len| return .{ len, string };
    }

    if (std.ascii.isDigit(rest[0])) {
        var len: usize = 1;
        while (len < rest.len and (word_char(rest[len]) or rest[len] == '.')) : (len += 1) {
            if (std.mem.startsWith(u8, rest[len..], "..")) break; // a range
        }
        return .{ len, .{ .color = .orange } };
    }

    const special = language.prefix != 0 and rest[0] == language.prefix;
    if (special or word_char(rest[0])) {
        var len: usize = 1;
        while (len < rest.len and word_char(rest[len])) len += 1;
        const next = if (len < rest.len) rest[len] else 0;
        const after_dot = i > 0 and s[i - 1] == '.' and (i < 2 or s[i - 2] != '.');
        if (in_effects) return .{ len, effect(language, rest[0..len], next == '.' or after_dot) };
        if (language.dot_values and after_dot and next != '(' and is_value(s, i, len)) return .{ len, .{ .color = .orange } };
        return .{ len, if (special) .{ .color = .purple } else word(language, rest[0..len], next, after_dot) };
    }

    if (rest[0] == ' ' or rest[0] >= 0x80) return .{ screen.char_len(rest), plain };
    return .{ 1, .{ .color = if (std.mem.indexOfScalar(u8, "()[]{},;", rest[0]) != null) .dim else .cyan } };
}

/// Whether the word after a dot is `.red` or `error.NotFound`, and not a
/// field, like `x.red` or `.red = 1`.
fn is_value(s: []const u8, i: usize, len: usize) bool {
    const before = s[0 .. i - 1];
    if (std.mem.endsWith(u8, before, "error")) return true;
    if (before.len > 0 and std.mem.indexOfScalar(u8, " ({[,", before[before.len - 1]) == null) return false;
    const after = std.mem.trimStart(u8, s[i + len ..], " ");
    return !std.mem.startsWith(u8, after, "=") or std.mem.startsWith(u8, after, "=>") or std.mem.startsWith(u8, after, "==");
}

fn effect(language: *const Language, text: []const u8, has_dot: bool) Style {
    if (contains(language.constants, text)) return .{ .color = .orange };
    if (!has_dot and contains(language.effects, text)) return .{ .color = .cyan };
    if (contains(language.keywords, text)) return .{ .color = .purple, .italic = true };
    return .{ .color = .sky };
}

fn word(language: *const Language, text: []const u8, next: u8, after_dot: bool) Style {
    if (next == '(' and !contains(language.keywords, text)) return .{ .color = .blue, .bold = true };
    if (after_dot) return .{ .color = .teal };
    if (contains(language.keywords, text)) return .{ .color = .purple, .italic = true };
    if (contains(language.constants, text)) return .{ .color = .orange };
    if (contains(language.types, text) or std.ascii.isUpper(text[0])) return .{ .color = .sky };
    return plain;
}

/// How far a comment or string that spans lines goes on this one.
fn block_end(s: []const u8, from: usize, pair: Pair, state: *State) usize {
    const end = std.mem.indexOfPos(u8, s, from, pair[1]) orelse return s.len;
    state.* = .normal;
    return end + pair[1].len;
}

/// The length of a string with its quotes, or null if it never closes.
fn quoted(s: []const u8) ?usize {
    var i: usize = 1;
    while (i < s.len) : (i += 1) {
        if (s[i] == '\\') i += 1 else if (s[i] == s[0]) return i + 1;
    }
    // An apostrophe on its own is more likely a Rust lifetime.
    return if (s[0] == '\'') null else s.len;
}

fn word_char(char: u8) bool {
    return std.ascii.isAlphanumeric(char) or char == '_';
}

fn contains(list: []const []const u8, text: []const u8) bool {
    for (list) |item| if (std.mem.eql(u8, item, text)) return true;
    return false;
}

fn write(out: ?*screen.Cells, bytes: []const u8, style: Style) void {
    var with_background = style;
    with_background.background = .bar;
    if (out) |cells| cells.write(bytes, with_background);
}
