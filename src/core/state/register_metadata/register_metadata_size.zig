// SPDX-License-Identifier: GPL-3.0-only
const payload_bytes_owned = @import("register_metadata_payload_bytes.zig");
const stack_runtime = @import("../runtime/stack_runtime.zig");

// sizeof(dtConfigDescriptor_t) is fixed at 840 bytes by the upstream
// compatibility contract; the record is explicitly padded to that length.
const CONFIG_DESCRIPTOR_SIZE_IN_BYTES: usize = 840;

// XEQ and LocR in a program leave one free region of this size, for the
// registers that the next steps change.
const RAM_RESERVE_IN_BLOCKS: usize = 128;

fn bytesPerBlock() comptime_int {
    return payload_bytes_owned.bytesPerBlock();
}

fn toBlocks(bytes: usize) u16 {
    return payload_bytes_owned.toBlocks(bytes);
}

pub fn strLgIntHeaderSizeInBlocks() u16 {
    return toBlocks(@sizeOf(payload_bytes_owned.strLgIntHeader_t));
}

pub fn matrixHeaderSizeInBlocks() u16 {
    return toBlocks(@sizeOf(payload_bytes_owned.matrixHeader_t));
}

pub fn real34SizeInBlocks() u16 {
    return stack_runtime.real34SizeInBlocks();
}

pub fn complex34SizeInBlocks() u16 {
    return real34SizeInBlocks() * 2;
}

pub fn shortIntegerSizeInBlocks() u16 {
    return 2;
}

pub fn configSizeInBlocks() u16 {
    return toBlocks(CONFIG_DESCRIPTOR_SIZE_IN_BYTES);
}

pub fn memoryBlockAvailable(size_in_blocks: u16) bool {
    return stack_runtime.isMemoryBlockAvailable(size_in_blocks, 2, 0.1);
}

pub fn ramReserveAvailable() bool {
    return stack_runtime.isMemoryBlockAvailable(RAM_RESERVE_IN_BLOCKS, 1, 0.0);
}

pub fn alignLongIntegerBlocks(size_in_blocks: u16) u16 {
    const bytes_per_block = bytesPerBlock();
    const limb_size_in_blocks = toBlocks(@sizeOf(usize));
    if ((@as(usize, size_in_blocks) * bytes_per_block) % @sizeOf(usize) != 0) {
        return @intCast(((@as(usize, size_in_blocks) / limb_size_in_blocks) + 1) * limb_size_in_blocks);
    }
    return size_in_blocks;
}

pub fn initializeMatrixHeader1x1(data_ptr: ?[*]u8) void {
    payload_bytes_owned.setMatrixRowsColumns(data_ptr, 1, 1);
}

// initMatrixRegister (matrix.c) writes the angular tag as well as the two
// dimensions. reallocateRegister rewrites only rows and columns, so without this
// a recycled pool block keeps whatever mtag its previous owner left in it.
pub fn initializeMatrixRegisterHeader1x1(data_ptr: ?[*]u8) void {
    payload_bytes_owned.setMatrixRowsColumns(data_ptr, 1, 1);
    payload_bytes_owned.setMatrixTag(data_ptr, @intCast(stack_runtime.amNone));
}
