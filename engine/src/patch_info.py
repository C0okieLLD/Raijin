with open("engine/src/main.zig", "r") as f:
    text = f.read()

target = " return 0;\n}\n\nexport fn update_player"
replacement = """ var s = std.io.fixedBufferStream(&info_buffer);
    const w = s.writer();
    const m = memory_buffer[pfs0_off .. pfs0_off + 4];
    w.print("ExeFS debug -> pfs0_off: 0x{X} | bytes: {X:0>2} {X:0>2} {X:0>2} {X:0>2} | exefs_off: 0x{X}", .{
        pfs0_off, m[0], m[1], m[2], m[3], found_exefs_offset
    }) catch {};
    info_len = s.pos;
    return 1;
}

export fn update_player"""

assert target in text, "Target niet gevonden"
text = text.replace(target, replacement)
with open("engine/src/main.zig", "w") as f:
    f.write(text)
print("Succesvol gepatcht!")
