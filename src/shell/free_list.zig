// SPDX-License-Identifier: GPL-3.0-only
//
// Zig owner for src/c47/core/freeList.c: the C47 block allocator over the `ram`
// pool. freeListAlloc/Realloc/Reduce/Free are the calculator's allocator (used
// by GMP and the register/variable store), so they are exported with C linkage
// and force-included by frontier.zig. The testSuite exercises them on every
// allocation, which is the parity gate.
//
// Build-conditional layout (frontier_build_options):
//   * old_hw firmware stores freeMemoryRegions as a static array; host and DMCP5
//     store a pointer to it.
//   * Only the PC build tracks allocatedMemoryRegions (double-free diagnostics).
//   * The free-region cap is defines.h's, 50 with the DM42's memory and 200
//     elsewhere.

const std = @import("std");
const abi = @import("abi");
const build_options = @import("frontier_build_options");

// xcopy is defined in core/state/base/byte_copy.zig and reached by C ABI, as the
// other owners that use it do. Importing it through char_string.zig, which only
// re-declares the same extern, would pull a display file in to reach a core
// primitive.
extern fn xcopy(dest: ?*anyopaque, source: ?*const anyopaque, n: u32) ?*anyopaque;
const dmcp_build: bool = build_options.dmcp_build;
const old_hw: bool = build_options.old_hw;
const free_regions_is_array: bool = dmcp_build and old_hw;
const track_allocations: bool = !dmcp_build;

const BPB = 2; // 2^BPB bytes per block
const C47_NULL: u16 = 65535;
const REGISTER_Z: i16 = 102;
const ERR_REGISTER_LINE: i16 = REGISTER_Z;
const ERROR_REPACK_RAM: u8 = 78;
const MAX_FREE_REGIONS: i32 = build_options.max_free_regions;
const MAX_ALLOCATED_REGIONS: i32 = build_options.max_allocated_regions;

const freeMemoryRegion_t = abi.FreeMemoryRegion;

extern var ram: [*c]u32;
extern var numberOfFreeMemoryRegions: i32;
extern var lastErrorCode: u8;
extern var errorMessageRegisterLine: i16;

fn freeRegions() [*c]freeMemoryRegion_t {
    if (comptime free_regions_is_array) {
        return @extern([*c]freeMemoryRegion_t, .{ .name = "freeMemoryRegions" });
    } else {
        return @extern(*[*c]freeMemoryRegion_t, .{ .name = "freeMemoryRegions" }).*;
    }
}

// ---------------------------------------------------------------------------
// Free-pool poison detector. PC-only, and gated
// on the same `track_allocations` flag as the double-free diagnostics so the
// firmware is byte-identical: `if (comptime ...)` around every call site means
// none of this reaches a DMCP build.
//
// See pool_poison.zig for why the audit intersects against a SNAPSHOT rather than
// checking the free regions as they stand, and for what this cannot see.
// ---------------------------------------------------------------------------
const pool_poison = @import("pool_poison.zig");

const poison_state = if (track_allocations) struct {
    var snapshot: [@intCast(MAX_FREE_REGIONS)]pool_poison.Extent = undefined;
    var snapshot_len: usize = 0;
    var armed: bool = false;
} else struct {};

/// Re-poison an extent as it returns to the free list.
///
/// Without this the detector is useless: alloc -> write -> free happens constantly
/// during a load (GMP alone does it thousands of times), and every such extent
/// comes back to the free list holding the caller's old data. The audit then
/// intersects it with the poison snapshot, finds bytes that are not the pattern,
/// and reports correct behaviour as an overrun. Measured before this existed: the
/// lane failed on a third of the corpus, none of it real.
fn poisonReleased(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) void {
    if (comptime !track_allocations) return;
    // ARMED ONLY. A read of a freed block is memcheck's to report (zig build
    // memcheck_suite); poisoning every free in every host build would instead
    // change what such a read returns in every lane, the testSuite included. So
    // the pattern is written only inside a window a harness has explicitly
    // opened, and nothing that does not call z47_free_list_poison_free_space()
    // changes behaviour at all.
    if (!poison_state.armed) return;
    const p = pcMemPtr orelse return;
    const start = toC47MemPtr(p);
    if (start == C47_NULL or sizeInBlocks == 0) return;
    const released = poolBytes(.{ .start = start, .blocks = @intCast(sizeInBlocks) });
    // A guarded allocation is released with its guard block, which memcheck
    // holds as no-access; the caller closes the whole extent again after this.
    memcheck.makeMemUndefined(released);
    @memset(released, pool_poison.POISON);
}

fn poolBytes(e: pool_poison.Extent) []u8 {
    const words: [*]u32 = ram;
    return std.mem.sliceAsBytes(words[e.start..][0..e.blocks]);
}

// Memcheck's view of the pool. Under valgrind a block on the free list is
// no-access and an allocated one is addressable, so a read or write through a
// freed pointer is reported where it happens rather than found later by the
// poison audit. Under valgrind each allocation also carries a no-access guard
// block (see "Guard blocks" below), so a write off the end of one live
// allocation is reported before it reaches the next. Every owner that moves
// bytes between the free list and use --
// this allocator, the pool reset, program-memory resizing and both directions
// of the backup -- updates it. The client requests compile to nothing on a target
// without valgrind support, the firmware included.
const memcheck = std.valgrind.memcheck;

fn blockBytes(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) []u8 {
    const start = toC47MemPtr(pcMemPtr);
    if (start == C47_NULL) return &.{};
    return poolBytes(.{ .start = start, .blocks = @intCast(sizeInBlocks) });
}

/// Fill every free region with the poison pattern and record what was filled.
/// Everything between this and the next audit that writes into free space is a
/// defect the audit will name.
pub export fn z47_free_list_poison_free_space() callconv(.c) void {
    if (comptime !track_allocations) return;
    const fr = freeRegions();
    poison_state.snapshot_len = 0;
    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions and poison_state.snapshot_len < poison_state.snapshot.len) : (i += 1) {
        const idx: usize = @intCast(i);
        const e = pool_poison.Extent{
            .start = fr[idx].blockAddress,
            .blocks = fr[idx].sizeInBlocks,
        };
        if (e.isEmpty()) continue;
        memcheck.makeMemUndefined(poolBytes(e));
        @memset(poolBytes(e), pool_poison.POISON);
        memcheck.makeMemNoAccess(poolBytes(e));
        poison_state.snapshot[poison_state.snapshot_len] = e;
        poison_state.snapshot_len += 1;
    }
    poison_state.armed = true;
}

/// Check the poisoned bytes that are STILL free. Returns the number of disturbed
/// extents; 0 means no write reached free space since the poison. Returns 0 when
/// no poison is armed, so a caller that forgets to arm gets a quiet pass rather
/// than a false alarm -- the harness arms it explicitly.
pub export fn z47_free_list_audit_free_space() callconv(.c) c_int {
    if (comptime !track_allocations) return 0;
    if (!poison_state.armed) return 0;
    const fr = freeRegions();
    var disturbed: c_int = 0;
    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions) : (i += 1) {
        const idx: usize = @intCast(i);
        const now = pool_poison.Extent{
            .start = fr[idx].blockAddress,
            .blocks = fr[idx].sizeInBlocks,
        };
        if (now.isEmpty()) continue;
        for (poison_state.snapshot[0..poison_state.snapshot_len]) |was| {
            const both = pool_poison.intersect(now, was) orelse continue;
            const bytes = poolBytes(both);
            memcheck.makeMemDefined(bytes);
            defer memcheck.makeMemNoAccess(bytes);
            if (pool_poison.firstDisturbed(bytes)) |off| {
                std.debug.print(
                    "POOL POISON DISTURBED: block {d} (+{d} bytes) inside free extent [{d}, {d}) -- something wrote past its allocation into free pool space\n",
                    .{ both.start + @as(u32, @intCast(off >> BPB)), off, both.start, both.end() },
                );
                disturbed += 1;
                break;
            }
        }
    }
    return disturbed;
}

// PC-only allocation tracking.
const allocated = if (track_allocations) struct {
    extern var numberOfAllocatedMemoryRegions: i32;
    fn regions() [*c]freeMemoryRegion_t {
        return @extern([*c]freeMemoryRegion_t, .{ .name = "allocatedMemoryRegions" });
    }
} else struct {};

fn toBytes(blocks: u32) u32 {
    return abi.block_math.toBytes(u32, blocks);
}

fn toPcMemPtr(blockAddress: u16) ?*anyopaque {
    if (blockAddress == C47_NULL) return null;
    return ram + blockAddress;
}

fn toC47MemPtr(pcMemPtr: ?*const anyopaque) u16 {
    const p = pcMemPtr orelse return C47_NULL;
    return @intCast((@intFromPtr(p) - @intFromPtr(ram)) >> BPB);
}

fn regionBytes(count: i32) u32 {
    return @intCast(@as(i64, count) * @sizeOf(freeMemoryRegion_t));
}

fn trackAllocation(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) void {
    // The check has to come before the write: past MAX_ALLOCATED_REGIONS the store
    // is itself the out-of-bounds access, and reporting after it names a bound
    // already passed. A state file claiming 32767 equations reaches this, one per
    // setEquation().
    if (allocated.numberOfAllocatedMemoryRegions >= MAX_ALLOCATED_REGIONS) {
        std.debug.print("error: numberOfAllocatedMemoryRegions is >= MAX_ALLOCATED_REGIONS, increase MAX_ALLOCATED_REGIONS in defines.h (this affects only the PC simulator not the HW firmware)\n", .{});
        return;
    }
    const ar = allocated.regions();
    const n: usize = @intCast(allocated.numberOfAllocatedMemoryRegions);
    ar[n].blockAddress = toC47MemPtr(pcMemPtr);
    ar[n].sizeInBlocks = @intCast(sizeInBlocks);
    allocated.numberOfAllocatedMemoryRegions += 1;
}

// Drop the tracking entry for an allocation being freed/reduced. Returns the
// recorded size in blocks if found (for the diagnostic size check), else null.
fn untrackAllocation(c47RamPtr: u16) ?u16 {
    const ar = allocated.regions();
    var region: i32 = 0;
    while (region < allocated.numberOfAllocatedMemoryRegions) : (region += 1) {
        const idx: usize = @intCast(region);
        if (ar[idx].blockAddress == c47RamPtr) {
            const recorded = ar[idx].sizeInBlocks;
            if (allocated.numberOfAllocatedMemoryRegions - region - 1 != 0) {
                _ = xcopy(ar + idx, ar + idx + 1, regionBytes(allocated.numberOfAllocatedMemoryRegions - region - 1));
            }
            allocated.numberOfAllocatedMemoryRegions -= 1;
            return recorded;
        }
    }
    return null;
}

// ---------------------------------------------------------------------------
// Guard blocks. Two claimed blocks the free list placed side by side are one
// addressable run to memcheck, so a write that runs off the end of the first
// lands in the second without a report. Under valgrind each allocation is
// therefore taken GUARD_BLOCKS longer than asked for, and the extra block is
// marked no-access: the first byte written past the end stops at the
// instruction.
//
// On only under valgrind, decided once at run time, the way GLib's slice
// allocator changes strategy under the same check. Every other run keeps
// upstream's pool layout, which is what the testSuite measures, and a target
// without valgrind support, the firmware included, compiles the guards out.
//
// The allocation table records the guarded size, and a release reads it there
// to learn whether the block carries a guard. The backup saves and restores
// that table with the pool, so a guarded block restored from a state file is
// still released whole. The backup does open the guards: it reads and writes the
// pool as one image and marks all of it addressable, so a block that lives
// through a save or a load is unguarded until it is freed.
//
// A guard is taken only when a free region can hold it. A request that fits a
// region exactly is served unguarded, as upstream serves it, so filling the pool
// to its last block behaves the same under valgrind as without it.
// ---------------------------------------------------------------------------

/// One block, four bytes. An overrun that walks off the end of an allocation
/// touches the block straight after it first, and memcheck stops at the first
/// no-access byte. A wider guard would catch nothing more of those writes and
/// would take pool space the testSuite's memory-pressure cases are sized against.
const GUARD_BLOCKS: usize = 1;

const guards_compiled_in = track_allocations and @import("builtin").valgrind_support;

const guard_state = if (guards_compiled_in) struct {
    var decided = false;
    var on = false;
} else struct {};

fn guardsOn() bool {
    if (!guard_state.decided) {
        guard_state.on = std.valgrind.runningOnValgrind() != 0;
        guard_state.decided = true;
    }
    return guard_state.on;
}

/// The free list serves a request for zero blocks as one, so a guard sits after that one.
fn servedBlocks(sizeInBlocks: usize) usize {
    return @max(sizeInBlocks, 1);
}

fn guardFits(sizeInBlocks: usize) bool {
    const fr = freeRegions();
    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions) : (i += 1) {
        if (fr[@as(usize, @intCast(i))].sizeInBlocks >= servedBlocks(sizeInBlocks) + GUARD_BLOCKS) return true;
    }
    return false;
}

fn isGuarded(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) bool {
    if (pcMemPtr == null) return false;
    const c47RamPtr = toC47MemPtr(pcMemPtr);
    const ar = allocated.regions();
    var region: i32 = 0;
    while (region < allocated.numberOfAllocatedMemoryRegions) : (region += 1) {
        const idx: usize = @intCast(region);
        if (ar[idx].blockAddress == c47RamPtr) return ar[idx].sizeInBlocks == servedBlocks(sizeInBlocks) + GUARD_BLOCKS;
    }
    return false;
}

fn closeGuard(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) void {
    const start = @as(usize, toC47MemPtr(pcMemPtr)) + servedBlocks(sizeInBlocks);
    const words: [*]u32 = ram;
    memcheck.makeMemNoAccess(std.mem.sliceAsBytes(words[start..][0..GUARD_BLOCKS]));
}

pub export fn freeListAlloc(sizeInBlocks: usize) callconv(.c) ?*anyopaque {
    if (comptime guards_compiled_in) {
        if (guardsOn() and guardFits(sizeInBlocks)) {
            const pcMemPtr = allocBlocks(servedBlocks(sizeInBlocks) + GUARD_BLOCKS) orelse return null;
            closeGuard(pcMemPtr, sizeInBlocks);
            return pcMemPtr;
        }
    }
    return allocBlocks(sizeInBlocks);
}

// A guarded allocation shrinks with its guard: the tail beyond the new guard goes
// back to the free list, and the block after the new size becomes the guard.
pub export fn freeListReduce(pcMemPtr: ?*anyopaque, oldSizeInBlocks: usize, newSizeInBlocks: usize) callconv(.c) void {
    if (comptime guards_compiled_in) {
        if (guardsOn() and isGuarded(pcMemPtr, oldSizeInBlocks)) {
            reduceBlocks(pcMemPtr, servedBlocks(oldSizeInBlocks) + GUARD_BLOCKS, newSizeInBlocks + GUARD_BLOCKS);
            closeGuard(pcMemPtr, newSizeInBlocks);
            return;
        }
    }
    reduceBlocks(pcMemPtr, oldSizeInBlocks, newSizeInBlocks);
}

pub export fn freeListFree(pcMemPtr: ?*anyopaque, sizeInBlocks: usize) callconv(.c) void {
    if (comptime guards_compiled_in) {
        if (guardsOn() and isGuarded(pcMemPtr, sizeInBlocks)) {
            freeBlocks(pcMemPtr, servedBlocks(sizeInBlocks) + GUARD_BLOCKS);
            return;
        }
    }
    freeBlocks(pcMemPtr, sizeInBlocks);
}

fn allocBlocks(sizeInBlocksArg: usize) ?*anyopaque {
    var sizeInBlocks = sizeInBlocksArg;
    var minSizeInBlocks: u16 = 65535;
    var minBlock: u16 = C47_NULL;

    if (sizeInBlocks == 0) {
        sizeInBlocks = 1;
    }

    const fr = freeRegions();

    // Search the smallest hole where the claimed block fits.
    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions) : (i += 1) {
        const idx: usize = @intCast(i);
        if (fr[idx].sizeInBlocks == sizeInBlocks) {
            const pcMemPtr = toPcMemPtr(fr[idx].blockAddress);
            _ = xcopy(fr + idx, fr + idx + 1, regionBytes(numberOfFreeMemoryRegions - i - 1));
            numberOfFreeMemoryRegions -= 1;
            if (comptime track_allocations) trackAllocation(pcMemPtr, sizeInBlocks);
            memcheck.makeMemUndefined(blockBytes(pcMemPtr, sizeInBlocks));
            return pcMemPtr;
        } else if (fr[idx].sizeInBlocks > sizeInBlocks and fr[idx].sizeInBlocks < minSizeInBlocks) {
            minSizeInBlocks = fr[idx].sizeInBlocks;
            minBlock = @intCast(i);
        }
    }

    if (minBlock == C47_NULL) {
        if (comptime !dmcp_build) {
            var total: u32 = 0;
            var j: i32 = 0;
            while (j < numberOfFreeMemoryRegions) : (j += 1) {
                total += fr[@as(usize, @intCast(j))].sizeInBlocks;
            }
            std.debug.print("\nOUT OF MEMORY\nMemory claimed: {d} bytes\nFragmented free memory: {d} bytes\n", .{ toBytes(@intCast(sizeInBlocks)), toBytes(total) });
        }
        return null;
    }

    const mb: usize = @intCast(minBlock);
    const pcMemPtr = toPcMemPtr(fr[mb].blockAddress);
    fr[mb].blockAddress += @as(u16, @intCast(sizeInBlocks));
    fr[mb].sizeInBlocks -= @as(u16, @intCast(sizeInBlocks));
    if (comptime track_allocations) trackAllocation(pcMemPtr, sizeInBlocks);
    memcheck.makeMemUndefined(blockBytes(pcMemPtr, sizeInBlocks));
    return pcMemPtr;
}

pub export fn freeListRealloc(pcMemPtr: ?*anyopaque, oldSizeInBlocksArg: usize, newSizeInBlocksArg: usize) callconv(.c) ?*anyopaque {
    var oldSizeInBlocks = oldSizeInBlocksArg;
    var newSizeInBlocks = newSizeInBlocksArg;

    // GMP never calls realloc with pcMemPtr being NULL.
    if (oldSizeInBlocks == 0) oldSizeInBlocks = 1;
    if (newSizeInBlocks == 0) newSizeInBlocks = 1;

    const newMemPtr = freeListAlloc(newSizeInBlocks);
    if (newMemPtr != null) {
        _ = xcopy(newMemPtr, pcMemPtr, toBytes(@intCast(@min(newSizeInBlocks, oldSizeInBlocks))));
        freeListFree(pcMemPtr, oldSizeInBlocks);
        return newMemPtr;
    }
    return null; // not enough memory
}

fn reduceBlocks(pcMemPtr: ?*anyopaque, oldSizeInBlocksArg: usize, newSizeInBlocks: usize) void {
    var oldSizeInBlocks = oldSizeInBlocksArg;
    if (oldSizeInBlocks == 0) oldSizeInBlocks = 1;

    var c47RamPtr = toC47MemPtr(pcMemPtr);
    const fr = freeRegions();

    // The tail this call releases goes straight back to the free list without
    // passing through freeListFree, so it needs its own re-poison.
    if (comptime track_allocations) {
        if (oldSizeInBlocks > newSizeInBlocks and c47RamPtr != C47_NULL) {
            poisonReleased(
                toPcMemPtr(c47RamPtr + @as(u16, @intCast(newSizeInBlocks))),
                oldSizeInBlocks - newSizeInBlocks,
            );
        }
    }
    if (oldSizeInBlocks > newSizeInBlocks and c47RamPtr != C47_NULL) {
        memcheck.makeMemNoAccess(blockBytes(toPcMemPtr(c47RamPtr + @as(u16, @intCast(newSizeInBlocks))), oldSizeInBlocks - newSizeInBlocks));
    }

    if (comptime track_allocations) {
        const ar = allocated.regions();
        var region: i32 = 0;
        var found = false;
        while (region < allocated.numberOfAllocatedMemoryRegions) : (region += 1) {
            const idx: usize = @intCast(region);
            if (ar[idx].blockAddress == c47RamPtr) {
                if (ar[idx].sizeInBlocks != oldSizeInBlocks) {
                    std.debug.print("---->Memory reducing: {d} blocks at address {d}, but {d} were allocated\n", .{ oldSizeInBlocks, c47RamPtr, ar[idx].sizeInBlocks });
                }
                ar[idx].sizeInBlocks -= @as(u16, @intCast(oldSizeInBlocks - newSizeInBlocks));
                found = true;
                break;
            }
        }
        if (!found) {
            std.debug.print("---->Memory reducing: {d} blocks at address {d} never allocated at this address\n", .{ oldSizeInBlocks, c47RamPtr });
        }
    }

    // Is the freed tail just before another free block?
    var done = false;
    const addr: u16 = c47RamPtr + @as(u16, @intCast(oldSizeInBlocks)); // first block after the region
    c47RamPtr += @as(u16, @intCast(newSizeInBlocks)); // address of the block to free
    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions and fr[@as(usize, @intCast(i))].blockAddress <= addr) : (i += 1) {
        const idx: usize = @intCast(i);
        if (fr[idx].blockAddress == addr) {
            fr[idx].blockAddress = c47RamPtr;
            fr[idx].sizeInBlocks += @as(u16, @intCast(oldSizeInBlocks - newSizeInBlocks));
            done = true;
            break;
        }
    }

    checkFreeRegionOverlap("freeListReduce()");

    if (!done) {
        insertFreeBlock(c47RamPtr, @intCast(oldSizeInBlocks - newSizeInBlocks));
    }
}

fn freeBlocks(pcMemPtr: ?*anyopaque, sizeInBlocksArg: usize) void {
    // GMP never calls free with pcMemPtr being NULL.
    if (pcMemPtr == null) {
        return;
    }

    var sizeInBlocks = sizeInBlocksArg;
    if (sizeInBlocks == 0) sizeInBlocks = 1;

    if (comptime track_allocations) poisonReleased(pcMemPtr, sizeInBlocks);
    memcheck.makeMemNoAccess(blockBytes(pcMemPtr, sizeInBlocks));

    const c47RamPtr = toC47MemPtr(pcMemPtr);
    const fr = freeRegions();

    if (comptime track_allocations) {
        const recorded = untrackAllocation(c47RamPtr);
        if (recorded) |sz| {
            if (sz != sizeInBlocks) {
                std.debug.print("---->Memory freeing A (regions): {d} blocks at address {d}, but {d} were allocated\n", .{ sizeInBlocks, c47RamPtr, sz });
            }
        } else {
            std.debug.print("---->Memory freeing B (number of regions): {d} blocks at address {d} never allocated at this address\n", .{ sizeInBlocks, c47RamPtr });
        }
    }

    var done = false;
    var j: i32 = 0;

    // Is the freed block just before another free block?
    const addr: u16 = c47RamPtr + @as(u16, @intCast(sizeInBlocks)); // first block after the freed region
    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions and fr[@as(usize, @intCast(i))].blockAddress <= addr) : (i += 1) {
        const idx: usize = @intCast(i);
        if (fr[idx].blockAddress == addr) {
            fr[idx].blockAddress = c47RamPtr;
            fr[idx].sizeInBlocks += @as(u16, @intCast(sizeInBlocks));
            sizeInBlocks = fr[idx].sizeInBlocks;
            j = i;
            done = true;
            break;
        }
    }

    // Is the freed block just after another free block?
    i = 0;
    while (i < numberOfFreeMemoryRegions and fr[@as(usize, @intCast(i))].blockAddress + fr[@as(usize, @intCast(i))].sizeInBlocks <= c47RamPtr) : (i += 1) {
        const idx: usize = @intCast(i);
        if (fr[idx].blockAddress + fr[idx].sizeInBlocks == c47RamPtr) {
            fr[idx].sizeInBlocks += @as(u16, @intCast(sizeInBlocks));
            if (done) {
                const jdx: usize = @intCast(j);
                _ = xcopy(fr + jdx, fr + jdx + 1, regionBytes(numberOfFreeMemoryRegions - j - 1));
                numberOfFreeMemoryRegions -= 1;
            } else {
                done = true;
            }
            break;
        }
    }

    checkFreeRegionOverlap("freeListFree()");

    if (!done) {
        insertFreeBlock(c47RamPtr, @intCast(sizeInBlocks));
    }
}

// Upstream's own double-free detector, host builds only: after a coalesce the
// regions must stay disjoint and sorted, so a region that reaches into the next
// one means the same block was released twice.
fn checkFreeRegionOverlap(where: []const u8) void {
    if (comptime dmcp_build) return;
    const fr = freeRegions();
    var i: i32 = 1;
    while (i < numberOfFreeMemoryRegions) : (i += 1) {
        const prev = fr[@as(usize, @intCast(i - 1))];
        if (@as(u32, prev.blockAddress) + @as(u32, prev.sizeInBlocks) >= @as(u32, fr[@as(usize, @intCast(i))].blockAddress)) {
            std.debug.print("\n*** Free memory regions overlap discovered in {s}!\n", .{where});
            std.debug.print("*** This suggests there was double-free!\n", .{});
            break;
        }
    }
}

// Insert a new free region keeping freeMemoryRegions sorted by address. Shared
// by the no-coalesce tails of freeListReduce and freeListFree. A full table
// refuses the region: the released blocks stay unused until a RESET, and the
// calculator reports that its RAM needs repacking.
fn insertFreeBlock(c47RamPtr: u16, sizeInBlocks: u16) void {
    const fr = freeRegions();

    if (numberOfFreeMemoryRegions == MAX_FREE_REGIONS) {
        if (comptime !dmcp_build) {
            std.debug.print("\n* The maximum number of free memory blocks has been exceeded! *\n", .{});
        }
        // displayCalcErrorMessage writes tmpString, which can hold the value a
        // register is about to take.
        lastErrorCode = ERROR_REPACK_RAM;
        errorMessageRegisterLine = ERR_REGISTER_LINE;
        return;
    }

    var i: i32 = 0;
    while (i < numberOfFreeMemoryRegions and fr[@as(usize, @intCast(i))].blockAddress < c47RamPtr) : (i += 1) {}

    if (i < numberOfFreeMemoryRegions) {
        const idx: usize = @intCast(i);
        _ = xcopy(fr + idx + 1, fr + idx, regionBytes(numberOfFreeMemoryRegions - i));
    }

    const idx: usize = @intCast(i);
    fr[idx].blockAddress = c47RamPtr;
    fr[idx].sizeInBlocks = sizeInBlocks;
    numberOfFreeMemoryRegions += 1;
}
