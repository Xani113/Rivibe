package com.rivibe.app;

import android.content.Intent;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.os.Build;
import android.os.Bundle;
import android.view.WindowManager;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.rivibe.app.nativeaudio.RiVibeFlutterAudioBridge;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * Main Flutter host Activity wiring edge-to-edge dark obsidian chrome,
 * consistent display-cutout handling, incoming VIEW/SEND deep links,
 * and the Media3 + Innertube bridge.
 */
public class MainActivity extends FlutterActivity {

    private static final String INTENTS_CHANNEL = "com.rivibe.app/intents";

    private RiVibeFlutterAudioBridge audioBridge;
    @Nullable
    private MethodChannel intentsChannel;
    @Nullable
    private String pendingSharedText;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            WindowManager.LayoutParams lp = getWindow().getAttributes();
            lp.layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            getWindow().setAttributes(lp);
        }
        getWindow().setBackgroundDrawable(new ColorDrawable(Color.parseColor("#090b10")));
        getWindow().getDecorView().setBackgroundColor(Color.parseColor("#090b10"));

        WindowInsetsControllerCompat insetsController =
                WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        if (insetsController != null) {
            insetsController.setAppearanceLightStatusBars(false);
            insetsController.setAppearanceLightNavigationBars(false);
        }

        captureIntentText(getIntent(), false);
    }

    @Override
    protected void onNewIntent(@NonNull Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        captureIntentText(intent, true);
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        audioBridge = new RiVibeFlutterAudioBridge(this, flutterEngine);
        intentsChannel = new MethodChannel(
                flutterEngine.getDartExecutor().getBinaryMessenger(),
                INTENTS_CHANNEL
        );
        intentsChannel.setMethodCallHandler((call, result) -> {
            if ("getInitialSharedText".equals(call.method)) {
                String value = pendingSharedText;
                pendingSharedText = null;
                result.success(value);
            } else {
                result.notImplemented();
            }
        });
    }

    private void captureIntentText(@Nullable Intent intent, boolean emitLive) {
        if (intent == null) return;
        String action = intent.getAction();
        String extracted = null;
        if (Intent.ACTION_VIEW.equals(action)) {
            extracted = intent.getDataString();
        } else if (Intent.ACTION_SEND.equals(action) && "text/plain".equals(intent.getType())) {
            CharSequence shared = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
            if (shared != null) {
                extracted = shared.toString();
            }
        }
        if (extracted == null) return;
        String trimmed = extracted.trim();
        if (trimmed.isEmpty()) return;

        if (emitLive && intentsChannel != null) {
            intentsChannel.invokeMethod("onSharedText", trimmed);
        } else {
            pendingSharedText = trimmed;
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (audioBridge != null && audioBridge.handleActivityResult(requestCode, resultCode, data)) {
            return;
        }
        super.onActivityResult(requestCode, resultCode, data);
    }

    @Override
    public void onRequestPermissionsResult(
            int requestCode,
            @NonNull String[] permissions,
            @NonNull int[] grantResults
    ) {
        if (audioBridge != null
                && audioBridge.handleRequestPermissionsResult(requestCode, permissions, grantResults)) {
            return;
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
    }

    @Override
    protected void onDestroy() {
        if (intentsChannel != null) {
            intentsChannel.setMethodCallHandler(null);
            intentsChannel = null;
        }
        if (audioBridge != null) {
            audioBridge.dispose();
            audioBridge = null;
        }
        super.onDestroy();
    }
}
