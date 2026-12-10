const std = @import("std");
const cpu = @import("cpu.zig");

pub var svc_count: u32 = 0;
pub var ipc_count: u32 = 0;
pub var last_ipc_cmd: u32 = 0;
pub var heap_base: u64 = 0x4000000;
pub var heap_size: u64 = 0;
var next_handle: u64 = 0x101;

pub fn reset() void {
    svc_count = 0;
    ipc_count = 0;
    last_ipc_cmd = 0;
    heap_base = 0x4000000;
    heap_size = 0;
    next_handle = 0x101;
}

fn writeU32(buf: []u8, off: usize, v: u32) void {
    if (off + 4 <= buf.len) std.mem.writeInt(u32, buf[off..][0..4], v, .little);
}

fn readU32(buf: []const u8, off: usize) u32 {
    if (off + 4 > buf.len) return 0;
    return std.mem.readInt(u32, buf[off..][0..4], .little);
}

fn handleIpc(guest_ram: []u8) void {
    ipc_count += 1;
    const tls: usize = @intCast(cpu.state.tpidrro_el0);
    if (tls + 0x100 > guest_ram.len) return;

    const h0 = readU32(guest_ram, tls);
    const num_x = (h0 >> 16) & 0xF;
    const num_a = (h0 >> 20) & 0xF;
    const num_b = (h0 >> 24) & 0xF;
    const num_w = (h0 >> 28) & 0xF;
    const h1 = readU32(guest_ram, tls + 4);
    const has_handle_desc = (h1 >> 31) != 0;

    var raw_off: usize = tls + 8;
    if (has_handle_desc) {
        const hd = readU32(guest_ram, raw_off);
        const send_pid = (hd & 1) != 0;
        const num_copy = (hd >> 1) & 0xF;
        const num_move = (hd >> 5) & 0xF;
        raw_off += 4 + (if (send_pid) @as(usize, 8) else 0) + (num_copy + num_move) * 4;
    }
    raw_off += (num_x * 2 + num_a * 3 + num_b * 3 + num_w * 3) * 4;
    raw_off = (raw_off + 15) & ~@as(usize, 15); // 16-byte align naar SFCI payload

    if (raw_off + 16 <= guest_ram.len) {
        last_ipc_cmd = readU32(guest_ram, raw_off + 8);
    }

    // Schrijf standaard Horizon SFCO success-response met optionele move-handle (sm: GetService / hid / fs)
    writeU32(guest_ram, tls, 0);
    writeU32(guest_ram, tls + 4, 0x80000000); // 1 move handle
    writeU32(guest_ram, tls + 8, 1 << 5); // num_move = 1
    writeU32(guest_ram, tls + 12, @truncate(next_handle));
    next_handle += 1;
    writeU32(guest_ram, tls + 16, 0x4F434653); // "SFCO"
    writeU32(guest_ram, tls + 20, 0);
    writeU32(guest_ram, tls + 24, 0); // ResultSuccess
}

pub fn handleSvc(svc_id: u32, guest_ram: []u8) bool {
    svc_count += 1;
    switch (svc_id) {
        0x01 => { // SetHeapSize
            heap_size = cpu.state.x[1];
            cpu.state.x[0] = 0;
            cpu.state.x[1] = heap_base;
        },
        0x06 => { // QueryMemory
            cpu.state.x[0] = 0;
            cpu.state.x[1] = 0;
        },
        0x1F => { // ConnectToNamedPort ("sm:")
            cpu.state.x[0] = 0;
            cpu.state.x[1] = 0x100;
        },
        0x21 => { // SendSyncRequest (IPC naar sm:, hid, fs, nvdrv, audout:u)
            handleIpc(guest_ram);
            cpu.state.x[0] = 0;
        },
        0x26 => return false,
        else => cpu.state.x[0] = 0,
    }
    cpu.state.hit_svc = false;
    cpu.state.halted = false;
    return true;
}
