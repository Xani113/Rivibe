package com.rivibe.app.nativeaudio;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.MutableContextWrapper;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.ConsoleMessage;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.io.IOException;
import java.io.InputStream;
import java.lang.ref.WeakReference;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArraySet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Hosts an invisible 1x1 official YouTube IFrame Player API WebView with a valid HTTPS
 * asset origin (`https://appassets.androidplatform.net`) and two-way JS bridge.
 * Acts as a resilient Media3 fallback engine when all Innertube audio extractors fail.
 */
public final class YouTubeIframeEngine {

    public static final int YT_STATE_UNSTARTED = -1;
    public static final int YT_STATE_ENDED = 0;
    public static final int YT_STATE_PLAYING = 1;
    public static final int YT_STATE_PAUSED = 2;
    public static final int YT_STATE_BUFFERING = 3;
    public static final int YT_STATE_CUED = 5;

    private static final String VIRTUAL_ORIGIN = "https://appassets.androidplatform.net";
    private static final String PLAYER_ASSET_NAME = "youtube_iframe_player.html";
    private static final String PLAYER_URL = VIRTUAL_ORIGIN + "/assets/" + PLAYER_ASSET_NAME;
    private static final Pattern VIDEO_ID_PATTERN = Pattern.compile("^[A-Za-z0-9_-]{11}$");
    private static final Pattern URL_VIDEO_ID_PATTERN = Pattern.compile(
            "(?:[?&]v=|youtu\\.be/|/embed/|/shorts/)([A-Za-z0-9_-]{11})"
    );

    public interface Listener {
        void onIframeReady();
        void onIframeStateChanged(int ytState, double currentTimeSec, double durationSec);
        void onIframeTimeUpdate(double currentTimeSec, double durationSec, double loadedFraction);
        void onIframeError(int errorCode, String message);
    }

    private static volatile YouTubeIframeEngine instance;

    private final Context appContext;
    private final MutableContextWrapper webContextWrapper;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final CopyOnWriteArraySet<Listener> listeners = new CopyOnWriteArraySet<>();

    @Nullable
    private WebView webView;
    @Nullable
    private FrameLayout hostContainer;
    private WeakReference<Activity> attachedActivity = new WeakReference<>(null);
    private boolean pageNavigationStarted = false;
    private boolean domReady = false;
    private boolean hasPendingLoad = false;
    private String pendingVideoId = "";
    private double pendingStartSec = 0.0;
    private boolean pendingAutoplay = false;
    private String activeVideoId = "";
    private float targetVolume = 1.0f;
    private int lastDispatchedVolumePct = -1;
    private float targetRate = 1.0f;

    private YouTubeIframeEngine(@NonNull Context context) {
        this.appContext = context.getApplicationContext();
        this.webContextWrapper = new MutableContextWrapper(this.appContext);
    }

    public static YouTubeIframeEngine getInstance(@NonNull Context context) {
        if (instance == null) {
            synchronized (YouTubeIframeEngine.class) {
                if (instance == null) {
                    instance = new YouTubeIframeEngine(context);
                }
            }
        }
        return instance;
    }

    public void addListener(@NonNull Listener listener) {
        listeners.add(listener);
    }

    public void removeListener(@NonNull Listener listener) {
        listeners.remove(listener);
    }

    public void attachToActivity(@Nullable Activity activity) {
        if (activity == null || activity.isFinishing() || activity.isDestroyed()) return;
        runOnMain(() -> {
            attachedActivity = new WeakReference<>(activity);
            webContextWrapper.setBaseContext(activity);
            if (hostContainer != null) {
                mountContainerIntoActivity(activity, hostContainer);
            }
        });
        mainHandler.postDelayed(() -> {
            Activity current = attachedActivity.get();
            if (current != null && !current.isFinishing() && !current.isDestroyed()) {
                ensureWebViewReady();
            }
        }, 800L);
    }

    public void detachFromActivity(@Nullable Activity activity) {
        runOnMain(() -> {
            Activity current = attachedActivity.get();
            if (activity != null && current != null && current != activity) {
                return;
            }
            if (hostContainer != null && hostContainer.getParent() instanceof ViewGroup parent) {
                parent.removeView(hostContainer);
            }
            attachedActivity = new WeakReference<>(null);
            webContextWrapper.setBaseContext(appContext);
            // Keep WebView active for background/screen-off audio playback.
            if (webView != null) {
                webView.onResume();
                webView.resumeTimers();
            }
        });
    }

    public void loadVideo(@NonNull String videoId, double startSec, boolean autoplay) {
        String cleanVid = extractCleanVideoId(videoId);
        double safeStart = Double.isFinite(startSec) ? Math.max(0.0, startSec) : 0.0;
        if (cleanVid.isEmpty()) {
            runOnMain(() -> {
                for (Listener l : listeners) {
                    l.onIframeError(2, describeIframeError(2));
                }
            });
            return;
        }
        runOnMain(() -> {
            activeVideoId = cleanVid;
            pendingVideoId = cleanVid;
            pendingStartSec = safeStart;
            pendingAutoplay = autoplay;
            hasPendingLoad = true;
            ensureWebViewReady();
            flushPendingIfDomReady();
        });
    }

    public void play() {
        runOnMain(() -> {
            ensureWebViewReady();
            if (webView != null) {
                webView.onResume();
                webView.resumeTimers();
            }
            if (hasPendingLoad) {
                pendingAutoplay = true;
                flushPendingIfDomReady();
                return;
            }
            if (domReady && !activeVideoId.isEmpty()) {
                evalJs("window.rivibeIframe && window.rivibeIframe.play();");
            }
        });
    }

    public void pause() {
        runOnMain(() -> {
            if (hasPendingLoad) {
                pendingAutoplay = false;
            }
            if (domReady) {
                evalJs("window.rivibeIframe && window.rivibeIframe.pause();");
            }
        });
    }

    public void stop() {
        runOnMain(() -> {
            hasPendingLoad = false;
            pendingVideoId = "";
            pendingAutoplay = false;
            activeVideoId = "";
            if (domReady) {
                evalJs("window.rivibeIframe && window.rivibeIframe.stop();");
            }
        });
    }

    public void seekTo(double seconds) {
        double safe = Math.max(0.0, Double.isFinite(seconds) ? seconds : 0.0);
        runOnMain(() -> {
            if (hasPendingLoad) {
                pendingStartSec = safe;
            }
            if (domReady && !activeVideoId.isEmpty()) {
                evalJs("window.rivibeIframe && window.rivibeIframe.seekTo(" + safe + ");");
            }
        });
    }

    public void setVolume(float volume0to1) {
        float clamped = Float.isFinite(volume0to1) ? Math.max(0f, Math.min(1f, volume0to1)) : 1f;
        runOnMain(() -> {
            targetVolume = clamped;
            if (domReady) {
                int pct = Math.round(clamped * 100f);
                if (pct != lastDispatchedVolumePct) {
                    lastDispatchedVolumePct = pct;
                    evalJs("window.rivibeIframe && window.rivibeIframe.setVolume(" + pct + ");");
                }
            }
        });
    }

    public void setPlaybackRate(float rate) {
        float safe = Float.isFinite(rate) ? Math.max(0.25f, Math.min(2.0f, rate)) : 1.0f;
        runOnMain(() -> {
            targetRate = safe;
            if (domReady) {
                evalJs("window.rivibeIframe && window.rivibeIframe.setPlaybackRate(" + safe + ");");
            }
        });
    }

    public void release() {
        runOnMain(() -> {
            if (hostContainer != null && hostContainer.getParent() instanceof ViewGroup parent) {
                parent.removeView(hostContainer);
            }
            if (webView != null) {
                try {
                    webView.loadUrl("about:blank");
                    webView.stopLoading();
                    webView.clearCache(true);
                    webView.clearHistory();
                    webView.destroy();
                } catch (RuntimeException ignored) {}
                webView = null;
            }
            hostContainer = null;
            pageNavigationStarted = false;
            domReady = false;
            lastDispatchedVolumePct = -1;
            hasPendingLoad = false;
            pendingVideoId = "";
            pendingAutoplay = false;
            activeVideoId = "";
        });
    }

    public void clearWebCache() {
        runOnMain(() -> {
            if (webView != null) {
                try {
                    webView.clearCache(true);
                } catch (RuntimeException ignored) {}
            }
        });
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void ensureWebViewReady() {
        if (webView == null) {
            WebView wv = new WebView(webContextWrapper) {
                @Override
                protected void onWindowVisibilityChanged(int visibility) {
                    // Keep media pipeline active when backgrounded or screen is locked during playback.
                    if (!activeVideoId.isEmpty() || hasPendingLoad) {
                        super.onWindowVisibilityChanged(View.VISIBLE);
                    } else {
                        super.onWindowVisibilityChanged(visibility);
                    }
                }
            };
            WebSettings settings = wv.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setMediaPlaybackRequiresUserGesture(false);
            settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
            settings.setMixedContentMode(WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE);

            CookieManager cookies = CookieManager.getInstance();
            cookies.setAcceptCookie(true);
            cookies.setAcceptThirdPartyCookies(wv, true);

            wv.setLayerType(View.LAYER_TYPE_HARDWARE, null);
            wv.setFocusable(false);
            wv.setFocusableInTouchMode(false);
            wv.setClickable(false);
            wv.setAlpha(1.0f);

            wv.addJavascriptInterface(new JsBridge(), "RiVibeBridge");
            wv.setWebChromeClient(new WebChromeClient() {
                @Override
                public boolean onConsoleMessage(ConsoleMessage consoleMessage) {
                    return true;
                }
            });
            wv.setWebViewClient(new WebViewClient() {
                @Nullable
                @Override
                public WebResourceResponse shouldInterceptRequest(
                        WebView view,
                        WebResourceRequest request
                ) {
                    String url = request != null && request.getUrl() != null
                            ? request.getUrl().toString()
                            : "";
                    if (url.startsWith(VIRTUAL_ORIGIN + "/assets/")) {
                        try {
                            InputStream is = appContext.getAssets().open(PLAYER_ASSET_NAME);
                            Map<String, String> headers = new HashMap<>();
                            headers.put("Referrer-Policy", "strict-origin-when-cross-origin");
                            headers.put("Cache-Control", "no-store");
                            return new WebResourceResponse(
                                    "text/html",
                                    "utf-8",
                                    200,
                                    "OK",
                                    headers,
                                    is
                            );
                        } catch (IOException ignored) {}
                    }
                    return super.shouldInterceptRequest(view, request);
                }

                @Override
                public void onPageFinished(WebView view, String url) {
                    if (url != null && url.startsWith(VIRTUAL_ORIGIN)) {
                        domReady = true;
                        flushPendingIfDomReady();
                    }
                }
            });

            int playerSizePx = computeEmbedSizePx();
            FrameLayout container = new FrameLayout(webContextWrapper);
            // Non-zero View alpha + >=240dp CSS viewport avoids Chromium/YouTube invisible-player culling,
            // while CSS opacity: 0.02 + placing behind FlutterView keeps screen 100% opaque to the user.
            container.setAlpha(0.1f);
            container.setClickable(false);
            container.setFocusable(false);
            container.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
            container.addView(wv, new FrameLayout.LayoutParams(playerSizePx, playerSizePx));
            container.measure(
                    View.MeasureSpec.makeMeasureSpec(playerSizePx, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(playerSizePx, View.MeasureSpec.EXACTLY)
            );
            container.layout(0, 0, playerSizePx, playerSizePx);

            this.webView = wv;
            this.hostContainer = container;

            Activity act = attachedActivity.get();
            if (act != null && !act.isFinishing() && !act.isDestroyed()) {
                mountContainerIntoActivity(act, container);
            }
        } else {
            Activity act = attachedActivity.get();
            if (act != null && !act.isFinishing() && !act.isDestroyed() && hostContainer != null) {
                mountContainerIntoActivity(act, hostContainer);
            }
        }

        if (webView != null) {
            webView.onResume();
            webView.resumeTimers();
            if (!pageNavigationStarted) {
                pageNavigationStarted = true;
                domReady = false;
                lastDispatchedVolumePct = -1;
                webView.loadUrl(PLAYER_URL);
            }
        }
    }

    private int computeEmbedSizePx() {
        float density = appContext.getResources().getDisplayMetrics().density;
        float safeDensity = density > 0f ? density : 2.0f;
        return Math.max(240, Math.round(240f * safeDensity));
    }

    private void mountContainerIntoActivity(@NonNull Activity activity, @NonNull FrameLayout container) {
        View root = activity.findViewById(android.R.id.content);
        if (!(root instanceof ViewGroup contentGroup)) return;
        if (container.getParent() == contentGroup) return;
        if (container.getParent() instanceof ViewGroup oldParent) {
            oldParent.removeView(container);
        }
        int playerSizePx = computeEmbedSizePx();
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(playerSizePx, playerSizePx);
        container.setAlpha(0.1f);
        container.setTranslationX(0f);
        contentGroup.addView(container, 0, lp);
    }

    private void flushPendingIfDomReady() {
        if (!domReady || webView == null) return;
        int pct = Math.round(targetVolume * 100f);
        lastDispatchedVolumePct = pct;
        evalJs("if(window.rivibeIframe){"
                + "window.rivibeIframe.setVolume(" + pct + ");"
                + "window.rivibeIframe.setPlaybackRate(" + targetRate + ");"
                + "}");
        if (hasPendingLoad && !pendingVideoId.isEmpty()) {
            String escapedVid = pendingVideoId.replace("'", "");
            double safeStart = Math.max(0.0, pendingStartSec);
            boolean auto = pendingAutoplay;
            hasPendingLoad = false;
            evalJs("window.rivibeIframe && window.rivibeIframe.loadVideo('"
                    + escapedVid + "', " + safeStart + ", " + auto + ");");
        }
    }

    private void evalJs(@NonNull String script) {
        if (webView != null && domReady) {
            webView.evaluateJavascript(script, null);
        }
    }

    /**
     * Normalizes a raw track ID, `yt-` prefixed ID, or YouTube URL into an 11-char YouTube video ID.
     * Returns empty string when the input does not represent a valid YouTube video ID.
     */
    @NonNull
    public static String extractCleanVideoId(@Nullable String raw) {
        if (raw == null) return "";
        String clean = raw.replace("yt-", "").trim();
        if (clean.isEmpty()) return "";
        if (VIDEO_ID_PATTERN.matcher(clean).matches()) {
            return clean;
        }
        Matcher matcher = URL_VIDEO_ID_PATTERN.matcher(clean);
        if (matcher.find()) {
            return matcher.group(1);
        }
        try {
            Uri uri = Uri.parse(clean);
            String queryVid = uri.getQueryParameter("v");
            if (queryVid != null && VIDEO_ID_PATTERN.matcher(queryVid.trim()).matches()) {
                return queryVid.trim();
            }
            String seg = uri.getLastPathSegment();
            if (seg != null && VIDEO_ID_PATTERN.matcher(seg.trim()).matches()) {
                return seg.trim();
            }
        } catch (RuntimeException ignored) {}
        return "";
    }

    private void runOnMain(@NonNull Runnable r) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            r.run();
        } else {
            mainHandler.post(r);
        }
    }

    public static String describeIframeError(int errorCode) {
        return switch (errorCode) {
            case 2 -> "Invalid YouTube video ID for embedded playback";
            case 5 -> "HTML5 player playback error inside WebView";
            case 100 -> "This video is unavailable or removed";
            case 101, 150, 152 ->
                    "Track owner disabled external playback (YouTube embed restriction Error " + errorCode + ")";
            case 153 -> "YouTube embedded player configuration/origin error (153)";
            default -> "Embedded YouTube playback failed (code " + errorCode + ")";
        };
    }

    private final class JsBridge {
        @JavascriptInterface
        public void onDomLoaded() {
            mainHandler.post(() -> {
                domReady = true;
                flushPendingIfDomReady();
            });
        }

        @JavascriptInterface
        public void onReady() {
            mainHandler.post(() -> {
                domReady = true;
                flushPendingIfDomReady();
                for (Listener l : listeners) {
                    l.onIframeReady();
                }
            });
        }

        @JavascriptInterface
        public void onStateChange(int ytState, double currentTimeSec, double durationSec) {
            mainHandler.post(() -> {
                for (Listener l : listeners) {
                    l.onIframeStateChanged(ytState, currentTimeSec, durationSec);
                }
            });
        }

        @JavascriptInterface
        public void onTimeUpdate(double currentTimeSec, double durationSec, double loadedFraction) {
            mainHandler.post(() -> {
                for (Listener l : listeners) {
                    l.onIframeTimeUpdate(currentTimeSec, durationSec, loadedFraction);
                }
            });
        }

        @JavascriptInterface
        public void onError(int errorCode) {
            String msg = describeIframeError(errorCode);
            mainHandler.post(() -> {
                for (Listener l : listeners) {
                    l.onIframeError(errorCode, msg);
                }
            });
        }
    }
}
