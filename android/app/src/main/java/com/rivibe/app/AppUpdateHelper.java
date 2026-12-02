package com.rivibe.app;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.core.content.FileProvider;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.TimeUnit;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;

/**
 * Queries installed APK version/ABI info and performs in-place HTTPS APK
 * downloads and FileProvider installation intents.
 */
public final class AppUpdateHelper {

    private static final OkHttpClient CLIENT = new OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(120, TimeUnit.SECONDS)
            .followRedirects(true)
            .build();

    private AppUpdateHelper() {}

    @NonNull
    public static Map<String, Object> getAppBuildInfo(@NonNull Context context) {
        Map<String, Object> map = new HashMap<>();
        String versionName = "1.0.0";
        long versionCode = 1L;
        long lastUpdateTimeMs = 0L;
        try {
            PackageManager pm = context.getPackageManager();
            PackageInfo info = pm.getPackageInfo(context.getPackageName(), 0);
            if (info.versionName != null) {
                versionName = info.versionName;
            }
            lastUpdateTimeMs = info.lastUpdateTime;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                versionCode = info.getLongVersionCode();
            } else {
                @SuppressWarnings("deprecation")
                int legacyCode = info.versionCode;
                versionCode = legacyCode;
            }
        } catch (PackageManager.NameNotFoundException ignored) {}

        map.put("versionName", versionName);
        map.put("versionCode", versionCode);
        map.put("lastUpdateTimeMs", lastUpdateTimeMs);
        map.put("packageName", context.getPackageName());
        map.put("supportedAbis", Arrays.asList(Build.SUPPORTED_ABIS));
        return map;
    }

    @NonNull
    public static String downloadAndInstallApk(
            @NonNull Context context,
            @Nullable Activity activity,
            @NonNull String downloadUrl
    ) throws IOException {
        if (!downloadUrl.startsWith("https://")) {
            throw new IllegalArgumentException("Update URL must use HTTPS");
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                && !context.getPackageManager().canRequestPackageInstalls()) {
            Intent permIntent = new Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + context.getPackageName())
            );
            permIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            if (activity != null) {
                activity.startActivity(permIntent);
            } else {
                context.startActivity(permIntent);
            }
            return "permission_required";
        }

        File updatesDir = new File(context.getCacheDir(), "updates");
        if (!updatesDir.exists() && !updatesDir.mkdirs()) {
            throw new IOException("Unable to create updates cache directory");
        }
        File partFile = new File(updatesDir, "rivibe-update.apk.part");
        File apkFile = new File(updatesDir, "rivibe-update.apk");

        Request req = new Request.Builder()
                .url(downloadUrl)
                .header("Accept", "application/octet-stream")
                .build();

        try (Response resp = CLIENT.newCall(req).execute()) {
            if (!resp.isSuccessful()) {
                throw new IOException("Download failed with HTTP " + resp.code());
            }
            ResponseBody body = resp.body();
            if (body == null) {
                throw new IOException("Empty update response");
            }
            try (InputStream in = body.byteStream();
                 FileOutputStream out = new FileOutputStream(partFile)) {
                byte[] buffer = new byte[16 * 1024];
                int read;
                while ((read = in.read(buffer)) != -1) {
                    out.write(buffer, 0, read);
                }
                out.flush();
            }
        }

        if (partFile.length() < 1024 * 100) {
            //noinspection ResultOfMethodCallIgnored
            partFile.delete();
            throw new IOException("Downloaded APK is incomplete");
        }

        if (apkFile.exists()) {
            //noinspection ResultOfMethodCallIgnored
            apkFile.delete();
        }
        if (!partFile.renameTo(apkFile)) {
            throw new IOException("Failed to finalize downloaded APK");
        }

        String preflightStatus = validateApkAgainstInstalled(context, apkFile);
        if (preflightStatus != null) {
            //noinspection ResultOfMethodCallIgnored
            apkFile.delete();
            return preflightStatus;
        }

        Uri contentUri = FileProvider.getUriForFile(
                context,
                context.getPackageName() + ".fileprovider",
                apkFile
        );
        Intent installIntent = new Intent(Intent.ACTION_VIEW);
        installIntent.setDataAndType(contentUri, "application/vnd.android.package-archive");
        installIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
        if (activity != null) {
            activity.startActivity(installIntent);
        } else {
            context.startActivity(installIntent);
        }
        return "installer_launched";
    }

    @Nullable
    private static String validateApkAgainstInstalled(
            @NonNull Context context,
            @NonNull File apkFile
    ) {
        try {
            PackageManager pm = context.getPackageManager();
            int flags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                    ? PackageManager.GET_SIGNING_CERTIFICATES
                    : getLegacySignaturesFlag();

            PackageInfo installed = pm.getPackageInfo(context.getPackageName(), flags);
            PackageInfo archive = pm.getPackageArchiveInfo(apkFile.getAbsolutePath(), flags);
            if (archive == null) {
                return "invalid_apk";
            }
            if (archive.packageName != null && !archive.packageName.equals(context.getPackageName())) {
                return "signature_mismatch";
            }

            long installedCode = readLongVersionCode(installed);
            long archiveCode = readLongVersionCode(archive);
            if (archiveCode > 0 && installedCode > 0 && archiveCode < installedCode) {
                return "older_version";
            }

            Set<String> installedDigests = extractSignerSha256(installed);
            Set<String> archiveDigests = extractSignerSha256(archive);
            if (!installedDigests.isEmpty() && !archiveDigests.isEmpty()) {
                boolean matches = false;
                for (String digest : archiveDigests) {
                    if (installedDigests.contains(digest)) {
                        matches = true;
                        break;
                    }
                }
                if (!matches) {
                    return "signature_mismatch";
                }
            }
            return null;
        } catch (Exception ignored) {
            return "invalid_apk";
        }
    }

    @SuppressWarnings("deprecation")
    private static int getLegacySignaturesFlag() {
        return PackageManager.GET_SIGNATURES;
    }

    private static long readLongVersionCode(@NonNull PackageInfo info) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            return info.getLongVersionCode();
        }
        @SuppressWarnings("deprecation")
        int legacy = info.versionCode;
        return legacy;
    }

    @NonNull
    private static Set<String> extractSignerSha256(@NonNull PackageInfo info) {
        Set<String> out = new HashSet<>();
        Signature[] sigs = null;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            SigningInfo signingInfo = info.signingInfo;
            if (signingInfo != null) {
                sigs = signingInfo.hasMultipleSigners()
                        ? signingInfo.getApkContentsSigners()
                        : signingInfo.getSigningCertificateHistory();
            }
        }
        if (sigs == null || sigs.length == 0) {
            @SuppressWarnings("deprecation")
            Signature[] legacySigs = info.signatures;
            sigs = legacySigs;
        }
        if (sigs == null) return out;
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            for (Signature sig : sigs) {
                if (sig == null) continue;
                byte[] digest = md.digest(sig.toByteArray());
                StringBuilder hex = new StringBuilder(digest.length * 2);
                for (byte b : digest) {
                    hex.append(String.format("%02x", b));
                }
                out.add(hex.toString());
            }
        } catch (Exception ignored) {}
        return out;
    }
}
