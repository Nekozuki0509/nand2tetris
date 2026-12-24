const std = @import("std");

const Parser = @This();

lines: std.ArrayList(Command),
now: usize = 0,

pub const Command = union(enum) {
    arithmetic: ArithmeticType,
    push: struct { segment: SegmentType, index: usize },
    pop: struct { segment: SegmentType, index: usize },
    label: struct { label: []const u8 },
    goto: struct { label: []const u8 },
    @"if-goto": struct { label: []const u8 },
    function: struct { functionName: []const u8, nVars: usize },
    call: struct { functionName: []const u8, nArgs: usize },
    @"return",

    const table = std.StaticStringMap(CommandType).initComptime(.{
        .{ "push", .push },
        .{ "pop", .pop },
        .{ "label", .label },
        .{ "goto", .goto },
        .{ "if-goto", .@"if-goto" },
        .{ "function", .function },
        .{ "call", .call },
        .{ "return", .@"return" },
    });

    fn parse(line: []const u8) !Command {
        var it = std.mem.tokenizeScalar(u8, line, ' ');
        const word = it.next() orelse return error.EmptyCommand;

        if (std.meta.stringToEnum(ArithmeticType, word)) |op| return .{ .arithmetic = op };

        return switch (table.get(word) orelse return error.UnknownCommand) {
            .arithmetic => unreachable,
            inline else => |t| @unionInit(Command, @tagName(t), try parseArg(@FieldType(Command, @tagName(t)), &it)),
        };
    }

    fn parseArg(comptime T: type, it: anytype) !T {
        switch (@typeInfo(T)) {
            .void => return {},
            .int => return std.fmt.parseInt(T, it.next() orelse return error.MissingArg, 0),
            .pointer => return it.next() orelse return error.MissingArg,
            .@"enum" => return std.meta.stringToEnum(T, it.next() orelse return error.MissingArg) orelse error.InvalidArg,
            .@"struct" => |s| {
                var v: T = undefined;
                inline for (s.field_names, s.field_types) |name, ty| @field(v, name) = try parseArg(ty, it);

                return v;
            },
            else => @compileError("unknown type: " ++ @typeName(T)),
        }
    }
};
pub const CommandType = std.meta.Tag(Command);

pub const ArithmeticType = enum {
    add,
    sub,
    neg,
    eq,
    gt,
    lt,
    @"and",
    @"or",
    not,

    pub fn toOp(self: ArithmeticType) []const u8 {
        return switch (self) {
            .add => "+",
            .eq => "EQ",
            .gt => "GT",
            .lt => "LT",
            .@"and" => "&",
            .@"or" => "|",
            .not => "!",
            .sub, .neg => "-",
        };
    }
};

pub const SegmentType = enum {
    argument,
    local,
    static,
    constant,
    this,
    that,
    pointer,
    temp,

    pub const Addr = union(enum) {
        symbol: []const u8,
        number: usize,
        static: struct { file: []const u8, index: usize },

        pub fn format(self: Addr, w: *std.Io.Writer) std.Io.Writer.Error!void {
            switch (self) {
                .symbol => |s| try w.writeAll(s),
                .number => |n| try w.print("{d}", .{n}),
                .static => |s| try w.print("{s}.{d}", .{ s.file, s.index }),
            }
        }
    };

    pub fn toAddr(self: SegmentType, index: usize, fileName: []const u8) !Addr {
        return switch (self) {
            .argument => .{ .symbol = "ARG" },
            .local => .{ .symbol = "LCL" },
            .this => .{ .symbol = "THIS" },
            .that => .{ .symbol = "THAT" },
            .pointer => switch (index) {
                0 => .{ .symbol = "THIS" },
                1 => .{ .symbol = "THAT" },
                else => error.InvalidPointerIndex,
            },
            .temp => .{ .number = 5 + index },
            .constant => .{ .number = index },
            .static => .{ .static = .{ .file = fileName, .index = index } },
        };
    }
};

pub fn init(gpa: std.mem.Allocator, content: []const u8) !Parser {
    var list: std.ArrayList(Command) = .empty;
    errdefer list.deinit(gpa);

    var it = std.mem.tokenizeAny(u8, content, "\r\n");
    while (it.next()) |raw| {
        const command = Command.parse(std.mem.trim(u8, if (std.mem.indexOf(u8, raw, "//")) |i| raw[0..i] else raw, &std.ascii.whitespace)) catch |err| switch (err) {
            error.EmptyCommand => continue,
            else => return err,
        };

        try list.append(gpa, command);
    }

    return .{ .lines = list };
}

pub fn deinit(self: *Parser, gpa: std.mem.Allocator) void {
    self.lines.deinit(gpa);
}

fn current(self: *Parser) Command {
    return self.lines.items[self.now - 1];
}

pub fn hasMoreLines(self: *Parser) bool {
    return self.now < self.lines.items.len;
}

pub fn advance(self: *Parser) void {
    std.debug.assert(self.hasMoreLines());
    self.now += 1;
}

pub fn commandType(self: *Parser) CommandType {
    return std.meta.activeTag(self.current());
}

fn asStr(v: anytype) []const u8 {
    return switch (@typeInfo(@TypeOf(v))) {
        .@"enum" => @tagName(v),
        .pointer => v,
        else => @compileError("invalid type: " ++ @typeName(@TypeOf(v))),
    };
}

pub fn arg1(self: *Parser) []const u8 {
    return switch (self.current()) {
        .arithmetic => |op| @tagName(op),
        inline else => |p| switch (@typeInfo(@TypeOf(p))) {
            .@"struct" => |s| asStr(@field(p, s.field_names[0])),
            else => unreachable,
        },
    };
}

pub fn arg2(self: *Parser) usize {
    return switch (self.current()) {
        inline .push, .pop => |p| p.index,
        .function => |f| f.nVars,
        .call => |c| c.nArgs,
        else => unreachable,
    };
}
