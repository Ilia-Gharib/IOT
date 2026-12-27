package com.smartbuilding.ava;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Low-latency streaming PCM 16-bit Mono 24kHz player backed by Android AudioTrack,
 * featuring a 110ms jitter buffer, underrun telemetry, instant barge-in flush,
 * and synthesized wake-word confirmation chime.
 */
public class PcmStreamPlayer {
    private static final String TAG = "PcmStreamPlayer";
    private static final int SAMPLE_RATE = 24000;
    private static final int BYTES_PER_MS = (SAMPLE_RATE * 2) / 1000; // 48 bytes/ms
    private static final int JITTER_BUFFER_BYTES = BYTES_PER_MS * 110; // ~110ms jitter buffer (80-150ms range)
    private static final int MAX_QUEUED_CHUNKS = 512;

    public interface PlaybackListener {
        void onPlaybackStateChanged(boolean isPlaying);
        void onPlaybackUnderrun(int totalUnderruns);
    }

    private static final class AudioChunk {
        final long generation;
        final byte[] data;

        AudioChunk(long generation, byte[] data) {
            this.generation = generation;
            this.data = data;
        }
    }

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final LinkedBlockingQueue<AudioChunk> queue = new LinkedBlockingQueue<>();
    private final AtomicLong generation = new AtomicLong(0);
    private final AtomicBoolean running = new AtomicBoolean(true);
    private final AtomicBoolean turnEnded = new AtomicBoolean(true);
    private final AtomicBoolean buffering = new AtomicBoolean(true);
    private final AtomicInteger queuedBytes = new AtomicInteger(0);
    private final AtomicInteger underrunCount = new AtomicInteger(0);
    private final Object trackLock = new Object();

    private AudioTrack audioTrack;
    private volatile boolean isPlaying = false;
    private long writtenFramesTotal = 0;
    private long baseHeadFrames = 0;
    private int lastHwUnderruns = 0;
    private PlaybackListener listener;
    private Thread writerThread;

    public PcmStreamPlayer(PlaybackListener listener) {
        this.listener = listener;
        startWriterThread();
    }

    private void startWriterThread() {
        writerThread = new Thread(() -> {
            final List<AudioChunk> jitterBatch = new ArrayList<>();
            while (running.get()) {
                try {
                    AudioChunk first = !isPlaying
                            ? queue.take()
                            : queue.poll(60, TimeUnit.MILLISECONDS);
                    if (first == null) {
                        checkDrainCompletion();
                        continue;
                    }
                    queuedBytes.addAndGet(-first.data.length);
                    if (first.generation != generation.get()) {
                        continue;
                    }

                    // Jitter pre-buffer: wait up to ~110ms of buffered PCM at turn start (or until turnEnded)
                    if (buffering.get() && !turnEnded.get() && queuedBytes.get() + first.data.length < JITTER_BUFFER_BYTES) {
                        jitterBatch.clear();
                        jitterBatch.add(first);
                        int batchBytes = first.data.length;
                        long waitDeadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(125);
                        while (running.get()
                                && first.generation == generation.get()
                                && !turnEnded.get()
                                && batchBytes < JITTER_BUFFER_BYTES) {
                            long remMs = TimeUnit.NANOSECONDS.toMillis(waitDeadline - System.nanoTime());
                            if (remMs <= 0) break;
                            AudioChunk extra = queue.poll(Math.min(remMs, 25), TimeUnit.MILLISECONDS);
                            if (extra == null) continue;
                            queuedBytes.addAndGet(-extra.data.length);
                            if (extra.generation != generation.get()) continue;
                            jitterBatch.add(extra);
                            batchBytes += extra.data.length;
                        }
                        if (first.generation != generation.get()) {
                            jitterBatch.clear();
                            continue;
                        }
                        buffering.set(false);
                        for (AudioChunk c : jitterBatch) {
                            if (c.generation == generation.get()) {
                                writeToTrack(c.data, c.generation);
                            }
                        }
                        jitterBatch.clear();
                    } else {
                        buffering.set(false);
                        writeToTrack(first.data, first.generation);
                    }

                    // Detect mid-turn buffer starvation (underrun)
                    if (isPlaying && !turnEnded.get() && queue.isEmpty()) {
                        // Track hardware underruns when available
                        checkHardwareUnderrun();
                    }
                } catch (InterruptedException ie) {
                    if (!running.get()) break;
                } catch (Throwable e) {
                    Log.w(TAG, "Audio writer error: " + e.getMessage());
                }
            }
        }, "AvaPcmWriter");
        writerThread.setPriority(Thread.MAX_PRIORITY);
        writerThread.start();
    }

    private void checkHardwareUnderrun() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return;
        int hwTotal = -1;
        synchronized (trackLock) {
            if (audioTrack != null && audioTrack.getState() == AudioTrack.STATE_INITIALIZED) {
                hwTotal = audioTrack.getUnderrunCount();
            }
        }
        if (hwTotal > lastHwUnderruns) {
            int delta = hwTotal - lastHwUnderruns;
            lastHwUnderruns = hwTotal;
            int total = underrunCount.addAndGet(delta);
            Log.w(TAG, "AudioTrack underrun detected: +" + delta + " (total=" + total + ")");
            PlaybackListener l = this.listener;
            if (l != null) {
                mainHandler.post(() -> l.onPlaybackUnderrun(total));
            }
        }
    }

    private AudioTrack ensureTrackLocked() {
        if (audioTrack != null && audioTrack.getState() == AudioTrack.STATE_INITIALIZED) {
            return audioTrack;
        }
        releaseTrackLocked();

        int minBuf = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
        );
        if (minBuf <= 0) {
            minBuf = SAMPLE_RATE / 4;
        }
        // >= 250ms ring buffer on AudioTrack to absorb Wi-Fi/proxy jitter cleanly
        int bufferSize = Math.max(minBuf * 2, (SAMPLE_RATE / 4) * 2);

        try {
            AudioAttributes attrs = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build();

            AudioFormat format = new AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build();

            AudioTrack candidate = new AudioTrack(
                    attrs,
                    format,
                    bufferSize,
                    AudioTrack.MODE_STREAM,
                    AudioManager.AUDIO_SESSION_ID_GENERATE
            );
            if (candidate.getState() != AudioTrack.STATE_INITIALIZED) {
                try { candidate.release(); } catch (Throwable ignored) {}
                return null;
            }
            audioTrack = candidate;
            writtenFramesTotal = 0;
            baseHeadFrames = 0;
            lastHwUnderruns = 0;
            return audioTrack;
        } catch (Throwable t) {
            Log.w(TAG, "Failed to initialize AudioTrack: " + t.getMessage());
            audioTrack = null;
            return null;
        }
    }

    private void releaseTrackLocked() {
        if (audioTrack != null) {
            try {
                if (audioTrack.getState() == AudioTrack.STATE_INITIALIZED) {
                    audioTrack.pause();
                    audioTrack.flush();
                }
            } catch (Throwable ignored) {
            }
            try {
                audioTrack.release();
            } catch (Throwable ignored) {
            }
            audioTrack = null;
        }
        writtenFramesTotal = 0;
        baseHeadFrames = 0;
        lastHwUnderruns = 0;
    }

    private void writeToTrack(byte[] data, long chunkGen) {
        if (data == null || data.length < 2 || !running.get()) return;
        int usableLen = data.length & ~1; // Align to 16-bit PCM sample boundary
        if (usableLen < 2) return;

        synchronized (trackLock) {
            if (chunkGen != generation.get() || !running.get()) return;
            AudioTrack track = ensureTrackLocked();
            if (track == null || track.getState() != AudioTrack.STATE_INITIALIZED) {
                return;
            }
            try {
                if (track.getPlayState() != AudioTrack.PLAYSTATE_PLAYING) {
                    track.play();
                }
            } catch (Throwable t) {
                Log.w(TAG, "AudioTrack.play failed: " + t.getMessage());
                releaseTrackLocked();
                return;
            }
        }
        notifyPlaybackState(true);

        int offset = 0;
        while (offset < usableLen && running.get() && chunkGen == generation.get()) {
            int toWrite = Math.min(usableLen - offset, 1920); // Write in <=40ms slices so barge-in flush never waits
            int written;
            synchronized (trackLock) {
                if (!running.get() || chunkGen != generation.get() || audioTrack == null
                        || audioTrack.getState() != AudioTrack.STATE_INITIALIZED) {
                    break;
                }
                try {
                    written = audioTrack.write(data, offset, toWrite);
                } catch (Throwable t) {
                    Log.w(TAG, "AudioTrack.write exception: " + t.getMessage());
                    releaseTrackLocked();
                    break;
                }
                if (written > 0) {
                    writtenFramesTotal += (written / 2L);
                }
            }
            if (written < 0) {
                Log.w(TAG, "AudioTrack write error code=" + written + "; releasing track for recovery.");
                synchronized (trackLock) {
                    releaseTrackLocked();
                }
                break;
            }
            if (written == 0) {
                break;
            }
            offset += written;
        }
    }

    private void checkDrainCompletion() {
        if (!isPlaying || !turnEnded.get() || !queue.isEmpty()) {
            return;
        }
        checkHardwareUnderrun();
        boolean drained = false;
        synchronized (trackLock) {
            if (audioTrack == null || audioTrack.getState() != AudioTrack.STATE_INITIALIZED) {
                drained = true;
            } else {
                try {
                    long head = audioTrack.getPlaybackHeadPosition() & 0xFFFFFFFFL;
                    long playedSinceReset = head >= baseHeadFrames ? (head - baseHeadFrames) : head;
                    if (playedSinceReset >= writtenFramesTotal || writtenFramesTotal == 0) {
                        drained = true;
                    }
                } catch (Throwable t) {
                    drained = true;
                }
            }
        }
        if (drained) {
            buffering.set(true);
            notifyPlaybackState(false);
        }
    }

    private void notifyPlaybackState(boolean playing) {
        if (this.isPlaying == playing) return;
        this.isPlaying = playing;
        PlaybackListener l = this.listener;
        if (l != null) {
            mainHandler.post(() -> l.onPlaybackStateChanged(playing));
        }
    }

    public void enqueuePcmChunk(byte[] pcmBytes) {
        if (pcmBytes == null || pcmBytes.length == 0 || !running.get()) return;
        turnEnded.set(false);
        while (queue.size() >= MAX_QUEUED_CHUNKS) {
            AudioChunk dropped = queue.poll();
            if (dropped == null) break;
            queuedBytes.addAndGet(-dropped.data.length);
        }
        queuedBytes.addAndGet(pcmBytes.length);
        queue.offer(new AudioChunk(generation.get(), pcmBytes));
    }

    public void markTurnComplete() {
        turnEnded.set(true);
    }

    public boolean isPlaying() {
        return isPlaying;
    }

    /**
     * Immediate barge-in stop and buffer flush (<5ms).
     */
    public void interruptAndFlush() {
        generation.incrementAndGet();
        turnEnded.set(true);
        buffering.set(true);
        queuedBytes.set(0);
        queue.clear();
        synchronized (trackLock) {
            if (audioTrack != null) {
                try {
                    audioTrack.pause();
                    audioTrack.flush();
                    writtenFramesTotal = 0;
                    baseHeadFrames = audioTrack.getPlaybackHeadPosition() & 0xFFFFFFFFL;
                } catch (Exception e) {
                    Log.w(TAG, "Flush error: " + e.getMessage());
                    releaseTrackLocked();
                }
            }
        }
        notifyPlaybackState(false);
    }

    private static final byte[] WAKE_CHIME_PCM = synthesizeWakeChimePcm();

    /**
     * Plays a crisp 2-tone confirmation chime (E5 -> A5) synthesized in memory at 24kHz PCM.
     */
    public void playWakeChime() {
        interruptAndFlush();
        turnEnded.set(true);
        buffering.set(false);
        queuedBytes.addAndGet(WAKE_CHIME_PCM.length);
        queue.offer(new AudioChunk(generation.get(), WAKE_CHIME_PCM));
    }

    private static byte[] synthesizeWakeChimePcm() {
        int note1Samples = (int) (SAMPLE_RATE * 0.085); // 85ms
        int gapSamples = (int) (SAMPLE_RATE * 0.025);   // 25ms
        int note2Samples = (int) (SAMPLE_RATE * 0.130); // 130ms
        int totalSamples = note1Samples + gapSamples + note2Samples;
        byte[] pcm = new byte[totalSamples * 2];

        writeTone(pcm, 0, note1Samples, 659.25, 0.24);
        writeTone(pcm, note1Samples + gapSamples, note2Samples, 880.00, 0.28);
        return pcm;
    }

    private static void writeTone(byte[] pcm, int startSample, int count, double freqHz, double amplitude) {
        int fadeSamples = Math.min(count / 4, (int) (SAMPLE_RATE * 0.015));
        for (int i = 0; i < count; i++) {
            double env = 1.0;
            if (i < fadeSamples) {
                env = 0.5 * (1.0 - Math.cos(Math.PI * i / fadeSamples));
            } else if (i > count - fadeSamples) {
                int rem = count - 1 - i;
                env = 0.5 * (1.0 - Math.cos(Math.PI * rem / fadeSamples));
            }
            double val = Math.sin(2.0 * Math.PI * freqHz * i / SAMPLE_RATE) * amplitude * env;
            short sample = (short) Math.max(-32767, Math.min(32767, Math.round(val * 32767.0)));
            int byteIdx = (startSample + i) * 2;
            pcm[byteIdx] = (byte) (sample & 0xFF);
            pcm[byteIdx + 1] = (byte) ((sample >> 8) & 0xFF);
        }
    }

    public void dispose() {
        running.set(false);
        this.listener = null;
        interruptAndFlush();
        if (writerThread != null) {
            writerThread.interrupt();
            try {
                writerThread.join(250);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
        }
        synchronized (trackLock) {
            releaseTrackLocked();
        }
        mainHandler.removeCallbacksAndMessages(null);
    }
}
