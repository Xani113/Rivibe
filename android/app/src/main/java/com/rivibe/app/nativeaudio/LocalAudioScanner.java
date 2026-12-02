package com.rivibe.app.nativeaudio;

import android.Manifest;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.provider.MediaStore;
import android.util.Size;
import androidx.core.content.ContextCompat;
import java.io.File;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Scans local device audio via Android MediaStore and caches compact album-art thumbnails
 * under cacheDir/local_art so Flutter renders offline covers cleanly without network access.
 */
public final class LocalAudioScanner {

    private LocalAudioScanner() {}

    public static String requiredPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return Manifest.permission.READ_MEDIA_AUDIO;
        }
        return Manifest.permission.READ_EXTERNAL_STORAGE;
    }

    public static boolean hasPermission(Context context) {
        if (context == null) return false;
        return ContextCompat.checkSelfPermission(context, requiredPermission())
                == PackageManager.PERMISSION_GRANTED;
    }

    public static List<Map<String, Object>> scanAudio(Context context, int limit) {
        List<Map<String, Object>> tracks = new ArrayList<>();
        if (context == null || !hasPermission(context)) {
            return tracks;
        }

        ContentResolver resolver = context.getContentResolver();
        File artDir = new File(context.getCacheDir(), "local_art");
        if (!artDir.exists()) {
            //noinspection ResultOfMethodCallIgnored
            artDir.mkdirs();
        }

        String[] projection = new String[]{
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.ALBUM_ID,
                MediaStore.Audio.Media.DURATION
        };
        String selection = MediaStore.Audio.Media.IS_MUSIC + " != 0 AND "
                + MediaStore.Audio.Media.DURATION + " >= 10000";
        String sortOrder = MediaStore.Audio.Media.DATE_MODIFIED + " DESC, "
                + MediaStore.Audio.Media.TITLE + " ASC";

        Set<Long> attemptedArt = new HashSet<>();

        try (Cursor cursor = resolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                null,
                sortOrder
        )) {
            if (cursor == null) return tracks;

            int idCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID);
            int titleCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE);
            int artistCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST);
            int albumCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM);
            int albumIdCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ID);
            int durCol = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION);

            while (cursor.moveToNext() && tracks.size() < limit) {
                long mediaId = cursor.getLong(idCol);
                String rawTitle = safeStr(cursor.getString(titleCol), "Unknown Track");
                String rawArtist = safeStr(cursor.getString(artistCol), "Unknown Artist");
                if ("<unknown>".equalsIgnoreCase(rawArtist)) {
                    rawArtist = "Local Audio";
                }
                String rawAlbum = safeStr(cursor.getString(albumCol), "On This Device");
                if ("<unknown>".equalsIgnoreCase(rawAlbum)) {
                    rawAlbum = "On This Device";
                }
                long albumId = cursor.getLong(albumIdCol);
                long durMs = cursor.getLong(durCol);
                int durationSec = Math.max(1, (int) Math.round(durMs / 1000.0));

                Uri contentUri = ContentUris.withAppendedId(
                        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                        mediaId
                );

                String artworkUrl = resolveAlbumArtFileUri(
                        resolver,
                        artDir,
                        contentUri,
                        albumId,
                        attemptedArt
                );

                Map<String, Object> dto = new HashMap<>();
                dto.put("id", "local-" + mediaId);
                dto.put("title", rawTitle);
                dto.put("artist", rawArtist);
                dto.put("album", rawAlbum);
                dto.put("artworkUrl", artworkUrl);
                dto.put("audioUrl", contentUri.toString());
                dto.put("durationSec", durationSec);
                tracks.add(dto);
            }
        } catch (Exception ignored) {
            // Fail cleanly without crashing if OEM MediaStore rejects a column.
        }
        return tracks;
    }

    private static String resolveAlbumArtFileUri(
            ContentResolver resolver,
            File artDir,
            Uri trackUri,
            long albumId,
            Set<Long> attemptedArt
    ) {
        if (albumId <= 0) return "";
        File outFile = new File(artDir, "alb_hd_" + albumId + ".jpg");
        if (outFile.exists() && outFile.length() > 0) {
            return Uri.fromFile(outFile).toString();
        }
        if (!attemptedArt.add(albumId)) {
            return "";
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                Bitmap bmp = resolver.loadThumbnail(trackUri, new Size(600, 600), null);
                try (FileOutputStream fos = new FileOutputStream(outFile)) {
                    bmp.compress(Bitmap.CompressFormat.JPEG, 92, fos);
                    fos.flush();
                }
                bmp.recycle();
                if (outFile.exists() && outFile.length() > 0) {
                    return Uri.fromFile(outFile).toString();
                }
            } catch (Exception ignored) {
                if (outFile.exists()) {
                    //noinspection ResultOfMethodCallIgnored
                    outFile.delete();
                }
            }
        }
        return "";
    }

    private static String safeStr(String raw, String fallback) {
        if (raw == null) return fallback;
        String t = raw.trim();
        return t.isEmpty() ? fallback : t;
    }
}
