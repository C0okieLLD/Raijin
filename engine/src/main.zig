const jit = @import("jit.zig");
const std = @import("std");
const cpu = @import("cpu.zig");
const hle = @import("hle.zig");
const Aes128 = std.crypto.core.aes.Aes128;

var fallback_buffer: [1024 * 1024]u8 = undefined;
var dyn_buffer: ?[]u8 = null;

fn getMem() []u8 {
    if (dyn_buffer) |b| return b;
    if (std.heap.page_allocator.alloc(u8, 160 * 1024 * 1024)) |b| {
        dyn_buffer = b;
        return b;
    } else |_| {
        return &fallback_buffer;
    }
}
var loaded_size: usize = 0;

var header_key: [32]u8 = [_]u8{0} ** 32;
var has_header_key: bool = false;
var kak_app: [32][16]u8 = [_][16]u8{[_]u8{0} ** 16} ** 32;
var has_kak_app: [32]bool = [_]bool{false} ** 32;
var titlekek: [32][16]u8 = [_][16]u8{[_]u8{0} ** 16} ** 32;
var has_titlekek: [32]bool = [_]bool{false} ** 32;
var enc_title_key: [16]u8 = [_]u8{0} ** 16;
var has_enc_title_key: bool = false;

var info_buffer: [65536]u8 = undefined;
var info_len: usize = 0;

var found_nca_offset: u64 = 0;
var found_tik_offset: u64 = 0;
var found_tik_size: u64 = 0;
var found_exefs_offset: u64 = 0;
var decrypted_nca_header: [0xC00]u8 = undefined;

var player_x: f32 = 380.0;
var player_y: f32 = 280.0;

export fn get_buffer_ptr() [*]u8 { return getMem().ptr; }
export fn get_max_buffer_size() usize { return getMem().len; }
export fn get_info_ptr() [*]u8 { return &info_buffer; }
export fn get_info_len() usize { return info_len; }
export fn get_largest_nca_offset() u64 { return found_nca_offset; }
export fn get_tik_offset() u64 { return found_tik_offset; }
export fn get_tik_size() u64 { return found_tik_size; }
export fn get_exefs_offset() u64 { return found_exefs_offset; }

fn readU32LE(buf: []const u8, offset: usize) u32 {
    if (offset + 4 > buf.len) return 0;
    return std.mem.readInt(u32, buf[offset..][0..4], .little);
}

fn readU64LE(buf: []const u8, offset: usize) u64 {
    if (offset + 8 > buf.len) return 0;
    return std.mem.readInt(u64, buf[offset..][0..8], .little);
}

fn hexVal(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    if (c >= 'A' and c <= 'F') return c - 'A' + 10;
    return null;
}

fn parseHexBytes(hex: []const u8, out: []u8) bool {
    if (hex.len < out.len * 2) return false;
    for (0..out.len) |i| {
        const hi = hexVal(hex[i * 2]) orelse return false;
        const lo = hexVal(hex[i * 2 + 1]) orelse return false;
        out[i] = (hi << 4) | lo;
    }
    return true;
}

export fn load_keys_buffer(size: usize) u32 {
    const len = if (size > getMem().len) getMem().len else size;
    const text = getMem()[0..len];
    has_header_key = false;

    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \r\t");
        const eq_idx = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const name = std.mem.trim(u8, line[0..eq_idx], " \r\t");
        const val = std.mem.trim(u8, line[eq_idx + 1 ..], " \r\t");

        if (std.mem.eql(u8, name, "header_key")) {
            if (parseHexBytes(val, &header_key)) has_header_key = true;
        } else if (std.mem.startsWith(u8, name, "key_area_key_application_")) {
            const idx_str = name["key_area_key_application_".len..];
            if (idx_str.len == 2) {
                if (std.fmt.parseInt(usize, idx_str, 16)) |idx| {
                    if (idx < 32 and parseHexBytes(val, &kak_app[idx])) has_kak_app[idx] = true;
                } else |_| {}
            }
        } else if (std.mem.startsWith(u8, name, "titlekek_")) {
            const idx_str = name["titlekek_".len..];
            if (idx_str.len == 2) {
                if (std.fmt.parseInt(usize, idx_str, 16)) |idx| {
                    if (idx < 32 and parseHexBytes(val, &titlekek[idx])) has_titlekek[idx] = true;
                } else |_| {}
            }
        }
    }
    return if (has_header_key) 1 else 0;
}

fn decryptNcaHeaderXts(enc: []const u8, dec: []u8) void {
    const ctx1 = Aes128.initDec(header_key[0..16].*);
    const ctx2 = Aes128.initEnc(header_key[16..32].*);
    const sector_size: usize = 0x200;
    const num_sectors = enc.len / sector_size;

    var sector: usize = 0;
    while (sector < num_sectors) : (sector += 1) {
        var tweak: [16]u8 = [_]u8{0} ** 16;
        std.mem.writeInt(u64, tweak[8..16], @as(u64, sector), .big);
        ctx2.encrypt(&tweak, &tweak);

        var block: usize = 0;
        while (block < sector_size) : (block += 16) {
            const off = sector * sector_size + block;
            var tmp: [16]u8 = undefined;
            for (0..16) |j| tmp[j] = enc[off + j] ^ tweak[j];
            ctx1.decrypt(&tmp, &tmp);
            for (0..16) |j| dec[off + j] = tmp[j] ^ tweak[j];

            var carry: u8 = 0;
            for (0..16) |j| {
                const next_carry: u8 = if ((tweak[j] & 0x80) != 0) 1 else 0;
                tweak[j] = (tweak[j] << 1) | carry;
                carry = next_carry;
            }
            if (carry != 0) tweak[0] ^= 0x87;
        }
    }
}

fn decryptAesCtr(key: [16]u8, section_ctr: [8]u8, file_offset: u64, data: []u8) void {
    const ctx = Aes128.initEnc(key);
    var block_idx = file_offset >> 4;
    var pos: usize = 0;

    while (pos < data.len) {
        var iv: [16]u8 = [_]u8{0} ** 16;
        @memcpy(iv[0..8], &section_ctr);
        std.mem.writeInt(u64, iv[8..16], block_idx, .big);

        var keystream: [16]u8 = undefined;
        ctx.encrypt(&keystream, &iv);

        const byte_in_block: usize = @intCast((file_offset + pos) & 0xF);
        const take = @min(16 - byte_in_block, data.len - pos);
        for (0..take) |i| data[pos + i] ^= keystream[byte_in_block + i];
        pos += take;
        block_idx += 1;
    }
}

export fn scan_nsp_table(size: usize) u32 {
    loaded_size = if (size > getMem().len) getMem().len else size;
    found_nca_offset = 0;
    found_tik_offset = 0;
    found_tik_size = 0;
    has_enc_title_key = false;
    if (loaded_size < 16) return 0;

    if (std.mem.readInt(u32, getMem()[0..4], .big) != 0x50465330) return 0;

    const file_count = readU32LE(getMem()[0..loaded_size], 4);
    const string_table_size = readU32LE(getMem()[0..loaded_size], 8);
    const entries_offset: usize = 16;
    const string_table_offset: usize = entries_offset + (@as(usize, file_count) * 24);
    const data_base_offset: u64 = @as(u64, string_table_offset) + @as(u64, string_table_size);

    var largest_size: u64 = 0;
    var i: u32 = 0;
    while (i < file_count and i < 64) : (i += 1) {
        const entry_pos = entries_offset + (@as(usize, i) * 24);
        if (entry_pos + 24 > loaded_size) break;
        const data_offset = readU64LE(getMem()[0..loaded_size], entry_pos);
        const file_size = readU64LE(getMem()[0..loaded_size], entry_pos + 8);
        const name_offset = readU32LE(getMem()[0..loaded_size], entry_pos + 16);

        const name_start = string_table_offset + @as(usize, name_offset);
        var name_end = name_start;
        while (name_end < loaded_size and name_end < string_table_offset + string_table_size and getMem()[name_end] != 0) {
            name_end += 1;
        }
        const file_name = if (name_end > name_start) getMem()[name_start..name_end] else "";
        if (std.mem.endsWith(u8, file_name, ".nca") and file_size > largest_size) {
            largest_size = file_size;
            found_nca_offset = data_base_offset + data_offset;
        } else if (std.mem.endsWith(u8, file_name, ".tik")) {
            found_tik_offset = data_base_offset + data_offset;
            found_tik_size = file_size;
        }
    }
    return if (largest_size > 0) 1 else 0;
}

export fn load_tik_buffer(size: usize) u32 {
    if (size >= 0x190) {
        @memcpy(&enc_title_key, getMem()[0x180..0x190]);
        has_enc_title_key = true;
        return 1;
    }
    return 0;
}

export fn decrypt_nca_at_buffer(size: usize) u32 {
    if (!has_header_key or size < 0xC00) return 0;
    decryptNcaHeaderXts(getMem()[0..0xC00], &decrypted_nca_header);
    const sec0_start_block = readU32LE(&decrypted_nca_header, 0x240);
    found_exefs_offset = found_nca_offset + (@as(u64, sec0_start_block) * 0x200);
    return 1;
}

export fn decrypt_exefs_at_buffer(size: usize) u32 {
    if (size < 0x100) return 0;

    const old_kg = decrypted_nca_header[0x206];
    const new_kg = decrypted_nca_header[0x220];
    var kg: usize = if (new_kg > old_kg) new_kg else old_kg;
    if (kg > 0) kg -= 1;

    const rights_id = decrypted_nca_header[0x230..0x240];
    var has_rights_id = false;
    for (rights_id) |b| {
        if (b != 0) has_rights_id = true;
    }

    var body_key: [16]u8 = [_]u8{0} ** 16;
    if (has_rights_id and has_enc_title_key and kg < 32 and has_titlekek[kg]) {
        Aes128.initDec(titlekek[kg]).decrypt(&body_key, &enc_title_key);
    } else if (kg < 32 and has_kak_app[kg]) {
        Aes128.initDec(kak_app[kg]).decrypt(&body_key, decrypted_nca_header[0x320..0x330]);
    } else {
        var err_stream = std.io.fixedBufferStream(&info_buffer);
        err_stream.writer().print("Geen bruikbare sleutel gevonden (KeyGen: {d}, RightsID: {}, TitleKey: {}, KAK: {})\n", .{
            kg + 1, has_rights_id, has_enc_title_key, if (kg < 32) has_kak_app[kg] else false
        }) catch {};
        info_len = err_stream.pos;
        return 1;
    }

    var sec_ctr: [8]u8 = undefined;
    for (0..8) |i| sec_ctr[i] = decrypted_nca_header[0x400 + 0x140 + (7 - i)];

    const pfs0_rel_offset = readU64LE(&decrypted_nca_header, 0x400 + 0x28);
    decryptAesCtr(body_key, sec_ctr, found_exefs_offset - found_nca_offset, getMem()[0..size]);

    const pfs0_off: usize = @intCast(pfs0_rel_offset);
    var dbg_stream = std.io.fixedBufferStream(&info_buffer);
    const dbg_w = dbg_stream.writer();
    if (pfs0_off + 16 > size) {
        dbg_w.print("ExeFS PFS0 offset is 0x{X} (groter dan buffer {d})", .{ pfs0_off, size }) catch {};
        info_len = dbg_stream.pos;
        return 1;
    }

    var stream = std.io.fixedBufferStream(&info_buffer);
    const writer = stream.writer();

    if (std.mem.readInt(u32, getMem()[pfs0_off..][0..4], .big) == 0x50465330) {
        const file_count = readU32LE(getMem()[pfs0_off..size], 4);
        const str_size = readU32LE(getMem()[pfs0_off..size], 8);
        const entries_off = pfs0_off + 16;
        const str_off = entries_off + (@as(usize, file_count) * 24);
        const data_base = str_off + @as(usize, str_size);

        writer.print("ExeFS Ontsleuteld [v5b] (AES-128-CTR)! Bestanden [v5b] ({d}):\n", .{file_count}) catch {};

        var i: u32 = 0;
        while (i < file_count and i < 16) : (i += 1) {
            const ep = entries_off + (@as(usize, i) * 24);
            const d_off = readU64LE(getMem()[0..size], ep);
            const f_size = readU64LE(getMem()[0..size], ep + 8);
            const n_off = readU32LE(getMem()[0..size], ep + 16);

            const ns = str_off + @as(usize, n_off);
            var ne = ns;
            while (ne < size and getMem()[ne] != 0) ne += 1;
            const fname = if (ne > ns) getMem()[ns..ne] else "?";
            writer.print(" - {s} ({d:.2} KB)\n", .{ fname, @as(f64, @floatFromInt(f_size)) / 1024.0 }) catch {};

            if (std.mem.eql(u8, fname, "rtld")) {
                const r0 = data_base + @as(usize, @intCast(d_off));
                const r1 = r0 + @as(usize, @intCast(f_size));
                if (r1 <= size) {
                    const ram = getMem()[64 * 1024 * 1024 ..];
                    @memset(ram, 0);
                    _ = cpu.loadNso0Full(getMem()[r0..r1], ram[0..0x100000]);
                }
            }
            if (std.mem.eql(u8, fname, "main")) {
                const p0 = data_base + @as(usize, @intCast(d_off));
                const p1 = p0 + @as(usize, @intCast(f_size));
                writer.print(" [main offset={d}KB end={d}KB buf={d}KB]\n", .{ p0 / 1024, p1 / 1024, size / 1024 }) catch {};
 if (p1 <= size) {
                    const ram = getMem()[64 * 1024 * 1024 ..];
                    const inf = cpu.loadNso0Full(getMem()[p0..p1], ram[0x100000..]); cpu.state.pc = 0;
                   
                    writer.print(" NSO0: .text={d:.1}KB .rodata={d:.1}KB .data={d:.1}KB\n", .{
                        @as(f64, @floatFromInt(inf.text_bytes)) / 1024.0,
                        @as(f64, @floatFromInt(inf.rodata_bytes)) / 1024.0,
                        @as(f64, @floatFromInt(inf.data_bytes)) / 1024.0,
                    }) catch {};
                    if (cpu.state.hit_svc) {
                        writer.print(" ARM64 -> SVC #0x{X} na {d} stappen! PC=0x{X}\n", .{
                            cpu.state.last_svc, cpu.state.steps, cpu.state.pc
                        }) catch {};
                    } else {
                        writer.print(" ARM64 (SVCs={d}): {d} stappen | PC=0x{X} | Fault=0x{X:0>8}\n", .{
                            hle.svc_count, cpu.state.steps, cpu.state.pc, cpu.state.fault_inst
                        }) catch {};
                    }
                }
            }
        }
 const ram = getMem()[64 * 1024 * 1024 ..];
        cpu.state.pc = 0;
        cpu.state.sp = @as(u64, ram.len - 0x2000);
        cpu.state.halted = false;
        hle.reset();
        var k: usize = 0;
        while (k < 20000) : (k += 1) {
            if (!cpu.step(ram)) {
                if (cpu.state.hit_svc and hle.handleSvc(cpu.state.last_svc, ram)) continue;
                break;
            }
        }
        writer.print(" BOOT (SVCs={d}): {d} stappen | PC=0x{X} | Fault=0x{X:0>8}\n", .{
            hle.svc_count, cpu.state.steps, cpu.state.pc, cpu.state.fault_inst
        }) catch {};
        info_len = stream.pos;
        return 1;
     } else {
        writer.print("PFS0 mismatch @ 0x{X} | Bytes: {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2}\n", .{
            pfs0_off,
            getMem()[pfs0_off], getMem()[pfs0_off + 1],
            getMem()[pfs0_off + 2], getMem()[pfs0_off + 3],
            getMem()[pfs0_off + 4], getMem()[pfs0_off + 5],
            getMem()[pfs0_off + 6], getMem()[pfs0_off + 7],
        }) catch {};
        info_len = stream.pos;
    }
    const m = getMem()[pfs0_off .. pfs0_off + 4];
    dbg_w.print("ExeFS ontsleuteld op 0x{X}, eerste bytes: {X:0>2} {X:0>2} {X:0>2} {X:0>2}", .{ pfs0_off, m[0], m[1], m[2], m[3] }) catch {};
    info_len = dbg_stream.pos;
    return 1;
}

export fn update_player(dx: f32, dy: f32) void {
    player_x = std.math.clamp(player_x + dx, 0, 760);
    player_y = std.math.clamp(player_y + dy, 0, 560);
}
export fn get_player_x() f32 { return player_x; }
export fn get_player_y() f32 { return player_y; }

export fn get_cpu_pc() u64 { return cpu.state.pc; }
export fn get_cpu_sp() u64 { return cpu.state.sp; }
export fn get_cpu_steps() u64 { return cpu.state.steps; }
export fn get_cpu_svc() u32 { return cpu.state.last_svc; }
export fn get_cpu_hit_svc() u32 { return if (cpu.state.hit_svc) 1 else 0; }
export fn get_cpu_fault_inst() u32 { return cpu.state.fault_inst; }
export fn get_cpu_x(idx: usize) u64 { return if (idx < 31) cpu.state.x[idx] else 0; }

var framebuffer: [1280 * 720 * 4]u8 = [_]u8{0} ** (1280 * 720 * 4);

export fn get_fb_ptr() [*]u8 { return &framebuffer; }

export fn render_guest_frame(w: u32, h: u32, tick: u32) void {
    const width = if (w > 1280) 1280 else w;
    const height = if (h > 720) 720 else h;
    // Voer een batch ARM64 CPU-stappen per frame uit
    const ram = getMem()[64 * 1024 * 1024 ..];
    var s: u32 = 0;
    while (s < 2500) : (s += 1) {
        if (!cpu.step(ram)) {
            if (cpu.state.hit_svc and hle.handleSvc(cpu.state.last_svc, ram)) continue;
            break;
        }
    }
    // Kopieer Guest Framebuffer / activeer live scanline-signaal naar WebGPU
    var y: u32 = 0;
    while (y < height) : (y += 1) {
        const row_off = y * width * 4;
        var x: u32 = 0;
        while (x < width) : (x += 1) {
            const p = row_off + x * 4;
            const guest_idx = ((y * 1280 + x) * 4) % (1024 * 1024);
            const g_byte = ram[0x100000 + guest_idx];
            if (g_byte != 0 and cpu.state.steps > 100) {
                framebuffer[p] = g_byte;
                framebuffer[p + 1] = ram[0x100001 + guest_idx];
                framebuffer[p + 2] = ram[0x100002 + guest_idx];
                framebuffer[p + 3] = 255;
            } else {
                // Strakke donkere hardware-scanline indicator (actieve GPU-presentatie)
                const pulse: u8 = if (((y + tick) & 63) == 0) 28 else 16;
                framebuffer[p] = pulse;
                framebuffer[p + 1] = pulse;
                framebuffer[p + 2] = pulse + 4;
                framebuffer[p + 3] = 255;
            }
        }
    }
}

export fn get_jit_hits() u64 { return jit.jit_hits; }
export fn get_jit_misses() u64 { return jit.jit_misses; }
