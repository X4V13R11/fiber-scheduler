const std = @import("std");
const scheduler = @import("scheduler.zig");

fn fiber1() void {
    std.debug.print("fiber 1\n", .{});
    scheduler.fiber_exit();
}

fn fiber2() void {
    std.debug.print("fiber 2\n", .{});
    scheduler.fiber_exit();
}

pub fn main(init: std.process.Init) !void {
    scheduler.initGlobal(init.arena.allocator());
    defer scheduler.deinitGlobal();

    try scheduler.spawn(fiber1, null);
    try scheduler.spawn(fiber2, null);

    scheduler.do_it();
}