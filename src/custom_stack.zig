const std = @import("std");

const Context = extern struct {
    rip: ?*anyopaque,
    rsp: ?*anyopaque,
    rbx: ?*anyopaque,
    rbp: ?*anyopaque,
    r12: ?*anyopaque,
    r13: ?*anyopaque,
    r14: ?*anyopaque,
    r15: ?*anyopaque,
};

extern fn set_context(context: *Context) void;

var goo_context: Context = undefined;

fn foo() noreturn {
    std.debug.print("you called foo\n", .{});
    set_context(&goo_context);
    unreachable;
}

fn goo() noreturn {
    std.debug.print("you called goo\n", .{});
    std.process.exit(0);
}

pub fn main(init: std.process.Init) !void {
    _ = init;

    var stack: [4096]u8 = undefined;
    const stack_top = @intFromPtr(&stack) + stack.len;
    const aligned_top = stack_top & ~@as(usize, 15);
    const stack_pointer = aligned_top - 128;

    var context: Context = .{
        .rip = @ptrFromInt(@intFromPtr(&foo)),
        .rsp = @ptrFromInt(stack_pointer),
        .rbx = null,
        .rbp = null,
        .r12 = null,
        .r13 = null,
        .r14 = null,
        .r15 = null,
    };

    var goo_stack: [4096]u8 = undefined;
    const goo_top = @intFromPtr(&goo_stack) + goo_stack.len;
    const goo_sp = (goo_top & ~@as(usize, 15)) - 128;

    goo_context = .{
        .rip = @ptrFromInt(@intFromPtr(&goo)),
        .rsp = @ptrFromInt(goo_sp),
        .rbx = null,
        .rbp = null,
        .r12 = null,
        .r13 = null,
        .r14 = null,
        .r15 = null,
    };

    set_context(&context);
    unreachable;
}