const std = @import("std");
const Parser = @import("parser.zig");
const CodeWriter = @import("codeWriter.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2 or !std.mem.endsWith(u8, args[1], ".vm")) {
        std.debug.print("usage: {s} <file.vm>\n", .{args[0]});
        return error.MissingArgument;
    }

    const content = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], init.gpa, .unlimited);
    defer init.gpa.free(content);
    var parser = try Parser.init(init.gpa, content);
    defer parser.deinit(init.gpa);

    const file = try std.Io.Dir.cwd().createFile(init.io, try std.fmt.allocPrint(init.arena.allocator(), "{s}.asm", .{args[1][0 .. args[1].len - 3]}), .{});
    defer file.close(init.io);
    var fw = file.writer(init.io, &.{});

    var codeWriter = CodeWriter.init();
    const w = &fw.interface;
    while (parser.hasMoreLines()) {
        parser.advance();

        try w.print("{s}\n", .{try switch (parser.commandType()) {
            .arithmetic => codeWriter.writeArithmetic(init.arena.allocator(), parser.arg1()),
            .push, .pop => CodeWriter.writePushPop(init.arena.allocator(), parser.commandType(), parser.arg1(), parser.arg2(), std.fs.path.stem(args[1])),
        }});
    }
}
