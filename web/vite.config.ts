import { defineConfig } from 'vite';

// Activeert Cross-Origin Isolation zodat SharedArrayBuffer werkt voor multi-threading
export default defineConfig({
  server: {
    headers: {
      'Cross-Origin-Opener-Policy': 'same-origin',
      'Cross-Origin-Embedder-Policy': 'require-corp',
    },
  },
});
