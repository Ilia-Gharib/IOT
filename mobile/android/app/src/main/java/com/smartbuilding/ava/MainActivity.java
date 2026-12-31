package com.smartbuilding.ava;

import android.Manifest;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;

import androidx.annotation.NonNull;
import androidx.core.content.ContextCompat;

import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.android.FlutterFragmentActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterFragmentActivity {
    private static final String METHOD_CHANNEL = "com.smartbuilding.ava/audio";
    private static final String EVENT_CHANNEL = "com.smartbuilding.ava/audio_events";
    private static final String NETWORK_CHANNEL = "com.smartbuilding.ava/network";

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private volatile EventChannel.EventSink eventSink;
    private volatile boolean flutterAttached = false;
    private PcmStreamPlayer pcmPlayer;
    private WifiNetworkHelper wifiNetworkHelper;

    private boolean hasRecordAudioPermission() {
        return ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                == PackageManager.PERMISSION_GRANTED;
    }

    private void startVoiceServiceAction(String action, Boolean extraBoolKey, String extraName) {
        boolean needsMic = AvaVoiceForegroundService.ACTION_START_WAKE.equals(action)
                || AvaVoiceForegroundService.ACTION_START_STREAM.equals(action);
        if (needsMic && !hasRecordAudioPermission()) {
            return;
        }
        Intent intent = new Intent(this, AvaVoiceForegroundService.class);
        intent.setAction(action);
        if (extraName != null && extraBoolKey != null) {
            intent.putExtra(extraName, extraBoolKey);
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ContextCompat.startForegroundService(this, intent);
            } else {
                startService(intent);
            }
        } catch (Throwable t) {
            android.util.Log.w("MainActivity", "startVoiceServiceAction failed: " + t.getMessage());
        }
    }

    private void sendVoiceServiceCommandIfRunning(String action, Boolean extraBoolKey, String extraName) {
        if (!AvaVoiceForegroundService.isRunning()
                && AvaVoiceForegroundService.ACTION_STOP_WAKE.equals(action)) {
            return;
        }
        startVoiceServiceAction(action, extraBoolKey, extraName);
    }

    private void emitEvent(Map<String, Object> payload) {
        if (!flutterAttached) {
            return;
        }
        mainHandler.post(() -> {
            if (!flutterAttached || isFinishing() || isDestroyed()) {
                return;
            }
            EventChannel.EventSink sink = this.eventSink;
            if (sink != null) {
                try {
                    sink.success(payload);
                } catch (Throwable ignored) {
                }
            }
        });
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        flutterAttached = true;

        flutterEngine
                .getPlatformViewsController()
                .getRegistry()
                .registerViewFactory(
                        AvaAdminWebViewFactory.VIEW_TYPE,
                        new AvaAdminWebViewFactory(flutterEngine.getDartExecutor().getBinaryMessenger())
                );

        pcmPlayer = new PcmStreamPlayer(new PcmStreamPlayer.PlaybackListener() {
            @Override
            public void onPlaybackStateChanged(boolean isPlaying) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "playback_state");
                ev.put("playing", isPlaying);
                emitEvent(ev);
            }

            @Override
            public void onPlaybackUnderrun(int totalUnderruns) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "playback_underrun");
                ev.put("underruns", totalUnderruns);
                emitEvent(ev);
            }
        });

        AvaVoiceForegroundService.setUiForeground(true);
        AvaVoiceForegroundService.setUiListener(new AvaVoiceForegroundService.ServiceListener() {
            @Override
            public void onWakeStateChanged(String state, boolean running) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "wake_word_state");
                ev.put("listening", running);
                ev.put("state", state);
                emitEvent(ev);
            }

            @Override
            public void onWakeWordDetected() {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "wake_word_detected");
                ev.put("keyword", "هی آوا");
                emitEvent(ev);
            }

            @Override
            public void onPcmFrame(byte[] pcmBytes, double rmsDb) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "pcm_frame");
                ev.put("bytes", pcmBytes);
                ev.put("rms_db", rmsDb);
                emitEvent(ev);
            }

            @Override
            public void onShowTextChanged(boolean showText) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "show_text_changed");
                ev.put("show_text", showText);
                emitEvent(ev);
            }

            @Override
            public void onPlaybackStateChanged(boolean playing) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "playback_state");
                ev.put("playing", playing);
                emitEvent(ev);
            }

            @Override
            public void onServiceError(String message) {
                Map<String, Object> ev = new HashMap<>();
                ev.put("event", "wake_word_error");
                ev.put("code", -1);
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
                    try {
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
                            startVoiceServiceAction(AvaVoiceForegroundService.ACTION_START_WAKE, null, null);
                            result.success(null);
                            break;
                        }
                        case "stopWakeWord": {
                            sendVoiceServiceCommandIfRunning(AvaVoiceForegroundService.ACTION_STOP_WAKE, null, null);
                            result.success(null);
                            break;
                        }
                        case "startActiveStream": {
                            startVoiceServiceAction(AvaVoiceForegroundService.ACTION_START_STREAM, null, null);
                            result.success(null);
                            break;
                        }
                        case "stopActiveStream": {
                            if (AvaVoiceForegroundService.isRunning()) {
                                startVoiceServiceAction(AvaVoiceForegroundService.ACTION_STOP_STREAM, null, null);
                            }
                            result.success(null);
                            break;
                        }
                        case "isWakeWordAvailable": {
                            result.success(true);
                            break;
                        }
                        case "hasOverlayPermission": {
                            boolean allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.M
                                    || Settings.canDrawOverlays(this);
                            result.success(allowed);
                            break;
                        }
                        case "requestOverlayPermission": {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                                    && !Settings.canDrawOverlays(this)) {
                                try {
                                    Intent i = new Intent(
                                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                            Uri.parse("package:" + getPackageName())
                                    );
                                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                                    startActivity(i);
                                } catch (Throwable t) {
                                    android.util.Log.w("MainActivity", "Overlay settings unavailable: " + t.getMessage());
                                }
                            }
                            result.success(null);
                            break;
                        }
                        case "isIgnoringBatteryOptimizations": {
                            boolean ignoring = true;
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                                ignoring = pm != null && pm.isIgnoringBatteryOptimizations(getPackageName());
                            }
                            result.success(ignoring);
                            break;
                        }
                        case "requestIgnoreBatteryOptimizations": {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                                if (pm != null && !pm.isIgnoringBatteryOptimizations(getPackageName())) {
                                    try {
                                        Intent i = new Intent(
                                                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                                Uri.parse("package:" + getPackageName())
                                        );
                                        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                                        startActivity(i);
                                    } catch (Throwable t) {
                                        try {
                                            Intent fallback = new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS);
                                            fallback.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                                            startActivity(fallback);
                                        } catch (Throwable ignored) {}
                                    }
                                }
                            }
                            result.success(null);
                            break;
                        }
                        case "syncOverlayTextVisibility": {
                            Boolean show = call.argument("show");
                            AvaVoiceForegroundService.syncShowTextFromUi(this, show == null || show);
                            result.success(null);
                            break;
                        }
                        case "setUiForeground": {
                            Boolean fg = call.argument("foreground");
                            AvaVoiceForegroundService.setUiForeground(fg != null && fg);
                            result.success(null);
                            break;
                        }
                        default:
                            result.notImplemented();
                            break;
                    }
                    } catch (Throwable t) {
                        android.util.Log.w("MainActivity", "Network MethodChannel error: " + t.getMessage());
                        try { result.error("NETWORK_CHANNEL_ERROR", t.getMessage(), null); } catch (Throwable ignored) {}
                    }
                });

        wifiNetworkHelper = new WifiNetworkHelper(this);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), NETWORK_CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    try {
                    switch (call.method) {
                        case "bindToWifi": {
                            Integer timeoutMs = call.argument("timeoutMs");
                            wifiNetworkHelper.bindToWifi(timeoutMs != null ? timeoutMs : 1200, result::success);
                            break;
                        }
                        case "unbindNetwork": {
                            wifiNetworkHelper.unbindNetwork();
                            result.success(null);
                            break;
                        }
                        case "getWifiIpv4": {
                            result.success(wifiNetworkHelper.getWifiIpv4());
                            break;
                        }
                        case "getNetworkDiagnostics": {
                            result.success(wifiNetworkHelper.getNetworkDiagnostics());
                            break;
                        }
                        case "wifiHttpRequest": {
                            String url = call.argument("url");
                            String method = call.argument("method");
                            Map<String, String> headers = call.argument("headers");
                            String body = call.argument("body");
                            Integer timeoutMs = call.argument("timeoutMs");
                            wifiNetworkHelper.wifiHttpRequest(
                                    url,
                                    method != null ? method : "GET",
                                    headers,
                                    body,
                                    timeoutMs != null ? timeoutMs : 1500,
                                    result::success);
                            break;
                        }
                        case "wifiSubnetScan": {
                            String subnetPrefix = call.argument("subnetPrefix");
                            String selfIp = call.argument("selfIp");
                            Integer port = call.argument("port");
                            String houseId = call.argument("houseId");
                            Integer timeoutMs = call.argument("timeoutMs");
                            wifiNetworkHelper.wifiSubnetScan(
                                    subnetPrefix,
                                    selfIp != null ? selfIp : "",
                                    port != null ? port : 8000,
                                    houseId,
                                    timeoutMs != null ? timeoutMs : 2200,
                                    result::success);
                            break;
                        }
                        case "wifiUdpDiscover": {
                            java.util.List<String> broadcasts = call.argument("broadcasts");
                            Integer port = call.argument("port");
                            Integer timeoutMs = call.argument("timeoutMs");
                            wifiNetworkHelper.wifiUdpDiscover(
                                    broadcasts,
                                    port != null ? port : 8001,
                                    timeoutMs != null ? timeoutMs : 800,
                                    result::success);
                            break;
                        }
                        case "discoverMdns": {
                            String houseId = call.argument("houseId");
                            Integer timeoutMs = call.argument("timeoutMs");
                            wifiNetworkHelper.discoverMdns(houseId, timeoutMs != null ? timeoutMs : 1400, result::success);
                            break;
                        }
                        default:
                            result.notImplemented();
                            break;
                    }
                    } catch (Throwable t) {
                        android.util.Log.w("MainActivity", "Network MethodChannel error: " + t.getMessage());
                        try { result.error("NETWORK_CHANNEL_ERROR", t.getMessage(), null); } catch (Throwable ignored) {}
                    }
                });
    }

    @Override
    protected void onResume() {
        super.onResume();
        AvaVoiceForegroundService.setUiForeground(true);
    }

    @Override
    protected void onPause() {
        AvaVoiceForegroundService.setUiForeground(false);
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        flutterAttached = false;
        eventSink = null;
        AvaVoiceForegroundService.onUiDetached();
        if (wifiNetworkHelper != null) {
            wifiNetworkHelper.dispose();
            wifiNetworkHelper = null;
        }
        if (pcmPlayer != null) {
            pcmPlayer.dispose();
            pcmPlayer = null;
        }
        mainHandler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
