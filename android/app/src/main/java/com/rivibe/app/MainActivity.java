package com.rivibe.app;

import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.os.Bundle;
import androidx.annotation.NonNull;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.rivibe.app.nativeaudio.RiVibeFlutterAudioBridge;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;

/**
 * Main Flutter host Activity wiring edge-to-edge dark obsidian chrome
 * and registering the native Media3 + Innertube audio platform channels.
 */
public class MainActivity extends FlutterActivity {

    private RiVibeFlutterAudioBridge audioBridge;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        getWindow().setBackgroundDrawable(new ColorDrawable(Color.parseColor("#090b10")));
        getWindow().getDecorView().setBackgroundColor(Color.parseColor("#090b10"));

        WindowInsetsControllerCompat insetsController =
                WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        if (insetsController != null) {
            insetsController.setAppearanceLightStatusBars(false);
            insetsController.setAppearanceLightNavigationBars(false);
        }
    }

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        audioBridge = new RiVibeFlutterAudioBridge(this, flutterEngine);
    }

    @Override
    protected void onDestroy() {
        if (audioBridge != null) {
            audioBridge.dispose();
            audioBridge = null;
        }
        super.onDestroy();
    }
}
