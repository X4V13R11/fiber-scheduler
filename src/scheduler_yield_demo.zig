const std = @import("std");
const scheduler = @import("scheduler.zig");

var shared_value: i32 = 10;

fn sharedValue() *i32 {
    const data = scheduler.get_data() orelse
        @panic("fiber has no data pointer");

    return @ptrCast(@alignCast(data));
}

fn fiber1() void {
    const value = sharedValue();
    std.debug.print("fiber 1 before: {d}\n", .{value.*});
    value.* += 1;

    scheduler.yield();

    std.debug.print("fiber 1 after: {d}\n", .{value.*});
    scheduler.fiber_exit();
}

fn fiber2() void {
    const value = sharedValue();
    std.debug.print("fiber 2: {d}\n", .{value.*});
    value.* += 1;
    scheduler.fiber_exit();
}

pub fn main(init: std.process.Init) !void {
    scheduler.initGlobal(init.arena.allocator());
    defer scheduler.deinitGlobal();

    const data: *anyopaque = @ptrCast(&shared_value);
    try scheduler.spawn(fiber1, data);
    try scheduler.spawn(fiber2, data);

    scheduler.do_it();
}