class RaijinAudioProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.queue = [];
    this.port.onmessage = (e) => {
      if (e.data && e.data.samples) this.queue.push(e.data.samples);
    };
  }
  process(inputs, outputs) {
    const out = outputs[0];
    if (!out || !out[0]) return true;
    const ch0 = out[0];
    const ch1 = out[1] || ch0;
    if (this.queue.length > 0) {
      const buf = this.queue.shift();
      for (let i = 0; i < ch0.length; i++) {
        ch0[i] = buf[i * 2] || 0;
        ch1[i] = buf[i * 2 + 1] || 0;
      }
    } else {
      ch0.fill(0);
      ch1.fill(0);
    }
    return true;
  }
}
registerProcessor('raijin-audio', RaijinAudioProcessor);
