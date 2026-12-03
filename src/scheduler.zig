const std = @import("std");
const fiber_module = @import("fiber.zig");
const Fiber = fiber_module.Fiber;
const Context = fiber_module.Context;

extern fn get_context(context: *Context) c_int;
extern fn set_context(context: *Context) void;
extern fn swap_context(out: *Context, in: *Context) void;

var active_scheduler: ?*Scheduler = null;
var active_fiber: ?*Fiber = null;

pub const Scheduler = struct {
    allocator: std.mem.Allocator,
    fibers: std.ArrayList(*Fiber) = .empty,
    context: Context = undefined,

    pub fn init(allocator: std.mem.Allocator) Scheduler {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Scheduler) void {
        for (self.fibers.items) |fiber| {
            fiber.deinit();
            self.allocator.destroy(fiber);
        }
        self.fibers.deinit(self.allocator);
    }

    pub fn spawn(
        self: *Scheduler,
        function: *const fn () void,
        data: ?*anyopaque,
    ) !void {
        const fiber = try self.allocator.create(Fiber);
        errdefer self.allocator.destroy(fiber);

        fiber.* = try Fiber.init(self.allocator, function, data);
        errdefer fiber.deinit();

        try self.fibers.append(self.allocator, fiber);
    }

    pub fn doIt(self: *Scheduler) void {
        active_scheduler = self;
        defer active_scheduler = null;

        while (true) {
            _ = get_context(&self.context);

            if (active_fiber) |fiber| {
                active_fiber = null;

                if (fiber.finished) {
                    fiber.deinit();
                    self.allocator.destroy(fiber);
                } else {
                    self.fibers.append(self.allocator, fiber) catch
                        @panic("could not requeue yielded fiber");
                }
            }

            if (self.fibers.items.len == 0) break;

            const fiber = self.fibers.orderedRemove(0);
            active_fiber = fiber;

            var context = fiber.getContext();
            set_context(&context);
            unreachable;
        }
    }
};

pub fn fiber_exit() noreturn {
    const scheduler = active_scheduler orelse
        @panic("fiber_exit called without an active scheduler");
    const fiber = active_fiber orelse
        @panic("fiber_exit called without an active fiber");

    fiber.finished = true;
    set_context(&scheduler.context);
    unreachable;
}

pub fn yield() void {
    const scheduler = active_scheduler orelse
        @panic("yield called without an active scheduler");
    const fiber = active_fiber orelse
        @panic("yield called without an active fiber");

    swap_context(&fiber.context, &scheduler.context);
}

var global_scheduler: ?Scheduler = null;

pub fn initGlobal(allocator: std.mem.Allocator) void {
    if (global_scheduler != null) {
        @panic("scheduler already initialized");
    }
    global_scheduler = Scheduler.init(allocator);
}

pub fn deinitGlobal() void {
    if (global_scheduler) |*scheduler| {
        scheduler.deinit();
    }
    global_scheduler = null;
}

pub fn spawn(
    function: *const fn () void,
    data: ?*anyopaque,
) !void {
    if (global_scheduler) |*scheduler| {
        try scheduler.spawn(function, data);
    } else {
        return error.SchedulerNotInitialized;
    }
}

pub fn do_it() void {
    if (global_scheduler) |*scheduler| {
        scheduler.doIt();
    } else {
        @panic("scheduler not initialized");
    }
}

pub fn get_data() ?*anyopaque {
    if (active_fiber) |fiber| {
        return fiber.data;
    }
    return null;
}