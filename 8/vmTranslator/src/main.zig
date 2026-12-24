const std = @import("std");
const Parser = @import("parser.zig");
const CodeWriter = @import("codeWriter.zig");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    const cwd = std.Io.Dir.cwd();
    const path = try cwd.realPathFileAlloc(init.io, if (args.len < 2) "." else args[1], init.arena.allocator());
    const stat = try cwd.statFile(init.io, path, .{});

    switch (stat.kind) {
        .directory => {},
        .file => if (!std.mem.endsWith(u8, path, ".vm")) return error.InvalidPath,
        else => return error.InvalidPath,
    }

    var codeWriter = CodeWriter.init(init.arena.allocator());
    const file = try cwd.createFile(init.io, try std.fmt.allocPrint(init.arena.allocator(), "{s}.asm", .{std.mem.cutSuffix(u8, path, ".vm") orelse path}), .{});
    defer file.close(init.io);

    var fw = file.writer(init.io, &.{});
    const w = &fw.interface;
    if (stat.kind == .directory) {
        var dir = try cwd.openDir(init.io, path, .{ .iterate = true });
        defer dir.close(init.io);

        if (dir.statFile(init.io, "Sys.vm", .{})) |_| {
            try w.print("{s}\n", .{try codeWriter.writeInit()});
        } else |err| if (err != error.FileNotFound) return err;

        var it = dir.iterate();
        while (try it.next(init.io)) |entry| {
            if (entry.kind != .file) continue;
            if (!std.mem.eql(u8, std.fs.path.extension(entry.name), ".vm")) continue;

            try translate(init.arena.allocator(), init.io, &codeWriter, w, dir, entry.name);
        }
    } else try translate(init.arena.allocator(), init.io, &codeWriter, w, cwd, path);
}

fn translate(gpa: std.mem.Allocator, io: std.Io, codeWriter: *CodeWriter, writer: *std.Io.Writer, dir: std.Io.Dir, path: []const u8) !void {
    const content = try dir.readFileAlloc(io, path, gpa, .unlimited);
    codeWriter.setFileName(try gpa.dupe(u8, std.fs.path.stem(path)));
    var parser = try Parser.init(gpa, content);
    defer parser.deinit(gpa);

    while (parser.hasMoreLines()) {
        parser.advance();

        try writer.print("{s}\n", .{try switch (parser.commandType()) {
            .arithmetic => codeWriter.writeArithmetic(parser.arg1()),
            .push, .pop => codeWriter.writePushPop(parser.commandType(), parser.arg1(), parser.arg2()),
            .label => codeWriter.writeLabel(parser.arg1()),
            .goto => codeWriter.writeGoto(parser.arg1()),
            .@"if-goto" => codeWriter.writeIf(parser.arg1()),
            .function => codeWriter.writeFunction(parser.arg1(), parser.arg2()),
            .call => codeWriter.writeCall(parser.arg1(), parser.arg2()),
            .@"return" => codeWriter.writeReturn(),
        }});
    }
}
