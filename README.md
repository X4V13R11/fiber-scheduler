# Fiber Scheduler

A small cooperative fiber runtime implemented in Zig for the Advanced Systems Programming assignment. The program runs fibers one at a time on a single operating-system thread. Each fiber has its own stack and saved CPU context. It gives control back to the scheduler when it calls yield() or finishes with fiber_exit().

The assignment builds the implementation in stages:

1. Save and restore an execution context.
2. Start functions on separate stacks.
3. Represent a fiber with a reusable Fiber type.
4. Schedule fibers in FIFO order and pass shared data to them.
5. Yield and resume fibers cooperatively.

The low-level context operations are provided by the supplied assembly in ct_lib/context.s. The Zig code defines the context layout and uses those assembly functions to perform the switches.

## Requirements

- Linux on x86-64.
- Zig 0.18.0 development build used on the CSCT cloud machine.
- The supplied ct_lib/context.s file.

The assembly follows the System V AMD64 ABI. It saves and restores the instruction pointer, stack pointer and callee-saved registers. The code relies on that ABI’s stack alignment and red-zone rules.

## Project files

- ct_lib/context.s — supplied assembly implementation of get_context, set_context and swap_context.
- ct_lib/context.h — supplied C declaration of the context structure and assembly functions.
- src/main.zig — Task 1A: save and restore a context in main.
- src/custom_stack.zig — Task 1B: start foo and goo on separate stacks.
- src/fiber.zig — Task 2: the Context and reusable Fiber type.
- src/custom_stack2.zig — Task 2: run foo using the Fiber type.
- src/scheduler.zig — Task 2 and Task 3: FIFO scheduler and fiber API.
- src/scheduler_basic_demo.zig — Task 2: run two fibers to completion.
- src/scheduler_demo.zig — Task 2: share and update an integer between two fibers.
- src/scheduler_yield_demo.zig — Task 3: yield, resume and share an integer.
- src/root.zig and build.zig — the starter package and Zig build configuration.

## How a context switch works

The context structure in src/fiber.zig has the same field order as the structure expected by the assembly:

~~~zig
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
~~~

extern struct gives the fields a stable C-compatible layout. Each field is a nullable pointer-sized value. The assembly expects rip and rsp first, followed by the preserved registers in this exact order.

- get_context stores the current return address, stack pointer and preserved registers in a context.
- set_context loads a saved context and transfers execution to its saved instruction pointer.
- swap_context saves the current context and loads another one in a single operation. Task 3 uses this to suspend and resume a fiber.

A fiber starts with a prepared context: rip points to its entry function and rsp points into its own stack. When the assembly restores that context, the entry function begins running on that stack.

## Task 1A: save and restore a context

Task 1A in src/main.zig demonstrates that a saved context resumes at the point where it was captured. The program calls get_context, prints a message and checks a counter. On the first pass it increments the counter and calls set_context. This returns execution to the saved point; the message is printed again and the now-incremented counter prevents another jump.

The important part of the example is the volatile pointer:

~~~zig
var context: Context = undefined;
var x: i32 = 0;
const x_volatile: *volatile i32 = &x;

_ = get_context(&context);

std.debug.print("A message\n", .{});

if (x_volatile.* == 0) {
    x_volatile.* = 1;
    set_context(&context);
}
~~~

The value is read and written through x_volatile after the context restore. This makes the changed value visible to the compiler across the non-local control transfer. Without the volatile access, an optimizer could reuse the earlier value of x.

Build and run this example with the project’s existing run step:

~~~sh
zig build run
~~~

Expected output:


![Task 1A terminal output](image.png)

## Task 1B: start functions on separate stacks

src/custom_stack.zig creates one context and one stack for each function. The stacks are 4096 bytes, as used in the task example. The stack pointer is calculated from the top of each stack, aligned down to 16 bytes, then moved down by 128 bytes to leave the System V red zone available.

The stack preparation follows this pattern:

~~~zig
const stack_top = @intFromPtr(&stack) + stack.len;
const aligned_top = stack_top & ~@as(usize, 15);
const stack_pointer = aligned_top - 128;
~~~

The context for a function is initialized with its entry point as rip and its prepared stack pointer as rsp. The other registers start as null because this is a new context rather than a previously saved one.

In this example, main starts foo. After printing its message, foo calls set_context(&goo_context), which transfers control to goo using goo’s separate stack. goo prints its message and exits the process. Both functions are declared noreturn because neither returns through a normal Zig call.

Build and run it with:

~~~sh
zig build-exe src/custom_stack.zig ct_lib/context.s -femit-bin=custom_stack
./custom_stack
~~~

Expected output:


![Task 1B terminal output](image-1.png)

## Task 2A: the Fiber type

Task 2 moves the manual context and stack setup into Fiber in src/fiber.zig. Each fiber stores:

- an allocator and its allocated stack;
- its initial or saved Context;
- an optional opaque data pointer;
- a finished flag used by the scheduler.

Fiber.init allocates a 64 KiB stack, computes an aligned stack pointer, reserves the 128-byte red zone, and creates the initial context. The function passed to init becomes the context’s entry point:

~~~zig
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
~~~

The larger stack gives the fiber room for library calls such as std.debug.print. deinit frees the allocated stack when the fiber is no longer needed. getContext gives the scheduler the context it needs to switch into the fiber.

src/custom_stack2.zig creates a Fiber for foo, obtains its context and calls set_context. foo prints its message and exits the process, so it does not return through an uninitialized return address on the new stack.

~~~sh
zig build-exe src/custom_stack2.zig ct_lib/context.s -femit-bin=custom_stack2
./custom_stack2
~~~

Expected output:


![Task 2A terminal output](image-6.png)

## Task 2B: FIFO scheduler

src/scheduler.zig defines a Scheduler that owns its fibers and keeps runnable fibers in an ArrayList. spawn creates a Fiber, initializes it with an entry function and optional data pointer, and appends it to the queue. Nothing runs until do_it is called.

The scheduler selects the first queued fiber with orderedRemove(0). This preserves FIFO order: the first fiber spawned is the first fiber run. The scheduler saves its own context with get_context, then transfers control to the selected fiber with set_context. When that fiber exits or yields, execution returns to the saved scheduler context.

When a fiber finishes, fiber_exit sets its finished flag and switches back to the scheduler. When a fiber yields, the scheduler appends it to the back of the queue so it can resume after the other waiting fibers have had a turn.

The basic example in src/scheduler_basic_demo.zig spawns exactly two fibers. Each prints its name and calls fiber_exit:

~~~zig
fn fiber1() void {
    std.debug.print("fiber 1\n", .{});
    scheduler.fiber_exit();
}

fn fiber2() void {
    std.debug.print("fiber 2\n", .{});
    scheduler.fiber_exit();
}
~~~

The scheduler is initialized before spawning and deinitialized when main returns. Passing null means these fibers do not need a data pointer.

~~~sh
zig build-exe src/scheduler_basic_demo.zig ct_lib/context.s -femit-bin=scheduler_basic_demo
./scheduler_basic_demo
~~~

Expected output:


![Task 2B FIFO output](image-2.png)

### Passing shared data with get_data

src/scheduler_demo.zig shows how two fibers can access the same integer. main converts the address of shared_value to an opaque pointer and passes that same pointer to each spawn call. getSharedValue retrieves the current fiber’s pointer with scheduler.get_data() and casts it back to *i32.

~~~zig
fn getSharedValue() *i32 {
    const data = scheduler.get_data() orelse
        @panic("fiber has no data pointer");

    return @ptrCast(@alignCast(data));
}
~~~

The first fiber prints the current value and increments it. Since the second fiber receives the same pointer, it sees the incremented value:

~~~zig
std.debug.print("fiber 1: {d}\n", .{value.*});
value.* += 1;

// In fiber2:
std.debug.print("fiber 2: {d}\n", .{value.*});
~~~

Build and run the shared-data example with:

~~~sh
zig build-exe src/scheduler_demo.zig ct_lib/context.s -femit-bin=scheduler_demo
./scheduler_demo
~~~

Expected output:


![Task 2B shared-data output](image-10.png)

There are two fibers in this example, and both receive valid data. The fiber 3: no data output from an earlier version is not part of this demo’s expected result.

## Task 3: yield and resume

src/scheduler_yield_demo.zig extends the shared-data example. Fiber 1 reads and prints the value, increments it, and calls scheduler.yield(). The scheduler saves fiber 1’s context and switches to fiber 2. Fiber 2 sees the updated value, prints it, increments it again, and exits. The scheduler later resumes fiber 1 at the statement after yield, where it prints the latest shared value and exits.

The key operation in the scheduler is:

~~~zig
swap_context(&fiber.context, &scheduler.context);
~~~

swap_context saves the running fiber’s position and stack in fiber.context, then restores the scheduler context. The scheduler adds an unfinished yielded fiber to the end of the FIFO queue. When that fiber is selected again, it continues immediately after the call to yield.

The two fibers use the same data pointer as in Task 2B. This is cooperative scheduling: a fiber runs until it yields or calls fiber_exit; the scheduler does not interrupt it.

Build and run the example with:

~~~sh
zig build-exe src/scheduler_yield_demo.zig ct_lib/context.s -femit-bin=scheduler_yield_demo
./scheduler_yield_demo
~~~

Expected output:


![Task 3 terminal output](image-12.png)

## Scheduler API and design notes

The scheduler exposes the operations used by the examples:

- spawn(function, data) creates a fiber and queues it. Use null when the fiber has no data pointer.
- do_it() runs queued fibers until they have all called fiber_exit.
- yield() pauses the running fiber and queues it to resume later.
- fiber_exit() marks the running fiber finished and returns control to the scheduler.
- get_data() returns the optional pointer supplied when the current fiber was spawned.

The scheduler state is global through global_scheduler, active_scheduler and active_fiber. The fiber entry functions have the type fn () void, so they cannot receive a scheduler argument. The shared active state lets the API identify the currently running scheduler and fiber when a fiber calls yield, fiber_exit or get_data.

## Important constraints

- Fibers must call fiber_exit() when finished. Returning from a fresh fiber entry function would use a return address that was not placed on its stack.
- Scheduling is cooperative. A fiber that never yields or exits keeps control and prevents other fibers from running.
- The implementation is for the supplied x86-64 System V assembly and relies on its ABI layout and stack conventions.
- Each fiber’s data pointer must refer to memory that remains valid while the fiber uses it. In the examples, shared_value stays alive for the duration of do_it().
- The screenshots in this README show terminal output only. The code examples above are included as text so they can be read and copied without screenshots.


## Collaboration

I completed this work individually.
