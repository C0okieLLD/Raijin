import { RaijinWebGPU } from './gpu';
import './style.css';

interface WasmExports {
  memory: WebAssembly.Memory;
  get_buffer_ptr(): number;
  get_max_buffer_size(): number;
  get_info_ptr(): number;
  get_info_len(): number;
  load_keys_buffer(size: number): number;
  scan_nsp_table(size: number): number;
  get_largest_nca_offset(): bigint;
  get_tik_offset(): bigint;
  get_tik_size(): bigint;
  get_exefs_offset(): bigint;
  decrypt_nca_at_buffer(size: number): number;
  decrypt_exefs_at_buffer(size: number): number;
  get_cpu_pc(): bigint;
  get_cpu_sp(): bigint;
  get_cpu_steps(): bigint;
  get_cpu_svc(): number;
  get_cpu_hit_svc(): number;
  get_cpu_fault_inst(): number;
  get_cpu_x(idx: number): bigint;
 get_fb_ptr(): number;
 render_guest_frame(w: number, h: number, tick: number): void;
}

interface GameEntry {
  id: string;
  title: string;
  fileName: string;
  sizeMB: string;
  file: File;
  coverBg: string;
  initials: string;
}

let exports: WasmExports | null = null;
let keysLoaded = false;
let games: GameEntry[] = [];
let viewMode: 'grid' | 'list' = 'grid';
let iconSize = 185;
let activeGame: GameEntry | null = null;
let animFrameId = 0;
const gpu = new RaijinWebGPU();
let gpuReady = false;

if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('/sw.js').catch(() => {});
}

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

function cleanGameTitle(raw: string): string {
  return raw
    .replace(/\.(nsp|xci)$/i, '')
    .replace(/\[[0-9A-Fa-f]{16}\]/g, '')
    .replace(/\[v\d+\]/gi, '')
    .replace(/\[UPD\]|\[DLC\]/gi, '')
    .replace(/_/g, ' ')
    .replace(/\s+/g, ' ')
    .trim() || raw;
}

function getCoverStyle(title: string): { bg: string; initials: string } {
  const t = title.toLowerCase();
  if (t.includes('cat quest')) return { bg: 'linear-gradient(160deg, #1d4ed8 0%, #0f172a 100%)', initials: 'CQ' };
  if (t.includes('cuphead')) return { bg: 'linear-gradient(160deg, #eab308 0%, #713f12 100%)', initials: 'CH' };
  if (t.includes('mario')) return { bg: 'linear-gradient(160deg, #dc2626 0%, #1e3a8a 100%)', initials: 'SM' };
  if (t.includes('animal crossing')) return { bg: 'linear-gradient(160deg, #10b981 0%, #065f46 100%)', initials: 'AC' };
  const palette = ['#27272a', '#1e293b', '#1f2937', '#292524', '#18181b'];
  const idx = title.split('').reduce((a, c) => a + c.charCodeAt(0), 0) % palette.length;
  const words = title.split(' ').filter(Boolean);
  const initials = words.slice(0, 2).map(w => w[0]?.toUpperCase() || '').join('') || 'SW';
  return { bg: palette[idx], initials };
}

function updateDebuggerRegisters() {
  if (!exports) return;
  const lines: string[] = [
    `PC: 0x${exports.get_cpu_pc().toString(16).toUpperCase().padStart(16, '0')}`,
    `SP: 0x${exports.get_cpu_sp().toString(16).toUpperCase().padStart(16, '0')}`,
    `Steps: ${exports.get_cpu_steps().toString()}`,
    `SVC: ${exports.get_cpu_hit_svc() ? '0x' + exports.get_cpu_svc().toString(16).toUpperCase() : 'None'}`,
    `Fault: 0x${exports.get_cpu_fault_inst().toString(16).toUpperCase().padStart(8, '0')}`,
    '----------------------------------------',
  ];
  for (let i = 0; i < 31; i += 2) {
    const x0 = exports.get_cpu_x(i).toString(16).toUpperCase().padStart(16, '0');
    const r1 = i + 1 < 31 ? `X${String(i + 1).padStart(2, '0')}: 0x${exports.get_cpu_x(i + 1).toString(16).toUpperCase().padStart(16, '0')}` : '';
    lines.push(`X${String(i).padStart(2, '0')}: 0x${x0} ${r1}`);
  }
  $('debugRegs').textContent = lines.join('\n');
}

function renderGames() {
  const q = ($('searchInput') as HTMLInputElement).value.toLowerCase().trim();
  const filtered = games.filter(g => g.title.toLowerCase().includes(q));
  const empty = $('emptyState');
  const grid = $('gameGrid');
  const list = $('gameList');

  if (games.length === 0) {
    empty.classList.remove('hidden');
    grid.classList.add('hidden');
    list.classList.add('hidden');
    return;
  }
  empty.classList.add('hidden');

  if (viewMode === 'grid') {
    list.classList.add('hidden');
    grid.classList.remove('hidden');
    grid.innerHTML = '';
    for (const g of filtered) {
      const card = document.createElement('div');
      card.style.width = `${iconSize}px`;
      card.className = 'group flex flex-col items-center cursor-pointer';
      card.innerHTML = `
        <div style="width:${iconSize}px;height:${iconSize}px;background:${g.coverBg}"
             class="relative flex items-center justify-center overflow-hidden rounded-xl border border-[#26262C] transition group-hover:border-sky-400">
          <span class="text-3xl font-bold tracking-wider text-white/85">${g.initials}</span>
          <div class="absolute inset-x-0 bottom-0 flex h-9 items-center justify-between bg-[#121215]/90 px-2.5 opacity-0 transition group-hover:opacity-100 border-t border-[#26262C]">
            <button data-play="${g.id}" class="flex items-center gap-1.5 text-xs font-semibold text-white hover:text-sky-400"><span>▶</span><span>Play</span></button>
            <button data-gear="${g.id}" class="rounded p-1 text-xs text-zinc-400 hover:bg-[#26262C] hover:text-white">⚙</button>
          </div>
        </div>
        <div class="mt-2.5 w-full truncate text-center text-xs font-semibold text-zinc-100">${g.title}</div>
      `;
      card.querySelector('[data-play]')?.addEventListener('click', (e) => { e.stopPropagation(); startGame(g); });
      card.querySelector('[data-gear]')?.addEventListener('click', (e) => {
        e.stopPropagation();
        $('gameSettingsTitle').textContent = `${g.title} — Properties`;
        $('gameSettingsModal').classList.remove('hidden');
      });
      card.addEventListener('click', () => startGame(g));
      grid.appendChild(card);
    }
  } else {
    grid.classList.add('hidden');
    list.classList.remove('hidden');
    const tbody = $('gameListBody');
    tbody.innerHTML = '';
    for (const g of filtered) {
      const tr = document.createElement('tr');
      tr.className = 'hover:bg-[#222228] cursor-pointer';
      tr.innerHTML = `
        <td class="px-4 py-2 font-medium text-white">${g.title}</td>
        <td class="px-4 py-2 text-zinc-400">NSP</td>
        <td class="px-4 py-2 text-zinc-400">${g.sizeMB} MB</td>
        <td class="px-4 py-2 text-right"><button class="rounded border border-[#26262C] bg-[#121215] px-2.5 py-0.5 text-xs text-white hover:border-sky-400">▶ Play</button></td>
      `;
      tr.addEventListener('click', () => startGame(g));
      tbody.appendChild(tr);
    }
  }
}

function addFiles(fileList: FileList | File[]) {
  for (const file of Array.from(fileList)) {
    if (!/\.(nsp|xci)$/i.test(file.name)) continue;
    if (games.some(g => g.fileName === file.name)) continue;
    const title = cleanGameTitle(file.name);
    const cov = getCoverStyle(title);
    games.push({
      id: `${Date.now()}-${Math.random()}`,
      title, fileName: file.name,
      sizeMB: (file.size / (1024 * 1024)).toFixed(1),
      file, coverBg: cov.bg, initials: cov.initials,
    });
  }
  renderGames();
}

async function handleKeysFile(file: File) {
  if (!exports) return;
  const buf = new Uint8Array(await file.arrayBuffer());
  new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), buf.length).set(buf);
  if (exports.load_keys_buffer(buf.length) === 1) {
    keysLoaded = true;
    $('dotKeys').className = 'h-2 w-2 rounded-full bg-emerald-500';
    $('statusKeys').textContent = 'Keys: Loaded';
    $('debugLog').textContent = `[Keys] ${file.name} loaded.`;
  } else {
    $('debugLog').textContent = `[Keys] Failed to parse header_key in ${file.name}.`;
  }
}

async function startGame(game: GameEntry) {
  if (!exports) return;
  if (!keysLoaded) {
    $('debugLog').textContent = 'Please load prod.keys first (File -> Load prod.keys).';
    $('debuggerModal').classList.remove('hidden');
    return;
  }
  activeGame = game;
  $('libraryView').classList.add('hidden');
  $('emulationView').classList.remove('hidden');

  const headSlice = new Uint8Array(await game.file.slice(0, 64 * 1024).arrayBuffer());
  new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), headSlice.length).set(headSlice);

  if (exports.scan_nsp_table(headSlice.length) === 1) {
    const ncaOff = Number(exports.get_largest_nca_offset());
    const ncaHdr = new Uint8Array(await game.file.slice(ncaOff, ncaOff + 0xC00).arrayBuffer());
    new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), 0xC00).set(ncaHdr);
    exports.decrypt_nca_at_buffer(0xC00);

    const tikSize = Number(exports.get_tik_size());
    if (tikSize > 0 && tikSize <= exports.get_max_buffer_size()) {
      const tikOff = Number(exports.get_tik_offset());
      const tikView = new Uint8Array(await game.file.slice(tikOff, tikOff + tikSize).arrayBuffer());
      new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), tikView.length).set(tikView);
      exports.load_tik_buffer(tikView.length);
    }

    const exefsOff = Number(exports.get_exefs_offset());
    const readLen = Math.min(64 * 1024 * 1024, exports.get_max_buffer_size(), game.file.size - exefsOff);
    const exefsView = new Uint8Array(await game.file.slice(exefsOff, exefsOff + readLen).arrayBuffer());
    new Uint8Array(exports.memory.buffer, exports.get_buffer_ptr(), exefsView.length).set(exefsView);

    if (exports.decrypt_exefs_at_buffer(exefsView.length) === 1) {
      const text = new TextDecoder().decode(new Uint8Array(exports.memory.buffer, exports.get_info_ptr(), exports.get_info_len()));
      $('debugLog').textContent = `[Boot] ${game.title}\n${text}`;
      updateDebuggerRegisters();
    }
  }
  startViewportLoop(game);
}

function stopGame() {
  activeGame = null;
  cancelAnimationFrame(animFrameId);
  $('statusFps').textContent = '0.0 FPS';
  $('emulationView').classList.add('hidden');
  $('libraryView').classList.remove('hidden');
}

async function startViewportLoop(game: GameEntry) {
  void game;
  const canvas = $('screen') as HTMLCanvasElement;
  const profile = ($('graphicsProfile') as HTMLSelectElement).value as '540p' | '720p';
  if (!gpuReady) gpuReady = await gpu.init(canvas, profile);
  else gpu.resize(canvas, profile);

  let last = performance.now();
  let frames = 0;
  let frameTick = 0;

  const tick = (now: number) => {
    if (!activeGame || !exports) return;
    frames++;
    frameTick++;
    if (now - last >= 500) {
      $('statusFps').textContent = `${((frames * 1000) / (now - last)).toFixed(1)} FPS`;
      if (!$('debuggerModal').classList.contains('hidden')) updateDebuggerRegisters();
      frames = 0; last = now;
    }
    const w = canvas.width;
    const h = canvas.height;
    exports.render_guest_frame(w, h, frameTick);
    if (gpuReady) {
      const fbView = new Uint8Array(exports.memory.buffer, exports.get_fb_ptr(), w * h * 4);
      gpu.present(fbView);
    }
    animFrameId = requestAnimationFrame(tick);
  };
  animFrameId = requestAnimationFrame(tick);
}

async function init() {
  const res = await fetch(`/wasm/netemu.wasm?v=${Date.now()}`);
  const wasm = await WebAssembly.instantiate(await res.arrayBuffer(), {});
  exports = wasm.instance.exports as unknown as WasmExports;

  if (!('gpu' in navigator)) {
    $('dotGpu').className = 'h-2 w-2 rounded-full bg-amber-500';
    $('statusGpu').textContent = 'WebGPU: Unavailable';
  }

  document.querySelectorAll('.menu-trigger').forEach(btn => {
    btn.addEventListener('click', (e) => {
      e.stopPropagation();
      const target = `menu-${(btn as HTMLElement).dataset.menu}`;
      document.querySelectorAll('.menu-dropdown').forEach(m => { if (m.id !== target) m.classList.add('hidden'); });
      $(target)?.classList.toggle('hidden');
    });
  });
  window.addEventListener('click', () => document.querySelectorAll('.menu-dropdown').forEach(m => m.classList.add('hidden')));

  const openKeys = () => $('keysInput').click();
  const openGames = () => $('gamesInput').click();
  $('actLoadKeys').onclick = openKeys;
  $('btnTopKeys').onclick = openKeys;
  $('btnEmptyKeys').onclick = openKeys;
  $('actAddFiles').onclick = openGames;
  $('btnAddGames').onclick = openGames;
  $('btnEmptyGames').onclick = openGames;

  $('actAddFolder').onclick = async () => {
    if ('showDirectoryPicker' in window) {
      const dir = await (window as any).showDirectoryPicker();
      const picked: File[] = [];
      for await (const entry of dir.values()) { if (entry.kind === 'file') picked.push(await entry.getFile()); }
      addFiles(picked);
    } else openGames();
  };

  ($('keysInput') as HTMLInputElement).onchange = (e) => { const f = (e.target as HTMLInputElement).files?.[0]; if (f) handleKeysFile(f); };
  ($('gamesInput') as HTMLInputElement).onchange = (e) => { const fl = (e.target as HTMLInputElement).files; if (fl) addFiles(fl); };

  const setView = (m: 'grid' | 'list') => {
    viewMode = m;
    $('btnViewGrid').className = m === 'grid' ? 'rounded bg-[#26262C] px-2 py-0.5 text-white' : 'rounded px-2 py-0.5 text-zinc-400';
    $('btnViewList').className = m === 'list' ? 'rounded bg-[#26262C] px-2 py-0.5 text-white' : 'rounded px-2 py-0.5 text-zinc-400';
    renderGames();
  };
  $('btnViewGrid').onclick = () => setView('grid');
  $('btnViewList').onclick = () => setView('list');
  $('actGridView').onclick = () => setView('grid');
  $('actListView').onclick = () => setView('list');

  ($('iconSizeSlider') as HTMLInputElement).oninput = (e) => { iconSize = Number((e.target as HTMLInputElement).value); renderGames(); };
  ($('searchInput') as HTMLInputElement).oninput = () => renderGames();
 ($('graphicsProfile') as HTMLSelectElement).onchange = (e) => { const p = (e.target as HTMLSelectElement).value as '540p' | '720p'; gpu.resize($('screen') as HTMLCanvasElement, p); };

  const openDbg = () => { updateDebuggerRegisters(); $('debuggerModal').classList.remove('hidden'); };
  $('btnTopDebugger').onclick = openDbg;
  $('actOpenDebugger').onclick = openDbg;
  $('btnViewportDebug').onclick = openDbg;
  $('btnCloseDebugger').onclick = () => $('debuggerModal').classList.add('hidden');
  $('btnCloseGameSettings').onclick = () => $('gameSettingsModal').classList.add('hidden');

  $('actStopGame').onclick = stopGame;
  $('btnViewportStop').onclick = stopGame;
  $('actClearGames').onclick = () => { games = []; renderGames(); };
  $('actFullscreen').onclick = () => document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen();
  $('actAbout').onclick = () => { $('debugLog').textContent = 'Raijin v0.5.5 — Client-side Nintendo Switch Runtime.'; $('debuggerModal').classList.remove('hidden'); };

  $('btnModeHandheld').onclick = () => { $('btnModeHandheld').className = 'rounded border border-sky-500/40 bg-[#1A1A1F] px-2 text-zinc-100'; $('btnModeDocked').className = 'rounded px-2 text-zinc-500'; };
  $('btnModeDocked').onclick = () => { $('btnModeDocked').className = 'rounded border border-sky-500/40 bg-[#1A1A1F] px-2 text-zinc-100'; $('btnModeHandheld').className = 'rounded px-2 text-zinc-500'; };

  window.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && activeGame) stopGame();
    if (e.key === 'F12') { e.preventDefault(); openDbg(); }
  });
}

init();
