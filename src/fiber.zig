const std = @import("std");

pub const Context = extern struct {
    rip: ?*anyopaque,
    rsp: ?*anyopaque,
    rbx: ?*anyopaque,
    rbp: ?*anyopaque,
    r12: ?*anyopaque,
    r13: ?*anyopaque,
    r14: ?*anyopaque,
    r15: ?*anyopaque,
};

pub const Fiber = struct {
    allocator: std.mem.Allocator,
    stack: []u8,
    context: Context,
    data: ?*anyopaque,
    finished: bool = false,

    pub fn init(
        allocator: std.mem.Allocator,
        function: *const fn () void,
        data: ?*anyopaque,
    ) !Fiber {
        const stack = try allocator.alloc(u8, 64 * 1024);
        errdefer allocator.free(stack);

        const stack_top = @intFromPtr(stack.ptr) + stack.len;
        const aligned_top = stack_top & ~@as(usize, 15);
        const stack_pointer = aligned_top - 128;

        return .{
            .allocator = allocator,
            .stack = stack,
            .context = .{
                .rip = @ptrFromInt(@intFromPtr(function)),
                .rsp = @ptrFromInt(stack_pointer),
                .rbx = null,
                .rbp = null,
                .r12 = null,
                .r13 = null,
                .r14 = null,
                .r15 = null,
            },
            .data = data,
        };
    }

    pub fn deinit(self: *Fiber) void {
        self.allocator.free(self.stack);
    }

    pub fn getContext(self: *const Fiber) Context {
        return self.context;
    }
};