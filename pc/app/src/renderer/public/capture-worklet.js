// Microphone capture on the audio thread: the context runs at 16 kHz (Chromium resamples the device),
// and this processor hands 100 ms blocks (1600 samples, mono Float32) to the page.
class KyoraCapture extends AudioWorkletProcessor {
  constructor() {
    super();
    this.block = new Float32Array(1600);
    this.filled = 0;
  }

  process(inputs, outputs) {
    const channel = inputs[0] && inputs[0][0];
    if (channel) {
      let i = 0;
      while (i < channel.length) {
        const n = Math.min(channel.length - i, this.block.length - this.filled);
        this.block.set(channel.subarray(i, i + n), this.filled);
        this.filled += n;
        i += n;
        if (this.filled === this.block.length) {
          this.port.postMessage(this.block, [this.block.buffer]);
          this.block = new Float32Array(1600);
          this.filled = 0;
        }
      }
    }
    // Silence out (the node is connected through a muted gain so the graph keeps pulling it).
    const out = outputs[0] && outputs[0][0];
    if (out) out.fill(0);
    return true;
  }
}

registerProcessor('kyora-capture', KyoraCapture);
