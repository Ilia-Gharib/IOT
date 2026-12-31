/**
 * AudioWorkletProcessor for low-latency 16kHz Int16 PCM microphone capture (32ms / 512-sample chunks).
 */
class PcmCaptureProcessor extends AudioWorkletProcessor {
  constructor(options) {
    super();
    const opts = (options && options.processorOptions) || {};
    this.targetSampleRate = opts.targetSampleRate || 16000;
    this.chunkSamples = opts.chunkSamples || 512; // 32ms @ 16kHz (within 20-40ms target)
    this.active = true;

    this.outBuffer = new Int16Array(this.chunkSamples);
    this.outOffset = 0;
    this.sumSquares = 0;

    this.phase = 0;
    this.prevSample = 0;
    this.hasPrev = false;

    this.port.onmessage = (ev) => {
      const msg = ev.data;
      if (msg && msg.type === 'setActive') {
        this.active = Boolean(msg.active);
        if (!this.active) {
          this.outOffset = 0;
          this.sumSquares = 0;
          this.phase = 0;
          this.hasPrev = false;
        }
      }
    };
  }

  _emitChunk() {
    const meanSq = this.sumSquares / this.chunkSamples;
    const rms = Math.sqrt(meanSq) / 32768.0;
    const rmsDb = rms <= 1e-6 ? -90.0 : 20.0 * Math.log10(rms);

    const copy = this.outBuffer.slice(0);
    this.port.postMessage(
      { type: 'pcm', pcm: copy.buffer, rmsDb },
      [copy.buffer]
    );
    this.outOffset = 0;
    this.sumSquares = 0;
  }

  _pushSample(floatSample) {
    const clamped = Math.max(-1, Math.min(1, floatSample));
    const s = clamped < 0 ? Math.round(clamped * 0x8000) : Math.round(clamped * 0x7fff);
    this.outBuffer[this.outOffset++] = s;
    this.sumSquares += s * s;
    if (this.outOffset >= this.chunkSamples) {
      this._emitChunk();
    }
  }

  process(inputs) {
    if (!this.active) return true;
    const input = inputs[0];
    if (!input || !input[0] || input[0].length === 0) return true;
    const channel = input[0];

    if (sampleRate === this.targetSampleRate) {
      for (let i = 0; i < channel.length; i++) {
        this._pushSample(channel[i]);
      }
      return true;
    }

    const ratio = sampleRate / this.targetSampleRate;
    while (this.phase < channel.length) {
      const idx = Math.floor(this.phase);
      const frac = this.phase - idx;
      const s0 = channel[idx];
      const s1 = idx + 1 < channel.length ? channel[idx + 1] : s0;
      this._pushSample(s0 + (s1 - s0) * frac);
      this.phase += ratio;
    }

    this.phase -= channel.length;
    return true;
  }
}

registerProcessor('pcm-capture-processor', PcmCaptureProcessor);
