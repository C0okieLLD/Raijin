# 1. Voeg getters voor exefs_offset en tik toe aan engine/src/main.zig
with open("engine/src/main.zig", "r") as f:
    zig = f.read()

if "export fn get_exefs_offset()" not in zig:
    target = "export fn decrypt_nca_at_buffer(size: usize) u32 {"
    getters = """export fn get_exefs_offset() u64 { return found_exefs_offset; }
export fn get_tik_offset() u64 { return found_tik_offset; }
export fn get_tik_size() u64 { return found_tik_size; }

"""
    assert target in zig, "Target niet gevonden in main.zig"
    zig = zig.replace(target, getters + target, 1)

# Zorg dat decrypt_exefs_at_buffer ook meldt als een key ontbreekt i.p.v. stil return 0
old_else = """ } else {
        return 0;
    }"""
new_else = """ } else {
        var err_stream = std.io.fixedBufferStream(&info_buffer);
        err_stream.writer().print("Geen bruikbare sleutel gevonden (KeyGen: {d}, RightsID: {}, TitleKey: {}, KAK: {})\\n", .{
            kg + 1, has_rights_id, has_enc_title_key, if (kg < 32) has_kak_app[kg] else false
        }) catch {};
        info_len = err_stream.pos;
        return 1;
    }"""
if old_else in zig:
    zig = zig.replace(old_else, new_else, 1)

with open("engine/src/main.zig", "w") as f:
    f.write(zig)

# 2. Update web/src/main.ts zodat load_tik_buffer & decrypt_exefs_at_buffer worden aangeroepen
with open("web/src/main.ts", "r") as f:
    ts = f.read()

old_iface = """ get_largest_nca_offset(): bigint;
  decrypt_nca_at_buffer(size: number): number;"""

new_iface = """ get_largest_nca_offset(): bigint;
  get_exefs_offset(): bigint;
  get_tik_offset(): bigint;
  get_tik_size(): bigint;
  load_tik_buffer(size: number): number;
  decrypt_nca_at_buffer(size: number): number;
  decrypt_exefs_at_buffer(size: number): number;"""

assert old_iface in ts, "Interface niet gevonden in main.ts"
ts = ts.replace(old_iface, new_iface, 1)

old_call = """ if (exports.decrypt_nca_at_buffer(ncaView.length) === 1) {
        const infoPtr = exports.get_info_ptr();
        const infoLen = exports.get_info_len();
        const text = new TextDecoder().decode(new Uint8Array(exports.memory.buffer, infoPtr, infoLen));
        nspInspector.style.display = 'block';
        nspInspector.textContent = text;
      }"""

new_call = """ if (exports.decrypt_nca_at_buffer(ncaView.length) === 1) {
        const tikSize = Number(exports.get_tik_size());
        if (tikSize > 0 && tikSize <= exports.get_max_buffer_size()) {
          const tikOffset = Number(exports.get_tik_offset());
          const tikBuf = await file.slice(tikOffset, tikOffset + tikSize).arrayBuffer();
          const tikView = new Uint8Array(tikBuf);
          new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), tikView.length).set(tikView);
          exports.load_tik_buffer(tikView.length);
        }

        const exefsOffset = Number(exports.get_exefs_offset());
        const readLen = Math.min(4 * 1024 * 1024, exports.get_max_buffer_size(), file.size - exefsOffset);
        const exefsBuf = await file.slice(exefsOffset, exefsOffset + readLen).arrayBuffer();
        const exefsView = new Uint8Array(exefsBuf);
        new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), exefsView.length).set(exefsView);

        if (exports.decrypt_exefs_at_buffer(exefsView.length) === 1) {
          const infoPtr = exports.get_info_ptr();
          const infoLen = exports.get_info_len();
          const text = new TextDecoder().decode(new Uint8Array(exports.memory.buffer, infoPtr, infoLen));
          nspInspector.style.display = 'block';
          nspInspector.textContent = text;
        }
      }"""

assert old_call in ts, "decrypt_nca_at_buffer aanroep niet gevonden in main.ts"
ts = ts.replace(old_call, new_call, 1)

with open("web/src/main.ts", "w") as f:
    f.write(ts)

print("Zig en TypeScript succesvol gesynchroniseerd!")
