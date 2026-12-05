const std = @import("std");
const Aes128 = std.crypto.core.aes.Aes128;

var memory_buffer: [16 * 1024 * 1024]u8 = undefined;
var loaded_size: usize = 0;

var header_key: [32]u8 = [_]u8{0} ** 32;
var has_header_key: bool = false;

var info_buffer: [65536]u8 = undefined;
var info_len: usize = 0;

var player_x: f32 = 380.0;
var player_y: f32 = 280.0;

export fn get_buffer_ptr() [*]u8 { return &memory_buffer; }
export fn get_max_buffer_size() usize { return memory_buffer.len; }
export fn get_info_ptr() [*]u8 { return &info_buffer; }
export fn get_info_len() usize { return info_len; }

fn readU32LE(offset: usize) u32 {
    if (offset + 4 > loaded_size) return 0;
    return std.mem.readInt(u32, memory_buffer[offset..][0..4], .little);
}

fn readU64LE(offset: usize) u64 {
    if (offset + 8 > loaded_size) return 0;
    return std.mem.readInt(u64, memory_buffer[offset..][0..8], .little);
}

fn hexVal(c: u8) ?u8 {
    if (c >= '0' and c <= '9') return c - '0';
    if (c >= 'a' and c <= 'f') return c - 'a' + 10;
    if (c >= 'A' and c <= 'F') return c - 'A' + 10;
    return null;
}

// Parseert prod.keys en haalt header_key (64 hex tekens = 32 bytes) eruit
export fn load_keys_buffer(size: usize) u32 {
    const len = if (size > memory_buffer.len) memory_buffer.len else size;
    const text = memory_buffer[0..len];
    has_header_key = false;

    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \r\t");
        if (std.mem.startsWith(u8, line, "header_key")) {
            if (std.mem.indexOfScalar(u8, line, '=')) |eq_idx| {
                const val = std.mem.trim(u8, line[eq_idx + 1 ..], " \r\t");
                if (val.len >= 64) {
                    var valid = true;
                    for (0..32) |i| {
                        const hi = hexVal(val[i * 2]) orelse { valid = false; break; };
                        const lo = hexVal(val[i * 2 + 1]) orelse { valid = false; break; };
                        header_key[i] = (hi << 4) | lo;
                    }
                    if (valid) {
                        has_header_key = true;
                        return 1;
                    }
                }
            }
        }
    }
    return 0;
}

// Nintendo Switch AES-XTS-128 sector decryption (512-byte sectoren, big-endian tweak)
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

            // GF(2^128) multiply by x (little-endian poly 0x87)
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

export fn on_file_loaded(size: usize) u32 {
    loaded_size = if (size > memory_buffer.len) memory_buffer.len else size;
    info_len = 0;
    if (loaded_size < 16) return 0;

    const magic = std.mem.readInt(u32, memory_buffer[0..4], .big);
    if (magic == 0x50465330) { // "PFS0"
        const file_count = readU32LE(4);
        const string_table_size = readU32LE(8);
        const entries_offset: usize = 16;
        const string_table_offset: usize = entries_offset + (@as(usize, file_count) * 24);
        const data_base_offset: usize = string_table_offset + @as(usize, string_table_size);

        var stream = std.io.fixedBufferStream(&info_buffer);
        const writer = stream.writer();

        writer.print("📦 NSP Container (PFS0) — {d} bestanden:\n", .{file_count}) catch {};

        var largest_nca_offset: usize = 0;
        var largest_nca_size: u64 = 0;
        var largest_nca_name: []const u8 = "";

        var i: u32 = 0;
        while (i < file_count and i < 64) : (i += 1) {
            const entry_pos = entries_offset + (@as(usize, i) * 24);
            if (entry_pos + 24 > loaded_size) break;

            const data_offset = readU64LE(entry_pos);
            const file_size = readU64LE(entry_pos + 8);
            const name_offset = readU32LE(entry_pos + 16);

            const name_start = string_table_offset + @as(usize, name_offset);
            var name_end = name_start;
            while (name_end < loaded_size and name_end < string_table_offset + string_table_size and memory_buffer[name_end] != 0) {
                name_end += 1;
            }

            const file_name = if (name_end > name_start) memory_buffer[name_start..name_end] else "onbekend";
            const size_mb = @as(f64, @floatFromInt(file_size)) / (1024.0 * 1024.0);
            writer.print(" • {s} ({d:.2} MB)\n", .{ file_name, size_mb }) catch {};

            if (std.mem.endsWith(u8, file_name, ".nca") and file_size > largest_nca_size) {
                largest_nca_size = file_size;
                largest_nca_offset = data_base_offset + @as(usize, @intCast(data_offset));
                largest_nca_name = file_name;
            }
        }

        if (largest_nca_size > 0) {
            writer.print("\n🎯 Hoofd Game-Archief: {s} ({d:.2} MB)\n", .{
                largest_nca_name,
                @as(f64, @floatFromInt(largest_nca_size)) / (1024.0 * 1024.0),
            }) catch {};

            if (!has_header_key) {
                writer.print("⚠️ Upload eerst je prod.keys om de AES-XTS NCA header te ontsleutelen!\n", .{}) catch {};
            } else if (largest_nca_offset + 0xC00 <= loaded_size) {
                var dec_header: [0xC00]u8 = undefined;
                decryptNcaHeaderXts(memory_buffer[largest_nca_offset .. largest_nca_offset + 0xC00], &dec_header);

                const nca_magic = dec_header[0x200..0x204];
                const title_id = std.mem.readInt(u64, dec_header[0x210..0x218], .little);
                const content_type = dec_header[0x205];
                writer.print("🔓 AES-XTS Ontsleuteling Geslaagd!\n", .{}) catch {};
                writer.print(" • NCA Magic: {s} | ContentType: {d} | TitleID: 0x{X:0>16}\n", .{
                    nca_magic, content_type, title_id,
                }) catch {};
            } else {
                writer.print("ℹ️ NCA header staat op offset 0x{X} (buiten eerste 16 MB buffer)\n", .{largest_nca_offset}) catch {};
            }
        }

        info_len = stream.pos;
    }

    return magic;
}

export fn update_player(dx: f32, dy: f32) void {
    player_x = std.math.clamp(player_x + dx, 0, 760);
    player_y = std.math.clamp(player_y + dy, 0, 560);
}
export fn get_player_x() f32 { return player_x; }
export fn get_player_y() f32 { return player_y; }

var found_nca_offset: u64 = 0;

export fn get_largest_nca_offset() u64 {
    return found_nca_offset;
}

export fn scan_nsp_table(size: usize) u32 {
    loaded_size = if (size > memory_buffer.len) memory_buffer.len else size;
    found_nca_offset = 0;
    if (loaded_size < 16) return 0;

    const magic = std.mem.readInt(u32, memory_buffer[0..4], .big);
    if (magic != 0x50465330) return 0;

    const file_count = readU32LE(4);
    const string_table_size = readU32LE(8);
    const entries_offset: usize = 16;
    const string_table_offset: usize = entries_offset + (@as(usize, file_count) * 24);
    const data_base_offset: u64 = @as(u64, string_table_offset) + @as(u64, string_table_size);

    var largest_size: u64 = 0;
    var i: u32 = 0;
    while (i < file_count and i < 64) : (i += 1) {
        const entry_pos = entries_offset + (@as(usize, i) * 24);
        if (entry_pos + 24 > loaded_size) break;
        const data_offset = readU64LE(entry_pos);
        const file_size = readU64LE(entry_pos + 8);
        const name_offset = readU32LE(entry_pos + 16);

        const name_start = string_table_offset + @as(usize, name_offset);
        var name_end = name_start;
        while (name_end < loaded_size and name_end < string_table_offset + string_table_size and memory_buffer[name_end] != 0) {
            name_end += 1;
        }
        const file_name = if (name_end > name_start) memory_buffer[name_start..name_end] else "";
        if (std.mem.endsWith(u8, file_name, ".nca") and file_size > largest_size) {
            largest_size = file_size;
            found_nca_offset = data_base_offset + data_offset;
        }
    }
    return if (largest_size > 0) 1 else 0;
}

export fn decrypt_nca_at_buffer(size: usize) u32 {
    if (!has_header_key or size < 0xC00) return 0;
    var dec_header: [0xC00]u8 = undefined;
    decryptNcaHeaderXts(memory_buffer[0..0xC00], &dec_header);

    var stream = std.io.fixedBufferStream(&info_buffer);
    const writer = stream.writer();
    const nca_magic = dec_header[0x200..0x204];
    const title_id = std.mem.readInt(u64, dec_header[0x210..0x218], .little);
    const content_type = dec_header[0x205];
    const key_gen = dec_header[0x206];

    writer.print("🔓 AES-XTS NCA Header Ontsleuteld!\n", .{}) catch {};
    writer.print(" • Magic: {s} | TitleID: 0x{X:0>16}\n", .{ nca_magic, title_id }) catch {};
    writer.print(" • ContentType: {d} | KeyGen: {d} | Offset: 0x{X}\n", .{ content_type, key_gen, found_nca_offset }) catch {};
    info_len = stream.pos;
    return 1;
}
