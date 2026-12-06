const std = @import("std");

pub const CpuState = struct {
    x: [31]u64 = [_]u64{0} ** 31,
    sp: u64 = 0,
    pc: u64 = 0,
    steps: u64 = 0,
    halted: bool = false,
    last_svc: u32 = 0,
};

pub var state = CpuState{};

fn readU32LE(buf: []const u8, off: usize) u32 {
    if (off + 4 > buf.len) return 0;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

/// Standaard LZ4-block decompressor voor Nintendo Switch NSO0-secties
pub fn decompressLz4(src: []const u8, dst: []u8) usize {
    var sp: usize = 0;
    var dp: usize = 0;

    while (sp < src.len and dp < dst.len) {
        const token = src[sp];
        sp += 1;

        var lit_len: usize = token >> 4;
        if (lit_len == 15) {
            while (sp < src.len) {
                const b = src[sp];
                sp += 1;
                lit_len += b;
                if (b != 255) break;
            }
        }

        if (sp + lit_len > src.len or dp + lit_len > dst.len) break;
        @memcpy(dst[dp .. dp + lit_len], src[sp .. sp + lit_len]);
        sp += lit_len;
        dp += lit_len;

        if (sp >= src.len) break;
        if (sp + 2 > src.len) break;

        const match_offset = @as(usize, src[sp]) | (@as(usize, src[sp + 1]) << 8);
        sp += 2;
        if (match_offset == 0 or match_offset > dp) break;

        var match_len: usize = (token & 0x0F) + 4;
        if ((token & 0x0F) == 15) {
            while (sp < src.len) {
                const b = src[sp];
                sp += 1;
                match_len += b;
                if (b != 255) break;
            }
        }

        var copy_src = dp - match_offset;
        var k: usize = 0;
        while (k < match_len and dp < dst.len) : (k += 1) {
            dst[dp] = dst[copy_src];
            dp += 1;
            copy_src += 1;
        }
    }
    return dp;
}

/// Laadt een NSO0-executable en pakt de .text code-sectie uit naar guest_ram
pub fn loadNso0(nso: []const u8, guest_ram: []u8) usize {
    if (nso.len < 0x100) return 0;
    if (std.mem.readInt(u32, nso[0..4], .big) != 0x4E534F30) return 0; // "NSO0"

    const flags = readU32LE(nso, 0x0C);
    const text_file_off = readU32LE(nso, 0x10);
    const text_mem_off = readU32LE(nso, 0x14);
    const text_decomp_size = readU32LE(nso, 0x18);
    const text_comp_size = readU32LE(nso, 0x60);

    if (text_file_off + text_comp_size > nso.len) return 0;
    if (text_mem_off + text_decomp_size > guest_ram.len) return 0;

    const src = nso[text_file_off .. text_file_off + text_comp_size];
    const dst = guest_ram[text_mem_off .. text_mem_off + text_decomp_size];

    var written: usize = 0;
    if ((flags & 1) != 0) {
        written = decompressLz4(src, dst);
    } else {
        const len = @min(src.len, dst.len);
        @memcpy(dst[0..len], src[0..len]);
        written = len;
    }

    state = CpuState{
        .pc = text_mem_off,
        .sp = @as(u64, guest_ram.len - 0x1000),
    };
    return written;
}

/// Voert 1 enkele 32-bit ARM64-instructie uit vanuit guest_ram
pub fn step(guest_ram: []u8) bool {
    if (state.halted or state.pc + 4 > guest_ram.len) {
        state.halted = true;
        return false;
    }

    const inst = readU32LE(guest_ram, @intCast(state.pc));
    var next_pc = state.pc + 4;

    if (inst == 0xD503201F) {
        // NOP
    } else if ((inst & 0xFF800000) == 0xD2800000) {
        // MOVZ Xd, #imm16, LSL #hw (bv. 0xD2800008 -> MOVZ X8, #0)
        const rd: usize = @intCast(inst & 0x1F);
        const imm16: u64 = (inst >> 5) & 0xFFFF;
        const hw: u6 = @intCast(((inst >> 21) & 0x3) * 16);
        if (rd < 31) state.x[rd] = imm16 << hw;
    } else if ((inst & 0xFF800000) == 0x91000000) {
        // ADD Xd, Xn, #imm12
        const rd: usize = @intCast(inst & 0x1F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const imm12: u64 = (inst >> 10) & 0xFFF;
        const base = if (rn == 31) state.sp else state.x[rn];
        if (rd == 31) state.sp = base +% imm12 else state.x[rd] = base +% imm12;
    } else if ((inst & 0xFF800000) == 0xD1000000) {
        // SUB Xd, Xn, #imm12
        const rd: usize = @intCast(inst & 0x1F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const imm12: u64 = (inst >> 10) & 0xFFF;
        const base = if (rn == 31) state.sp else state.x[rn];
        if (rd == 31) state.sp = base -% imm12 else state.x[rd] = base -% imm12;
    } else if ((inst & 0xFC000000) == 0x14000000) {
        // B #imm26 (relatieve sprong)
        const raw: i32 = @bitCast((inst & 0x03FFFFFF) << 6);
        const offset: i64 = (@as(i64, raw) >> 6) * 4;
        next_pc = @bitCast(@as(i64, @bitCast(state.pc)) + offset);
    } else if ((inst & 0xFFE0001F) == 0xD4000001) {
        // SVC #imm16 (Horizon OS Supervisor Call!)
        state.last_svc = (inst >> 5) & 0xFFFF;
        state.halted = true;
    } else {
        // Nog niet geïmplementeerde ARM64-instructie -> pauzeer netjes zodat we hem kunnen inspecteren
        state.halted = true;
    }

    state.pc = next_pc;
    state.steps += 1;
    return !state.halted;
}
