<p align="center">
  <img src="web/public/svgviewer-png-output.png" alt="Raijin Logo" width="110" height="110" />
</p>

<h1 align="center">Raijin</h1>

<p align="center">
  An experimental, browser-based Nintendo Switch runtime built with <strong>Zig</strong>, <strong>TypeScript</strong>, and <strong>WebGPU</strong>.
</p>

Raijin runs 100% client-side inside your browser (Bring Your Own File). Nothing is uploaded to a server—you load your own dumped keys and game files directly into local memory, and the emulator handles parsing, decryption, and execution on your own hardware.

## Why Raijin?

Most Switch emulators are heavy native desktop apps. Raijin explores how far modern web standards (**WebAssembly**, **SharedArrayBuffer**, and **WebGPU**) can push console emulation inside a regular browser tab—even on modest hardware like a dual-core Chromebook with 4 GB of RAM.

## Roadmap & Current Progress

We are currently working through **Phase 5**:

- [x] **NSP & NCA3 Parser:** Streams `.nsp` (PFS0) containers on demand via `file.slice()` without loading multi-gigabyte files all at once.
- [x] **Hardware-free Crypto in Zig:** Parses `prod.keys` and decrypts NCA3 headers (**AES-128-XTS**) as well as ExeFS partitions (**AES-128-CTR** with `.tik` TitleKey support).
- [x] **NSO0 LZ4 Decompressor:** Unpacks compressed `NSO0` executables (`main`) straight into virtual Switch Guest RAM.
- [x] **ARMv8 (AArch64) CPU Core — Part 1:** Executes initial 64-bit instructions (`MOVZ`, `ADD`, `SUB`, `B`, `SVC`) inside `wasm32-freestanding`.
- [ ] **ARMv8 CPU Core — Part 2 & Full NSO0 Loading:** Unpacking `.rodata`/`.data` (`rtld` + `main`) and adding bitmask logic (`ORR`), memory access (`LDR`/`STR`), branching (`BL`/`RET`), and system registers (`MRS`).
- [ ] **Desktop-Style Emulator UI:** Clean game library view, live register inspector, and status bar.
- [ ] **Horizon OS HLE:** Handling kernel `SVC` calls and core services (`hid`, `fs`, `nvdrv`).
- [ ] **WebGPU & WGSL Renderer:** Sending framebuffers and textures from Guest RAM straight to the GPU.
- [ ] **WASM JIT & Multi-Threading:** Dynamic recompilation of hot ARM64 blocks into WebAssembly functions and splitting CPU/GPU work across Web Workers.

## Tech Stack

- **Zig (`0.13.0`):** Crypto, container parsers, LZ4 decompression, AArch64 CPU core, and HLE kernel (compiled to `wasm32-freestanding`).
- **TypeScript & Vite:** File streaming, worker orchestration, and WebGPU setup.
- **Tailwind CSS v4:** UI styling.
- **WebGPU / WGSL:** Hardware-accelerated rendering pipeline.

## Building & Running Locally

### Prerequisites
- [Zig 0.13.0](https://ziglang.org) (installed in `$HOME/zig` or available in your `PATH`)
- Node.js (v18+) and npm
- A browser with **WebGPU** and **SharedArrayBuffer** support (Chrome / ChromeOS recommended)

### Quick Start
1. Clone the repository:
   ```bash
   git clone https://github.com
   cd Raijin
   ```
2. Compile the Zig engine to WebAssembly and install frontend dependencies:
   ```bash
   ./build.sh
   ```
3. Start the Vite dev server (configured with COOP/COEP headers for `SharedArrayBuffer`):
   ```bash
   cd web
   npm run dev -- --host
   ```
4. Open `http://localhost:5173`, drop in your own `prod.keys`, and select an `.nsp` dump to inspect and run it.

## Legal Disclaimer

Raijin is an independent, educational open-source project. This repository contains **no** Nintendo code, proprietary SDKs, firmware, cryptographic keys, or copyrighted game assets. You must supply your own legally obtained keys and game dumps to use this software.
