import "./style.css";
interface NetEmuExports {
  memory: WebAssembly.Memory;
  get_buffer_ptr(): number;
  get_max_buffer_size(): number;
  get_info_ptr(): number;
  get_info_len(): number;
  load_keys_buffer(size: number): number;
  scan_nsp_table(size: number): number;
  get_largest_nca_offset(): bigint;
  get_exefs_offset(): bigint;
  get_tik_offset(): bigint;
  get_tik_size(): bigint;
  load_tik_buffer(size: number): number;
  decrypt_nca_at_buffer(size: number): number;
  decrypt_exefs_at_buffer(size: number): number;
  update_player(dx: number, dy: number): void;
  get_player_x(): number;
  get_player_y(): number;
}

const keys = new Set<string>();
window.addEventListener('keydown', (e) => keys.add(e.code));
window.addEventListener('keyup', (e) => keys.delete(e.code));

async function bootstrap(): Promise<void> {
  const wasmStatus = document.getElementById('wasmStatus')!;
  const gpuStatus = document.getElementById('gpuStatus')!;
  const sabStatus = document.getElementById('sabStatus')!;
  const fpsCounter = document.getElementById('fpsCounter')!;

  const keyDropzone = document.getElementById('keyDropzone')!;
  const keyInput = document.getElementById('keyInput') as HTMLInputElement;
  const keyInfo = document.getElementById('keyInfo')!;

  const dropzone = document.getElementById('dropzone')!;
  const fileInput = document.getElementById('fileInput') as HTMLInputElement;
  const fileInfo = document.getElementById('fileInfo')!;
  const nspInspector = document.getElementById('nspInspector') as HTMLPreElement;

  const canvas = document.getElementById('screen') as HTMLCanvasElement;
  const ctx = canvas.getContext('2d')!;

  gpuStatus.textContent = 'gpu' in navigator ? 'WebGPU: Beschikbaar ✅' : 'WebGPU: Niet ondersteund ⚠️';
  sabStatus.textContent = typeof SharedArrayBuffer !== 'undefined' ? 'SharedArrayBuffer: Actief ✅' : 'SharedArrayBuffer: Uit ⚠️';

  const response = await fetch('/wasm/netemu.wasm');
  const bytes = await response.arrayBuffer();
  const { instance } = await WebAssembly.instantiate(bytes);
  const exports = instance.exports as unknown as NetEmuExports;
  wasmStatus.textContent = 'Zig Wasm: Actief ✅';

  let lastGameFile: File | null = null;

  const handleKeys = async (file: File) => {
    const buffer = await file.slice(0, exports.get_max_buffer_size()).arrayBuffer();
    const srcView = new Uint8Array(buffer);
    new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), srcView.length).set(srcView);

    if (exports.load_keys_buffer(srcView.length) === 1) {
      keyInfo.style.color = '#3fb950';
      keyInfo.textContent = `✅ ${file.name} geladen (header_key actief!)`;
      if (lastGameFile) await handleFile(lastGameFile);
    } else {
      keyInfo.style.color = '#f85149';
      keyInfo.textContent = `❌ Geen geldige header_key gevonden`;
    }
  };

  const handleFile = async (file: File) => {
    lastGameFile = file;
    const headBuf = await file.slice(0, 65536).arrayBuffer();
    const headView = new Uint8Array(headBuf);
    new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), headView.length).set(headView);

    fileInfo.textContent = `${file.name} (${(file.size / (1024 * 1024)).toFixed(2)} MB)`;

    if (exports.scan_nsp_table(headView.length) === 1) {
      const ncaOffset = Number(exports.get_largest_nca_offset());
      const ncaHeaderBuf = await file.slice(ncaOffset, ncaOffset + 0xC00).arrayBuffer();
      const ncaView = new Uint8Array(ncaHeaderBuf);
      new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), ncaView.length).set(ncaView);

      if (exports.decrypt_nca_at_buffer(ncaView.length) === 1) {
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
      } else {
        nspInspector.style.display = 'block';
        nspInspector.textContent = `⚠️ NCA gevonden op offset 0x${ncaOffset.toString(16).toUpperCase()} — laad eerst prod.keys!`;
      }
    }
  };

  keyDropzone.addEventListener('click', () => keyInput.click());
  keyInput.addEventListener('change', () => { if (keyInput.files?.[0]) handleKeys(keyInput.files[0]); });

  dropzone.addEventListener('click', () => fileInput.click());
  dropzone.addEventListener('dragover', (e) => { e.preventDefault(); dropzone.style.borderColor = '#3fb950'; });
  dropzone.addEventListener('dragleave', () => { dropzone.style.borderColor = '#58a6ff'; });
  dropzone.addEventListener('drop', (e) => {
    e.preventDefault();
    dropzone.style.borderColor = '#58a6ff';
    if (e.dataTransfer?.files[0]) handleFile(e.dataTransfer.files[0]);
  });
  fileInput.addEventListener('change', () => { if (fileInput.files?.[0]) handleFile(fileInput.files[0]); });

  let lastTime = performance.now();
  let frames = 0;

  function frame(now: number) {
    frames++;
    if (now - lastTime >= 1000) {
      fpsCounter.textContent = `FPS: ${frames}`;
      frames = 0;
      lastTime = now;
    }

    const speed = 4.5;
    let dx = 0, dy = 0;
    if (keys.has('ArrowLeft') || keys.has('KeyA')) dx -= speed;
    if (keys.has('ArrowRight') || keys.has('KeyD')) dx += speed;
    if (keys.has('ArrowUp') || keys.has('KeyW')) dy -= speed;
    if (keys.has('ArrowDown') || keys.has('KeyS')) dy += speed;
    if (dx !== 0 || dy !== 0) exports.update_player(dx, dy);

    ctx.fillStyle = '#1b4332';
    ctx.fillRect(0, 0, canvas.width, canvas.height);

    ctx.fillStyle = '#ffb703';
    ctx.fillRect(exports.get_player_x(), exports.get_player_y(), 40, 40);

    requestAnimationFrame(frame);
  }
  requestAnimationFrame(frame);
}

bootstrap();
