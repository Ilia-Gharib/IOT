package com.smartbuilding.ava;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.media.audiofx.AcousticEchoCanceler;
import android.media.audiofx.NoiseSuppressor;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.PowerManager;
import android.os.Process;
import android.util.Log;

import androidx.core.app.ActivityCompat;
import androidx.core.app.NotificationCompat;

import org.json.JSONObject;

import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Persistent Foreground Service (type="microphone") holding a SINGLE continuous
 * AudioRecord stream for both low-power "هی آوا" wake-word standby and active
 * voice conversations.
 *
 * Eliminates SpeechRecognizer open/close loops (5-6x/sec mic reopen & system beeps)
 * and renders the Hey-Google-style overlay popup when triggered while the app is closed.
 */
public class AvaVoiceForegroundService extends Service {
    private static final String TAG = "AvaVoiceService";

    public static final String ACTION_START_WAKE = "com.smartbuilding.ava.ACTION_START_WAKE";
    public static final String ACTION_STOP_WAKE = "com.smartbuilding.ava.ACTION_STOP_WAKE";
    public static final String ACTION_START_STREAM = "com.smartbuilding.ava.ACTION_START_STREAM";
    public static final String ACTION_STOP_STREAM = "com.smartbuilding.ava.ACTION_STOP_STREAM";
    public static final String ACTION_SET_UI_FOREGROUND = "com.smartbuilding.ava.ACTION_SET_UI_FOREGROUND";
    public static final String ACTION_SYNC_SHOW_TEXT = "com.smartbuilding.ava.ACTION_SYNC_SHOW_TEXT";
    public static final String ACTION_STOP_SERVICE = "com.smartbuilding.ava.ACTION_STOP_SERVICE";

    public static final String EXTRA_FOREGROUND = "foreground";
    public static final String EXTRA_SHOW_TEXT = "show_text";

    private static final String CHANNEL_ID = "ava_voice_standby";
    private static final int NOTIFICATION_ID = 4107;

    private static final int SAMPLE_RATE = 16000;
    private static final int FRAME_BYTES = 1024; // 32ms @ 16kHz 16-bit mono

    public interface ServiceListener {
        void onWakeStateChanged(String state, boolean running);
        void onWakeWordDetected();
        void onPcmFrame(byte[] pcmBytes, double rmsDb);
        void onShowTextChanged(boolean showText);
        void onPlaybackStateChanged(boolean playing);
        void onServiceError(String message);
    }

    private static volatile ServiceListener uiListener;
    private static volatile AvaVoiceForegroundService activeInstance;
    private static volatile boolean uiForeground = false;

    public static void setUiListener(ServiceListener listener) {
        uiListener = listener;
    }

    public static void onUiDetached() {
        uiListener = null;
        uiForeground = false;
        AvaVoiceForegroundService inst = activeInstance;
        if (inst != null) {
            inst.flutterStreaming.set(false);
            inst.syncActiveLocks();
        }
    }

    public static void setUiForeground(boolean isForeground) {
        uiForeground = isForeground;
        AvaVoiceForegroundService inst = activeInstance;
        if (inst != null) {
            inst.onUiForegroundChanged(isForeground);
        }
    }

    public static boolean isRunning() {
        return activeInstance != null && activeInstance.captureRunning.get();
    }

    public static void syncShowTextFromUi(Context context, boolean showText) {
        AvaVoiceForegroundService inst = activeInstance;
        if (inst != null && inst.overlayManager != null) {
            inst.overlayManager.setShowText(showText, true);
        } else {
            AvaOverlayManager.saveShowTextPrefStatic(context, showText);
        }
    }

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean captureRunning = new AtomicBoolean(false);
    private final AtomicBoolean wakeEnabled = new AtomicBoolean(false);
    private final AtomicBoolean flutterStreaming = new AtomicBoolean(false);
    private final AtomicBoolean overlaySessionActive = new AtomicBoolean(false);
    private final AtomicBoolean nativeTurnCompleteReceived = new AtomicBoolean(false);

    private AudioRecord audioRecord;
    private AcousticEchoCanceler echoCanceler;
    private NoiseSuppressor noiseSuppressor;
    private Thread captureThread;
    private PowerManager.WakeLock wakeLock;
    private WifiManager.WifiLock wifiLock;

    private AvaLocalWakeDetector wakeDetector;
    private AvaOverlayManager overlayManager;
    private WifiNetworkHelper wifiHelper;
    private PcmStreamPlayer nativePcmPlayer;
    private volatile AvaLiveWsClient nativeWsClient;
    private final Object textBufferLock = new Object();
    private final StringBuilder assistantTextBuffer = new StringBuilder();
    private final Object autoCloseLock = new Object();
    private Runnable autoCloseRunnable;
    private Runnable wakeLockRenewRunnable;
    private volatile long wakePausedUntilMs = 0L;

    @Override
    public void onCreate() {
        super.onCreate();
        activeInstance = this;
        wakeDetector = new AvaLocalWakeDetector();
        wifiHelper = new WifiNetworkHelper(this);
        overlayManager = new AvaOverlayManager(this);
        overlayManager.setListener(new AvaOverlayManager.OverlayListener() {
            @Override
            public void onShowTextChanged(boolean showText) {
                ServiceListener l = uiListener;
                if (l != null) {
                    mainHandler.post(() -> l.onShowTextChanged(showText));
                }
            }

            @Override
            public void onCloseRequested() {
                endNativeOverlaySession(false);
            }
        });
        nativePcmPlayer = new PcmStreamPlayer(new PcmStreamPlayer.PlaybackListener() {
            @Override
            public void onPlaybackStateChanged(boolean playing) {
                if (overlaySessionActive.get()) {
                    if (playing) {
                        overlayManager.setStatus("speaking", "در حال پاسخ...");
                    } else if (nativeTurnCompleteReceived.get()) {
                        scheduleOverlayAutoClose(3500);
                    }
                }
                ServiceListener l = uiListener;
                if (l != null && !flutterStreaming.get()) {
                    mainHandler.post(() -> l.onPlaybackStateChanged(playing));
                }
            }

            @Override
            public void onPlaybackUnderrun(int totalUnderruns) {
                // No-op in background overlay playback
            }
        });
        createNotificationChannel();
        Log.i(TAG, "AvaVoiceForegroundService created");
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent != null ? intent.getAction() : null;
        if (action == null) {
            SharedPreferences prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
            boolean prefEnabled = prefs.getBoolean("flutter.wake_word_ava_enabled", true);
            if (!prefEnabled) {
                stopSelf();
                return START_NOT_STICKY;
            }
            action = ACTION_START_WAKE;
        }

        if (ACTION_STOP_SERVICE.equals(action) || ACTION_STOP_WAKE.equals(action) || ACTION_STOP_STREAM.equals(action)) {
            if (!captureRunning.get() && !overlaySessionActive.get()) {
                stopSelf();
                return START_NOT_STICKY;
            }
        }

        boolean hasMicPerm = ActivityCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                == PackageManager.PERMISSION_GRANTED;
        if (!hasMicPerm && (ACTION_START_WAKE.equals(action) || ACTION_START_STREAM.equals(action))) {
            Log.w(TAG, "Cannot start microphone foreground service without RECORD_AUDIO permission");
            notifyError("مجوز استفاده از میکروفون داده نشده است.");
            notifyWakeState("error:permission", false);
            stopSelf();
            return START_NOT_STICKY;
        }

        if (!ensureForegroundStarted()) {
            stopSelf();
            return START_NOT_STICKY;
        }

        switch (action) {
            case ACTION_START_WAKE:
                wakeEnabled.set(true);
                wakePausedUntilMs = 0L;
                if (wakeDetector != null) wakeDetector.reset();
                startContinuousCaptureIfNeeded();
                syncActiveLocks();
                notifyWakeState("listening", true);
                break;

            case ACTION_STOP_WAKE:
                wakeEnabled.set(false);
                if (!flutterStreaming.get() && !overlaySessionActive.get()) {
                    stopServiceCleanly();
                } else {
                    syncActiveLocks();
                    notifyWakeState("stopped", false);
                }
                break;

            case ACTION_START_STREAM:
                flutterStreaming.set(true);
                wakePausedUntilMs = 0L;
                if (overlaySessionActive.get()) {
                    endNativeOverlaySession(false);
                }
                startContinuousCaptureIfNeeded();
                syncActiveLocks();
                break;

            case ACTION_STOP_STREAM:
                flutterStreaming.set(false);
                wakePausedUntilMs = 0L;
                if (wakeDetector != null) wakeDetector.reset();
                syncActiveLocks();
                if (!wakeEnabled.get() && !overlaySessionActive.get()) {
                    stopServiceCleanly();
                }
                break;

            case ACTION_SET_UI_FOREGROUND:
                boolean fg = intent != null && intent.getBooleanExtra(EXTRA_FOREGROUND, false);
                setUiForeground(fg);
                break;

            case ACTION_SYNC_SHOW_TEXT:
                boolean show = intent == null || intent.getBooleanExtra(EXTRA_SHOW_TEXT, true);
                if (overlayManager != null) {
                    overlayManager.setShowText(show, true);
                }
                break;

            case ACTION_STOP_SERVICE:
                wakeEnabled.set(false);
                flutterStreaming.set(false);
                stopServiceCleanly();
                break;
        }

        return START_STICKY;
    }

    private void onUiForegroundChanged(boolean isForeground) {
        if (overlayManager != null) {
            overlayManager.showRecordingDot(false);
        }
        if (isForeground && overlaySessionActive.get()) {
            // Hand back smoothly without closing the continuous AudioRecord
            endNativeOverlaySession(false);
        }
    }

    private boolean ensureForegroundStarted() {
        Notification notification = buildNotification(
                flutterStreaming.get()
                        ? "مکالمه صوتی آوا فعال است"
                        : "آوا در حالت بیدارباش («هی آوا»)"
        );
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                );
            } else {
                startForeground(NOTIFICATION_ID, notification);
            }
            return true;
        } catch (Throwable t) {
            Log.e(TAG, "Failed to start microphone foreground service: " + t.getMessage());
            notifyError("امکان فعال‌سازی میکروفون در پس‌زمینه وجود ندارد: " + t.getMessage());
            notifyWakeState("error:fgs", false);
            return false;
        }
    }

    private Notification buildNotification(String contentText) {
        Intent launchIntent = new Intent(this, MainActivity.class);
        launchIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        int piFlags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            piFlags |= PendingIntent.FLAG_IMMUTABLE;
        }
        PendingIntent pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, piFlags);

        return new NotificationCompat.Builder(this, CHANNEL_ID)
                .setContentTitle("AVA Smart Building")
                .setContentText(contentText)
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentIntent(pendingIntent)
                .setOngoing(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_SERVICE)
                .build();
    }

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel ch = new NotificationChannel(
                    CHANNEL_ID,
                    "سرویس صوتی آوا",
                    NotificationManager.IMPORTANCE_LOW
            );
            ch.setDescription("شنود پیوسته و بدون بوق برای کلمه بیداری هی آوا");
            ch.setSound(null, null);
            ch.enableVibration(false);
            ch.setShowBadge(false);
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null) {
                nm.createNotificationChannel(ch);
            }
        }
    }

    private synchronized void startContinuousCaptureIfNeeded() {
        if (captureRunning.get() && captureThread != null && captureThread.isAlive()) {
            return;
        }
        if (ActivityCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) {
            Log.w(TAG, "RECORD_AUDIO permission missing");
            notifyError("دسترسی میکروفون داده نشده است");
            notifyWakeState("error:permission", false);
            return;
        }

        int minBuf = AudioRecord.getMinBufferSize(
                SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
        int bufSize = Math.max(minBuf * 2, FRAME_BYTES * 8);

        try {
            audioRecord = new AudioRecord(
                    MediaRecorder.AudioSource.VOICE_RECOGNITION,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufSize
            );
            if (audioRecord.getState() != AudioRecord.STATE_INITIALIZED) {
                throw new IllegalStateException("AudioRecord initialization failed");
            }
        } catch (Throwable t) {
            Log.e(TAG, "Failed to open continuous AudioRecord: " + t.getMessage());
            releaseAudioRecord();
            notifyError("خطا در باز کردن میکروفون پیوسته: " + t.getMessage());
            notifyWakeState("error:mic", false);
            return;
        }

        int sessionId = audioRecord.getAudioSessionId();
        try {
            if (AcousticEchoCanceler.isAvailable()) {
                echoCanceler = AcousticEchoCanceler.create(sessionId);
                if (echoCanceler != null) echoCanceler.setEnabled(true);
            }
            if (NoiseSuppressor.isAvailable()) {
                noiseSuppressor = NoiseSuppressor.create(sessionId);
                if (noiseSuppressor != null) noiseSuppressor.setEnabled(true);
            }
        } catch (Throwable ignored) {
        }

        syncActiveLocks();
        captureRunning.set(true);
        try {
            audioRecord.startRecording();
        } catch (Throwable t) {
            Log.e(TAG, "AudioRecord.startRecording failed: " + t.getMessage());
            captureRunning.set(false);
            releaseAudioRecord();
            releaseWakeLock();
            releaseWifiLock();
            notifyError("خطا در شروع ضبط میکروفون پس‌زمینه: " + t.getMessage());
            notifyWakeState("error:mic", false);
            return;
        }
        Log.i(TAG, "Single continuous AudioRecord started (idle standby without WakeLock/WifiLock)");

        captureThread = new Thread(this::captureLoop, "AvaContinuousMicThread");
        captureThread.start();
    }

    private void captureLoop() {
        try {
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO);
        } catch (Throwable ignored) {
        }
        final byte[] buffer = new byte[FRAME_BYTES];
        try {
            while (captureRunning.get()) {
                AudioRecord ar = this.audioRecord;
                if (ar == null) break;
                int read;
                try {
                    read = ar.read(buffer, 0, buffer.length);
                } catch (Throwable t) {
                    Log.w(TAG, "AudioRecord.read failed: " + t.getMessage());
                    break;
                }
                if (read < 0) {
                    Log.w(TAG, "AudioRecord.read returned error code: " + read);
                    break;
                }
                if (read == 0) continue;

                if (flutterStreaming.get()) {
                    // Active Flutter UI call: stream PCM frames directly to UnifiedAudioService
                    byte[] frame = new byte[read];
                    System.arraycopy(buffer, 0, frame, 0, read);
                    double rms = AvaLocalWakeDetector.computeRms(frame, read);
                    double rmsDb = AvaLocalWakeDetector.computeRmsDb(rms);
                    ServiceListener l = uiListener;
                    if (l != null) {
                        try {
                            l.onPcmFrame(frame, rmsDb);
                        } catch (Throwable ignored) {}
                    }
                    continue;
                }

                if (overlaySessionActive.get()) {
                    // App closed/backgrounded native overlay session: stream PCM over AvaLiveWsClient
                    AvaLiveWsClient ws = this.nativeWsClient;
                    if (ws != null && ws.isConnectingOrOpen()) {
                        byte[] frame = new byte[read];
                        System.arraycopy(buffer, 0, frame, 0, read);
                        ws.sendBinary(frame);
                    }
                    continue;
                }

                if (wakeEnabled.get() && System.currentTimeMillis() >= wakePausedUntilMs) {
                    boolean assistantPlaying = nativePcmPlayer != null && nativePcmPlayer.isPlaying();
                    double rms = assistantPlaying ? 0.0 : AvaLocalWakeDetector.computeRms(buffer, read);
                    boolean detected = wakeDetector.processFrame(buffer, read, assistantPlaying, rms);
                    if (detected) {
                        onWakeTriggered();
                    }
                }
            }
        } finally {
            if (captureRunning.getAndSet(false)) {
                releaseAudioRecord();
                releaseWakeLock();
                releaseWifiLock();
            }
        }
    }

    private void onWakeTriggered() {
        Log.i(TAG, "Wake-word 'Hey AVA / هی آوا' triggered on continuous AudioRecord stream");
        byte[] preRoll = wakeDetector.drainPreRollPcm();
        if (uiForeground && uiListener != null) {
            wakePausedUntilMs = System.currentTimeMillis() + 3000L;
            mainHandler.post(() -> {
                ServiceListener l = uiListener;
                if (l != null) l.onWakeWordDetected();
            });
            return;
        }

        // App is closed or in background: start native Google-Assistant-style overlay card
        startNativeOverlaySession(preRoll);
    }

    private String[] resolveActiveCredentials() {
        SharedPreferences prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
        String token = prefs.getString("flutter.auth_token", "");
        String activeUrl = prefs.getString("flutter.active_base_url", "");
        if (activeUrl == null || activeUrl.trim().isEmpty()) {
            activeUrl = prefs.getString("flutter.local_gateway_url", "");
        }
        if (activeUrl == null || activeUrl.trim().isEmpty()) {
            activeUrl = prefs.getString("flutter.remote_gateway_url", "");
        }
        return new String[]{
            activeUrl != null ? activeUrl.trim() : "",
            token != null ? token.trim() : ""
        };
    }

    private void startNativeOverlaySession(byte[] preRollPcm) {
        if (overlaySessionActive.getAndSet(true)) return;
        cancelAutoClose();
        nativeTurnCompleteReceived.set(false);
        synchronized (textBufferLock) {
            assistantTextBuffer.setLength(0);
        }
        syncActiveLocks();

        if (nativePcmPlayer != null) {
            try { nativePcmPlayer.playWakeChime(); } catch (Throwable ignored) {}
        }

        if (overlayManager != null) {
            try {
                overlayManager.clearTranscripts();
                overlayManager.showCard("listening", "در حال گوش دادن...");
            } catch (Throwable ignored) {}
        }

        String[] creds = resolveActiveCredentials();
        final String finalBaseUrl = creds[0];
        final String finalToken = creds[1];

        if (finalToken.isEmpty() || finalBaseUrl.isEmpty()) {
            Log.w(TAG, "No active gateway URL or token for background overlay voice session");
            showVoiceUnavailableInOverlay();
            return;
        }

        if (wifiHelper != null) {
            wifiHelper.preWarmWifiCache();
        }

        AvaLiveWsClient.Listener overlayWsListener = new AvaLiveWsClient.Listener() {
            @Override
            public void onOpen() {
                Log.i(TAG, "Native overlay WS connected to " + finalBaseUrl);
                scheduleOverlayAutoClose(10000);
            }

            @Override
            public void onTextMessage(String text) {
                handleNativeWsText(text);
            }

            @Override
            public void onBinaryMessage(byte[] data) {
                cancelAutoClose();
                if (nativePcmPlayer != null) {
                    nativePcmPlayer.enqueuePcmChunk(data);
                }
            }

            @Override
            public void onError(String message) {
                Log.w(TAG, "Native overlay WS error: " + message);
                showVoiceUnavailableInOverlay();
            }

            @Override
            public void onClosed(int code, String reason) {
                Log.i(TAG, "Native overlay WS closed: code=" + code + " reason=" + reason);
                if (overlaySessionActive.get() && (nativePcmPlayer == null || !nativePcmPlayer.isPlaying())) {
                    scheduleOverlayAutoClose(1200);
                }
            }
        };

        AvaLiveWsClient client = new AvaLiveWsClient(wifiHelper, overlayWsListener);
        if (preRollPcm != null && preRollPcm.length > 0) {
            // Buffer pre-roll audio upfront so initial syllables flush immediately on WS open
            client.sendBinary(preRollPcm);
        }
        nativeWsClient = client;
        client.connect(finalBaseUrl, finalToken);
        scheduleOverlayAutoClose(10000);
    }

    private void handleNativeWsText(String rawJson) {
        try {
            JSONObject obj = new JSONObject(rawJson);
            String type = obj.optString("type", "");
            switch (type) {
                case "user_transcript":
                case "input_transcription": {
                    String t = obj.optString("text", "").trim();
                    if (!t.isEmpty() && overlayManager != null) {
                        overlayManager.setUserText(t);
                        overlayManager.setStatus("processing", "در حال پردازش...");
                    }
                    scheduleOverlayAutoClose(12000);
                    break;
                }
                case "text":
                case "output_transcription": {
                    String chunk = obj.optString("text", "");
                    if (!chunk.isEmpty()) {
                        final String snapshot;
                        synchronized (textBufferLock) {
                            assistantTextBuffer.append(chunk);
                            snapshot = assistantTextBuffer.toString();
                        }
                        if (overlayManager != null) {
                            overlayManager.setStatus("speaking", "در حال پاسخ...");
                            overlayManager.setAssistantText(snapshot);
                        }
                    }
                    break;
                }
                case "turn_complete": {
                    nativeTurnCompleteReceived.set(true);
                    if (nativePcmPlayer != null) {
                        nativePcmPlayer.markTurnComplete();
                        if (!nativePcmPlayer.isPlaying()) {
                            scheduleOverlayAutoClose(3500);
                        }
                    } else {
                        scheduleOverlayAutoClose(3500);
                    }
                    break;
                }
                case "interrupted": {
                    if (nativePcmPlayer != null) nativePcmPlayer.interruptAndFlush();
                    break;
                }
                case "error": {
                    showVoiceUnavailableInOverlay();
                    break;
                }
            }
        } catch (Throwable t) {
            Log.w(TAG, "Failed parsing WS message: " + t.getMessage());
        }
    }

    private void showVoiceUnavailableInOverlay() {
        mainHandler.post(() -> {
            if (overlayManager != null) {
                overlayManager.showCard("unavailable", "صدا در دسترس نیست");
                overlayManager.setAssistantText("صدا در دسترس نیست — دکمه‌های کنترل خانه همچنان فعال هستند.");
            }
            scheduleOverlayAutoClose(4500);
        });
    }

    private void scheduleOverlayAutoClose(long delayMs) {
        synchronized (autoCloseLock) {
            if (autoCloseRunnable != null) {
                mainHandler.removeCallbacks(autoCloseRunnable);
            }
            autoCloseRunnable = () -> endNativeOverlaySession(true);
            mainHandler.postDelayed(autoCloseRunnable, delayMs);
        }
    }

    private void cancelAutoClose() {
        synchronized (autoCloseLock) {
            if (autoCloseRunnable != null) {
                mainHandler.removeCallbacks(autoCloseRunnable);
                autoCloseRunnable = null;
            }
        }
    }

    private void endNativeOverlaySession(boolean hideUi) {
        cancelAutoClose();
        overlaySessionActive.set(false);
        nativeTurnCompleteReceived.set(false);
        syncActiveLocks();
        if (nativeWsClient != null) {
            nativeWsClient.close();
            nativeWsClient = null;
        }
        if (nativePcmPlayer != null) {
            nativePcmPlayer.interruptAndFlush();
        }
        if (wakeDetector != null) {
            wakeDetector.reset();
        }
        if (hideUi && overlayManager != null) {
            overlayManager.hideCard();
        }
    }

    private synchronized void stopServiceCleanly() {
        captureRunning.set(false);
        if (wakeLockRenewRunnable != null) {
            mainHandler.removeCallbacks(wakeLockRenewRunnable);
            wakeLockRenewRunnable = null;
        }
        endNativeOverlaySession(true);
        if (overlayManager != null) {
            overlayManager.destroy();
        }
        if (captureThread != null) {
            captureThread.interrupt();
            try {
                captureThread.join(350);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
            captureThread = null;
        }
        releaseAudioRecord();
        releaseWakeLock();
        releaseWifiLock();
        notifyWakeState("stopped", false);
        try {
            stopForeground(true);
        } catch (Throwable ignored) {
        }
        stopSelf();
    }

    private void releaseAudioRecord() {
        if (echoCanceler != null) {
            try { echoCanceler.release(); } catch (Throwable ignored) {}
            echoCanceler = null;
        }
        if (noiseSuppressor != null) {
            try { noiseSuppressor.release(); } catch (Throwable ignored) {}
            noiseSuppressor = null;
        }
        if (audioRecord != null) {
            try {
                if (audioRecord.getRecordingState() == AudioRecord.RECORDSTATE_RECORDING) {
                    audioRecord.stop();
                }
            } catch (Throwable ignored) {}
            try {
                audioRecord.release();
            } catch (Throwable ignored) {}
            audioRecord = null;
        }
    }

    private void acquireWakeLock() {
        try {
            if (wakeLock == null) {
                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                if (pm != null) {
                    wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AVA:VoiceStandbyWakeLock");
                    wakeLock.setReferenceCounted(false);
                }
            }
            if (wakeLock != null) {
                wakeLock.acquire(55 * 60 * 1000L);
            }
        } catch (Throwable ignored) {
        }
    }

    private synchronized void syncActiveLocks() {
        boolean active = flutterStreaming.get() || overlaySessionActive.get();
        if (active) {
            acquireWakeLock();
            acquireWifiLock();
            scheduleWakeLockRenewal();
        } else {
            releaseWakeLock();
            releaseWifiLock();
        }
    }

    private void scheduleWakeLockRenewal() {
        if (wakeLockRenewRunnable != null) {
            mainHandler.removeCallbacks(wakeLockRenewRunnable);
        }
        wakeLockRenewRunnable = new Runnable() {
            @Override
            public void run() {
                if (!captureRunning.get() || (!flutterStreaming.get() && !overlaySessionActive.get())) {
                    return;
                }
                acquireWakeLock();
                mainHandler.postDelayed(this, 40 * 60 * 1000L);
            }
        };
        mainHandler.postDelayed(wakeLockRenewRunnable, 40 * 60 * 1000L);
    }

    private void releaseWakeLock() {
        if (wakeLockRenewRunnable != null) {
            mainHandler.removeCallbacks(wakeLockRenewRunnable);
            wakeLockRenewRunnable = null;
        }
        if (wakeLock != null && wakeLock.isHeld()) {
            try { wakeLock.release(); } catch (Throwable ignored) {}
        }
        wakeLock = null;
    }

    private void acquireWifiLock() {
        if (wifiLock != null && wifiLock.isHeld()) return;
        try {
            WifiManager wm = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
            if (wm != null) {
                int mode = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                        ? WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                        : WifiManager.WIFI_MODE_FULL_HIGH_PERF;
                wifiLock = wm.createWifiLock(mode, "AVA:VoiceStandbyWifiLock");
                wifiLock.setReferenceCounted(false);
                wifiLock.acquire();
            }
        } catch (Throwable ignored) {
        }
    }

    private void releaseWifiLock() {
        if (wifiLock != null && wifiLock.isHeld()) {
            try { wifiLock.release(); } catch (Throwable ignored) {}
        }
        wifiLock = null;
    }

    private void notifyWakeState(String state, boolean running) {
        ServiceListener l = uiListener;
        if (l != null) {
            mainHandler.post(() -> l.onWakeStateChanged(state, running));
        }
    }

    private void notifyError(String msg) {
        ServiceListener l = uiListener;
        if (l != null) {
            mainHandler.post(() -> l.onServiceError(msg));
        }
    }

    @Override
    public void onDestroy() {
        captureRunning.set(false);
        endNativeOverlaySession(true);
        if (overlayManager != null) {
            overlayManager.destroy();
        }
        if (captureThread != null) {
            captureThread.interrupt();
            try {
                captureThread.join(250);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
            captureThread = null;
        }
        releaseAudioRecord();
        releaseWakeLock();
        releaseWifiLock();
        if (nativePcmPlayer != null) {
            nativePcmPlayer.dispose();
        }
        if (wifiHelper != null) {
            wifiHelper.dispose();
        }
        mainHandler.removeCallbacksAndMessages(null);
        activeInstance = null;
        super.onDestroy();
    }
}
