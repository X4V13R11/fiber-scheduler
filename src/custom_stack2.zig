const std = @import("std");
const fiber_module = @import("fiber.zig");
const Fiber = fiber_module.Fiber;

extern fn set_context(context: *fiber_module.Context) void;

fn foo() void {
    std.debug.print("you called foo\n", .{});
    std.process.exit(0);
}

pub fn main(init: std.process.Init) !void {
    var fiber = try Fiber.init(init.arena.allocator(), foo, null);
    defer fiber.deinit();

    var context = fiber.getContext();
    set_context(&context);
    unreachable;
}