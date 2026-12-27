package com.smartbuilding.ava;

import android.content.Context;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import java.util.HashMap;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMessageCodec;
import io.flutter.plugin.platform.PlatformView;
import io.flutter.plugin.platform.PlatformViewFactory;

/**
 * Built-in Android WebView PlatformView for the /admin panel.
 * Avoids external Gradle plugin dependencies and inherits the app's Wi-Fi binding.
 */
public class AvaAdminWebViewFactory extends PlatformViewFactory {
    public static final String VIEW_TYPE = "com.smartbuilding.ava/admin_webview";

    private final BinaryMessenger messenger;

    public AvaAdminWebViewFactory(BinaryMessenger messenger) {
        super(StandardMessageCodec.INSTANCE);
        this.messenger = messenger;
    }

    @NonNull
    @Override
    public PlatformView create(@NonNull Context context, int viewId, @Nullable Object args) {
        String initialUrl = "";
        if (args instanceof Map) {
            Object u = ((Map<?, ?>) args).get("url");
            if (u != null) initialUrl = u.toString();
        }
        return new AvaAdminPlatformView(context, messenger, viewId, initialUrl);
    }

    private static class AvaAdminPlatformView implements PlatformView {
        private final WebView webView;
        private final MethodChannel channel;
        private final String allowedScheme;
        private final String allowedHost;
        private final int allowedPort;

        private static int effectivePort(Uri uri) {
            if (uri.getPort() > 0) return uri.getPort();
            return "https".equalsIgnoreCase(uri.getScheme()) ? 443 : 80;
        }

        private boolean isAllowedAdminUrl(@Nullable String rawUrl) {
            if (rawUrl == null || rawUrl.trim().isEmpty()) return false;
            Uri parsed = Uri.parse(rawUrl.trim());
            String scheme = parsed.getScheme();
            String host = parsed.getHost();
            if (scheme == null || host == null || host.isEmpty()) return false;
            if (!"http".equalsIgnoreCase(scheme) && !"https".equalsIgnoreCase(scheme)) return false;
            if (allowedHost != null && !allowedHost.isEmpty()) {
                return allowedScheme.equalsIgnoreCase(scheme)
                        && allowedHost.equalsIgnoreCase(host)
                        && allowedPort == effectivePort(parsed);
            }
            return true;
        }

        AvaAdminPlatformView(Context context, BinaryMessenger messenger, int viewId, String initialUrl) {
            Uri initialUri = initialUrl != null && !initialUrl.trim().isEmpty()
                    ? Uri.parse(initialUrl.trim())
                    : null;
            if (initialUri != null
                    && ("http".equalsIgnoreCase(initialUri.getScheme())
                        || "https".equalsIgnoreCase(initialUri.getScheme()))
                    && initialUri.getHost() != null
                    && !initialUri.getHost().isEmpty()) {
                this.allowedScheme = initialUri.getScheme().toLowerCase();
                this.allowedHost = initialUri.getHost();
                this.allowedPort = effectivePort(initialUri);
            } else {
                this.allowedScheme = "";
                this.allowedHost = "";
                this.allowedPort = -1;
            }
            this.channel = new MethodChannel(messenger, VIEW_TYPE + "_" + viewId);
            this.webView = new WebView(context);
            this.webView.setBackgroundColor(Color.parseColor("#0B1120"));

            WebSettings settings = this.webView.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                settings.setMixedContentMode(WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE);
            }

            CookieManager.getInstance().setAcceptCookie(true);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                CookieManager.getInstance().setAcceptThirdPartyCookies(this.webView, true);
            }

            this.webView.setWebChromeClient(new WebChromeClient());
            this.webView.setWebViewClient(new WebViewClient() {
                @Override
                public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                    String target = (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP && request != null && request.getUrl() != null)
                            ? request.getUrl().toString()
                            : null;
                    return !isAllowedAdminUrl(target);
                }

                @Override
                public boolean shouldOverrideUrlLoading(WebView view, String url) {
                    return !isAllowedAdminUrl(url);
                }

                @Override
                public void onPageStarted(WebView view, String url, android.graphics.Bitmap favicon) {
                    Map<String, Object> ev = new HashMap<>();
                    ev.put("url", url != null ? url : "");
                    channel.invokeMethod("onPageStarted", ev);
                }

                @Override
                public void onPageFinished(WebView view, String url) {
                    Map<String, Object> ev = new HashMap<>();
                    ev.put("url", url != null ? url : "");
                    channel.invokeMethod("onPageFinished", ev);
                }

                @Override
                public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                            && request != null && request.isForMainFrame()) {
                        Map<String, Object> ev = new HashMap<>();
                        ev.put("description", error != null && error.getDescription() != null
                                ? error.getDescription().toString()
                                : "خطا در بارگذاری صفحه مدیریت");
                        channel.invokeMethod("onError", ev);
                    }
                }
            });

            this.channel.setMethodCallHandler((call, result) -> {
                switch (call.method) {
                    case "reload":
                        webView.reload();
                        result.success(null);
                        break;
                    case "loadUrl":
                        String url = call.argument("url");
                        if (isAllowedAdminUrl(url)) {
                            webView.loadUrl(url.trim());
                        }
                        result.success(null);
                        break;
                    case "canGoBack":
                        result.success(webView.canGoBack());
                        break;
                    case "goBack":
                        if (webView.canGoBack()) {
                            webView.goBack();
                        }
                        result.success(null);
                        break;
                    default:
                        result.notImplemented();
                        break;
                }
            });

            if (isAllowedAdminUrl(initialUrl)) {
                this.webView.loadUrl(initialUrl.trim());
            }
        }

        @NonNull
        @Override
        public View getView() {
            return webView;
        }

        @Override
        public void dispose() {
            channel.setMethodCallHandler(null);
            webView.stopLoading();
            webView.destroy();
        }
    }
}
