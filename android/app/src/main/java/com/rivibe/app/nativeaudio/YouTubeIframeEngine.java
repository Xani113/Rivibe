package com.rivibe.app.nativeaudio;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.Context;
import android.content.MutableContextWrapper;
import android.os.Handler;
import android.os.Looper;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.ConsoleMessage;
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
import java.util.concurrent.CopyOnWriteArraySet;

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
    private boolean pageLoaded = false;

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
        String cleanVid = videoId.replace("yt-", "").trim();
        if (cleanVid.isEmpty()) return;
        double safeStart = Math.max(0.0, startSec);
        String escapedVid = cleanVid.replace("'", "");
        runOnMain(() -> {
            ensureWebViewReady();
            evalJs("window.rivibeIframe && window.rivibeIframe.loadVideo('"
                    + escapedVid + "', " + safeStart + ", " + autoplay + ");");
        });
    }

    public void play() {
        runOnMain(() -> {
            ensureWebViewReady();
            if (webView != null) {
                webView.onResume();
                webView.resumeTimers();
            }
            evalJs("window.rivibeIframe && window.rivibeIframe.play();");
        });
    }

    public void pause() {
        runOnMain(() -> evalJs("window.rivibeIframe && window.rivibeIframe.pause();"));
    }

    public void stop() {
        runOnMain(() -> evalJs("window.rivibeIframe && window.rivibeIframe.stop();"));
    }

    public void seekTo(double seconds) {
        double safe = Math.max(0.0, Double.isFinite(seconds) ? seconds : 0.0);
        runOnMain(() -> evalJs("window.rivibeIframe && window.rivibeIframe.seekTo(" + safe + ");"));
    }

    public void setVolume(float volume0to1) {
        float clamped = Float.isFinite(volume0to1) ? Math.max(0f, Math.min(1f, volume0to1)) : 1f;
        int pct = Math.round(clamped * 100f);
        runOnMain(() -> evalJs("window.rivibeIframe && window.rivibeIframe.setVolume(" + pct + ");"));
    }

    public void setPlaybackRate(float rate) {
        float safe = Float.isFinite(rate) ? Math.max(0.25f, Math.min(2.0f, rate)) : 1.0f;
        runOnMain(() -> evalJs("window.rivibeIframe && window.rivibeIframe.setPlaybackRate(" + safe + ");"));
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
                    webView.destroy();
                } catch (RuntimeException ignored) {}
                webView = null;
            }
            hostContainer = null;
            pageLoaded = false;
        });
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void ensureWebViewReady() {
        if (webView == null) {
            WebView wv = new WebView(webContextWrapper);
            WebSettings settings = wv.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setMediaPlaybackRequiresUserGesture(false);
            settings.setCacheMode(WebSettings.LOAD_DEFAULT);
            settings.setMixedContentMode(WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE);
            settings.setUserAgentString(YouTubeClientConfig.USER_AGENT_WEB);

            wv.setFocusable(false);
            wv.setFocusableInTouchMode(false);
            wv.setClickable(false);
            wv.setAlpha(0f);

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
                            return new WebResourceResponse("text/html", "utf-8", is);
                        } catch (IOException ignored) {}
                    }
                    return super.shouldInterceptRequest(view, request);
                }
            });

            FrameLayout container = new FrameLayout(webContextWrapper);
            container.setAlpha(0f);
            container.setClickable(false);
            container.setFocusable(false);
            container.addView(wv, new FrameLayout.LayoutParams(1, 1));
            container.measure(
                    View.MeasureSpec.makeMeasureSpec(1, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(1, View.MeasureSpec.EXACTLY)
            );
            container.layout(0, 0, 1, 1);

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
            if (!pageLoaded) {
                pageLoaded = true;
                webView.loadUrl(PLAYER_URL);
            }
        }
    }

    private void mountContainerIntoActivity(@NonNull Activity activity, @NonNull FrameLayout container) {
        View root = activity.findViewById(android.R.id.content);
        if (!(root instanceof ViewGroup contentGroup)) return;
        if (container.getParent() == contentGroup) return;
        if (container.getParent() instanceof ViewGroup oldParent) {
            oldParent.removeView(container);
        }
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(1, 1);
        container.setAlpha(0f);
        container.setTranslationX(-4f);
        contentGroup.addView(container, 0, lp);
    }

    private void evalJs(@NonNull String script) {
        if (webView != null && pageLoaded) {
            webView.evaluateJavascript(script, null);
        }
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
        public void onReady() {
            mainHandler.post(() -> {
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
