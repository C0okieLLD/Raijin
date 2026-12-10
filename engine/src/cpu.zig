const std = @import("std");

pub const CpuState = struct {
    x: [31]u64 = [_]u64{0} ** 31,
    sp: u64 = 0,
    pc: u64 = 0,
    tpidr_el0: u64 = 0,
    tpidrro_el0: u64 = 0,
    n: bool = false,
    z: bool = false,
    c: bool = false,
    v: bool = false,
    steps: u64 = 0,
    halted: bool = false,
    hit_svc: bool = false,
    last_svc: u32 = 0,
    fault_inst: u32 = 0,
};

pub var state = CpuState{};

fn readU32LE(buf: []const u8, off: usize) u32 {
    if (off + 4 > buf.len) return 0;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

fn readU64LE(buf: []const u8, off: usize) u64 {
    if (off + 8 > buf.len) return 0;
    return std.mem.readInt(u64, buf[off..][0..8], .little);
}

fn writeU32LE(buf: []u8, off: usize, val: u32) void {
    if (off + 4 > buf.len) return;
    std.mem.writeInt(u32, buf[off..][0..4], val, .little);
}

fn writeU64LE(buf: []u8, off: usize, val: u64) void {
    if (off + 8 > buf.len) return;
    std.mem.writeInt(u64, buf[off..][0..8], val, .little);
}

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

fn loadSegment(nso: []const u8, guest_ram: []u8, file_off: u32, mem_off: u32, decomp_size: u32, comp_size: u32, compressed: bool) usize {
    if (decomp_size == 0) return 0;
    if (@as(usize, file_off) + @as(usize, comp_size) > nso.len) return 0;
    if (@as(usize, mem_off) + @as(usize, decomp_size) > guest_ram.len) return 0;
    const src = nso[file_off .. file_off + comp_size];
    const dst = guest_ram[mem_off .. mem_off + decomp_size];
    if (compressed) return decompressLz4(src, dst);
    const len = @min(src.len, dst.len);
    @memcpy(dst[0..len], src[0..len]);
    return len;
}

pub const NsoLoadInfo = struct {
    text_bytes: usize = 0,
    rodata_bytes: usize = 0,
    data_bytes: usize = 0,
    bss_bytes: usize = 0,
};

pub fn loadNso0Full(nso: []const u8, guest_ram: []u8) NsoLoadInfo {
    var info = NsoLoadInfo{};
    if (nso.len < 0x100) return info;
    if (std.mem.readInt(u32, nso[0..4], .big) != 0x4E534F30) return info;
    // behoud bestaande modules in guest_ram
    const flags = readU32LE(nso, 0x0C);
    info.text_bytes = loadSegment(nso, guest_ram, readU32LE(nso, 0x10), readU32LE(nso, 0x14), readU32LE(nso, 0x18), readU32LE(nso, 0x60), (flags & 1) != 0);
    info.rodata_bytes = loadSegment(nso, guest_ram, readU32LE(nso, 0x20), readU32LE(nso, 0x24), readU32LE(nso, 0x28), readU32LE(nso, 0x64), (flags & 2) != 0);
    const data_mem_off = readU32LE(nso, 0x34);
    const data_decomp_size = readU32LE(nso, 0x38);
    const bss_size = readU32LE(nso, 0x3C);
    info.data_bytes = loadSegment(nso, guest_ram, readU32LE(nso, 0x30), data_mem_off, data_decomp_size, readU32LE(nso, 0x68), (flags & 4) != 0);
    const bss_start: usize = @as(usize, data_mem_off) + @as(usize, data_decomp_size);
    const bss_end: usize = @min(guest_ram.len, bss_start + @as(usize, bss_size));
    if (bss_end > bss_start) {
        @memset(guest_ram[bss_start..bss_end], 0);
        info.bss_bytes = bss_end - bss_start;
    }
    const tls_addr: u64 = @as(u64, guest_ram.len - 0x1000);
    state = CpuState{
        .pc = readU32LE(nso, 0x14),
        .sp = @as(u64, guest_ram.len - 0x2000),
        .tpidrro_el0 = tls_addr,
        .tpidr_el0 = tls_addr,
    };
    return info;
}

fn getReg(reg: usize, use_sp: bool) u64 {
    if (reg == 31) return if (use_sp) state.sp else 0;
    return state.x[reg];
}

fn setReg(reg: usize, val: u64, use_sp: bool) void {
    if (reg == 31) {
        if (use_sp) state.sp = val;
    } else {
        state.x[reg] = val;
    }
}

fn decodeBitMask(is_64: bool, n_bit: u1, imms: u6, immr: u6) ?u64 {
    const reg_size: u7 = if (is_64) 64 else 32;
    const combined: u7 = (@as(u7, n_bit) << 6) | (~imms);
    if (combined == 0) return null;
    const len: u6 = @intCast(6 - @clz(combined));
    if (len < 1) return null;
    const esize: u7 = @as(u7, 1) << @as(u3, @truncate(len));
    if (esize > reg_size) return null;
    const levels: u6 = @intCast(esize - 1);
    const s: u6 = imms & levels;
    const r: u6 = immr & levels;
    if (s == levels) return null;
    const welem: u64 = (@as(u64, 1) << @intCast(@as(u7, s) + 1)) - 1;
    var elem: u64 = welem;
    if (r != 0) {
        const inv_shift: u6 = @intCast(esize - @as(u7, r));
        const mask: u64 = if (esize == 64) 0xFFFFFFFFFFFFFFFF else (@as(u64, 1) << @intCast(esize)) - 1;
        elem = ((welem >> r) | (welem << inv_shift)) & mask;
    }
    var result: u64 = 0;
    var pos: u7 = 0;
    while (pos < reg_size) : (pos += esize) {
        result |= (elem << @intCast(pos));
    }
    return if (is_64) result else (result & 0xFFFFFFFF);
}

fn evalCond(cond: u4) bool {
    const base = switch (cond >> 1) {
        0 => state.z,
        1 => state.c,
        2 => state.n,
        3 => state.v,
        4 => state.c and !state.z,
        5 => state.n == state.v,
        6 => !state.z and (state.n == state.v),
        7 => true,
        else => false,
    };
    return if ((cond & 1) != 0 and (cond >> 1) != 7) !base else base;
}

fn updateFlagsAdd(is_64: bool, op1: u64, op2: u64, res: u64) void {
    if (is_64) {
        state.n = (res >> 63) != 0;
        state.z = res == 0;
        state.c = res < op1;
        state.v = (((op1 ^ res) & (op2 ^ res)) >> 63) != 0;
    } else {
        const a: u32 = @truncate(op1);
        const b: u32 = @truncate(op2);
        const r: u32 = @truncate(res);
        state.n = (r >> 31) != 0;
        state.z = r == 0;
        state.c = r < a;
        state.v = (((a ^ r) & (b ^ r)) >> 31) != 0;
    }
}

fn updateFlagsSub(is_64: bool, op1: u64, op2: u64, res: u64) void {
    if (is_64) {
        state.n = (res >> 63) != 0;
        state.z = res == 0;
        state.c = op1 >= op2;
        state.v = (((op1 ^ op2) & (op1 ^ res)) >> 63) != 0;
    } else {
        const a: u32 = @truncate(op1);
        const b: u32 = @truncate(op2);
        const r: u32 = @truncate(res);
        state.n = (r >> 31) != 0;
        state.z = r == 0;
        state.c = a >= b;
        state.v = (((a ^ b) & (a ^ r)) >> 31) != 0;
    }
}

fn applyShift(is_64: bool, val: u64, shift_type: u2, amount: u6) u64 {
    if (is_64) {
        return switch (shift_type) {
            0 => val << amount,
            1 => val >> amount,
            2 => @bitCast(@as(i64, @bitCast(val)) >> amount),
            3 => std.math.rotr(u64, val, amount),
        };
    }
    const v32: u32 = @truncate(val);
    const sh: u5 = @truncate(amount);
    return switch (shift_type) {
        0 => v32 << sh,
        1 => v32 >> sh,
        2 => @as(u32, @bitCast(@as(i32, @bitCast(v32)) >> sh)),
        3 => std.math.rotr(u32, v32, sh),
    };
}

pub fn step(guest_ram: []u8) bool {
    if (state.halted or state.pc + 4 > guest_ram.len) {
        state.halted = true;
        return false;
    }
    const inst = readU32LE(guest_ram, @intCast(state.pc));
    var next_pc = state.pc + 4;

    if (inst == 0xD503201F or inst == 0xD503203F or inst == 0xD503205F or inst == 0xD503207F or inst == 0xD503209F) {
        // NOP / hints
    } else if ((inst & 0x1F000000) == 0x10000000) {
        // ADR / ADRP
        const is_adrp = (inst >> 31) != 0;
        const rd: usize = @intCast(inst & 0x1F);
        const immlo: u64 = (inst >> 29) & 0x3;
        const immhi: u64 = (inst >> 5) & 0x7FFFF;
        const raw: i32 = @bitCast(@as(u32, @truncate((immhi << 2) | immlo)) << 11);
        const imm_s: i64 = @as(i64, raw) >> 11;
        if (is_adrp) {
            const page: i64 = @bitCast(state.pc & ~@as(u64, 0xFFF));
            setReg(rd, @bitCast(page +% (imm_s << 12)), false);
        } else {
            const pc_s: i64 = @bitCast(state.pc);
            setReg(rd, @bitCast(pc_s +% imm_s), false);
        }
    } else if ((inst & 0x1F800000) == 0x12800000) {
        // MOVN / MOVZ / MOVK
        const is_64 = (inst >> 31) != 0;
        const opc: u2 = @truncate((inst >> 29) & 0x3);
        const hw: u6 = @intCast(((inst >> 21) & 0x3) * 16);
        const imm16: u64 = (inst >> 5) & 0xFFFF;
        const rd: usize = @intCast(inst & 0x1F);
        var res: u64 = switch (opc) {
            0 => ~(imm16 << hw),
            2 => (imm16 << hw),
            3 => (getReg(rd, false) & ~(@as(u64, 0xFFFF) << hw)) | (imm16 << hw),
            else => 0,
        };
        if (!is_64) res &= 0xFFFFFFFF;
        setReg(rd, res, false);
    } else if ((inst & 0x1F000000) == 0x11000000) {
        // ADD / ADDS / SUB / SUBS (imm)
        const is_64 = (inst >> 31) != 0;
        const is_sub = ((inst >> 30) & 1) != 0;
        const set_flags = ((inst >> 29) & 1) != 0;
        const shift: u6 = if (((inst >> 22) & 1) != 0) 12 else 0;
        const imm12: u64 = @as(u64, (inst >> 10) & 0xFFF) << shift;
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        const op1 = getReg(rn, true);
        var res = if (is_sub) op1 -% imm12 else op1 +% imm12;
        if (!is_64) res &= 0xFFFFFFFF;
        if (set_flags) {
            if (is_sub) updateFlagsSub(is_64, op1, imm12, res) else updateFlagsAdd(is_64, op1, imm12, res);
            setReg(rd, res, false);
        } else setReg(rd, res, true);
    } else if ((inst & 0x1F800000) == 0x12000000) {
        // AND / ORR / EOR / ANDS (bitmask imm)
        const is_64 = (inst >> 31) != 0;
        const opc: u2 = @truncate((inst >> 29) & 0x3);
        const n_bit: u1 = @truncate((inst >> 22) & 1);
        const immr: u6 = @truncate((inst >> 16) & 0x3F);
        const imms: u6 = @truncate((inst >> 10) & 0x3F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        if (decodeBitMask(is_64, n_bit, imms, immr)) |imm| {
            const op1 = if (is_64) getReg(rn, false) else (getReg(rn, false) & 0xFFFFFFFF);
            var res: u64 = switch (opc) { 0 => op1 & imm, 1 => op1 | imm, 2 => op1 ^ imm, 3 => op1 & imm };
            if (!is_64) res &= 0xFFFFFFFF;
            if (opc == 3) {
                state.n = if (is_64) (res >> 63) != 0 else ((res >> 31) & 1) != 0;
                state.z = res == 0;
                state.c = false;
                state.v = false;
                setReg(rd, res, false);
            } else setReg(rd, res, true);
        } else { state.fault_inst = inst; state.halted = true; return false; }
    } else if ((inst & 0x1F000000) == 0x0A000000) {
        // Logical shifted reg
        const is_64 = (inst >> 31) != 0;
        const opc: u2 = @truncate((inst >> 29) & 0x3);
        const st: u2 = @truncate((inst >> 22) & 0x3);
        const inv = ((inst >> 21) & 1) != 0;
        const rm: usize = @intCast((inst >> 16) & 0x1F);
        const imm6: u6 = @truncate((inst >> 10) & 0x3F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        const op1 = if (is_64) getReg(rn, false) else (getReg(rn, false) & 0xFFFFFFFF);
        var op2 = applyShift(is_64, getReg(rm, false), st, imm6);
        if (inv) op2 = ~op2;
        if (!is_64) op2 &= 0xFFFFFFFF;
        var res: u64 = switch (opc) { 0 => op1 & op2, 1 => op1 | op2, 2 => op1 ^ op2, 3 => op1 & op2 };
        if (!is_64) res &= 0xFFFFFFFF;
        if (opc == 3) {
            state.n = if (is_64) (res >> 63) != 0 else ((res >> 31) & 1) != 0;
            state.z = res == 0;
            state.c = false;
            state.v = false;
        }
        setReg(rd, res, false);
    } else if ((inst & 0x1F200000) == 0x0B000000) {
        // ADD / ADDS / SUB / SUBS (shifted reg)
        const is_64 = (inst >> 31) != 0;
        const is_sub = ((inst >> 30) & 1) != 0;
        const set_flags = ((inst >> 29) & 1) != 0;
        const st: u2 = @truncate((inst >> 22) & 0x3);
        const rm: usize = @intCast((inst >> 16) & 0x1F);
        const imm6: u6 = @truncate((inst >> 10) & 0x3F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        const op1 = if (is_64) getReg(rn, false) else (getReg(rn, false) & 0xFFFFFFFF);
        const op2 = applyShift(is_64, getReg(rm, false), st, imm6);
        var res = if (is_sub) op1 -% op2 else op1 +% op2;
        if (!is_64) res &= 0xFFFFFFFF;
        if (set_flags) {
            if (is_sub) updateFlagsSub(is_64, op1, op2, res) else updateFlagsAdd(is_64, op1, op2, res);
        }
        setReg(rd, res, false);
    } else if ((inst & 0x1FE00000) == 0x1AC00000) {
        // Data processing (2-source): UDIV, SDIV, LSLV, LSRV, ASRV, RORV (bijv. 0x9AC1210A = LSLV X10, X8, X1)
        const is_64 = (inst >> 31) != 0;
        const rm: usize = @intCast((inst >> 16) & 0x1F);
        const opcode: u6 = @truncate((inst >> 10) & 0x3F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        const a = if (is_64) getReg(rn, false) else (getReg(rn, false) & 0xFFFFFFFF);
        const b = if (is_64) getReg(rm, false) else (getReg(rm, false) & 0xFFFFFFFF);
        var res: u64 = 0;
        if (is_64) {
            const sh: u6 = @truncate(b);
            res = switch (opcode) {
                2 => if (b != 0) a / b else 0,
                3 => if (b != 0) @bitCast(@divTrunc(@as(i64, @bitCast(a)), @as(i64, @bitCast(b)))) else 0,
                8 => a << sh,
                9 => a >> sh,
                10 => @bitCast(@as(i64, @bitCast(a)) >> sh),
                11 => std.math.rotr(u64, a, sh),
                else => 0,
            };
        } else {
            const a32: u32 = @truncate(a);
            const b32: u32 = @truncate(b);
            const sh: u5 = @truncate(b32);
            res = switch (opcode) {
                2 => if (b32 != 0) a32 / b32 else 0,
                3 => if (b32 != 0) @as(u32, @bitCast(@divTrunc(@as(i32, @bitCast(a32)), @as(i32, @bitCast(b32))))) else 0,
                8 => a32 << sh,
                9 => a32 >> sh,
                10 => @as(u32, @bitCast(@as(i32, @bitCast(a32)) >> sh)),
                11 => std.math.rotr(u32, a32, sh),
                else => 0,
            };
        }
        setReg(rd, res, false);
    } else if ((inst & 0x1F800000) == 0x1B000000) {
        // MADD / MSUB (inclusief MUL Xd, Xn, Xm)
        const is_64 = (inst >> 31) != 0;
        const is_sub = ((inst >> 15) & 1) != 0;
        const rm: usize = @intCast((inst >> 16) & 0x1F);
        const ra: usize = @intCast((inst >> 10) & 0x1F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        const prod = getReg(rn, false) *% getReg(rm, false);
        const acc = getReg(ra, false);
        var res = if (is_sub) (acc -% prod) else (acc +% prod);
        if (!is_64) res &= 0xFFFFFFFF;
        setReg(rd, res, false);
 } else if ((inst & 0x1FE00000) == 0x0B200000) {
        // ADD / ADDS / SUB / SUBS (extended register, bijv. 0x8B296129 = ADD X9, X9, W9, UXTW)
        const is_64 = (inst >> 31) != 0;
        const is_sub = ((inst >> 30) & 1) != 0;
        const set_flags = ((inst >> 29) & 1) != 0;
        const rm: usize = @intCast((inst >> 16) & 0x1F);
        const opt: u3 = @truncate((inst >> 13) & 0x7);
        const imm3: u6 = @truncate((inst >> 10) & 0x7);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);

        const op1 = getReg(rn, true);
        var ext = getReg(rm, false);
        ext = switch (opt) {
            0 => ext & 0xFF, // UXTB
            1 => ext & 0xFFFF, // UXTH
            2, 3 => ext & 0xFFFFFFFF, // UXTW / UXTX
            4 => @bitCast(@as(i64, @as(i8, @bitCast(@as(u8, @truncate(ext)))))), // SXTB
            5 => @bitCast(@as(i64, @as(i16, @bitCast(@as(u16, @truncate(ext)))))), // SXTH
            6 => @bitCast(@as(i64, @as(i32, @bitCast(@as(u32, @truncate(ext)))))), // SXTW
            7 => ext, // SXTX
        };
        const op2 = ext << imm3;
        var res = if (is_sub) op1 -% op2 else op1 +% op2;
        if (!is_64) res &= 0xFFFFFFFF;
        if (set_flags) {
            if (is_sub) updateFlagsSub(is_64, op1, op2, res) else updateFlagsAdd(is_64, op1, op2, res);
            setReg(rd, res, false);
        } else {
            setReg(rd, res, true);
        }
 } else if ((inst & 0x1F800000) == 0x13000000) {
        // UBFM / SBFM (LSL, LSR, ASR, UXTW, SXTW)
        const is_64 = (inst >> 31) != 0;
        const opc: u2 = @truncate((inst >> 29) & 0x3);
        const immr: u6 = @truncate((inst >> 16) & 0x3F);
        const imms: u6 = @truncate((inst >> 10) & 0x3F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rd: usize = @intCast(inst & 0x1F);
        const width: u7 = if (is_64) 64 else 32;
        const src_val = if (is_64) getReg(rn, false) else (getReg(rn, false) & 0xFFFFFFFF);
        var res: u64 = 0;
        if (opc == 2 or opc == 0) {
            if (imms >= immr) {
                const len: u7 = @as(u7, imms) - @as(u7, immr) + 1;
                const mask: u64 = if (len == 64) 0xFFFFFFFFFFFFFFFF else (@as(u64, 1) << @intCast(len)) - 1;
                res = (src_val >> immr) & mask;
                if (opc == 0 and ((res >> @intCast(len - 1)) & 1) != 0 and len < 64) res |= (~@as(u64, 0)) << @intCast(len);
            } else {
                const shift: u6 = @intCast(width - @as(u7, immr));
                const len: u7 = @as(u7, imms) + 1;
                const mask: u64 = if (len == 64) 0xFFFFFFFFFFFFFFFF else (@as(u64, 1) << @intCast(len)) - 1;
                res = (src_val & mask) << shift;
                if (opc == 0 and ((src_val >> @intCast(len - 1)) & 1) != 0 and (len + shift) < 64) res |= (~@as(u64, 0)) << @intCast(len + shift);
            }
        }
        if (!is_64) res &= 0xFFFFFFFF;
        setReg(rd, res, false);
    } else if ((inst & 0x3A000000) == 0x28000000) {
        // STP / LDP
        const opc: u2 = @truncate((inst >> 30) & 0x3);
        const mode: u2 = @truncate((inst >> 23) & 0x3);
        const is_load = ((inst >> 22) & 1) != 0;
        const imm7_raw: i8 = @bitCast(@as(u8, @truncate((inst >> 15) & 0x7F)) << 1);
        const imm7: i64 = @as(i64, imm7_raw) >> 1;
        const rt2: usize = @intCast((inst >> 10) & 0x1F);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rt: usize = @intCast(inst & 0x1F);
        const is_64 = (opc & 2) != 0;
        const scale: i64 = if (is_64) 8 else 4;
        const offset: i64 = imm7 * scale;
        const base = getReg(rn, true);
        const addr: u64 = if (mode == 1) base else @bitCast(@as(i64, @bitCast(base)) +% offset);
        if (addr + @as(u64, @intCast(scale * 2)) > guest_ram.len) { state.fault_inst = inst; state.halted = true; return false; }
        if (is_load) {
            if (is_64) { setReg(rt, readU64LE(guest_ram, @intCast(addr)), false); setReg(rt2, readU64LE(guest_ram, @intCast(addr + 8)), false); }
            else { setReg(rt, readU32LE(guest_ram, @intCast(addr)), false); setReg(rt2, readU32LE(guest_ram, @intCast(addr + 4)), false); }
        } else {
            if (is_64) { writeU64LE(guest_ram, @intCast(addr), getReg(rt, false)); writeU64LE(guest_ram, @intCast(addr + 8), getReg(rt2, false)); }
            else { writeU32LE(guest_ram, @intCast(addr), @truncate(getReg(rt, false))); writeU32LE(guest_ram, @intCast(addr + 4), @truncate(getReg(rt2, false))); }
        }
        if (mode == 1 or mode == 3) setReg(rn, @bitCast(@as(i64, @bitCast(base)) +% offset), true);
    } else if ((inst & 0x3B000000) == 0x39000000) {
        // LDR / STR (unsigned imm)
        const size: u2 = @truncate((inst >> 30) & 0x3);
        const opc: u2 = @truncate((inst >> 22) & 0x3);
        const imm12: u64 = (inst >> 10) & 0xFFF;
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rt: usize = @intCast(inst & 0x1F);
        const addr = getReg(rn, true) +% (imm12 << size);
        if (addr + (@as(u64, 1) << size) > guest_ram.len) { state.fault_inst = inst; state.halted = true; return false; }
        if (opc != 0) {
            const val: u64 = switch (size) {
                0 => guest_ram[@intCast(addr)],
                1 => std.mem.readInt(u16, guest_ram[@intCast(addr)..][0..2], .little),
                2 => readU32LE(guest_ram, @intCast(addr)),
                3 => readU64LE(guest_ram, @intCast(addr)),
            };
            setReg(rt, val, false);
        } else {
            const val = getReg(rt, false);
            switch (size) {
                0 => guest_ram[@intCast(addr)] = @truncate(val),
                1 => std.mem.writeInt(u16, guest_ram[@intCast(addr)..][0..2], @truncate(val), .little),
                2 => writeU32LE(guest_ram, @intCast(addr), @truncate(val)),
                3 => writeU64LE(guest_ram, @intCast(addr), val),
            }
        }
    } else if ((inst & 0x3B200C00) == 0x38000400 or (inst & 0x3B200C00) == 0x38000C00) {
        // LDR / STR (pre/post-index)
        const size: u2 = @truncate((inst >> 30) & 0x3);
        const opc: u2 = @truncate((inst >> 22) & 0x3);
        const imm9_raw: i16 = @bitCast(@as(u16, @truncate((inst >> 12) & 0x1FF)) << 7);
        const imm9: i64 = @as(i64, imm9_raw) >> 7;
        const is_pre = ((inst >> 11) & 1) != 0;
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rt: usize = @intCast(inst & 0x1F);
        const base = getReg(rn, true);
        const wb: u64 = @bitCast(@as(i64, @bitCast(base)) +% imm9);
        const addr: u64 = if (is_pre) wb else base;
        if (addr + (@as(u64, 1) << size) > guest_ram.len) { state.fault_inst = inst; state.halted = true; return false; }
        if (opc != 0) {
            const val: u64 = switch (size) {
                0 => guest_ram[@intCast(addr)],
                1 => std.mem.readInt(u16, guest_ram[@intCast(addr)..][0..2], .little),
                2 => readU32LE(guest_ram, @intCast(addr)),
                3 => readU64LE(guest_ram, @intCast(addr)),
            };
            setReg(rt, val, false);
        } else {
            const val = getReg(rt, false);
            switch (size) {
                0 => guest_ram[@intCast(addr)] = @truncate(val),
                1 => std.mem.writeInt(u16, guest_ram[@intCast(addr)..][0..2], @truncate(val), .little),
                2 => writeU32LE(guest_ram, @intCast(addr), @truncate(val)),
                3 => writeU64LE(guest_ram, @intCast(addr), val),
            }
        }
        setReg(rn, wb, true);
    } else if ((inst & 0x3B200C00) == 0x38200800) {
        // LDR / STR (register offset, bijv. 0xB8687809 = LDR W9, [X0, X8, LSL #2])
        const size: u2 = @truncate((inst >> 30) & 0x3);
        const opc: u2 = @truncate((inst >> 22) & 0x3);
        const rm: usize = @intCast((inst >> 16) & 0x1F);
        const opt: u3 = @truncate((inst >> 13) & 0x7);
        const s_bit = ((inst >> 12) & 1) != 0;
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        const rt: usize = @intCast(inst & 0x1F);

        var idx = getReg(rm, false);
        if (opt == 2) idx = idx & 0xFFFFFFFF; // UXTW
        if (opt == 6) idx = @bitCast(@as(i64, @as(i32, @truncate(@as(i64, @bitCast(idx)))))); // SXTW
        if (s_bit) idx = idx << size;

        const addr = getReg(rn, true) +% idx;
        if (addr + (@as(u64, 1) << size) > guest_ram.len) { state.fault_inst = inst; state.halted = true; return false; }

        if (opc != 0) {
            var val: u64 = switch (size) {
                0 => guest_ram[@intCast(addr)],
                1 => std.mem.readInt(u16, guest_ram[@intCast(addr)..][0..2], .little),
                2 => readU32LE(guest_ram, @intCast(addr)),
                3 => readU64LE(guest_ram, @intCast(addr)),
            };
            if (opc == 2) {
                val = switch (size) {
                    0 => @bitCast(@as(i64, @as(i8, @bitCast(@as(u8, @truncate(val)))))),
                    1 => @bitCast(@as(i64, @as(i16, @bitCast(@as(u16, @truncate(val)))))),
                    2 => @bitCast(@as(i64, @as(i32, @bitCast(@as(u32, @truncate(val)))))),
                    3 => val,
                };
            }
            setReg(rt, val, false);
        } else {
            const val = getReg(rt, false);
            switch (size) {
                0 => guest_ram[@intCast(addr)] = @truncate(val),
                1 => std.mem.writeInt(u16, guest_ram[@intCast(addr)..][0..2], @truncate(val), .little),
                2 => writeU32LE(guest_ram, @intCast(addr), @truncate(val)),
                3 => writeU64LE(guest_ram, @intCast(addr), val),
            }
        }
 } else if ((inst & 0x3B000000) == 0x18000000) {
        // LDR literal
        const opc: u2 = @truncate((inst >> 30) & 0x3);
        const imm19_raw: i32 = @bitCast(((inst >> 5) & 0x7FFFF) << 13);
        const offset: i64 = (@as(i64, imm19_raw) >> 13) * 4;
        const rt: usize = @intCast(inst & 0x1F);
        const addr: u64 = @bitCast(@as(i64, @bitCast(state.pc)) +% offset);
        if (addr + 8 > guest_ram.len) { state.fault_inst = inst; state.halted = true; return false; }
        setReg(rt, if (opc == 0) readU32LE(guest_ram, @intCast(addr)) else readU64LE(guest_ram, @intCast(addr)), false);
    } else if ((inst & 0x7C000000) == 0x14000000) {
        // B / BL
        if ((inst >> 31) != 0) setReg(30, state.pc + 4, false);
        const raw: i32 = @bitCast((inst & 0x03FFFFFF) << 6);
        next_pc = @bitCast(@as(i64, @bitCast(state.pc)) +% ((@as(i64, raw) >> 6) * 4));
    } else if ((inst & 0xFE000000) == 0xD6000000) {
        // BR / BLR / RET
        const opc: u2 = @truncate((inst >> 21) & 0x3);
        const rn: usize = @intCast((inst >> 5) & 0x1F);
        if (opc == 1) setReg(30, state.pc + 4, false);
        next_pc = getReg(rn, false);
        if (next_pc == 0) state.halted = true;
    } else if ((inst & 0xFF000010) == 0x54000000) {
        // B.cond
        if (evalCond(@truncate(inst & 0xF))) {
            const raw: i32 = @bitCast(((inst >> 5) & 0x7FFFF) << 13);
            next_pc = @bitCast(@as(i64, @bitCast(state.pc)) +% ((@as(i64, raw) >> 13) * 4));
        }
    } else if ((inst & 0x7E000000) == 0x34000000) {
        // CBZ / CBNZ
        const is_64 = (inst >> 31) != 0;
        const is_nz = ((inst >> 24) & 1) != 0;
        const val = if (is_64) getReg(@intCast(inst & 0x1F), false) else (getReg(@intCast(inst & 0x1F), false) & 0xFFFFFFFF);
        if (if (is_nz) (val != 0) else (val == 0)) {
            const raw: i32 = @bitCast(((inst >> 5) & 0x7FFFF) << 13);
            next_pc = @bitCast(@as(i64, @bitCast(state.pc)) +% ((@as(i64, raw) >> 13) * 4));
        }
    } else if ((inst & 0x7E000000) == 0x36000000) {
        // TBZ / TBNZ
        const is_nz = ((inst >> 24) & 1) != 0;
        const bit_pos: u6 = @truncate(((inst >> 31) << 5) | ((inst >> 19) & 0x1F));
        const bit_val = (getReg(@intCast(inst & 0x1F), false) >> bit_pos) & 1;
        if (if (is_nz) (bit_val != 0) else (bit_val == 0)) {
            const raw: i32 = @bitCast(((inst >> 5) & 0x3FFF) << 18);
            next_pc = @bitCast(@as(i64, @bitCast(state.pc)) +% ((@as(i64, raw) >> 18) * 4));
        }
    } else if ((inst & 0xFFF00000) == 0xD5300000) {
        // MRS
        const rt: usize = @intCast(inst & 0x1F);
        const sysreg = (inst >> 5) & 0x7FFF;
        const val: u64 = switch (sysreg) {
            0x5E83 => state.tpidrro_el0,
            0x5E82 => state.tpidr_el0,
            0x5F01 => state.steps * 16,
            0x5F00 => 19_200_000,
            else => 0,
        };
        setReg(rt, val, false);
    } else if ((inst & 0xFFF00000) == 0xD5100000) {
        // MSR
        if (((inst >> 5) & 0x7FFF) == 0x5E82) state.tpidr_el0 = getReg(@intCast(inst & 0x1F), false);
    } else if ((inst & 0xFFE0001F) == 0xD4000001) {
        // SVC
        state.last_svc = (inst >> 5) & 0xFFFF;
        state.hit_svc = true;
        state.halted = true;
    } else {
        state.fault_inst = inst;
        state.halted = true;
        return false;
    }

    state.pc = next_pc;
    state.steps += 1;
    return !state.halted;
}
