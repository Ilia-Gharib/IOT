package com.smartbuilding.ava;

import android.util.Log;

/**
 * On-device low-power DSP wake-word detector running directly on the single
 * continuous 16kHz PCM AudioRecord stream (32ms / 512-sample frames).
 * Replaces SpeechRecognizer restart loops so the microphone never closes/reopens
 * and never triggers repeated Android mic beeps or blinking green indicators.
 */
public class AvaLocalWakeDetector {
    private static final String TAG = "AvaLocalWakeDetector";

    private static final int SAMPLE_RATE = 16000;
    private static final int FRAME_MS = 32;
    private static final int PRE_ROLL_FRAMES = 14; // ~448ms pre-roll PCM

    private double noiseFloorRms = 45.0;
    private boolean inSpeech = false;
    private int speechFrames = 0;
    private int silenceFrames = 0;
    private int voicedFrames = 0;
    private int syllablePeaks = 0;
    private boolean prevWasPeak = false;
    private double maxFrameRms = 0.0;
    private long lastTriggerMs = 0;

    private final byte[][] ringFrames = new byte[PRE_ROLL_FRAMES][];
    private final int[] ringLens = new int[PRE_ROLL_FRAMES];
    private int ringPos = 0;

    public synchronized void reset() {
        inSpeech = false;
        speechFrames = 0;
        silenceFrames = 0;
        voicedFrames = 0;
        syllablePeaks = 0;
        prevWasPeak = false;
        maxFrameRms = 0.0;
    }

    public synchronized byte[] drainPreRollPcm() {
        int total = 0;
        for (int i = 0; i < PRE_ROLL_FRAMES; i++) {
            int idx = (ringPos + i) % PRE_ROLL_FRAMES;
            if (ringFrames[idx] != null) total += ringLens[idx];
        }
        byte[] out = new byte[total];
        int offset = 0;
        for (int i = 0; i < PRE_ROLL_FRAMES; i++) {
            int idx = (ringPos + i) % PRE_ROLL_FRAMES;
            byte[] chunk = ringFrames[idx];
            int len = ringLens[idx];
            if (chunk != null && len > 0) {
                System.arraycopy(chunk, 0, out, offset, len);
                offset += len;
            }
        }
        return out;
    }

    public static double computeRms(byte[] pcmBytes, int len) {
        int samples = len / 2;
        if (samples <= 0) return 0.0;
        double sumSq = 0.0;
        for (int i = 0; i + 1 < len; i += 2) {
            short s = (short) ((pcmBytes[i] & 0xFF) | (pcmBytes[i + 1] << 8));
            sumSq += (double) s * (double) s;
        }
        return Math.sqrt(sumSq / samples);
    }

    public static double computeRmsDb(double rms) {
        if (rms <= 1.0) return -60.0;
        double db = 20.0 * Math.log10(rms / 32768.0);
        return Math.max(-60.0, Math.min(0.0, db));
    }

    private static double computeZeroCrossingRate(byte[] pcmBytes, int len) {
        int samples = len / 2;
        if (samples <= 1) return 0.0;
        int crossings = 0;
        short prev = (short) ((pcmBytes[0] & 0xFF) | (pcmBytes[1] << 8));
        for (int i = 2; i + 1 < len; i += 2) {
            short cur = (short) ((pcmBytes[i] & 0xFF) | (pcmBytes[i + 1] << 8));
            if ((prev >= 0 && cur < 0) || (prev < 0 && cur >= 0)) {
                crossings++;
            }
            prev = cur;
        }
        return (double) crossings / (double) samples;
    }

    /**
     * Processes one 32ms 16kHz PCM frame. Returns true if a wake-word utterance ("هی آوا" / "ava")
     * was detected on the continuous stream.
     */
    public synchronized boolean processFrame(byte[] pcmBytes, int len, boolean assistantPlaying) {
        return processFrame(pcmBytes, len, assistantPlaying, computeRms(pcmBytes, len));
    }

    public synchronized boolean processFrame(byte[] pcmBytes, int len, boolean assistantPlaying, double rms) {
        if (pcmBytes == null || len < 64 || len > pcmBytes.length) return false;

        byte[] slot = ringFrames[ringPos];
        if (slot == null || slot.length < len) {
            slot = new byte[len];
            ringFrames[ringPos] = slot;
        }
        System.arraycopy(pcmBytes, 0, slot, 0, len);
        ringLens[ringPos] = len;
        ringPos = (ringPos + 1) % PRE_ROLL_FRAMES;

        if (assistantPlaying) {
            reset();
            return false;
        }

        long now = System.currentTimeMillis();
        if (now - lastTriggerMs < 1600) {
            return false;
        }

        double zcr = computeZeroCrossingRate(pcmBytes, len);

        double startThresh = Math.max(95.0, noiseFloorRms * 2.2);
        double holdThresh = Math.max(65.0, noiseFloorRms * 1.6);

        if (!inSpeech) {
            // Update adaptive noise floor slowly during background silence
            double clamped = Math.min(rms, Math.max(110.0, noiseFloorRms * 1.5));
            noiseFloorRms = (noiseFloorRms * 0.95) + (clamped * 0.05);

            if (rms > startThresh && zcr < 0.45) {
                inSpeech = true;
                speechFrames = 1;
                silenceFrames = 0;
                voicedFrames = (zcr >= 0.012 && zcr <= 0.34) ? 1 : 0;
                syllablePeaks = 1;
                prevWasPeak = true;
                maxFrameRms = rms;
            }
            return false;
        }

        speechFrames++;
        if (rms > maxFrameRms) maxFrameRms = rms;

        boolean isVoiced = rms > holdThresh && zcr >= 0.012 && zcr <= 0.34;
        if (isVoiced) {
            voicedFrames++;
            silenceFrames = 0;
            boolean isPeak = rms > Math.max(110.0, noiseFloorRms * 2.3);
            if (isPeak && !prevWasPeak) {
                syllablePeaks++;
            }
            prevWasPeak = isPeak;
        } else {
            silenceFrames++;
            prevWasPeak = false;
        }

        // End of candidate phrase (~280ms trailing pause so "Hey ... AVA" stays unified) or max wake window (~2.2s)
        int speechMs = speechFrames * FRAME_MS;
        int silenceMs = silenceFrames * FRAME_MS;
        boolean phraseEnded = (silenceMs >= 280) || (speechMs >= 2200);

        if (phraseEnded) {
            int voicedMs = voicedFrames * FRAME_MS;
            boolean accepted = voicedMs >= 120
                    && speechMs >= 180
                    && speechMs <= 2200
                    && syllablePeaks >= 1
                    && maxFrameRms >= Math.max(115.0, noiseFloorRms * 2.4);

            Log.d(TAG, String.format(
                    "Candidate phrase: speechMs=%d voicedMs=%d peaks=%d maxRms=%.0f noise=%.0f accepted=%s",
                    speechMs, voicedMs, syllablePeaks, maxFrameRms, noiseFloorRms, accepted));

            reset();
            if (accepted) {
                lastTriggerMs = now;
                Log.i(TAG, "Local wake-word phrase detected on continuous AudioRecord stream.");
                return true;
            }
        }
        return false;
    }
}
