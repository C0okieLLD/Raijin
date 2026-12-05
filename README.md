# Raijin

**Raijin** is an experimental, browser-based **Bring-Your-Own-File (BYOF)** emulation and game runtime platform built with **Zig**, **WebAssembly (Wasm)**, and **TypeScript**.

> ⚠️ **Educational Purposes Only:** Raijin does not host, distribute, or provide any copyrighted game files, ROMs, or system keys. Users must supply their own legally dumped files locally in their browser.

## Tech Stack
* **Core Engine / Runtime:** [Zig](https://ziglang.org) compiled directly to WebAssembly (`wasm32-freestanding`)
* **Web Frontend & Loader:** [TypeScript](https://typescriptlang.org) & [Vite](https://vitejs.dev)
* **Architecture:** 100% client-side execution — your files never leave your device.

## 🚀 Features (Planned & In Progress)
- [x] Zero-dependency Zig to WebAssembly build pipeline
- [ ] Local BYOF (Bring Your Own File) drag-and-drop loader
- [ ] Custom asset & header parser in Zig
- [ ] HTML5 Canvas 2D/WebGL framebuffer rendering
- [ ] Save state management via browser storage (`IndexedDB`)

## 🛠️ Getting Started
*(Setup instructions will be added once the initial Zig + TypeScript workspace is initialized.)*
