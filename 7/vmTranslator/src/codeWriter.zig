const std = @import("std");
const Parser = @import("parser.zig");

const CodeWriter = @This();

const push_d = "@SP\nAM=M+1\nA=A-1\nM=D";
const pop_d = "@SP\nAM=M-1\nD=M";

labelNumber: usize = 0,

pub fn init() CodeWriter {
    return .{};
}

pub fn writeArithmetic(self: *CodeWriter, gpa: std.mem.Allocator, command_str: []const u8) ![]const u8 {
    const command = std.meta.stringToEnum(Parser.ArithmeticType, command_str) orelse return error.UnknownArithmetic;
    switch (command) {
        .neg, .not => return try std.fmt.allocPrint(gpa,
            \\@SP
            \\A=M-1
            \\M={s}M
        , .{command.toOp()}),
        .add, .sub, .@"and", .@"or" => return try std.fmt.allocPrint(gpa,
            \\@SP
            \\AM=M-1
            \\D=M
            \\A=A-1
            \\M=M{s}D
        , .{command.toOp()}),
        .eq, .gt, .lt => {
            defer self.labelNumber += 1;
            return try std.fmt.allocPrint(gpa,
                \\@SP
                \\AM=M-1
                \\D=M
                \\A=A-1
                \\D=M-D
                \\M=-1
                \\@CMP_END{d}
                \\D;J{s}
                \\@SP
                \\A=M-1
                \\M=0
                \\(CMP_END{d})
            , .{ self.labelNumber, command.toOp(), self.labelNumber });
        },
    }
}

pub fn writePushPop(gpa: std.mem.Allocator, command: Parser.CommandType, segment_str: []const u8, index: usize, fileName: []const u8) ![]const u8 {
    const segment = std.meta.stringToEnum(Parser.SegmentType, segment_str) orelse return error.UnknownSegment;
    const addr = try segment.toAddr(index, fileName);

    return switch (command) {
        .push => switch (segment) {
            .constant => std.fmt.allocPrint(gpa,
                \\@{f}
                \\D=A
            ++ "\n" ++ push_d, .{addr}),
            .local, .argument, .this, .that => std.fmt.allocPrint(gpa,
                \\@{f}
                \\D=M
                \\@{d}
                \\A=D+A
                \\D=M
            ++ "\n" ++ push_d, .{ addr, index }),
            .pointer, .temp, .static => std.fmt.allocPrint(gpa,
                \\@{f}
                \\D=M
            ++ "\n" ++ push_d, .{addr}),
        },
        .pop => switch (segment) {
            .local, .argument, .this, .that => std.fmt.allocPrint(gpa,
                \\@{f}
                \\D=M
                \\@{d}
                \\D=D+A
                \\@SP
                \\AM=M-1
                \\D=D+M
                \\A=D-M
                \\M=D-A
            , .{ addr, index }),
            .pointer,
            .temp,
            .static,
            => std.fmt.allocPrint(gpa, pop_d ++ "\n" ++
                \\@{f}
                \\M=D
            , .{addr}),
            .constant => error.PopConstant,
        },
        else => unreachable,
    };
}
