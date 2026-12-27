// SPDX-License-Identifier: GPL-3.0-only
const descriptor_owned = @import("register_metadata_descriptor.zig");
const reserved_register = @import("reserved_register.zig"); // std-only reserved-register predicates
const payload_owned = @import("register_metadata_payload.zig");
const memory_owned = @import("../runtime/register_memory.zig");
const runtime = @import("register_metadata_runtime.zig");
const stack_runtime = @import("../runtime/stack_runtime.zig");

fn isReservedRegister(reg: runtime.calcRegister_t) bool {
    return reserved_register.isReservedRegister(reg, runtime.LAST_NAMED_VARIABLE, runtime.LAST_RESERVED_VARIABLE);
}

fn normalizeLetteredReservedRegister(reg: runtime.calcRegister_t) runtime.calcRegister_t {
    return reserved_register.normalizeLetteredReserved(reg, runtime.FIRST_RESERVED_VARIABLE, runtime.FIRST_NAMED_RESERVED_VARIABLE, runtime.REGISTER_X);
}

fn needsReallocate(reg: runtime.calcRegister_t, data_type: u32, payload_size_in_blocks: u16) bool {
    const current_type = descriptor_owned.getRegisterDataType(reg);
    if (current_type != data_type) {
        return true;
    }

    if (payload_owned.isVariableSizedDataType(current_type)) {
        return payload_owned.getRegisterMaxDataLengthInBlocks(reg) != payload_size_in_blocks;
    }

    return false;
}

pub fn copySourceRegisterToDestRegister(source_register: runtime.calcRegister_t, dest_register: runtime.calcRegister_t) void {
    // No early return for 2026-2030 here: registers.c's copy has none. Those five
    // slots are the RESERVED_VARIABLE_SPARE placeholders, which
    // normalizeLetteredReserved maps onto the global block exactly as upstream
    // does.
    const normalized_source = normalizeLetteredReservedRegister(source_register);
    const normalized_dest = normalizeLetteredReservedRegister(dest_register);
    const source_type = descriptor_owned.getRegisterDataType(normalized_source);
    const source_full_size = payload_owned.getRegisterFullSizeInBlocks(normalized_source);

    if (descriptor_owned.getRegisterDataType(normalized_dest) != source_type or payload_owned.getRegisterFullSizeInBlocks(normalized_dest) != source_full_size) {
        // A source descriptor holding a data type outside 0..9 is a coding error,
        // and registers.c does not stop for it: it raises the bug screen, sizes the
        // payload at zero, and carries on with the reallocate, the copy and the tag
        // write, so the destination still ends up retyped.
        const payload_size = payload_owned.copyPayloadSizeWithoutHeader(normalized_source, source_type) orelse blk: {
            runtime.reportDataTypeUnknownBug(
                "copySourceRegisterToDestRegister",
                runtime.getDataTypeName(@truncate(source_type), false, false),
            );
            break :blk 0;
        };

        // Only a RAM full raised by reallocateRegister itself stops the copy, so an
        // error the caller was already carrying is put back once it has run.
        const lastErrorCodeMeM = stack_runtime.lastErrorCode;
        stack_runtime.lastErrorCode = stack_runtime.ERROR_NONE;
        _ = reallocateRegister(normalized_dest, source_type, payload_size, runtime.amNone);
        if (stack_runtime.lastErrorCode == stack_runtime.ERROR_RAM_FULL) {
            return;
        }
        if (stack_runtime.lastErrorCode == stack_runtime.ERROR_NONE) {
            stack_runtime.lastErrorCode = lastErrorCodeMeM;
        }
    }

    _ = stack_runtime.xcopy(
        descriptor_owned.getRegisterDataPointer(normalized_dest),
        descriptor_owned.getRegisterDataPointer(normalized_source),
        memory_owned.bytesFromBlocks(source_full_size),
    );
    descriptor_owned.setRegisterTag(normalized_dest, descriptor_owned.getRegisterTag(normalized_source));

    if (dest_register == runtime.RESERVED_VARIABLE_IPONA or dest_register == runtime.RESERVED_VARIABLE_IP) {
        runtime.tvmSyncIp(dest_register);
    } else if (dest_register == runtime.RESERVED_VARIABLE_PPERONA or dest_register == runtime.RESERVED_VARIABLE_CPERONA) {
        runtime.tvmSyncIp(runtime.RESERVED_VARIABLE_IPONA); // the frequency moved, so the pair is recomputed from the annual rate every menu holds
    }
}

// False when the register keeps what it held: a reserved variable refuses to be
// retyped, and a full pool refuses the allocation with ERROR_RAM_FULL.
pub fn reallocateRegister(reg: runtime.calcRegister_t, data_type: u32, data_size_without_data_len_blocks: u16, tag: u32) bool {
    // The upstream reallocateRegister applies the same allocation path to every
    // register except a reserved variable, which is refused outright rather than
    // retyped. This local path does not recurse back through the exported
    // reallocateRegister.
    const normalized_payload_size = payload_owned.normalizePayloadSizeInBlocks(data_type, data_size_without_data_len_blocks);
    const allocated_size = payload_owned.allocationSizeInBlocks(data_type, normalized_payload_size);

    if (needsReallocate(reg, data_type, normalized_payload_size)) {
        // A reserved variable keeps the data type it was declared with: its block is
        // fixed and named by a const header, so there is nothing here to free,
        // allocate or retype.
        if (runtime.FIRST_RESERVED_VARIABLE <= reg and reg <= runtime.LAST_RESERVED_VARIABLE) {
            runtime.reportReservedVariableRetype(reg);
            return false;
        }

        if (!runtime.memoryBlockAvailable(allocated_size)) {
            runtime.traceReallocateRamFull(normalized_payload_size, reg);
            runtime.reportRamFull();
            return false;
        }

        // The register is changed all the same: most callers write the new value
        // without a test of the result.
        if (runtime.freeRegionsNearlyFull()) {
            runtime.reportRepackRam();
        }

        memory_owned.freeRegisterData(reg);
        // The pointer write is unconditional in registers.c, and it has to be: the
        // block has just been freed, so stopping here would leave the descriptor
        // pointing at memory the pool has taken back. A failed allocation stores the
        // C47_NULL sentinel, and the data type is updated either way.
        const data_ptr = if (allocated_size == 0) null else stack_runtime.allocC47Blocks(allocated_size);
        descriptor_owned.setRegisterDataPointer(reg, data_ptr);
        descriptor_owned.setRegisterDataType(reg, @intCast(data_type), tag);

        if (data_type == runtime.dtReal34Matrix or data_type == runtime.dtComplex34Matrix) {
            runtime.initializeMatrixHeader1x1(data_ptr);
        } else {
            payload_owned.setRegisterMaxDataLengthInBlocks(reg, normalized_payload_size);
        }
    }

    if (data_type == runtime.dtComplex34 and stack_runtime.getSystemFlag(runtime.FLAG_POLAR)) {
        descriptor_owned.setRegisterTag(reg, runtime.currentAngularMode | runtime.amPolar);
    } else {
        descriptor_owned.setRegisterTag(reg, tag);
    }
    return true;
}
