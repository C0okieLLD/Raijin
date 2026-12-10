const std = @import("std");
const cpu = @import("cpu.zig");
const hle = @import("hle.zig");

const CACHE_SIZE: usize = 4096;
const BLOCK_LEN: usize = 32;

const CachedBlock = struct {
    tag_pc: u64 = 0xFFFFFFFFFFFFFFFF,
    insts: [BLOCK_LEN]u32 = [_]u32{0} ** BLOCK_LEN,
    len: u8 = 0,
};

var block_cache: [CACHE_SIZE]CachedBlock = [_]CachedBlock{CachedBlock{}} ** CACHE_SIZE;
pub var jit_hits: u64 = 0;
pub var jit_misses: u64 = 0;

pub fn resetCache() void {
    for (&block_cache) |*b| b.tag_pc = 0xFFFFFFFFFFFFFFFF;
    jit_hits = 0;
    jit_misses = 0;
}

/// Voert een Basic Block van maximaal 32 ARM64-instructies uit met PC-hash caching
pub fn runFast(guest_ram: []u8, budget: u32) u32 {
    var executed: u32 = 0;
    while (executed < budget) {
        if (cpu.state.halted or cpu.state.pc + 4 > guest_ram.len) {
            if (cpu.state.hit_svc and hle.handleSvc(cpu.state.last_svc, guest_ram)) {
                executed += 1;
                continue;
            }
            break;
        }
        const pc = cpu.state.pc;
        const slot = (@as(usize, @intCast(pc >> 2))) & (CACHE_SIZE - 1);
        var blk = &block_cache[slot];
        if (blk.tag_pc != pc) {
            jit_misses += 1;
            blk.tag_pc = pc;
            var count: u8 = 0;
            while (count < BLOCK_LEN and pc + @as(u64, count) * 4 + 4 <= guest_ram.len) : (count += 1) {
                const off: usize = @intCast(pc + @as(u64, count) * 4);
                const inst = std.mem.readInt(u32, guest_ram[off..][0..4], .little);
                blk.insts[count] = inst;
                // Stop block op branch of SVC
                if ((inst & 0x7C000000) == 0x14000000 or (inst & 0xFE000000) == 0xD6000000 or
                    (inst & 0xFF000010) == 0x54000000 or (inst & 0x7E000000) == 0x34000000 or
                    (inst & 0xFFE0001F) == 0xD4000001) {
                    count += 1;
                    break;
                }
            }
            blk.len = count;
        } else {
            jit_hits += 1;
        }

        var i: u8 = 0;
        while (i < blk.len and executed < budget) : (i += 1) {
            executed += 1;
            if (!cpu.step(guest_ram)) {
                if (cpu.state.hit_svc and hle.handleSvc(cpu.state.last_svc, guest_ram)) break;
                return executed;
            }
            if (cpu.state.pc != pc + (@as(u64, i) + 1) * 4) break;
        }
    }
    return executed;
}
