package com.smartbuilding.ava;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Low-latency streaming PCM 16-bit Mono 24kHz player backed by Android AudioTrack,
 * supporting instant barge-in flush and synthesized wake-word confirmation chime.
 */
public class PcmStreamPlayer {
    private static final String TAG = "PcmStreamPlayer";
    private static final int SAMPLE_RATE = 24000;

    public interface PlaybackListener {
        void onPlaybackStateChanged(boolean isPlaying);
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
    private final Object trackLock = new Object();

    private AudioTrack audioTrack;
    private volatile boolean isPlaying = false;
    private long writtenFramesTotal = 0;
    private long baseHeadFrames = 0;
    private PlaybackListener listener;
    private Thread writerThread;

    public PcmStreamPlayer(PlaybackListener listener) {
        this.listener = listener;
        startWriterThread();
    }

    private void startWriterThread() {
        writerThread = new Thread(() -> {
            while (running.get()) {
                try {
                    AudioChunk chunk = queue.poll(80, TimeUnit.MILLISECONDS);
                    if (chunk == null) {
                        checkDrainCompletion();
                        continue;
                    }
                    if (chunk.generation != generation.get()) {
                        continue;
                    }
                    writeToTrack(chunk.data, chunk.generation);
                } catch (InterruptedException ie) {
                    if (!running.get()) break;
                } catch (Exception e) {
                    Log.w(TAG, "Audio writer error: " + e.getMessage());
                }
            }
        }, "AvaPcmWriter");
        writerThread.setPriority(Thread.MAX_PRIORITY);
        writerThread.start();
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
        int bufferSize = Math.max(minBuf * 2, SAMPLE_RATE / 5 * 2); // >= 200ms buffer

        AudioAttributes attrs = new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build();

        AudioFormat format = new AudioFormat.Builder()
                .setSampleRate(SAMPLE_RATE)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build();

        audioTrack = new AudioTrack(
                attrs,
                format,
                bufferSize,
                AudioTrack.MODE_STREAM,
                AudioManager.AUDIO_SESSION_ID_GENERATE
        );
        writtenFramesTotal = 0;
        baseHeadFrames = 0;
        return audioTrack;
    }

    private void releaseTrackLocked() {
        if (audioTrack != null) {
            try {
                audioTrack.pause();
                audioTrack.flush();
                audioTrack.release();
            } catch (Exception ignored) {
            }
            audioTrack = null;
        }
        writtenFramesTotal = 0;
        baseHeadFrames = 0;
    }

    private void writeToTrack(byte[] data, long chunkGen) {
        if (data == null || data.length < 2) return;
        int usableLen = data.length & ~1; // Align to 16-bit PCM sample boundary
        if (usableLen < 2) return;

        AudioTrack track;
        synchronized (trackLock) {
            if (chunkGen != generation.get()) return;
            track = ensureTrackLocked();
            if (track.getPlayState() != AudioTrack.PLAYSTATE_PLAYING) {
                track.play();
            }
        }
        notifyPlaybackState(true);

        int offset = 0;
        while (offset < usableLen && running.get() && chunkGen == generation.get()) {
            int toWrite = usableLen - offset;
            int written;
            synchronized (trackLock) {
                if (audioTrack == null || chunkGen != generation.get()) break;
                written = audioTrack.write(data, offset, toWrite);
                if (written < 0) {
                    Log.w(TAG, "AudioTrack write error code=" + written + "; releasing track for recovery.");
                    releaseTrackLocked();
                    break;
                }
            }
            if (written == 0) {
                break;
            }
            offset += written;
            synchronized (trackLock) {
                writtenFramesTotal += (written / 2L);
            }
        }
    }

    private void checkDrainCompletion() {
        if (!isPlaying || !turnEnded.get() || !queue.isEmpty()) {
            return;
        }
        boolean drained = false;
        synchronized (trackLock) {
            if (audioTrack == null) {
                drained = true;
            } else {
                long head = audioTrack.getPlaybackHeadPosition() & 0xFFFFFFFFL;
                long playedSinceReset = head >= baseHeadFrames ? (head - baseHeadFrames) : head;
                if (playedSinceReset >= writtenFramesTotal || writtenFramesTotal == 0) {
                    drained = true;
                }
            }
        }
        if (drained) {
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
        if (pcmBytes == null || pcmBytes.length == 0) return;
        turnEnded.set(false);
        queue.offer(new AudioChunk(generation.get(), pcmBytes));
    }

    public void markTurnComplete() {
        turnEnded.set(true);
    }

    /**
     * Immediate barge-in stop and buffer flush (<5ms).
     */
    public void interruptAndFlush() {
        generation.incrementAndGet();
        turnEnded.set(true);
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

    /**
     * Plays a crisp 2-tone confirmation chime (E5 -> A5) synthesized in memory at 24kHz PCM.
     */
    public void playWakeChime() {
        interruptAndFlush();
        byte[] chime = synthesizeWakeChimePcm();
        turnEnded.set(true);
        queue.offer(new AudioChunk(generation.get(), chime));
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
    }
}
