package com.rivibe.app.nativeaudio;

import java.io.IOException;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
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

    private final OkHttpClient apiClient;
    private final OkHttpClient probeClient;
    private final ConcurrentHashMap<String, ResolvedStream> streamCache = new ConcurrentHashMap<>();
    private final ConcurrentHashMap<String, Long> failedClientsUntil = new ConcurrentHashMap<>();
    private volatile String cachedVisitorData = null;
    private volatile String contentCountry = "";

    public InnertubeMusicClient(OkHttpClient apiClient, OkHttpClient probeClient) {
        this.apiClient = apiClient;
        this.probeClient = probeClient;
    }

    public void setContentCountry(String countryCode) {
        String normalized = AudioQualityConfig.normalizeStoredCountry(countryCode);
        if (!normalized.equals(this.contentCountry)) {
            this.contentCountry = normalized;
            this.cachedVisitorData = null;
            streamCache.clear();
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

    private String buildStreamCacheKey(String videoId, String quality) {
        return videoId + ":" + AudioQualityConfig.normalizeQualityKey(quality) + ":" + currentCountryCacheTag();
    }

    public JSONArray searchSongs(String query, int limit) throws IOException, JSONException {
        String clean = query == null ? "" : query.trim();
        if (clean.isEmpty()) return new JSONArray();
        ensureVisitorData();

        int targetLimit = Math.max(1, limit);
        JSONObject broadBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("query", clean);
        JSONObject broadRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, broadBody);
        JSONArray broadParsed = broadRes != null
                ? InnertubeJsonParser.parseSearchSongs(broadRes, targetLimit)
                : new JSONArray();

        JSONObject body = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("query", clean)
                .put("params", FILTER_SONG_PARAM);
        JSONObject res = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, body);
        JSONArray songParsed = res != null
                ? InnertubeJsonParser.parseSearchSongs(res, targetLimit)
                : new JSONArray();

        JSONArray merged = new JSONArray();
        Set<String> seenIds = new HashSet<>();
        for (JSONArray list : new JSONArray[] { songParsed, broadParsed }) {
            for (int i = 0; i < list.length() && merged.length() < targetLimit; i++) {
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

    public JSONArray searchPlaylists(String query, int limit) throws IOException, JSONException {
        String clean = query == null ? "" : query.trim();
        if (clean.isEmpty()) return new JSONArray();
        ensureVisitorData();

        int targetLimit = Math.max(1, Math.min(limit, 30));
        JSONObject playlistBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("query", clean)
                .put("params", FILTER_PLAYLIST_PARAM);
        JSONObject playlistRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, playlistBody);
        JSONArray filtered = playlistRes != null
                ? InnertubeJsonParser.parseSearchPlaylists(playlistRes, targetLimit)
                : new JSONArray();

        if (filtered.length() >= targetLimit) return filtered;

        JSONObject broadBody = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("query", clean);
        JSONObject broadRes = safePostInnertube("search", YouTubeClientConfig.WEB_REMIX, broadBody);
        JSONArray broad = broadRes != null
                ? InnertubeJsonParser.parseSearchPlaylists(broadRes, targetLimit)
                : new JSONArray();

        JSONArray merged = new JSONArray();
        Set<String> seenIds = new HashSet<>();
        for (JSONArray list : new JSONArray[] { filtered, broad }) {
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
        ensureVisitorData();

        JSONObject body = new JSONObject()
                .put("context", YouTubeClientConfig.WEB_REMIX.buildContext(cachedVisitorData, null, contentCountry))
                .put("input", clean);
        JSONObject res = safePostInnertube("music/get_search_suggestions", YouTubeClientConfig.WEB_REMIX, body);
        return InnertubeJsonParser.parseSearchSuggestions(res);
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
        Integer signatureTimestamp = NewPipeBridge.getSignatureTimestampOrNull(apiClient, videoId);

        long expectedDurationMs = 0L;
        boolean sawBotDetection = false;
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
                if (isBotDetectionReason(reason)) {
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
            if (candidates.isEmpty()) continue;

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
                    break;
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
            if (reCaptchaError != null) break;
        }

        if (reCaptchaError != null) {
            throw new IOException("YouTube temporarily requested human verification — please try another track.", reCaptchaError);
        }
        if (sawBotDetection) {
            throw new IOException("YouTube temporarily rate-limited stream clients from this network — please retry in a moment.");
        }
        throw new IOException("No playable audio stream found for " + videoId);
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
        String url = YouTubeClientConfig.API_URL_YOUTUBE_MUSIC + endpoint + sep + "prettyPrint=false";
        RequestBody body = RequestBody.create(jsonBody.toString(), JSON_MEDIA_TYPE);

        Request request = new Request.Builder()
                .url(url)
                .header("Content-Type", "application/json")
                .header("X-Goog-Api-Format-Version", "1")
                .header("X-YouTube-Client-Name", client.clientId)
                .header("X-YouTube-Client-Version", client.clientVersion)
                .header("X-Origin", YouTubeClientConfig.ORIGIN_YOUTUBE_MUSIC)
                .header("Referer", YouTubeClientConfig.REFERER_YOUTUBE_MUSIC)
                .header("User-Agent", client.userAgent)
                .post(body)
                .build();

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

        String[] probeRanges = YouTubeClientConfig.isWebLikeClient(cParam)
                ? new String[] { "bytes=0-0", "bytes=262144-262145" }
                : new String[] { "bytes=0-0" };

        for (String range : probeRanges) {
            Request.Builder reqBuilder = new Request.Builder()
                    .url(streamUrl)
                    .get()
                    .header("User-Agent", ua)
                    .header("Range", range);
            if (origin != null) reqBuilder.header("Origin", origin);
            if (referer != null) reqBuilder.header("Referer", referer);

            try (Response res = probeClient.newCall(reqBuilder.build()).execute()) {
                int code = res.code();
                if (code == 403) return false;
                if ((code < 200 || code >= 400) && code != 416) return false;
            } catch (Exception ignored) {
                return false;
            }
        }
        return true;
    }

    private static boolean isBotDetectionReason(String reason) {
        if (reason == null) return false;
        String lower = reason.toLowerCase(Locale.US);
        return lower.contains("sign in")
                || lower.contains("bot")
                || (lower.contains("confirm") && lower.contains("not a"))
                || (lower.contains("verify") && lower.contains("human"));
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
