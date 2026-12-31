/**
 * AudioWorkletProcessor for continuous 24kHz Int16 PCM playback with a 110ms jitter ring buffer.
 */
class PcmPlaybackProcessor extends AudioWorkletProcessor {
  constructor(options) {
    super();
    const opts = (options && options.processorOptions) || {};
    this.inputSampleRate = opts.inputSampleRate || 24000;
    const jitterMs = Math.max(80, Math.min(150, opts.jitterBufferMs || 110));

    // Ring buffer stores resampled Float32 audio at AudioContext.sampleRate (12 seconds max)
    this.capacity = Math.max(48000, Math.round(sampleRate * 12));
    this.ring = new Float32Array(this.capacity);
    this.readIdx = 0;
    this.writeIdx = 0;
    this.available = 0;

    this.jitterSamples = Math.round((sampleRate * jitterMs) / 1000);
    this.playing = false;
    this.turnEnded = true;
    this.underruns = 0;

    this.step = this.inputSampleRate / sampleRate;
    this.srcFrac = 0;
    this.prevInSample = 0;
    this.hasPrevIn = false;

    this.port.onmessage = (ev) => {
      const msg = ev.data;
      if (!msg) return;

      if (msg.type === 'pcm' && msg.buffer) {
        this.turnEnded = false;
        this._enqueueInt16(new Int16Array(msg.buffer));
      } else if (msg.type === 'turnComplete') {
        this.turnEnded = true;
        if (!this.playing && this.available > 0) {
          this.playing = true;
          this._postState();
        } else if (this.available === 0 && this.playing) {
          this.playing = false;
          this._postState();
        }
      } else if (msg.type === 'flush') {
        this.readIdx = 0;
        this.writeIdx = 0;
        this.available = 0;
        this.playing = false;
        this.turnEnded = true;
        this.srcFrac = 0;
        this.prevInSample = 0;
        this.hasPrevIn = false;
        this._postState();
      }
    };
  }

  _postState(extra = null) {
    const bufferedMs = Math.round((this.available / sampleRate) * 1000);
    this.port.postMessage({
      type: 'state',
      playing: this.playing,
      bufferedMs,
      underruns: this.underruns,
      ...(extra || {}),
    });
  }

  _writeSample(val) {
    if (this.available >= this.capacity) {
      // Overwrite oldest sample if ring overflows
      this.readIdx = (this.readIdx + 1) % this.capacity;
      this.available--;
    }
    this.ring[this.writeIdx] = val;
    this.writeIdx = (this.writeIdx + 1) % this.capacity;
    this.available++;
  }

  _enqueueInt16(int16) {
    if (!int16 || int16.length === 0) return;

    if (sampleRate === this.inputSampleRate) {
      for (let i = 0; i < int16.length; i++) {
        this._writeSample(int16[i] / 32768.0);
      }
    } else {
      let pos = this.srcFrac;
      while (pos < int16.length) {
        const idx = Math.floor(pos);
        const frac = pos - idx;
        const s0 = int16[idx] / 32768.0;
        const s1 = idx + 1 < int16.length ? int16[idx + 1] / 32768.0 : s0;
        this._writeSample(s0 + (s1 - s0) * frac);
        pos += this.step;
      }

      this.srcFrac = pos - int16.length;
    }

    if (!this.playing && (this.available >= this.jitterSamples || this.turnEnded)) {
      this.playing = true;
      this._postState();
    }
  }

  process(inputs, outputs) {
    const output = outputs[0];
    if (!output || !output[0]) return true;
    const out = output[0];

    if (!this.playing) {
      out.fill(0);
      return true;
    }

    if (this.available >= out.length) {
      for (let i = 0; i < out.length; i++) {
        out[i] = this.ring[this.readIdx];
        this.readIdx = (this.readIdx + 1) % this.capacity;
      }
      this.available -= out.length;

      if (this.available === 0 && this.turnEnded) {
        this.playing = false;
        this._postState();
      }
      return true;
    }

    // Partial or empty buffer while playing
    let i = 0;
    while (i < out.length && this.available > 0) {
      out[i++] = this.ring[this.readIdx];
      this.readIdx = (this.readIdx + 1) % this.capacity;
      this.available--;
    }
    while (i < out.length) {
      out[i++] = 0;
    }

    if (this.turnEnded) {
      this.playing = false;
      this._postState();
    } else {
      // Underrun mid-turn: pause and re-buffer jitter window to prevent stuttering
      this.underruns++;
      this.playing = false;
      this._postState({ underrunEvent: true });
    }
    return true;
  }
}

registerProcessor('pcm-playback-processor', PcmPlaybackProcessor);
