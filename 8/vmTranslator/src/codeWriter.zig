const std = @import("std");
const Parser = @import("parser.zig");

const CodeWriter = @This();

const push_d = "@SP\nAM=M+1\nA=A-1\nM=D";
const pop_d = "@SP\nAM=M-1\nD=M";

gpa: std.mem.Allocator,
labelNumber: usize = 0,
fileName: []const u8 = undefined,
functionName: []const u8 = "",

pub fn init(gpa: std.mem.Allocator) CodeWriter {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *CodeWriter) void {
    self.gpa.free(self.fileName);
}

pub fn setFileName(self: *CodeWriter, fileName: []const u8) void {
    self.fileName = fileName;
}

pub fn writeInit(self: *CodeWriter) ![]const u8 {
    return std.fmt.allocPrint(self.gpa,
        \\@256
        \\D=A
        \\@SP
        \\M=D
        \\{s}
    , .{try self.writeCall("Sys.init", 0)});
}

pub fn writeArithmetic(self: *CodeWriter, command_str: []const u8) ![]const u8 {
    const command = std.meta.stringToEnum(Parser.ArithmeticType, command_str) orelse return error.UnknownArithmetic;
    switch (command) {
        .neg, .not => return try std.fmt.allocPrint(self.gpa,
            \\@SP
            \\A=M-1
            \\M={s}M
        , .{command.toOp()}),
        .add, .sub, .@"and", .@"or" => return try std.fmt.allocPrint(self.gpa,
            \\@SP
            \\AM=M-1
            \\D=M
            \\A=A-1
            \\M=M{s}D
        , .{command.toOp()}),
        .eq, .gt, .lt => {
            defer self.labelNumber += 1;
            return try std.fmt.allocPrint(self.gpa,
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

pub fn writePushPop(self: *CodeWriter, command: Parser.CommandType, segment_str: []const u8, index: usize) ![]const u8 {
    const segment = std.meta.stringToEnum(Parser.SegmentType, segment_str) orelse return error.UnknownSegment;
    const addr = try segment.toAddr(index, self.fileName);

    return switch (command) {
        .push => switch (segment) {
            .constant => std.fmt.allocPrint(self.gpa,
                \\@{f}
                \\D=A
            ++ "\n" ++ push_d, .{addr}),
            .local, .argument, .this, .that => std.fmt.allocPrint(self.gpa,
                \\@{f}
                \\D=M
                \\@{d}
                \\A=D+A
                \\D=M
            ++ "\n" ++ push_d, .{ addr, index }),
            .pointer, .temp, .static => std.fmt.allocPrint(self.gpa,
                \\@{f}
                \\D=M
            ++ "\n" ++ push_d, .{addr}),
        },
        .pop => switch (segment) {
            .local, .argument, .this, .that => std.fmt.allocPrint(self.gpa,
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
            => std.fmt.allocPrint(self.gpa, pop_d ++ "\n" ++
                \\@{f}
                \\M=D
            , .{addr}),
            .constant => error.PopConstant,
        },
        else => unreachable,
    };
}

pub fn writeLabel(self: *CodeWriter, label: []const u8) ![]const u8 {
    return try std.fmt.allocPrint(self.gpa,
        \\({s}${s})
    , .{ self.functionName, label });
}

pub fn writeGoto(self: *CodeWriter, label: []const u8) ![]const u8 {
    return std.fmt.allocPrint(self.gpa,
        \\@{s}${s}
        \\0;JMP
    , .{ self.functionName, label });
}

pub fn writeIf(self: *CodeWriter, label: []const u8) ![]const u8 {
    defer self.labelNumber += 1;
    return try std.fmt.allocPrint(self.gpa,
        \\@SP
        \\AM=M-1
        \\D=M
        \\@CMP_END{d}
        \\D;JEQ
        \\{s}
        \\(CMP_END{d})
    , .{ self.labelNumber, try self.writeGoto(label), self.labelNumber });
}

pub fn writeFunction(self: *CodeWriter, functionName: []const u8, nVars: usize) ![]const u8 {
    self.functionName = functionName;

    defer self.labelNumber += 1;
    return try std.fmt.allocPrint(self.gpa,
        \\({s})
        \\@{d}
        \\D=A
        \\@R13
        \\M=D
        \\(LOOP{d})
        \\@R13
        \\D=M
        \\@CMP_END{d}
        \\D;JEQ
        \\{s}
        \\@R13
        \\M=M-1
        \\@LOOP{d}
        \\0;JMP
        \\(CMP_END{d})
    , .{ functionName, nVars, self.labelNumber, self.labelNumber, try self.writePushPop(.push, "constant", 0), self.labelNumber, self.labelNumber });
}

pub fn writeCall(self: *CodeWriter, functionName: []const u8, nArgs: usize) ![]const u8 {
    defer self.labelNumber += 1;
    return try std.fmt.allocPrint(self.gpa,
        \\@{s}$ret.{d}
        \\D=A
    ++ "\n" ++ push_d ++ "\n" ++ pushReg("LCL") ++ pushReg("ARG") ++ pushReg("THIS") ++ pushReg("THAT") ++
        \\@{d}
        \\D=A
        \\@SP
        \\D=M-D
        \\@ARG
        \\M=D
        \\@SP
        \\D=M
        \\@LCL
        \\M=D
        \\@{s}
        \\0;JMP
        \\({s}$ret.{d})
    , .{ self.functionName, self.labelNumber, 5 + nArgs, functionName, self.functionName, self.labelNumber });
}

pub fn writeReturn(_: *CodeWriter) ![]const u8 {
    return
    \\@LCL
    \\D=M
    \\@R13
    \\M=D
    \\@5
    \\A=D-A
    \\D=M
    \\@R14
    \\M=D
    \\@SP
    \\AM=M-1
    \\D=M
    \\@ARG
    \\A=M
    \\M=D
    \\@ARG
    \\D=M+1
    \\@SP
    \\M=D
    ++ "\n" ++ comptime (restore("THAT") ++ restore("THIS") ++ restore("ARG") ++ restore("LCL")) ++
        \\@R14
        \\A=M
        \\0;JMP
    ;
}

fn pushReg(comptime r: []const u8) []const u8 {
    return "@" ++ r ++ "\nD=M\n" ++ push_d ++ "\n";
}

fn restore(comptime r: []const u8) []const u8 {
    return "@R13\nAM=M-1\nD=M\n@" ++ r ++ "\nM=D\n";
}
