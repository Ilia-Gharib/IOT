package com.smartbuilding.ava;

import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.speech.RecognitionListener;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.util.Log;

import java.util.ArrayList;
import java.util.Locale;
import java.util.regex.Pattern;

/**
 * Lightweight native Android wake-word detector for "ava" / "آوا" using SpeechRecognizer.
 * Zero bundled model weights (~0 KB APK impact).
 */
public class AvaWakeWordManager {
    private static final String TAG = "AvaWakeWordManager";

    public interface WakeWordListener {
        void onWakeWordDetected(String keyword);
        void onListeningStateChanged(boolean listening);
        void onWakeWordError(int errorCode, String message);
    }

    private static final Pattern LATIN_WAKE_PATTERN = Pattern.compile(
            "(^|\\s)(?:hey\\s+|hi\\s+|ok\\s+)?(ava|aava)(\\s|$)",
            Pattern.CASE_INSENSITIVE
    );

    private static final Pattern PERSIAN_WAKE_PATTERN = Pattern.compile(
            "(^|\\s)(?:هی\\s+|سلام\\s+|بگو\\s+|جانم\\s+)?(آوا|اوا|آ\\s*وا)(?:\\s+جان)?(\\s|$)"
    );

    private final Context appContext;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final WakeWordListener listener;

    private SpeechRecognizer recognizer;
    private boolean isEnabled = false;
    private boolean isListening = false;
    private boolean preferOffline = false;
    private String currentLanguage = "fa-IR";
    private long sessionSeq = 0;

    private final Runnable restartRunnable = this::startSessionOnMain;

    public AvaWakeWordManager(Context context, WakeWordListener listener) {
        this.appContext = context.getApplicationContext();
        this.listener = listener;
    }

    private void runOnMain(Runnable task) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            task.run();
        } else {
            mainHandler.post(task);
        }
    }

    public boolean isRecognitionAvailable() {
        return SpeechRecognizer.isRecognitionAvailable(appContext);
    }

    public void start() {
        runOnMain(() -> {
            if (!isRecognitionAvailable()) {
                listener.onWakeWordError(-1, "سرویس تشخیص گفتار اندروید در این دستگاه فعال نیست.");
                return;
            }
            if (isEnabled && isListening) return;
            isEnabled = true;
            preferOffline = false;
            currentLanguage = "fa-IR";
            startSessionOnMain();
        });
    }

    public void stop() {
        runOnMain(() -> {
            isEnabled = false;
            sessionSeq++;
            mainHandler.removeCallbacks(restartRunnable);
            destroyRecognizerOnMain();
            setListeningState(false);
        });
    }

    public void dispose() {
        stop();
    }

    private void setListeningState(boolean listening) {
        if (this.isListening == listening) return;
        this.isListening = listening;
        listener.onListeningStateChanged(listening);
    }

    private void destroyRecognizerOnMain() {
        if (recognizer != null) {
            try {
                recognizer.cancel();
            } catch (Exception ignored) {
            }
            try {
                recognizer.destroy();
            } catch (Exception ignored) {
            }
            recognizer = null;
        }
    }

    private void scheduleRestart(long delayMs) {
        if (!isEnabled) return;
        mainHandler.removeCallbacks(restartRunnable);
        mainHandler.postDelayed(restartRunnable, delayMs);
    }

    private void startSessionOnMain() {
        if (!isEnabled) return;
        mainHandler.removeCallbacks(restartRunnable);
        destroyRecognizerOnMain();
        final long activeSeq = ++sessionSeq;

        try {
            recognizer = SpeechRecognizer.createSpeechRecognizer(appContext);
            recognizer.setRecognitionListener(new RecognitionListener() {
                @Override
                public void onReadyForSpeech(Bundle params) {
                    if (activeSeq != sessionSeq || !isEnabled) return;
                    setListeningState(true);
                }

                @Override
                public void onBeginningOfSpeech() {}

                @Override
                public void onRmsChanged(float rmsdB) {}

                @Override
                public void onBufferReceived(byte[] buffer) {}

                @Override
                public void onEndOfSpeech() {}

                @Override
                public void onError(int error) {
                    if (activeSeq != sessionSeq) return;
                    setListeningState(false);
                    destroyRecognizerOnMain();
                    if (!isEnabled) return;

                    long delayMs = 350;
                    if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                        isEnabled = false;
                        listener.onWakeWordError(error, "مجوز میکروفون برای بیدارباش صادر نشده است.");
                        return;
                    } else if (error == SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED
                            || error == SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE) {
                        currentLanguage = "en-US";
                        delayMs = 400;
                    } else if (error == SpeechRecognizer.ERROR_NETWORK
                            || error == SpeechRecognizer.ERROR_NETWORK_TIMEOUT
                            || error == SpeechRecognizer.ERROR_SERVER) {
                        preferOffline = !preferOffline;
                        delayMs = 1500;
                    } else if (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY
                            || error == SpeechRecognizer.ERROR_CLIENT) {
                        delayMs = 700;
                    } else if (error == SpeechRecognizer.ERROR_AUDIO) {
                        delayMs = 900;
                    } else if (error == SpeechRecognizer.ERROR_NO_MATCH
                            || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) {
                        delayMs = 350;
                    }
                    scheduleRestart(delayMs);
                }

                @Override
                public void onResults(Bundle results) {
                    if (activeSeq != sessionSeq) return;
                    handleRecognitionBundle(results, true);
                }

                @Override
                public void onPartialResults(Bundle partialResults) {
                    if (activeSeq != sessionSeq) return;
                    handleRecognitionBundle(partialResults, false);
                }

                @Override
                public void onEvent(int eventType, Bundle params) {}
            });

            Intent intent = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            intent.putExtra(RecognizerIntent.EXTRA_LANGUAGE, currentLanguage);
            intent.putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true);
            intent.putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5);
            intent.putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 1500L);
            intent.putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1400L);
            intent.putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1100L);
            if (preferOffline) {
                intent.putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true);
            }

            recognizer.startListening(intent);
        } catch (Exception e) {
            Log.w(TAG, "Failed to start SpeechRecognizer: " + e.getMessage());
            setListeningState(false);
            destroyRecognizerOnMain();
            scheduleRestart(1200);
        }
    }

    private void handleRecognitionBundle(Bundle bundle, boolean isFinal) {
        if (!isEnabled || bundle == null) return;
        ArrayList<String> matches = bundle.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION);
        if (matches != null) {
            for (String candidate : matches) {
                String matched = matchWakeWord(candidate);
                if (matched != null) {
                    Log.i(TAG, "Wake-word detected: " + matched + " (from: " + candidate + ")");
                    isEnabled = false;
                    sessionSeq++;
                    mainHandler.removeCallbacks(restartRunnable);
                    destroyRecognizerOnMain();
                    setListeningState(false);
                    listener.onWakeWordDetected(matched);
                    return;
                }
            }
        }
        if (isFinal && isEnabled) {
            setListeningState(false);
            destroyRecognizerOnMain();
            scheduleRestart(300);
        }
    }

    static String matchWakeWord(String raw) {
        if (raw == null || raw.trim().isEmpty()) return null;
        String normalized = raw
                .replace('\u064a', '\u06cc') // Arabic yeh -> Persian yeh
                .replace('\u0643', '\u06a9') // Arabic kaf -> Persian kaf
                .replace('\u200c', ' ')      // ZWNJ -> space
                .replaceAll("[.,!?؟:;،\"'()\\[\\]]+", " ")
                .replaceAll("\\s+", " ")
                .trim();

        if (LATIN_WAKE_PATTERN.matcher(normalized.toLowerCase(Locale.ROOT)).find()) {
            return "ava";
        }
        if (PERSIAN_WAKE_PATTERN.matcher(normalized).find()) {
            return "آوا";
        }
        return null;
    }
}
