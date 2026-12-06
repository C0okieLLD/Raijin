with open("engine/src/main.zig", "r") as f:
    code = f.read()

old_block = """ const pfs0_rel_offset = readU64LE(&decrypted_nca_header, 0x400 + 0x10);
    decryptAesCtr(body_key, sec_ctr, found_exefs_offset - found_nca_offset, memory_buffer[0..size]);"""

new_block = """ const pfs0_rel_offset = readU64LE(&decrypted_nca_header, 0x400 + 0x28);
    decryptAesCtr(body_key, sec_ctr, found_exefs_offset - found_nca_offset, memory_buffer[0..size]);"""

assert old_block in code, "old_block niet gevonden!"
code = code.replace(old_block, new_block, 1)

# Voeg een else-tak toe na het PFS0-blok zodat info_len nooit 0 blijft
target_if = ' if (std.mem.readInt(u32, memory_buffer[pfs0_off..][0..4], .big) == 0x50465330) {'
assert target_if in code, "target_if niet gevonden!"

# Zoek de sluitende accolade van deze if-statement
idx = code.index(target_if)
brace_count = 0
end_idx = -1
for i in range(idx, len(code)):
    if code[i] == '{':
        brace_count += 1
    elif code[i] == '}':
        brace_count -= 1
        if brace_count == 0:
            end_idx = i
            break

assert end_idx != -1, "Einde van if-blok niet gevonden!"

else_block = """ } else {
        writer.print("PFS0 mismatch @ 0x{X} | Bytes: {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2} {X:0>2}\\n", .{
            pfs0_off,
            memory_buffer[pfs0_off], memory_buffer[pfs0_off + 1],
            memory_buffer[pfs0_off + 2], memory_buffer[pfs0_off + 3],
            memory_buffer[pfs0_off + 4], memory_buffer[pfs0_off + 5],
            memory_buffer[pfs0_off + 6], memory_buffer[pfs0_off + 7],
        }) catch {};
        info_len = stream.pos;
    }"""

code = code[:end_idx] + else_block + code[end_idx+1:]

with open("engine/src/main.zig", "w") as f:
    f.write(code)

print("Succesvol gepatcht!")
