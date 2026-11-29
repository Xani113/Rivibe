package com.rivibe.app.nativeaudio;

import android.content.Context;
import androidx.annotation.Nullable;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Spotify-style offline audio cache storing most-listened tracks atomically under
 * filesDir/offline_audio and enforcing storage limits via play-score + LRU eviction.
 */
public final class OfflineAudioCacheManager {

    public static final long DEFAULT_MAX_CACHE_BYTES = 500L * 1024L * 1024L;

    public static final class CacheEntry {
        public final String trackId;
        public final String videoId;
        public final String title;
        public final String artist;
        public final String album;
        public final String artworkUrl;
        public final int durationSec;
        public final String fileName;
        public int playCount;
        public long lastPlayedMs;
        public long byteSize;
        public boolean pinned;

        public CacheEntry(
                String trackId,
                String videoId,
                String title,
                String artist,
                String album,
                String artworkUrl,
                int durationSec,
                String fileName,
                int playCount,
                long lastPlayedMs,
                long byteSize,
                boolean pinned
        ) {
            this.trackId = trackId;
            this.videoId = videoId;
            this.title = title;
            this.artist = artist;
            this.album = album;
            this.artworkUrl = artworkUrl;
            this.durationSec = durationSec;
            this.fileName = fileName;
            this.playCount = playCount;
            this.lastPlayedMs = lastPlayedMs;
            this.byteSize = byteSize;
            this.pinned = pinned;
        }
    }

    private final File cacheDir;
    private final File indexFile;
    private final ExecutorService downloadExecutor = Executors.newSingleThreadExecutor();
    private final Object lock = new Object();
    private final Set<String> inFlightIds = Collections.synchronizedSet(new HashSet<>());
    private final Map<String, CacheEntry> entriesById = new HashMap<>();

    public OfflineAudioCacheManager(Context appContext) {
        this.cacheDir = new File(appContext.getFilesDir(), "offline_audio");
        if (!cacheDir.exists()) {
            //noinspection ResultOfMethodCallIgnored
            cacheDir.mkdirs();
        }
        this.indexFile = new File(cacheDir, "index.json");
        loadIndexLocked();
    }

    @Nullable
    public File findCachedFileForKey(@Nullable String trackId, @Nullable String videoId) {
        synchronized (lock) {
            CacheEntry match = null;
            if (trackId != null && !trackId.isEmpty()) {
                match = entriesById.get(trackId);
            }
            if (match == null && videoId != null && !videoId.isEmpty()) {
                String cleanVid = videoId.replace("yt-", "").trim();
                match = entriesById.get("yt-" + cleanVid);
                if (match == null) {
                    for (CacheEntry e : entriesById.values()) {
                        if (cleanVid.equals(e.videoId) || cleanVid.equals(e.trackId)) {
                            match = e;
                            break;
                        }
                    }
                }
            }
            if (match == null) return null;
            File file = new File(cacheDir, match.fileName);
            if (!file.exists() || file.length() <= 0) {
                entriesById.remove(match.trackId);
                saveIndexLocked();
                return null;
            }
            match.lastPlayedMs = System.currentTimeMillis();
            return file;
        }
    }

    public boolean isCached(@Nullable String trackId, @Nullable String videoId) {
        return findCachedFileForKey(trackId, videoId) != null;
    }

    public void enqueueCacheTrack(
            String trackId,
            String videoId,
            String audioUrl,
            String title,
            String artist,
            String album,
            String artworkUrl,
            int durationSec,
            int playCount,
            long maxCacheBytes,
            boolean pinned
    ) {
        if (trackId == null || trackId.trim().isEmpty()) return;
        String cleanVid = videoId != null ? videoId.replace("yt-", "").trim() : "";
        String cleanAudioUrl = audioUrl != null ? audioUrl.trim() : "";
        if (cleanVid.isEmpty() && !cleanAudioUrl.startsWith("http")) {
            return;
        }

        synchronized (lock) {
            CacheEntry existing = entriesById.get(trackId);
            if (existing != null) {
                File f = new File(cacheDir, existing.fileName);
                if (f.exists() && f.length() > 0) {
                    existing.playCount = Math.max(existing.playCount, playCount);
                    existing.lastPlayedMs = System.currentTimeMillis();
                    if (pinned) existing.pinned = true;
                    enforceBudgetLocked(0L, maxCacheBytes);
                    saveIndexLocked();
                    return;
                }
                entriesById.remove(trackId);
            }
        }

        if (!inFlightIds.add(trackId)) {
            return;
        }

        downloadExecutor.execute(() -> {
            File partFile = null;
            try {
                NativeStreamRegistry registry = NativeStreamRegistry.getInstance();
                String downloadUrl = cleanAudioUrl;
                if (!cleanVid.isEmpty()) {
                    String quality = registry.getAudioConfig().audioQuality;
                    InnertubeMusicClient.ResolvedStream resolved =
                            registry.getInnertubeClient().resolveAudioStream(cleanVid, quality);
                    downloadUrl = resolved.streamUrl;
                }
                if (downloadUrl == null || !downloadUrl.startsWith("http")) {
                    return;
                }

                String fileName = safeFileKey(trackId) + ".m4a";
                File finalFile = new File(cacheDir, fileName);
                partFile = new File(cacheDir, fileName + ".part");

                OkHttpClient client = registry.getMediaHttpClient();
                Request request = new Request.Builder().url(downloadUrl).build();
                long downloadedBytes = 0L;
                try (Response response = client.newCall(request).execute()) {
                    if (!response.isSuccessful() || response.body() == null) {
                        return;
                    }
                    ResponseBody body = response.body();
                    try (InputStream in = body.byteStream();
                         FileOutputStream out = new FileOutputStream(partFile)) {
                        byte[] buf = new byte[16 * 1024];
                        int n;
                        while ((n = in.read(buf)) != -1) {
                            out.write(buf, 0, n);
                            downloadedBytes += n;
                        }
                        out.flush();
                    }
                }

                if (downloadedBytes <= 0 || !partFile.exists()) {
                    return;
                }
                if (finalFile.exists()) {
                    //noinspection ResultOfMethodCallIgnored
                    finalFile.delete();
                }
                if (!partFile.renameTo(finalFile)) {
                    return;
                }

                synchronized (lock) {
                    enforceBudgetLocked(downloadedBytes, maxCacheBytes);
                    CacheEntry entry = new CacheEntry(
                            trackId,
                            cleanVid,
                            title != null ? title : "Track",
                            artist != null ? artist : "Unknown Artist",
                            album != null ? album : "",
                            artworkUrl != null ? artworkUrl : "",
                            durationSec,
                            fileName,
                            Math.max(1, playCount),
                            System.currentTimeMillis(),
                            downloadedBytes,
                            pinned
                    );
                    entriesById.put(trackId, entry);
                    saveIndexLocked();
                }
            } catch (Exception ignored) {
                // Best-effort offline cache download.
            } finally {
                if (partFile != null && partFile.exists()) {
                    //noinspection ResultOfMethodCallIgnored
                    partFile.delete();
                }
                inFlightIds.remove(trackId);
            }
        });
    }

    public Map<String, Object> getSummary() {
        synchronized (lock) {
            long totalBytes = 0L;
            List<CacheEntry> sorted = new ArrayList<>(entriesById.values());
            sorted.sort((a, b) -> {
                int cmp = Integer.compare(b.playCount, a.playCount);
                return cmp != 0 ? cmp : Long.compare(b.lastPlayedMs, a.lastPlayedMs);
            });

            List<Map<String, Object>> rows = new ArrayList<>();
            for (CacheEntry e : sorted) {
                File f = new File(cacheDir, e.fileName);
                if (!f.exists() || f.length() <= 0) continue;
                long actualLen = f.length();
                e.byteSize = actualLen;
                totalBytes += actualLen;
                Map<String, Object> m = new HashMap<>();
                m.put("trackId", e.trackId);
                m.put("youtubeVideoId", e.videoId);
                m.put("title", e.title);
                m.put("artist", e.artist);
                m.put("album", e.album);
                m.put("artworkUrl", e.artworkUrl);
                m.put("durationSec", e.durationSec);
                m.put("playCount", e.playCount);
                m.put("lastPlayedMs", e.lastPlayedMs);
                m.put("byteSize", actualLen);
                m.put("pinned", e.pinned);
                m.put("localUri", android.net.Uri.fromFile(f).toString());
                rows.add(m);
            }

            Map<String, Object> res = new HashMap<>();
            res.put("totalBytes", totalBytes);
            res.put("trackCount", rows.size());
            res.put("tracks", rows);
            return res;
        }
    }

    public boolean removeTrack(String trackId) {
        if (trackId == null || trackId.isEmpty()) return false;
        synchronized (lock) {
            CacheEntry removed = entriesById.remove(trackId);
            if (removed == null) return false;
            File f = new File(cacheDir, removed.fileName);
            if (f.exists()) {
                //noinspection ResultOfMethodCallIgnored
                f.delete();
            }
            saveIndexLocked();
            return true;
        }
    }

    public boolean setPinned(String trackId, boolean pinned) {
        if (trackId == null || trackId.isEmpty()) return false;
        synchronized (lock) {
            CacheEntry entry = entriesById.get(trackId);
            if (entry == null) return false;
            entry.pinned = pinned;
            saveIndexLocked();
            return true;
        }
    }

    public void clearAll() {
        synchronized (lock) {
            for (CacheEntry e : entriesById.values()) {
                File f = new File(cacheDir, e.fileName);
                if (f.exists()) {
                    //noinspection ResultOfMethodCallIgnored
                    f.delete();
                }
            }
            entriesById.clear();
            File[] leftovers = cacheDir.listFiles();
            if (leftovers != null) {
                for (File f : leftovers) {
                    if (!"index.json".equals(f.getName())) {
                        //noinspection ResultOfMethodCallIgnored
                        f.delete();
                    }
                }
            }
            saveIndexLocked();
        }
    }

    /**
     * Pure static eviction selector used both at runtime and in JVM unit tests:
     * chooses unpinned entries with lowest playCount (tiebreaker oldest lastPlayedMs)
     * until currentBytes + incomingBytes fits inside maxCacheBytes.
     */
    public static List<String> selectEvictionIds(
            List<CacheEntry> currentEntries,
            long incomingBytes,
            long maxCacheBytes
    ) {
        long limit = Math.max(20L * 1024L * 1024L, maxCacheBytes);
        long total = incomingBytes;
        for (CacheEntry e : currentEntries) {
            total += Math.max(0L, e.byteSize);
        }
        if (total <= limit) {
            return Collections.emptyList();
        }

        List<CacheEntry> candidates = new ArrayList<>();
        for (CacheEntry e : currentEntries) {
            if (!e.pinned) {
                candidates.add(e);
            }
        }
        candidates.sort(
                Comparator.comparingInt((CacheEntry e) -> e.playCount)
                        .thenComparingLong(e -> e.lastPlayedMs)
        );

        List<String> toEvict = new ArrayList<>();
        for (CacheEntry candidate : candidates) {
            if (total <= limit) break;
            toEvict.add(candidate.trackId);
            total -= Math.max(0L, candidate.byteSize);
        }
        return toEvict;
    }

    private void enforceBudgetLocked(long incomingBytes, long maxCacheBytes) {
        long limit = maxCacheBytes > 0 ? maxCacheBytes : DEFAULT_MAX_CACHE_BYTES;
        List<String> evictIds = selectEvictionIds(
                new ArrayList<>(entriesById.values()),
                incomingBytes,
                limit
        );
        for (String id : evictIds) {
            CacheEntry removed = entriesById.remove(id);
            if (removed != null) {
                File f = new File(cacheDir, removed.fileName);
                if (f.exists()) {
                    //noinspection ResultOfMethodCallIgnored
                    f.delete();
                }
            }
        }
    }

    private void loadIndexLocked() {
        if (!indexFile.exists()) return;
        try (FileInputStream in = new FileInputStream(indexFile)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = in.read(buf)) != -1) {
                out.write(buf, 0, n);
            }
            JSONArray arr = new JSONArray(out.toString(StandardCharsets.UTF_8.name()));
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o == null) continue;
                String trackId = o.optString("trackId", "");
                String fileName = o.optString("fileName", "");
                if (trackId.isEmpty() || fileName.isEmpty()) continue;
                File f = new File(cacheDir, fileName);
                if (!f.exists() || f.length() <= 0) continue;
                entriesById.put(
                        trackId,
                        new CacheEntry(
                                trackId,
                                o.optString("videoId", ""),
                                o.optString("title", "Track"),
                                o.optString("artist", "Unknown Artist"),
                                o.optString("album", ""),
                                o.optString("artworkUrl", ""),
                                o.optInt("durationSec", 180),
                                fileName,
                                o.optInt("playCount", 1),
                                o.optLong("lastPlayedMs", 0L),
                                f.length(),
                                o.optBoolean("pinned", false)
                        )
                );
            }
        } catch (Exception ignored) {
            entriesById.clear();
        }
    }

    private void saveIndexLocked() {
        JSONArray arr = new JSONArray();
        for (CacheEntry e : entriesById.values()) {
            try {
                JSONObject o = new JSONObject();
                o.put("trackId", e.trackId);
                o.put("videoId", e.videoId);
                o.put("title", e.title);
                o.put("artist", e.artist);
                o.put("album", e.album);
                o.put("artworkUrl", e.artworkUrl);
                o.put("durationSec", e.durationSec);
                o.put("fileName", e.fileName);
                o.put("playCount", e.playCount);
                o.put("lastPlayedMs", e.lastPlayedMs);
                o.put("byteSize", e.byteSize);
                o.put("pinned", e.pinned);
                arr.put(o);
            } catch (Exception ignored) {}
        }
        File tmp = new File(cacheDir, "index.json.tmp");
        try (FileOutputStream fos = new FileOutputStream(tmp)) {
            fos.write(arr.toString().getBytes(StandardCharsets.UTF_8));
            fos.flush();
        } catch (IOException ignored) {
            return;
        }
        if (indexFile.exists()) {
            //noinspection ResultOfMethodCallIgnored
            indexFile.delete();
        }
        //noinspection ResultOfMethodCallIgnored
        tmp.renameTo(indexFile);
    }

    private static String safeFileKey(String raw) {
        return raw.replaceAll("[^a-zA-Z0-9._-]", "_");
    }
}
