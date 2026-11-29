package com.smartbuilding.ava;

import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private static final String METHOD_CHANNEL = "com.smartbuilding.ava/audio";
    private static final String EVENT_CHANNEL = "com.smartbuilding.ava/audio_events";

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private EventChannel.EventSink eventSink;
    private PcmStreamPlayer pcmPlayer;
    private AvaWakeWordManager wakeWordManager;

    private void emitEvent(Map<String, Object> payload) {
        mainHandler.post(() -> {
            if (eventSink != null) {
                eventSink.success(payload);
            }
        });
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);

        pcmPlayer = new PcmStreamPlayer(isPlaying -> {
            Map<String, Object> ev = new HashMap<>();
            ev.put("event", "playback_state");
            ev.put("playing", isPlaying);
            emitEvent(ev);
        });

        wakeWordManager = new AvaWakeWordManager(this, new AvaWakeWordManager.WakeWordListener() {
            @Override
            public void onWakeWordDetected(String keyword) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "wake_word_detected");
                ev.put("keyword", keyword);
                emitEvent(ev);
            }

            @Override
            public void onListeningStateChanged(boolean listening) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "wake_word_state");
                ev.put("listening", listening);
                emitEvent(ev);
            }

            @Override
            public void onWakeWordError(int errorCode, String message) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "wake_word_error");
                ev.put("code", errorCode);
                ev.put("message", message);
                emitEvent(ev);
            }
        });

        new EventChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), EVENT_CHANNEL)
                .setStreamHandler(new EventChannel.StreamHandler() {
                    @Override
                    public void onListen(Object arguments, EventChannel.EventSink events) {
                        eventSink = events;
                    }

                    @Override
                    public void onCancel(Object arguments) {
                        eventSink = null;
                    }
                });

        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), METHOD_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    switch (call.method) {
                        case "playPcmChunk": {
                            byte[] bytes = call.argument("bytes");
                            if (pcmPlayer != null && bytes != null) {
                                pcmPlayer.enqueuePcmChunk(bytes);
                            }
                            result.success(null);
                            break;
                        }
                        case "markTurnComplete": {
                            if (pcmPlayer != null) {
                                pcmPlayer.markTurnComplete();
                            }
                            result.success(null);
                            break;
                        }
                        case "interruptAndFlush": {
                            if (pcmPlayer != null) {
                                pcmPlayer.interruptAndFlush();
                            }
                            result.success(null);
                            break;
                        }
                        case "playWakeChime": {
                            if (pcmPlayer != null) {
                                pcmPlayer.playWakeChime();
                            }
                            result.success(null);
                            break;
                        }
                        case "startWakeWord": {
                            if (wakeWordManager != null) {
                                wakeWordManager.start();
                            }
                            result.success(null);
                            break;
                        }
                        case "stopWakeWord": {
                            if (wakeWordManager != null) {
                                wakeWordManager.stop();
                            }
                            result.success(null);
                            break;
                        }
                        case "isWakeWordAvailable": {
                            boolean avail = wakeWordManager != null && wakeWordManager.isRecognitionAvailable();
                            result.success(avail);
                            break;
                        }
                        default:
                            result.notImplemented();
                            break;
                    }
                });
    }

    @Override
    protected void onDestroy() {
        if (wakeWordManager != null) {
            wakeWordManager.dispose();
            wakeWordManager = null;
        }
        if (pcmPlayer != null) {
            pcmPlayer.dispose();
            pcmPlayer = null;
        }
        super.onDestroy();
    }
}
