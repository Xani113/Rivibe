package com.rivibe.app.nativeaudio;

import java.io.IOException;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import okhttp3.HttpUrl;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException;

/**
 * Keyless native YouTube Music Innertube API client for search, radio recommendations,
 * and direct full-length audio stream resolution.
 */
public final class InnertubeMusicClient {

    private static final MediaType JSON_MEDIA_TYPE = MediaType.get("application/json; charset=utf-8");
    private static final String FILTER_SONG_PARAM = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D";
    private static final String FILTER_ARTIST_PARAM = "EgWKAQIgAWoKEAkQBRAKEAMQBA%3D%3D";
    private static final String FILTER_PLAYLIST_PARAM = "EgWKAQIoAWoKEAkQBRAKEAMQBA%3D%3D";
    private static final long FAILED_CLIENT_BACKOFF_MS = 10 * 60 * 1000L;
    private static final Pattern VISITOR_DATA_PATTERN = Pattern.compile("\"(Cg[ts][^\"]{6,})\"");

    private static final Map<String, String> MOOD_QUERY_MAP = createMoodMap();

    public static final class ResolvedStream {
        public final String streamUrl;
        public final String mimeType;
        public final int bitrate;
        public final int durationSec;
        public final String clientName;
        public final long expiresAtMs;

        public ResolvedStream(
                String streamUrl,
                String mimeType,
                int bitrate,
                int durationSec,
                String clientName,
                long expiresAtMs
        ) {
            this.streamUrl = streamUrl;
            this.mimeType = mimeType;
            this.bitrate = bitrate;
            this.durationSec = durationSec;
            this.clientName = clientName;
            this.expiresAtMs = expiresAtMs;
        }
    }

    public static final class SearchSummaryResult {
        public final JSONArray tracks;
        public final JSONArray playlists;
        public final String correctedQuery;
        public final boolean lyricMatched;

        public SearchSummaryResult(
                JSONArray tracks,
                JSONArray playlists,
                String correctedQuery,
                boolean lyricMatched
        ) {
            this.tracks = tracks;
            this.playlists = playlists;
            this.correctedQuery = correctedQuery != null ? correctedQuery : "";
            this.lyricMatched = lyricMatched;
        }
    }

    private static final class CachedSearchSummary {
        final SearchSummaryResult result;
        final long expiresAtMs;

        CachedSearchSummary(SearchSummaryResult result, long expiresAtMs) {
            this.result = result;
            this.expiresAtMs = expiresAtMs;
        }
    }

    private static final class CachedSuggestions {
        final JSONArray suggestions;
        final long expiresAtMs;

        CachedSuggestions(JSONArray suggestions, long expiresAtMs) {
            this.suggestions = suggestions;
            this.expiresAtMs = expiresAtMs;
        }
    }

    private static final long SEARCH_CACHE_TTL_MS = 3 * 60 * 1000L;
    private static final long SUGGESTIONS_CACHE_TTL_MS = 5 * 60 * 1000L;
    private static final int MAX_SEARCH_CACHE_ENTRIES = 64;

    private final OkHttpClient apiClient;
    private final OkHttpClient probeClient;
    private final OkHttpClient lyricSearchClient;
    private final ConcurrentHashMap<String, ResolvedStream> streamCache = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, Long> failedClientsUntil = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, CachedSearchSummary> searchCache = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, CachedSuggestions> suggestionsCache = new ConcurrentHashMap<>();
    private final ExecutorService searchExecutor = Executors.newCachedThreadPool(r -> {
        Thread t = new Thread(r, "rivibe-innertube-search");
        t.setDaemon(true);
        return t;
    });
    private final AtomicBoolean visitorWarmupRunning = new AtomicBoolean(false);
    private volatile String cachedVisitorData = null;
    private volatile String contentCountry = "";

    public InnertubeMusicClient(OkHttpClient apiClient, OkHttpClient probeClient) {
        this.apiClient = apiClient;
        // Keep stream URL probes snappy so dead/403 candidates fail fast instead of
        // delaying playback startup for 12-30s on mobile networks.
        this.probeClient = probeClient.newBuilder()
                .connectTimeout(2500, TimeUnit.MILLISECONDS)
                .readTimeout(3000, TimeUnit.MILLISECONDS)
                .build();
        this.lyricSearchClient = apiClient.newBuilder()
                .connectTimeout(2, TimeUnit.SECONDS)
                .readTimeout(2500, TimeUnit.MILLISECONDS)
                .build();
        warmupVisitorDataAsync();
    }

    public void setContentCountry(String countryCode) {
        String normalized = AudioQualityConfig.normalizeStoredCountry(countryCode);
        if (!normalized.equals(this.contentCountry)) {
            this.contentCountry = normalized;
            this.cachedVisitorData = null;
            streamCache.clear();
            searchCache.clear();
            suggestionsCache.clear();
            warmupVisitorDataAsync();
        }
    }

    public void clearStreamCache() {
        streamCache.clear();
    }

    public void invalidateStream(String videoId) {
        if (videoId == null) return;
        String clean = videoId.replace("yt-", "").trim();
        if (clean.isEmpty()) return;
        for (String key : streamCache.keySet()) {
            if (key.startsWith(clean + ":")) {
                streamCache.remove(key);
            }
        }
    }

    public ResolvedStream getCachedStream(String videoId, String quality) {
        if (videoId == null) return null;
        String cleanVid = videoId.replace("yt-", "").trim();
        if (cleanVid.isEmpty()) return null;
        long now = System.currentTimeMillis();
        if (quality != null && !quality.trim().isEmpty()) {
            String key = buildStreamCacheKey(cleanVid, quality);
            ResolvedStream exact = streamCache.get(key);
            if (exact != null && exact.expiresAtMs > now + 45_000L) {
                return exact;
            }
            return null;
        }
        String suffix = ":" + currentCountryCacheTag();
        for (Map.Entry<String, ResolvedStream> entry : streamCache.entrySet()) {
            if (entry.getKey().startsWith(cleanVid + ":")
                    && entry.getKey().endsWith(suffix)
                    && entry.getValue().expiresAtMs > now + 45_000L) {
                return entry.getValue();
            }
        }
        return null;
    }

    private String currentCountryCacheTag() {
        String cc = contentCountry;
        return (cc == null || cc.isEmpty()) ? "DEFAULT" : cc;
    }

    public String buildStreamCacheKey(String videoId, String quality) {
        return videoId + ":" + AudioQualityConfig.normalizeQualityKey(quality) + ":" + currentCountryCacheTag();
    }

    public JSONArray searchSongs(String query, int limit) throws IOException, JSONException {
        return searchSummary(query, limit, 12).tracks;
    }

    /**
     * Velune-style single-pass parallel Innertube search returning songs (with Top Result card),
     * matching playlists, YouTube Music spell-correction, and lyric-to-song resolution.
     */
    public SearchSummaryResult searchSummary(String query, int trackLimit, int playlistLimit)
            throws IOException, JSONException {
        String clean = query == null ? "" : query.trim();
        if (clean.isEmpty()) {
            return new SearchSummaryResult(new JSONArray(), new JSONArray(), "", false);
        }
        warmupVisitorDataAsync();

        int targetTracks = Math.max(1, trackLimit);
        int targetPlaylists = Math.max(1, Math.min(playlistLimit, 30));
        String cacheKey = buildSearchCacheKey(clean);
        CachedSearchSummary cached = searchCache.get(cacheKey);
        long now = System.currentTimeMillis();
        if (cached != null && cached.expiresAtMs > now) {
            return sliceSearchSummary(cached.result, targetTracks, targetPlaylists);
        }

        final String visitorSnapshot = cachedVisitorData;
        final String countrySnapshot = contentCountry;
        final boolean lyricHint = isPotentialLyricQuery(clean);

        CompletableFuture<JSONObject> broadFuture = CompletableFuture.supplyAsync(() -> {
            try {
                JSONObject broadBody = new JSONObject()
                        .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(visitorSnapshot, null, countrySnapshot))
                        .put("query", clean);
                return safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, broadBody);
            } catch (Exception e) {
                return null;
            }
        }, searchExecutor);

        CompletableFuture<JSONObject> songFuture = CompletableFuture.supplyAsync(() -> {
            try {
                JSONObject songBody = new JSONObject()
                        .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(visitorSnapshot, null, countrySnapshot))
                        .put("query", clean)
                        .put("params", FILTER_SONG_PARAM);
                return safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, songBody);
            } catch (Exception e) {
                return null;
            }
        }, searchExecutor);

        CompletableFuture<List<String>> lrclibFuture = lyricHint
                ? CompletableFuture.supplyAsync(() -> fetchLrclibMatchQueries(clean), searchExecutor)
                : CompletableFuture.completedFuture(Collections.emptyList());

        JSONObject broadRes = broadFuture.join();
        JSONObject songRes = songFuture.join();

        String correctedQuery = InnertubeJsonParser.extractCorrectedQuery(broadRes);
        JSONArray broadParsed = broadRes != null
                ? InnertubeJsonParser.parseSearchSongs(broadRes, Math.max(targetTracks, 20))
                : new JSONArray();
        JSONArray songParsed = songRes != null
                ? InnertubeJsonParser.parseSearchSongs(songRes, Math.max(targetTracks, 20))
                : new JSONArray();
        JSONArray playlists = broadRes != null
                ? InnertubeJsonParser.parseSearchPlaylists(broadRes, Math.max(targetPlaylists, 14))
                : new JSONArray();

        boolean hasDirectTitleMatch = hasDirectTitleOrArtistMatch(clean, songParsed, 3)
                || hasDirectTitleOrArtistMatch(clean, broadParsed, 2);

        List<JSONArray> mergeOrder = new ArrayList<>();
        boolean lyricMatched = false;

        if (lyricHint && !hasDirectTitleMatch) {
            lyricMatched = true;
            List<String> resolvedTitles;
            try {
                resolvedTitles = lrclibFuture.get(1600, TimeUnit.MILLISECONDS);
            } catch (Exception ignored) {
                resolvedTitles = Collections.emptyList();
            }

            List<CompletableFuture<JSONArray>> lyricTrackFutures = new ArrayList<>();
            for (String candidateQuery : resolvedTitles) {
                if (candidateQuery == null || candidateQuery.trim().isEmpty()) continue;
                lyricTrackFutures.add(CompletableFuture.supplyAsync(() -> {
                    try {
                        JSONObject qBody = new JSONObject()
                                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(visitorSnapshot, null, countrySnapshot))
                                .put("query", candidateQuery.trim())
                                .put("params", FILTER_SONG_PARAM);
                        JSONObject qRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, qBody);
                        JSONArray parsed = qRes != null ? InnertubeJsonParser.parseSearchSongs(qRes, 4) : new JSONArray();
                        if (parsed.length() == 0) {
                            JSONObject broadQBody = new JSONObject()
                                    .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(visitorSnapshot, null, countrySnapshot))
                                    .put("query", candidateQuery.trim());
                            JSONObject broadQRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, broadQBody);
                            parsed = broadQRes != null ? InnertubeJsonParser.parseSearchSongs(broadQRes, 4) : new JSONArray();
                        }
                        return parsed;
                    } catch (Exception e) {
                        return new JSONArray();
                    }
                }, searchExecutor));
            }

            boolean broadHasTopCard = broadParsed.length() > 0
                    && broadParsed.optJSONObject(0) != null
                    && broadParsed.optJSONObject(0).optBoolean("isTopResult", false);

            JSONArray fallbackLyricSearch = null;
            if (lyricTrackFutures.isEmpty() && !broadHasTopCard) {
                String ytLyricQuery = (correctedQuery.isEmpty() ? clean : correctedQuery) + " song lyrics";
                JSONObject lyricBody = new JSONObject()
                        .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(visitorSnapshot, null, countrySnapshot))
                        .put("query", ytLyricQuery);
                JSONObject lyricRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, lyricBody);
                if (lyricRes != null) {
                    fallbackLyricSearch = InnertubeJsonParser.parseSearchSongs(lyricRes, 6);
                }
            }

            for (CompletableFuture<JSONArray> f : lyricTrackFutures) {
                JSONArray resolvedArr = f.join();
                if (resolvedArr != null && resolvedArr.length() > 0) {
                    // Tag first resolved hit from lyrics so downstream Dart preserves top order
                    JSONObject first = resolvedArr.optJSONObject(0);
                    if (first != null) {
                        try { first.put("isTopResult", true); } catch (JSONException ignored) {}
                    }
                    mergeOrder.add(resolvedArr);
                }
            }
            if (fallbackLyricSearch != null && fallbackLyricSearch.length() > 0) {
                mergeOrder.add(fallbackLyricSearch);
            }
            // For lyric queries, YT Music's unfiltered broad search (Top Result + Videos) beats filtered title overlap
            mergeOrder.add(broadParsed);
            mergeOrder.add(songParsed);
        } else {
            // Prioritize canonical Songs (official studio/album audio tracks without video
            // intros/skits/pauses) ahead of broad search / music video Top Result cards.
            mergeOrder.add(songParsed);
            mergeOrder.add(broadParsed);
        }

        JSONArray mergedTracks = mergeUniqueTrackArrays(mergeOrder, Math.max(targetTracks, 24));

        // Resilient fallback when WEB_REMIX returns 0 tracks due to stale visitorData,
        // transient HTTP error, or strict filtering.
        if (mergedTracks.length() == 0) {
            if (broadRes == null || songRes == null || cachedVisitorData == null || cachedVisitorData.isEmpty()) {
                cachedVisitorData = null;
                ensureVisitorData();
            }
            String retryVisitor = cachedVisitorData;
            List<JSONArray> fallbackSources = new ArrayList<>();

            // 1. Retry WEB_REMIX broad search with refreshed visitorData (and corrected query if available).
            try {
                String retryQuery = (!correctedQuery.isEmpty() && !correctedQuery.equalsIgnoreCase(clean))
                        ? correctedQuery
                        : clean;
                JSONObject retryBody = new JSONObject()
                        .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(retryVisitor, null, countrySnapshot))
                        .put("query", retryQuery);
                JSONObject retryRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, retryBody);
                if (retryRes != null) {
                    if (correctedQuery.isEmpty()) {
                        correctedQuery = InnertubeJsonParser.extractCorrectedQuery(retryRes);
                    }
                    fallbackSources.add(InnertubeJsonParser.parseSearchSongs(retryRes, Math.max(targetTracks, 20)));
                    if (playlists.length() == 0) {
                        playlists = InnertubeJsonParser.parseSearchPlaylists(retryRes, Math.max(targetPlaylists, 14));
                    }
                }
            } catch (Exception ignored) {}

            // 2. Fallback to ANDROID_MUSIC client when WEB_REMIX still yields zero tracks.
            mergedTracks = mergeUniqueTrackArrays(fallbackSources, Math.max(targetTracks, 24));
            if (mergedTracks.length() == 0) {
                try {
                    JSONObject androidBody = new JSONObject()
                            .put("context", YouTubeClientConfig.ANDROID_MUSIC.buildContext(retryVisitor, null, countrySnapshot))
                            .put("query", !correctedQuery.isEmpty() ? correctedQuery : clean);
                    JSONObject androidRes = safePostInnertube("search", YouTubeClientConfig.ANDROID_MUSIC, androidBody);
                    if (androidRes != null) {
                        JSONArray androidParsed = InnertubeJsonParser.parseSearchSongs(androidRes, Math.max(targetTracks, 20));
                        fallbackSources.add(androidParsed);
                        if (playlists.length() == 0) {
                            playlists = InnertubeJsonParser.parseSearchPlaylists(androidRes, Math.max(targetPlaylists, 14));
                        }
                    }
                } catch (Exception ignored) {}
                mergedTracks = mergeUniqueTrackArrays(fallbackSources, Math.max(targetTracks, 24));
            }
        }

        SearchSummaryResult fullResult = new SearchSummaryResult(
                mergedTracks,
                playlists,
                correctedQuery,
                lyricMatched
        );
        putSearchCache(cacheKey, fullResult);
        return sliceSearchSummary(fullResult, targetTracks, targetPlaylists);
    }

    public JSONArray searchPlaylists(String query, int limit) throws IOException, JSONException {
        String clean = query == null ? "" : query.trim();
        if (clean.isEmpty()) return new JSONArray();
        warmupVisitorDataAsync();

        int targetLimit = Math.max(1, Math.min(limit, 30));
        CachedSearchSummary cachedSummary = searchCache.get(buildSearchCacheKey(clean));
        if (cachedSummary != null
                && cachedSummary.expiresAtMs > System.currentTimeMillis()
                && cachedSummary.result.playlists.length() >= Math.min(4, targetLimit)) {
            return sliceJsonArray(cachedSummary.result.playlists, targetLimit);
        }

        JSONObject playlistBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("query", clean)
                .put("params", FILTER_PLAYLIST_PARAM);
        JSONObject playlistRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, playlistBody);
        JSONArray filtered = playlistRes != null
                ? InnertubeJsonParser.parseSearchPlaylists(playlistRes, targetLimit)
                : new JSONArray();

        if (filtered.length() >= Math.min(4, targetLimit)) return filtered;

        JSONArray merged = new JSONArray();
        Set<String> seenIds = new HashSet<>();
        JSONArray fallbackBroad = cachedSummary != null
                ? cachedSummary.result.playlists
                : new JSONArray();
        if (fallbackBroad.length() == 0) {
            JSONObject broadBody = new JSONObject()
                    .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                    .put("query", clean);
            JSONObject broadRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, broadBody);
            if (broadRes != null) {
                fallbackBroad = InnertubeJsonParser.parseSearchPlaylists(broadRes, targetLimit);
            }
        }
        for (JSONArray list : new JSONArray[] { filtered, fallbackBroad }) {
            for (int i = 0; i < list.length() && merged.length() < targetLimit; i++) {
                JSONObject item = list.optJSONObject(i);
                if (item == null) continue;
                String id = item.optString("id", "");
                if (!id.isEmpty() && seenIds.add(id)) {
                    merged.put(item);
                }
            }
        }
        return merged;
    }

    public JSONArray fetchSearchSuggestions(String query) throws IOException, JSONException {
        String clean = query == null ? "" : query.trim();
        if (clean.isEmpty()) return new JSONArray();
        warmupVisitorDataAsync();

        String cacheKey = buildSearchCacheKey(clean);
        CachedSuggestions cached = suggestionsCache.get(cacheKey);
        long now = System.currentTimeMillis();
        if (cached != null && cached.expiresAtMs > now) {
            return cached.suggestions;
        }

        JSONObject body = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("input", clean);
        JSONObject res = safePostInnertube("music/get_search_suggestions", YouTubeClientConfig.WEB_REMIX, body);
        JSONArray parsed = InnertubeJsonParser.parseSearchSuggestions(res);
        if (parsed.length() > 0) {
            if (suggestionsCache.size() >= MAX_SEARCH_CACHE_ENTRIES) {
                suggestionsCache.clear();
            }
            suggestionsCache.put(cacheKey, new CachedSuggestions(parsed, now + SUGGESTIONS_CACHE_TTL_MS));
        }
        return parsed;
    }

    public JSONObject fetchArtistProfileDetails(String artistName) throws IOException, JSONException {
        String clean = artistName == null ? "" : artistName.trim();
        if (clean.isEmpty()) return null;
        ensureVisitorData();

        JSONObject artistSearchBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("query", clean)
                .put("params", FILTER_ARTIST_PARAM);
        JSONObject artistSearchRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, artistSearchBody);
        String browseId = InnertubeJsonParser.extractArtistBrowseId(artistSearchRes, clean);
        if (browseId.isEmpty()) {
            JSONObject broadBody = new JSONObject()
                    .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                    .put("query", clean);
            JSONObject broadRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, broadBody);
            browseId = InnertubeJsonParser.extractArtistBrowseId(broadRes, clean);
        }
        if (browseId.isEmpty()) return null;

        JSONObject browseBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("browseId", browseId);
        JSONObject browseRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, browseBody);
        if (browseRes == null) return null;

        JSONObject parsed = InnertubeJsonParser.parseArtistBrowse(browseRes, clean);
        String topSongsBrowseId = parsed.optString("topSongsBrowseId", "");
        JSONArray topTracks = parsed.optJSONArray("topTracks");
        if (!topSongsBrowseId.isEmpty() && (topTracks == null || topTracks.length() < 15)) {
            JSONObject moreSongsBody = new JSONObject()
                    .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                    .put("browseId", topSongsBrowseId);
            JSONObject moreSongsRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, moreSongsBody);
            if (moreSongsRes != null) {
                JSONArray moreTracks = InnertubeJsonParser.parseSearchSongs(moreSongsRes, 30);
                JSONArray combined = new JSONArray();
                Set<String> seen = new HashSet<>();
                if (topTracks != null) {
                    for (int i = 0; i < topTracks.length(); i++) {
                        JSONObject t = topTracks.optJSONObject(i);
                        if (t != null && seen.add(t.optString("youtubeVideoId", ""))) {
                            combined.put(t);
                        }
                    }
                }
                for (int i = 0; i < moreTracks.length() && combined.length() < 30; i++) {
                    JSONObject t = moreTracks.optJSONObject(i);
                    if (t != null && seen.add(t.optString("youtubeVideoId", ""))) {
                        combined.put(t);
                    }
                }
                parsed.put("topTracks", combined);
            }
        }
        return parsed;
    }

    public JSONArray fetchExploreCategories(String countryCode) throws IOException, JSONException {
        ensureVisitorData();
        String effectiveCountry = (countryCode != null && !countryCode.trim().isEmpty())
                ? countryCode.trim()
                : contentCountry;
        JSONObject body = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, effectiveCountry))
                .put("browseId", "FEmusic_moods_and_genres");
        JSONObject res = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, body);
        return InnertubeJsonParser.parseExploreCategories(res);
    }

    public JSONObject fetchBrowseCategory(
            String browseId,
            String params,
            String fallbackQuery,
            int limit
    ) throws IOException, JSONException {
        ensureVisitorData();
        int targetLimit = Math.max(1, limit);
        JSONObject parsed = null;
        if (browseId != null && !browseId.trim().isEmpty()) {
            JSONObject body = new JSONObject()
                    .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                    .put("browseId", browseId.trim());
            if (params != null && !params.trim().isEmpty()) {
                body.put("params", params.trim());
            }
            JSONObject res = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, body);
            parsed = InnertubeJsonParser.parseBrowseCategory(res, targetLimit);
        }
        if (parsed == null) {
            parsed = new JSONObject();
            parsed.put("tracks", new JSONArray());
            parsed.put("playlists", new JSONArray());
        }
        JSONArray existingTracks = parsed.optJSONArray("tracks");
        if ((existingTracks == null || existingTracks.length() == 0)
                && fallbackQuery != null && !fallbackQuery.trim().isEmpty()) {
            parsed.put("tracks", searchSongs(fallbackQuery.trim(), targetLimit));
        }
        return parsed;
    }

    public JSONArray fetchHomeShelves(String countryCode) throws IOException, JSONException {
        ensureVisitorData();
        String effectiveCountry = (countryCode != null && !countryCode.trim().isEmpty())
                ? countryCode.trim()
                : contentCountry;
        JSONObject homeBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, effectiveCountry))
                .put("browseId", "FEmusic_home");
        JSONObject newRelBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, effectiveCountry))
                .put("browseId", "FEmusic_new_releases");
        JSONObject homeRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, homeBody);
        JSONObject newRelRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, newRelBody);
        return InnertubeJsonParser.parseHomeShelves(homeRes, newRelRes);
    }

    public JSONObject fetchPlaylistTracks(
            String playlistId,
            String browseId,
            int limit
    ) throws IOException, JSONException {
        ensureVisitorData();
        int targetLimit = Math.max(1, Math.min(limit, 500));
        String resolvedBrowseId = (browseId != null && !browseId.trim().isEmpty())
                ? browseId.trim()
                : (playlistId != null && !playlistId.trim().isEmpty()
                        ? (playlistId.trim().startsWith("VL") ? playlistId.trim() : "VL" + playlistId.trim())
                        : "");
        if (!resolvedBrowseId.isEmpty()) {
            JSONObject body = new JSONObject()
                    .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                    .put("browseId", resolvedBrowseId);
            JSONObject res = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, body);
            if (res != null) {
                JSONObject detail = InnertubeJsonParser.parsePlaylistBrowse(res, targetLimit);
                JSONArray tracks = detail.optJSONArray("tracks");
                if (tracks == null) {
                    tracks = new JSONArray();
                    detail.put("tracks", tracks);
                }
                Set<String> seenIds = new HashSet<>();
                for (int i = 0; i < tracks.length(); i++) {
                    JSONObject item = tracks.optJSONObject(i);
                    if (item != null) {
                        String vid = item.optString("youtubeVideoId", "");
                        if (!vid.isEmpty()) seenIds.add(vid);
                    }
                }

                String nextToken = InnertubeJsonParser.extractPlaylistContinuationToken(res);
                Set<String> usedTokens = new HashSet<>();
                for (int page = 0; page < 6 && tracks.length() < targetLimit && nextToken != null && usedTokens.add(nextToken); page++) {
                    JSONObject contBody = new JSONObject()
                            .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                            .put("continuation", nextToken);
                    String encodedToken = URLEncoder.encode(nextToken, StandardCharsets.UTF_8.name());
                    JSONObject contRes = safePostInnertube("browse?continuation=" + encodedToken + "&ctoken=" + encodedToken, YouTubeClientConfig.WEB_REMIX, contBody);
                    if (contRes == null) {
                        contRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, contBody);
                    }
                    if (contRes == null) break;
                    int before = tracks.length();
                    InnertubeJsonParser.collectPlaylistTracksPage(contRes, tracks, seenIds, targetLimit);
                    if (tracks.length() == before) break;
                    nextToken = InnertubeJsonParser.extractPlaylistContinuationToken(contRes);
                }
                return detail;
            }
        }
        JSONObject empty = new JSONObject();
        empty.put("title", "");
        empty.put("subtitle", "");
        empty.put("artworkUrl", "");
        empty.put("tracks", new JSONArray());
        return empty;
    }

    /**
     * Velune/YouTube Music `next` queue fetcher.
     * Supports watch endpoints (`videoId`, `playlistId`, `params`) and `continuation` pagination,
     * recursively following `automixPreviewVideoRenderer` like Velune's `YouTube.next`.
     */
    public InnertubeJsonParser.NextPageResult fetchNextPage(
            InnertubeJsonParser.WatchEndpointSpec endpoint,
            String continuation
    ) throws IOException, JSONException {
        return fetchNextPageInternal(endpoint, continuation, 0);
    }

    private InnertubeJsonParser.NextPageResult fetchNextPageInternal(
            InnertubeJsonParser.WatchEndpointSpec endpoint,
            String continuation,
            int depth
    ) throws IOException, JSONException {
        ensureVisitorData();
        JSONObject nextBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("isAudioOnly", true)
                .put("enablePersistentPlaylistPanel", true)
                .put("tunerSettingValue", "AUTOMIX_SETTING_NORMAL");

        if (endpoint != null) {
            if (!endpoint.videoId.isEmpty()) {
                nextBody.put("videoId", endpoint.videoId);
            }
            if (!endpoint.playlistId.isEmpty()) {
                nextBody.put("playlistId", endpoint.playlistId);
            }
            if (!endpoint.playlistSetVideoId.isEmpty()) {
                nextBody.put("playlistSetVideoId", endpoint.playlistSetVideoId);
            }
            if (endpoint.index != null) {
                nextBody.put("index", endpoint.index.intValue());
            }
            if (!endpoint.params.isEmpty()) {
                nextBody.put("params", endpoint.params);
            }
        }
        String cleanCont = continuation != null ? continuation.trim() : "";
        if (!cleanCont.isEmpty()) {
            nextBody.put("continuation", cleanCont);
        }

        JSONObject nextRes = safePostInnertube("next", YouTubeClientConfig.WEB_REMIX, nextBody);
        InnertubeJsonParser.NextPageResult parsed = InnertubeJsonParser.parseNextPage(nextRes, endpoint);

        if (depth < 2
                && parsed.automixEndpoint != null
                && !parsed.automixEndpoint.isEmpty()) {
            InnertubeJsonParser.NextPageResult automixRes =
                    fetchNextPageInternal(parsed.automixEndpoint, null, depth + 1);
            JSONArray merged = new JSONArray();
            Set<String> seen = new HashSet<>();
            appendUnique(merged, parsed.items, seen, 200);
            appendUnique(merged, automixRes.items, seen, 200);
            return new InnertubeJsonParser.NextPageResult(
                    !parsed.title.isEmpty() ? parsed.title : automixRes.title,
                    merged,
                    parsed.currentIndex,
                    automixRes.endpoint != null ? automixRes.endpoint : parsed.automixEndpoint,
                    null,
                    automixRes.continuation,
                    parsed.lyricsBrowseId != null ? parsed.lyricsBrowseId : automixRes.lyricsBrowseId,
                    parsed.relatedBrowseId != null ? parsed.relatedBrowseId : automixRes.relatedBrowseId
            );
        }

        return parsed;
    }

    public JSONArray fetchRelatedRecommendations(
            String videoId,
            String artist,
            String title,
            String mood,
            int limit
    ) throws IOException, JSONException {
        ensureVisitorData();
        int targetLimit = Math.max(1, Math.min(limit, 50));
        JSONArray out = new JSONArray();
        Set<String> seen = new HashSet<>();

        String cleanVid = videoId == null ? "" : videoId.replace("yt-", "").trim();
        if (!cleanVid.isEmpty()) {
            seen.add(cleanVid);

            // Follow standard YouTube Music Up Next flow: next(videoId) + automix -> related tab
            InnertubeJsonParser.NextPageResult nextResult =
                    fetchNextPage(InnertubeJsonParser.WatchEndpointSpec.fromVideoId(cleanVid), null);
            appendUnique(out, nextResult.items, seen, targetLimit);

            if (out.length() < targetLimit && nextResult.relatedBrowseId != null) {
                JSONObject browseBody = new JSONObject()
                        .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                        .put("browseId", nextResult.relatedBrowseId);
                JSONObject browseRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, browseBody);
                if (browseRes != null) {
                    appendUnique(out, InnertubeJsonParser.parseNextQueueAndRelated(browseRes, seen, targetLimit), seen, targetLimit);
                }
            }
        }

        if (out.length() < Math.min(targetLimit, 16)) {
            if (artist != null && !artist.trim().isEmpty()) {
                String primaryArtist = artist.split("[,&]|(?i)\\s+(?:feat|ft)\\.?\\s+")[0].trim();
                String fallbackQuery = primaryArtist.isEmpty() ? artist.trim() : primaryArtist;
                JSONArray searched = searchSongs(fallbackQuery, Math.min(targetLimit, 25));
                appendUnique(out, searched, seen, targetLimit);
            } else if (out.length() < 8) {
                String moodKey = mood == null ? "all" : mood.trim().toLowerCase(Locale.US);
                String moodQuery = MOOD_QUERY_MAP.getOrDefault(moodKey, MOOD_QUERY_MAP.get("all"));
                JSONArray moodSearched = searchSongs(moodQuery, Math.min(targetLimit - out.length(), 25));
                appendUnique(out, moodSearched, seen, targetLimit);
            }
        }

        return out;
    }

    public ResolvedStream resolveAudioStream(String rawVideoId, String quality) throws Exception {
        String videoId = rawVideoId == null ? "" : rawVideoId.replace("yt-", "").trim();
        if (videoId.isEmpty()) {
            throw new IllegalArgumentException("Missing videoId");
        }

        String normalizedQuality = AudioQualityConfig.normalizeQualityKey(quality);
        String cacheKey = buildStreamCacheKey(videoId, normalizedQuality);

        ResolvedStream cached = streamCache.get(cacheKey);
        if (cached != null && cached.expiresAtMs > System.currentTimeMillis() + 45_000L) {
            return cached;
        }

        ensureVisitorData();
        Integer signatureTimestamp = null;
        boolean signatureTimestampFetched = false;

        long expectedDurationMs = 0L;
        boolean sawBotDetection = false;
        boolean sawAgeRestriction = false;
        ReCaptchaException reCaptchaError = null;
        long now = System.currentTimeMillis();

        for (YouTubeClientConfig client : YouTubeClientConfig.STREAM_CLIENTS) {
            Long blockedUntil = failedClientsUntil.get(client.clientName);
            if (blockedUntil != null && blockedUntil > now) {
                continue;
            }
            if (blockedUntil != null) {
                failedClientsUntil.remove(client.clientName);
            }

            if (client.useSignatureTimestamp && !signatureTimestampFetched) {
                signatureTimestamp = NewPipeBridge.getSignatureTimestampOrNull(apiClient, videoId);
                signatureTimestampFetched = true;
            }

            String poToken = null;
            if (client.needsServiceIntegrity()) {
                poToken = PoTokenGenerator.generateContentToken(cachedVisitorData, videoId);
            }

            JSONObject playerRes;
            try {
                playerRes = postPlayer(videoId, client, signatureTimestamp, poToken);
            } catch (Exception ex) {
                continue;
            }

            JSONObject statusObj = playerRes.optJSONObject("playabilityStatus");
            String status = statusObj != null ? statusObj.optString("status", "") : "";
            if (!"OK".equalsIgnoreCase(status)) {
                String reason = statusObj != null ? statusObj.optString("reason", "") : "";
                if (isAgeRestrictedReason(reason)) {
                    sawAgeRestriction = true;
                } else if (isBotDetectionReason(reason)) {
                    sawBotDetection = true;
                    failedClientsUntil.put(client.clientName, System.currentTimeMillis() + FAILED_CLIENT_BACKOFF_MS);
                }
                continue;
            }

            int detailsDuration = 0;
            JSONObject videoDetails = playerRes.optJSONObject("videoDetails");
            if (videoDetails != null) {
                detailsDuration = videoDetails.optInt("lengthSeconds", 0);
                if (expectedDurationMs == 0L && detailsDuration > 0) {
                    expectedDurationMs = detailsDuration * 1000L;
                }
            }

            List<InnertubeJsonParser.StreamCandidate> candidates =
                    InnertubeJsonParser.selectAudioCandidates(playerRes, normalizedQuality);

            JSONObject streamingData = playerRes.optJSONObject("streamingData");
            int expiresInSeconds = streamingData != null ? streamingData.optInt("expiresInSeconds", 18000) : 18000;

            int limit = Math.min(candidates.size(), 6);
            for (int i = 0; i < limit; i++) {
                InnertubeJsonParser.StreamCandidate candidate = candidates.get(i);
                if (InnertubeJsonParser.isLikelyPreview(candidate, expectedDurationMs)) {
                    continue;
                }

                String resolvedUrl;
                try {
                    resolvedUrl = NewPipeBridge.resolveStreamUrl(
                            apiClient,
                            candidate,
                            videoId,
                            client,
                            poToken
                    );
                } catch (ReCaptchaException rec) {
                    reCaptchaError = rec;
                    continue;
                } catch (Exception ignored) {
                    continue;
                }

                if (validateStreamStatus(resolvedUrl, client)) {
                    int finalDurationSec = detailsDuration > 0
                            ? detailsDuration
                            : (candidate.approxDurationMs > 0 ? (int) Math.round(candidate.approxDurationMs / 1000.0) : 200);
                    ResolvedStream resolved = new ResolvedStream(
                            resolvedUrl,
                            candidate.mimeType,
                            candidate.bitrate,
                            finalDurationSec,
                            client.clientName,
                            System.currentTimeMillis() + (expiresInSeconds * 1000L)
                    );
                    streamCache.put(cacheKey, resolved);
                    return resolved;
                }
            }

            String hlsUrl = InnertubeJsonParser.extractHlsManifestUrl(playerRes);
            if (!hlsUrl.isEmpty() && validateManifestStatus(hlsUrl, client)) {
                int finalDurationSec = detailsDuration > 0 ? detailsDuration : 200;
                ResolvedStream resolved = new ResolvedStream(
                        hlsUrl,
                        "application/x-mpegURL",
                        128000,
                        finalDurationSec,
                        client.clientName,
                        System.currentTimeMillis() + (expiresInSeconds * 1000L)
                );
                streamCache.put(cacheKey, resolved);
                return resolved;
            }
        }

        if (sawAgeRestriction) {
            throw new IOException("This track is age-restricted on YouTube — please try another version.");
        }
        if (reCaptchaError != null) {
            throw new IOException("YouTube temporarily requested human verification — please try another track.", reCaptchaError);
        }
        if (sawBotDetection) {
            throw new IOException("YouTube temporarily rate-limited stream clients from this network — please retry in a moment.");
        }
        throw new IOException("No playable audio stream found for " + videoId);
    }

    private void warmupVisitorDataAsync() {
        if (cachedVisitorData != null && !cachedVisitorData.isEmpty()) return;
        if (!visitorWarmupRunning.compareAndSet(false, true)) return;
        searchExecutor.execute(() -> {
            try {
                ensureVisitorData();
            } finally {
                visitorWarmupRunning.set(false);
            }
        });
    }

    private String buildSearchCacheKey(String cleanQuery) {
        return currentCountryCacheTag() + "::" + cleanQuery.toLowerCase(Locale.US);
    }

    private void putSearchCache(String cacheKey, SearchSummaryResult result) {
        if (result == null || result.tracks.length() == 0) return;
        if (searchCache.size() >= MAX_SEARCH_CACHE_ENTRIES) {
            long now = System.currentTimeMillis();
            searchCache.entrySet().removeIf(e -> e.getValue().expiresAtMs <= now);
            if (searchCache.size() >= MAX_SEARCH_CACHE_ENTRIES) {
                searchCache.clear();
            }
        }
        searchCache.put(cacheKey, new CachedSearchSummary(result, System.currentTimeMillis() + SEARCH_CACHE_TTL_MS));
    }

    private static SearchSummaryResult sliceSearchSummary(SearchSummaryResult full, int trackLimit, int playlistLimit) {
        return new SearchSummaryResult(
                sliceJsonArray(full.tracks, trackLimit),
                sliceJsonArray(full.playlists, playlistLimit),
                full.correctedQuery,
                full.lyricMatched
        );
    }

    private static JSONArray sliceJsonArray(JSONArray src, int limit) {
        if (src == null || src.length() <= limit) return src != null ? src : new JSONArray();
        JSONArray out = new JSONArray();
        for (int i = 0; i < limit && i < src.length(); i++) {
            JSONObject obj = src.optJSONObject(i);
            if (obj != null) out.put(obj);
        }
        return out;
    }

    private static JSONArray mergeUniqueTrackArrays(List<JSONArray> sources, int limit) {
        JSONArray merged = new JSONArray();
        Set<String> seenIds = new HashSet<>();
        for (JSONArray list : sources) {
            if (list == null) continue;
            for (int i = 0; i < list.length() && merged.length() < limit; i++) {
                JSONObject item = list.optJSONObject(i);
                if (item == null) continue;
                String vid = item.optString("youtubeVideoId", "");
                if (!vid.isEmpty() && seenIds.add(vid)) {
                    merged.put(item);
                }
            }
        }
        return merged;
    }

    private static boolean isPotentialLyricQuery(String query) {
        String norm = query.toLowerCase(Locale.US)
                .replaceAll("[^\\p{L}\\p{N}\\s]+", " ")
                .replaceAll("\\s+", " ")
                .trim();
        if (norm.isEmpty()) return false;
        if (norm.contains(" lyrics")) return true;
        String[] parts = norm.split(" ");
        return parts.length >= 3 && query.length() >= 12;
    }

    private static boolean hasDirectTitleOrArtistMatch(String query, JSONArray tracks, int inspectCount) {
        if (tracks == null || tracks.length() == 0) return false;
        String nq = query.toLowerCase(Locale.US)
                .replaceAll("[^\\p{L}\\p{N}\\s]+", " ")
                .replaceAll("\\s+", " ")
                .trim();
        if (nq.isEmpty()) return false;
        String[] qTokens = nq.split(" ");
        int maxCheck = Math.min(tracks.length(), Math.max(1, inspectCount));
        for (int i = 0; i < maxCheck; i++) {
            JSONObject item = tracks.optJSONObject(i);
            if (item == null) continue;
            String title = item.optString("title", "")
                    .toLowerCase(Locale.US)
                    .replaceAll("[^\\p{L}\\p{N}\\s]+", " ")
                    .replaceAll("\\s+", " ")
                    .trim();
            String artist = item.optString("artist", "")
                    .toLowerCase(Locale.US)
                    .replaceAll("[^\\p{L}\\p{N}\\s]+", " ")
                    .replaceAll("\\s+", " ")
                    .trim();
            if (title.equals(nq) || artist.equals(nq)) return true;
            if (nq.length() >= 4 && (title.contains(nq) || artist.contains(nq))) return true;
            String combined = title + " " + artist;
            if (qTokens.length >= 2) {
                int hits = 0;
                for (String tok : qTokens) {
                    if (tok.length() >= 2 && combined.contains(tok)) {
                        hits++;
                    }
                }
                if (hits == qTokens.length) return true;
            }
        }
        return false;
    }

    private List<String> fetchLrclibMatchQueries(String lyricQuery) {
        try {
            String encoded = URLEncoder.encode(lyricQuery, StandardCharsets.UTF_8.name());
            Request req = new Request.Builder()
                    .url("https://lrclib.net/api/search?q=" + encoded)
                    .header("User-Agent", "RiVibe/1.0")
                    .header("Accept", "application/json")
                    .get()
                    .build();
            try (Response res = lyricSearchClient.newCall(req).execute()) {
                if (res.isSuccessful() && res.body() != null) {
                    return InnertubeJsonParser.parseLrclibMatchQueries(res.body().string(), lyricQuery);
                }
            }
        } catch (Exception ignored) {}
        return Collections.emptyList();
    }

    private void ensureVisitorData() {
        if (cachedVisitorData != null && !cachedVisitorData.isEmpty()) return;
        Request req = new Request.Builder()
                .url("https://music.youtube.com/sw.js_data")
                .header("User-Agent", YouTubeClientConfig.USER_AGENT_WEB)
                .header("Referer", YouTubeClientConfig.REFERER_YOUTUBE_MUSIC)
                .get()
                .build();
        try (Response res = apiClient.newCall(req).execute()) {
            if (res.isSuccessful() && res.body() != null) {
                String text = res.body().string();
                Matcher m = VISITOR_DATA_PATTERN.matcher(text);
                if (m.find()) {
                    cachedVisitorData = m.group(1);
                }
            }
        } catch (Exception ignored) {}
    }

    private JSONObject postPlayer(
            String videoId,
            YouTubeClientConfig client,
            Integer signatureTimestamp,
            String poToken
    ) throws IOException, JSONException {
        JSONObject body = new JSONObject()
                .put("context", client.buildContext(cachedVisitorData, videoId, contentCountry))
                .put("videoId", videoId)
                .put("contentCheckOk", true)
                .put("racyCheckOk", true);

        if (client.useSignatureTimestamp && signatureTimestamp != null) {
            body.put("playbackContext", new JSONObject().put(
                    "contentPlaybackContext",
                    new JSONObject().put("signatureTimestamp", signatureTimestamp)
            ));
        }
        if (poToken != null && !poToken.isEmpty()) {
            body.put("serviceIntegrityDimensions", new JSONObject().put("poToken", poToken));
        }

        return postInnertube("player", client, body);
    }

    private JSONObject safePostInnertube(String endpoint, YouTubeClientConfig client, JSONObject jsonBody) {
        try {
            return postInnertube(endpoint, client, jsonBody);
        } catch (Exception ignored) {
            return null;
        }
    }

    private JSONObject postInnertube(String endpoint, YouTubeClientConfig client, JSONObject jsonBody)
            throws IOException, JSONException {
        String sep = endpoint.contains("?") ? "&" : "?";
        String baseUrl = (client.apiBaseUrl != null && !client.apiBaseUrl.isEmpty())
                ? client.apiBaseUrl
                : YouTubeClientConfig.API_URL_YOUTUBE_MUSIC;
        String url = baseUrl + endpoint + sep + "prettyPrint=false";
        RequestBody body = RequestBody.create(jsonBody.toString(), JSON_MEDIA_TYPE);

        Request.Builder reqBuilder = new Request.Builder()
                .url(url)
                .header("Content-Type", "application/json")
                .header("X-Goog-Api-Format-Version", "1")
                .header("X-YouTube-Client-Name", client.clientId)
                .header("X-YouTube-Client-Version", client.clientVersion)
                .header("User-Agent", client.userAgent);
        if (client.originHeader != null && !client.originHeader.isEmpty()) {
            reqBuilder.header("X-Origin", client.originHeader);
        }
        if (client.refererHeader != null && !client.refererHeader.isEmpty()) {
            reqBuilder.header("Referer", client.refererHeader);
        }
        Request request = reqBuilder.post(body).build();

        try (Response res = apiClient.newCall(request).execute()) {
            if (!res.isSuccessful()) {
                throw new IOException("Innertube HTTP " + res.code() + " on " + endpoint);
            }
            String text = res.body() != null ? res.body().string() : "{}";
            return new JSONObject(text);
        }
    }

    private boolean validateStreamStatus(String streamUrl, YouTubeClientConfig client) {
        HttpUrl parsed = HttpUrl.parse(streamUrl);
        String cParam = parsed != null ? parsed.queryParameter("c") : null;
        String ua = (cParam != null && !cParam.isEmpty())
                ? YouTubeClientConfig.resolveUserAgent(cParam)
                : client.userAgent;
        String origin = YouTubeClientConfig.resolveOrigin(cParam);
        String referer = YouTubeClientConfig.resolveReferer(cParam);

        // Probe without Range first (matching ExoPlayer OkHttpDataSource GET); YouTube returns 403
        // immediately on un-ranged requests when a full-stream session requires PoToken/WebView.
        Request.Builder reqBuilder = new Request.Builder()
                .url(streamUrl)
                .get()
                .header("User-Agent", ua);
        if (origin != null) reqBuilder.header("Origin", origin);
        if (referer != null) reqBuilder.header("Referer", referer);

        try (Response res = probeClient.newCall(reqBuilder.build()).execute()) {
            int code = res.code();
            if (code == 403) return false;
            return code >= 200 && code < 400;
        } catch (Exception ignored) {
            return false;
        }
    }

    private boolean validateManifestStatus(String hlsUrl, YouTubeClientConfig client) {
        Request.Builder reqBuilder = new Request.Builder()
                .url(hlsUrl)
                .get()
                .header("User-Agent", client.userAgent);
        if (client.originHeader != null) reqBuilder.header("Origin", client.originHeader);
        if (client.refererHeader != null) reqBuilder.header("Referer", client.refererHeader);
        try (Response res = probeClient.newCall(reqBuilder.build()).execute()) {
            int code = res.code();
            return code >= 200 && code < 400;
        } catch (Exception ignored) {
            return false;
        }
    }

    static boolean isAgeRestrictedReason(String reason) {
        if (reason == null) return false;
        String lower = reason.toLowerCase(Locale.US);
        return lower.contains("confirm your age")
                || lower.contains("inappropriate for some users")
                || lower.contains("age-restricted");
    }

    static boolean isBotDetectionReason(String reason) {
        if (reason == null || isAgeRestrictedReason(reason)) return false;
        String lower = reason.toLowerCase(Locale.US);
        return lower.contains("not a bot")
                || lower.contains("unusual traffic")
                || (lower.contains("confirm") && lower.contains("bot"))
                || (lower.contains("verify") && lower.contains("human"));
    }

    /**
     * Fetches lyrics for a YouTube Music videoId via Innertube /next -> lyricsBrowseId -> /browse.
     * Returns JSON { "lyrics": String, "syncedLines": JSONArray (optional), "source": "ytmusic" }
     * or null when the track has no YouTube Music lyrics tab.
     */
    public JSONObject fetchLyricsForVideo(String rawVideoId) throws IOException, JSONException {
        String videoId = rawVideoId == null ? "" : rawVideoId.replace("yt-", "").trim();
        if (videoId.isEmpty()) return null;
        ensureVisitorData();

        JSONObject nextBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("videoId", videoId);
        JSONObject nextRes = safePostInnertube("next", YouTubeClientConfig.WEB_REMIX, nextBody);
        String browseId = extractLyricsBrowseId(nextRes);
        if (browseId.isEmpty()) return null;

        JSONObject browseBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("browseId", browseId);
        JSONObject browseRes = safePostInnertube("browse", YouTubeClientConfig.WEB_REMIX, browseBody);
        if (browseRes == null) return null;

        return parseLyricsBrowseResponse(browseRes);
    }

    static String extractLyricsBrowseId(JSONObject nextRes) {
        if (nextRes == null) return "";
        JSONArray tabs = nextRes.optJSONObject("contents") == null ? null
                : nextRes.optJSONObject("contents")
                        .optJSONObject("singleColumnMusicWatchNextResultsRenderer") == null ? null
                : nextRes.optJSONObject("contents")
                        .optJSONObject("singleColumnMusicWatchNextResultsRenderer")
                        .optJSONObject("tabbedRenderer") == null ? null
                : nextRes.optJSONObject("contents")
                        .optJSONObject("singleColumnMusicWatchNextResultsRenderer")
                        .optJSONObject("tabbedRenderer")
                        .optJSONObject("watchNextTabbedResultsRenderer") == null ? null
                : nextRes.optJSONObject("contents")
                        .optJSONObject("singleColumnMusicWatchNextResultsRenderer")
                        .optJSONObject("tabbedRenderer")
                        .optJSONObject("watchNextTabbedResultsRenderer")
                        .optJSONArray("tabs");
        if (tabs == null) return "";

        for (int i = 0; i < tabs.length(); i++) {
            JSONObject tab = tabs.optJSONObject(i);
            JSONObject renderer = tab != null ? tab.optJSONObject("tabRenderer") : null;
            if (renderer == null) continue;
            JSONObject endpoint = renderer.optJSONObject("endpoint");
            JSONObject browse = endpoint != null ? endpoint.optJSONObject("browseEndpoint") : null;
            String id = browse != null ? browse.optString("browseId", "").trim() : "";
            String title = renderer.optString("title", "").trim().toLowerCase(Locale.US);
            if (!id.isEmpty() && (id.startsWith("MPLYt") || "lyrics".equals(title))) {
                return id;
            }
        }
        return "";
    }

    static JSONObject parseLyricsBrowseResponse(JSONObject browseRes) throws JSONException {
        if (browseRes == null) return null;
        StringBuilder plain = new StringBuilder();
        JSONArray syncedLines = new JSONArray();

        JSONObject contents = browseRes.optJSONObject("contents");
        JSONObject sectionList = contents != null ? contents.optJSONObject("sectionListRenderer") : null;
        JSONArray sections = sectionList != null ? sectionList.optJSONArray("contents") : null;
        if (sections != null) {
            for (int i = 0; i < sections.length(); i++) {
                JSONObject sec = sections.optJSONObject(i);
                if (sec == null) continue;

                // Timed lyrics (when YouTube Music supplies synced lines)
                JSONObject timedRenderer = sec.optJSONObject("musicTimedLyricsRenderer");
                if (timedRenderer == null && sec.optJSONObject("elementRenderer") != null) {
                    timedRenderer = sec.optJSONObject("elementRenderer").optJSONObject("timedLyricsModel");
                }
                if (timedRenderer != null) {
                    JSONArray timedData = timedRenderer.optJSONArray("timedLyricsData");
                    if (timedData == null) timedData = timedRenderer.optJSONArray("lines");
                    if (timedData != null) {
                        for (int j = 0; j < timedData.length(); j++) {
                            JSONObject lineObj = timedData.optJSONObject(j);
                            if (lineObj == null) continue;
                            String text = lineObj.optString("lyricLine", "").trim();
                            if (text.isEmpty()) text = lineObj.optString("text", "").trim();
                            JSONObject cue = lineObj.optJSONObject("cueRange");
                            long startMs = cue != null
                                    ? cue.optLong("startTimeMilliseconds", -1L)
                                    : lineObj.optLong("startTimeMs", -1L);
                            if (!text.isEmpty() && startMs >= 0L) {
                                JSONObject entry = new JSONObject();
                                entry.put("timeSec", startMs / 1000.0);
                                entry.put("text", text);
                                syncedLines.put(entry);
                                if (plain.length() > 0) plain.append('\n');
                                plain.append(text);
                            }
                        }
                    }
                }

                // Plain description shelf fallback (standard MPLYt_ response)
                JSONObject shelf = sec.optJSONObject("musicDescriptionShelfRenderer");
                if (shelf != null && plain.length() == 0) {
                    JSONObject desc = shelf.optJSONObject("description");
                    JSONArray runs = desc != null ? desc.optJSONArray("runs") : null;
                    if (runs != null) {
                        for (int r = 0; r < runs.length(); r++) {
                            JSONObject run = runs.optJSONObject(r);
                            if (run != null) {
                                plain.append(run.optString("text", ""));
                            }
                        }
                    }
                }
            }
        }

        String text = plain.toString().trim();
        if (text.isEmpty()) return null;

        JSONObject result = new JSONObject();
        result.put("lyrics", text);
        result.put("source", "ytmusic");
        if (syncedLines.length() > 0) {
            result.put("syncedLines", syncedLines);
        }
        return result;
    }

    private static void appendUnique(JSONArray target, JSONArray incoming, Set<String> seen, int limit) {
        if (incoming == null) return;
        for (int i = 0; i < incoming.length() && target.length() < limit; i++) {
            JSONObject obj = incoming.optJSONObject(i);
            if (obj == null) continue;
            String id = obj.optString("youtubeVideoId", "");
            if (id.isEmpty()) id = obj.optString("id", "");
            if (!id.isEmpty() && seen.add(id)) {
                target.put(obj);
            }
        }
    }

    private static Map<String, String> createMoodMap() {
        Map<String, String> m = new HashMap<>();
        m.put("all", "top hits chill electronic indie");
        m.put("for-you", "indie synth pop chill mix");
        m.put("chill", "chill acoustic indie lofi");
        m.put("focus", "ambient instrumental study piano");
        m.put("late-night", "late night r&b synthwave");
        m.put("workout", "upbeat electronic dance hits");
        m.put("indie", "indie alternative dream pop");
        m.put("jazz", "modern jazz instrumental mix");
        return m;
    }
}
