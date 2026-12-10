/// <reference lib="webworker" />

let sab: SharedArrayBuffer | null = null;
let ctrl: Int32Array | null = null;

self.onmessage = (e: MessageEvent) => {
  const { type, buffer } = e.data || {};
  if (type === 'INIT_SAB' && buffer instanceof SharedArrayBuffer) {
    sab = buffer;
    ctrl = new Int32Array(sab, 0, 16);
    Atomics.store(ctrl, 0, 1); // Worker Ready flag
    self.postMessage({ type: 'WORKER_READY', cores: navigator.hardwareConcurrency || 2 });
  } else if (type === 'PULSE' && ctrl) {
    Atomics.add(ctrl, 1, 1);
    Atomics.notify(ctrl, 1);
  }
};
