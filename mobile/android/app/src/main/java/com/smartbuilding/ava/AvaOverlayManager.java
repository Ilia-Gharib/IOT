package com.smartbuilding.ava;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.TextUtils;
import android.util.Log;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.CompoundButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Switch;
import android.widget.TextView;

/**
 * Manages the system overlay popup ("Hey Google"-style bottom mini-card)
 * and the stable top green recording indicator dot using SYSTEM_ALERT_WINDOW.
 */
public class AvaOverlayManager {
    private static final String TAG = "AvaOverlayManager";
    private static final String PREFS_NAME = "FlutterSharedPreferences";
    private static final String KEY_SHOW_TEXT = "flutter.show_transcript_text";

    public interface OverlayListener {
        void onShowTextChanged(boolean showText);
        void onCloseRequested();
    }

    private final Context context;
    private final WindowManager windowManager;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private OverlayListener listener;

    private View cardView;
    private View orbView;
    private TextView titleView;
    private TextView statusBadgeView;
    private Switch showTextSwitch;
    private LinearLayout textContainer;
    private TextView userTextView;
    private TextView assistantTextView;

    private View dotView;

    private boolean cardShowing = false;
    private boolean dotShowing = false;
    private boolean showText = true;
    private boolean updatingSwitchInternally = false;
    private String currentMode = "idle";
    private String lastUserText = "";
    private String lastAssistantText = "";

    public AvaOverlayManager(Context context) {
        this.context = context.getApplicationContext();
        this.windowManager = (WindowManager) this.context.getSystemService(Context.WINDOW_SERVICE);
        this.showText = loadShowTextPref();
    }

    public void setListener(OverlayListener listener) {
        this.listener = listener;
    }

    public boolean canDrawOverlays() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true;
        try {
            return Settings.canDrawOverlays(context);
        } catch (Throwable t) {
            return false;
        }
    }

    public boolean loadShowTextPref() {
        try {
            SharedPreferences prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            return prefs.getBoolean(KEY_SHOW_TEXT, true);
        } catch (Throwable t) {
            return true;
        }
    }

    public static void saveShowTextPrefStatic(Context context, boolean value) {
        if (context == null) return;
        try {
            SharedPreferences prefs = context.getApplicationContext()
                    .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            prefs.edit().putBoolean(KEY_SHOW_TEXT, value).apply();
        } catch (Throwable t) {
            Log.w(TAG, "Failed to persist show_transcript_text: " + t.getMessage());
        }
    }

    public void saveShowTextPref(boolean value) {
        saveShowTextPrefStatic(context, value);
    }

    public boolean isShowTextEnabled() {
        return showText;
    }

    public void setShowText(boolean enabled, boolean persist) {
        this.showText = enabled;
        if (persist) {
            saveShowTextPref(enabled);
        }
        mainHandler.post(() -> {
            if (showTextSwitch != null && showTextSwitch.isChecked() != enabled) {
                updatingSwitchInternally = true;
                showTextSwitch.setChecked(enabled);
                updatingSwitchInternally = false;
            }
            applyTextVisibilityUi();
        });
    }

    public void showRecordingDot(boolean visible) {
        mainHandler.post(() -> {
            if (visible) {
                if (!canDrawOverlays() || windowManager == null) return;
                if (dotShowing && dotView != null) return;
                try {
                    if (dotView == null) {
                        dotView = buildDotView();
                    }
                    WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                            dp(14),
                            dp(14),
                            overlayWindowType(),
                            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                                    | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                                    | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                            PixelFormat.TRANSLUCENT
                    );
                    lp.gravity = Gravity.TOP | Gravity.END;
                    lp.x = dp(18);
                    lp.y = dp(38);
                    windowManager.addView(dotView, lp);
                    dotShowing = true;
                } catch (Throwable t) {
                    Log.w(TAG, "showRecordingDot failed: " + t.getMessage());
                }
            } else {
                removeDotImmediate();
            }
        });
    }

    public void showCard(String mode, String statusText) {
        mainHandler.post(() -> {
            this.showText = loadShowTextPref();
            if (!canDrawOverlays() || windowManager == null) {
                Log.w(TAG, "SYSTEM_ALERT_WINDOW permission not granted; skipping overlay card");
                return;
            }
            if (!cardShowing || cardView == null) {
                try {
                    cardView = buildCardView();
                    int margin = dp(12);
                    int screenWidth = context.getResources().getDisplayMetrics().widthPixels;
                    int cardWidth = Math.max(dp(280), screenWidth - (margin * 2));
                    WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                            cardWidth,
                            WindowManager.LayoutParams.WRAP_CONTENT,
                            overlayWindowType(),
                            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                                    | WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                                    | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                            PixelFormat.TRANSLUCENT
                    );
                    lp.gravity = Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL;
                    lp.y = dp(24);
                    windowManager.addView(cardView, lp);
                    cardShowing = true;
                } catch (Throwable t) {
                    Log.w(TAG, "showCard failed: " + t.getMessage());
                    cardView = null;
                    cardShowing = false;
                    return;
                }
            }
            updateStatusUi(mode, statusText);
            applyTextVisibilityUi();
        });
    }

    public void setStatus(String mode, String statusText) {
        mainHandler.post(() -> updateStatusUi(mode, statusText));
    }

    public void setUserText(String text) {
        this.lastUserText = text == null ? "" : text.trim();
        mainHandler.post(this::applyTextVisibilityUi);
    }

    public void setAssistantText(String text) {
        this.lastAssistantText = text == null ? "" : text.trim();
        mainHandler.post(this::applyTextVisibilityUi);
    }

    public void clearTranscripts() {
        this.lastUserText = "";
        this.lastAssistantText = "";
        mainHandler.post(this::applyTextVisibilityUi);
    }

    public void hideCard() {
        mainHandler.post(this::removeCardImmediate);
    }

    public void destroy() {
        mainHandler.removeCallbacksAndMessages(null);
        if (Looper.myLooper() == Looper.getMainLooper()) {
            removeCardImmediate();
            removeDotImmediate();
        } else {
            mainHandler.post(() -> {
                removeCardImmediate();
                removeDotImmediate();
            });
        }
    }

    private void removeCardImmediate() {
        if (cardShowing && cardView != null && windowManager != null) {
            try {
                windowManager.removeView(cardView);
            } catch (Throwable ignored) {
            }
        }
        cardShowing = false;
        cardView = null;
    }

    private void removeDotImmediate() {
        if (dotShowing && dotView != null && windowManager != null) {
            try {
                windowManager.removeView(dotView);
            } catch (Throwable ignored) {
            }
        }
        dotShowing = false;
        dotView = null;
    }

    private int overlayWindowType() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            return WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY;
        }
        return WindowManager.LayoutParams.TYPE_PHONE;
    }

    private View buildDotView() {
        View dot = new View(context);
        GradientDrawable bg = new GradientDrawable();
        bg.setShape(GradientDrawable.OVAL);
        bg.setColor(Color.parseColor("#10B981"));
        bg.setStroke(dp(2), Color.parseColor("#D1FAE5"));
        dot.setBackground(bg);
        dot.setElevation(dp(6));
        return dot;
    }

    private View buildCardView() {
        LinearLayout root = new LinearLayout(context);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(16), dp(14), dp(16), dp(14));
        root.setLayoutDirection(View.LAYOUT_DIRECTION_RTL);

        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setShape(GradientDrawable.RECTANGLE);
        cardBg.setCornerRadius(dp(22));
        cardBg.setColor(Color.parseColor("#F0111827"));
        cardBg.setStroke(dp(1), Color.parseColor("#4038BDF8"));
        root.setBackground(cardBg);
        root.setElevation(dp(14));

        // Top row: Orb + Title + Status badge + Close
        LinearLayout header = new LinearLayout(context);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);

        orbView = new View(context);
        LinearLayout.LayoutParams orbLp = new LinearLayout.LayoutParams(dp(14), dp(14));
        orbLp.setMarginEnd(dp(10));
        orbView.setLayoutParams(orbLp);
        header.addView(orbView);

        titleView = new TextView(context);
        titleView.setText("آوا");
        titleView.setTextColor(Color.WHITE);
        titleView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        titleView.setTypeface(Typeface.DEFAULT_BOLD);
        LinearLayout.LayoutParams titleLp = new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f);
        titleView.setLayoutParams(titleLp);
        header.addView(titleView);

        statusBadgeView = new TextView(context);
        statusBadgeView.setText("در حال گوش دادن...");
        statusBadgeView.setTextColor(Color.parseColor("#7DD3FC"));
        statusBadgeView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        statusBadgeView.setPadding(dp(10), dp(4), dp(10), dp(4));
        GradientDrawable badgeBg = new GradientDrawable();
        badgeBg.setCornerRadius(dp(12));
        badgeBg.setColor(Color.parseColor("#2638BDF8"));
        statusBadgeView.setBackground(badgeBg);
        header.addView(statusBadgeView);

        TextView closeBtn = new TextView(context);
        closeBtn.setText("✕");
        closeBtn.setTextColor(Color.parseColor("#94A3B8"));
        closeBtn.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16);
        closeBtn.setPadding(dp(12), dp(2), dp(4), dp(2));
        closeBtn.setOnClickListener(v -> {
            hideCard();
            if (listener != null) {
                listener.onCloseRequested();
            }
        });
        header.addView(closeBtn);
        root.addView(header);

        // Transcript area (hidden cleanly when showText == false)
        textContainer = new LinearLayout(context);
        textContainer.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams tcLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        tcLp.topMargin = dp(10);
        textContainer.setLayoutParams(tcLp);

        ScrollView scroll = new ScrollView(context);
        LinearLayout.LayoutParams scrollLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        scroll.setLayoutParams(scrollLp);

        LinearLayout textInner = new LinearLayout(context);
        textInner.setOrientation(LinearLayout.VERTICAL);

        userTextView = new TextView(context);
        userTextView.setTextColor(Color.parseColor("#93C5FD"));
        userTextView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        userTextView.setMaxLines(3);
        userTextView.setEllipsize(TextUtils.TruncateAt.END);
        textInner.addView(userTextView);

        assistantTextView = new TextView(context);
        assistantTextView.setTextColor(Color.parseColor("#F8FAFC"));
        assistantTextView.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        assistantTextView.setMaxLines(5);
        assistantTextView.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams aLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        aLp.topMargin = dp(4);
        assistantTextView.setLayoutParams(aLp);
        textInner.addView(assistantTextView);

        scroll.addView(textInner);
        textContainer.addView(scroll);
        root.addView(textContainer);

        // Footer toggle: نمایش متن / عدم نمایش متن
        LinearLayout footer = new LinearLayout(context);
        footer.setOrientation(LinearLayout.HORIZONTAL);
        footer.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams fLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        fLp.topMargin = dp(10);
        footer.setLayoutParams(fLp);

        TextView toggleLabel = new TextView(context);
        toggleLabel.setText("نمایش متن");
        toggleLabel.setTextColor(Color.parseColor("#CBD5E1"));
        toggleLabel.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        toggleLabel.setLayoutParams(new LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        footer.addView(toggleLabel);

        showTextSwitch = new Switch(context);
        updatingSwitchInternally = true;
        showTextSwitch.setChecked(showText);
        updatingSwitchInternally = false;
        showTextSwitch.setOnCheckedChangeListener((CompoundButton btn, boolean isChecked) -> {
            if (updatingSwitchInternally) return;
            this.showText = isChecked;
            saveShowTextPref(isChecked);
            applyTextVisibilityUi();
            if (listener != null) {
                listener.onShowTextChanged(isChecked);
            }
        });
        footer.addView(showTextSwitch);
        root.addView(footer);

        return root;
    }

    private void updateStatusUi(String mode, String statusText) {
        this.currentMode = mode == null ? "listening" : mode;
        if (statusBadgeView != null && statusText != null) {
            statusBadgeView.setText(statusText);
        }
        if (orbView != null) {
            GradientDrawable orbBg = new GradientDrawable();
            orbBg.setShape(GradientDrawable.OVAL);
            int color;
            switch (this.currentMode) {
                case "processing":
                    color = Color.parseColor("#F59E0B");
                    break;
                case "speaking":
                    color = Color.parseColor("#38BDF8");
                    break;
                case "unavailable":
                    color = Color.parseColor("#EF4444");
                    break;
                case "listening":
                default:
                    color = Color.parseColor("#10B981");
                    break;
            }
            orbBg.setColor(color);
            orbView.setBackground(orbBg);
        }
    }

    private void applyTextVisibilityUi() {
        if (textContainer == null) return;
        if (!showText) {
            textContainer.setVisibility(View.GONE);
            return;
        }
        boolean hasUser = !lastUserText.isEmpty();
        boolean hasAssistant = !lastAssistantText.isEmpty();
        if (!hasUser && !hasAssistant) {
            textContainer.setVisibility(View.GONE);
            return;
        }
        textContainer.setVisibility(View.VISIBLE);
        if (userTextView != null) {
            userTextView.setVisibility(hasUser ? View.VISIBLE : View.GONE);
            userTextView.setText(hasUser ? ("شما: " + lastUserText) : "");
        }
        if (assistantTextView != null) {
            assistantTextView.setVisibility(hasAssistant ? View.VISIBLE : View.GONE);
            assistantTextView.setText(hasAssistant ? ("آوا: " + lastAssistantText) : "");
        }
    }

    private int dp(int value) {
        return Math.round(TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, value, context.getResources().getDisplayMetrics()));
    }
}
