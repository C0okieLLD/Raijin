<p align="center">
  <img src="web/public/svgviewer-png-output.png" alt="Raijin Logo" width="110" height="110" />
</p>

# Raijin

**An experimental, browser-based Nintendo Switch runtime built with Zig, TypeScript, WebAssembly, and WebGPU.**

Raijin is an experimental project exploring how modern web technologies can be used to build a console runtime directly inside the browser.

The project combines a Zig-based ARM64 execution core with a TypeScript frontend and a WebAssembly runtime.

## Project Goals

Raijin explores the possibilities of running a complex console runtime entirely on the client side, using technologies such as:

- WebAssembly
- SharedArrayBuffer
- Web Workers
- WebGPU
- WGSL
- ARM64 emulation

The long-term goal is to create a lightweight, browser-based runtime that can run on a wide range of hardware.

## Current Development Status

Raijin is under active development. It is an early experimental prototype and is not yet capable of running commercial Nintendo Switch games.

### Implemented foundations

- **Zig execution core** — Initial ARM64 CPU emulation.
- **Instruction decoding** — Support for an initial set of AArch64 instructions.
- **Memory management** — Guest memory and register state.
- **HLE foundation** — Basic handling of selected system calls.
- **IPC prototype** — Initial Horizon-style IPC message handling.
- **JIT prototype** — Instruction-block caching for repeated execution.
- **WebAssembly integration** — Zig engine exposed to the browser.
- **TypeScript frontend** — Browser-side runtime integration.

### In development

- Expanded ARM64 instruction support.
- More accurate guest memory management.
- Integration of the JIT execution path.
- Horizon OS service emulation.
- WebGPU rendering pipeline.
- Multi-threaded execution.
- Improved executable loading and runtime compatibility.

## Architecture

| Component | Technology    | Responsibility                      |
| --------- | ------------- | ----------------------------------- |
| CPU Core  | Zig           | ARM64 instruction execution         |
| HLE       | Zig           | System-call and service emulation   |
| JIT       | Zig           | Instruction-block caching prototype |
| Runtime   | WebAssembly   | Browser-side execution              |
| Frontend  | TypeScript    | Runtime orchestration               |
| UI        | Tailwind CSS  | User interface                      |
| Graphics  | WebGPU / WGSL | Planned GPU rendering               |

## Tech Stack

- **Zig 0.13.0** — CPU core, memory management, HLE and runtime components.
- **TypeScript** — Frontend and browser integration.
- **Vite** — Development server and frontend tooling.
- **Tailwind CSS v4** — Interface styling.
- **WebAssembly** — Execution environment.
- **WebGPU / WGSL** — Planned graphics backend.

## Building & Running Locally

### Requirements

- Zig 0.13.0
- Node.js 18+
- npm
- A modern browser with WebAssembly support

WebGPU and SharedArrayBuffer support are required for the corresponding features.

### Quick Start

Clone the repository:

```bash
git clone <YOUR_REPOSITORY_URL>
cd Raijin
```

Build the Zig engine:

```bash
./build.sh
```

Install frontend dependencies:

```bash
cd web
npm install
```

Start the development server:

```bash
npm run dev -- --host
```

Open the local Vite address displayed in your terminal.

## Roadmap

- [x] Initial ARM64 CPU foundation
- [x] Basic HLE implementation
- [x] IPC prototype
- [x] Instruction-block caching prototype
- [ ] Expanded ARM64 instruction coverage
- [ ] Reliable guest memory management
- [ ] JIT execution integration
- [ ] Horizon OS service improvements
- [ ] WebGPU graphics backend
- [ ] Multi-threaded runtime
- [ ] Homebrew compatibility testing

## Legal Disclaimer

Raijin is an independent experimental software project. It is not affiliated with, endorsed by, or associated with Nintendo.

The project does not distribute proprietary firmware, cryptographic keys, commercial game files, or copyrighted assets.

Users are responsible for ensuring that any files they use are legally obtained and that their use complies with applicable laws.

---

**Raijin — Exploring console emulation in the browser.**
