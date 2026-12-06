with open("engine/src/main.zig", "r") as f:
    code = f.read()

old_block = """ const pfs0_off: usize = @intCast(pfs0_rel_offset);
    if (pfs0_off + 16 > size) return 0;"""

new_block = """ const pfs0_off: usize = @intCast(pfs0_rel_offset);
    var dbg_stream = std.io.fixedBufferStream(&info_buffer);
    const dbg_w = dbg_stream.writer();
    if (pfs0_off + 16 > size) {
        dbg_w.print("ExeFS PFS0 offset is 0x{X} (groter dan buffer {d})", .{ pfs0_off, size }) catch {};
        info_len = dbg_stream.pos;
        return 1;
    }"""

code = code.replace(old_block, new_block)

old_ret = """ return 0;
}

export fn update_player"""

new_ret = """ const m = memory_buffer[pfs0_off .. pfs0_off + 4];
    dbg_w.print("ExeFS ontsleuteld op 0x{X}, eerste bytes: {X:0>2} {X:0>2} {X:0>2} {X:0>2}", .{ pfs0_off, m[0], m[1], m[2], m[3] }) catch {};
    info_len = dbg_stream.pos;
    return 1;
}

export fn update_player"""

code = code.replace(old_ret, new_ret)
with open("engine/src/main.zig", "w") as f:
    f.write(code)
