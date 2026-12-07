package com.rivibe.app.nativeaudio;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Parses YouTube Music Innertube responses (search, next/radio, browse/related, and player formats)
 * into normalized JSON track records and ranked audio stream candidates.
 */
public final class InnertubeJsonParser {

    private static final Pattern CODEC_PATTERN = Pattern.compile("codecs=\"([^\"]+)\"");
    private static final Pattern TIME_PATTERN = Pattern.compile("^\\d+(?::\\d{1,2}){1,2}$");
    private static final Pattern WIKI_ATTRIBUTION_PATTERN = Pattern.compile(
            "(?:\\s*\\n+\\s*|\\s+)From Wikipedia\\s*(?:\\([^)]*\\)|,[^\\n]*)?\\s*under Creative Commons[\\s\\S]*$",
            Pattern.CASE_INSENSITIVE
    );

    private InnertubeJsonParser() {}

    public static final class StreamCandidate {
        public final int itag;
        public final String url;
        public final String signatureCipher;
        public final String cipher;
        public final String mimeType;
        public final int bitrate;
        public final int sampleRate;
        public final long approxDurationMs;

        public StreamCandidate(
                int itag,
                String url,
                String signatureCipher,
                String cipher,
                String mimeType,
                int bitrate,
                int sampleRate,
                long approxDurationMs
        ) {
            this.itag = itag;
            this.url = url;
            this.signatureCipher = signatureCipher;
            this.cipher = cipher;
            this.mimeType = mimeType;
            this.bitrate = bitrate;
            this.sampleRate = sampleRate;
            this.approxDurationMs = approxDurationMs;
        }
    }

    public static final class WatchEndpointSpec {
        public final String videoId;
        public final String playlistId;
        public final String playlistSetVideoId;
        public final Integer index;
        public final String params;

        public WatchEndpointSpec(
                String videoId,
                String playlistId,
                String playlistSetVideoId,
                Integer index,
                String params
        ) {
            this.videoId = videoId != null ? videoId.trim() : "";
            this.playlistId = playlistId != null ? playlistId.trim() : "";
            this.playlistSetVideoId = playlistSetVideoId != null ? playlistSetVideoId.trim() : "";
            this.index = index;
            this.params = params != null ? params.trim() : "";
        }

        public static WatchEndpointSpec fromVideoId(String videoId) {
            String clean = videoId != null ? videoId.replace("yt-", "").trim() : "";
            return new WatchEndpointSpec(clean, "", "", null, "");
        }

        public static WatchEndpointSpec fromPlaylistId(String playlistId, String params) {
            return new WatchEndpointSpec("", playlistId, "", null, params);
        }

        public boolean isEmpty() {
            return videoId.isEmpty() && playlistId.isEmpty();
        }
    }

    public static final class NextPageResult {
        public final String title;
        public final JSONArray items;
        public final int currentIndex;
        public final WatchEndpointSpec endpoint;
        public final WatchEndpointSpec automixEndpoint;
        public final String continuation;
        public final String lyricsBrowseId;
        public final String relatedBrowseId;

        public NextPageResult(
                String title,
                JSONArray items,
                int currentIndex,
                WatchEndpointSpec endpoint,
                WatchEndpointSpec automixEndpoint,
                String continuation,
                String lyricsBrowseId,
                String relatedBrowseId
        ) {
            this.title = title != null ? title : "";
            this.items = items != null ? items : new JSONArray();
            this.currentIndex = currentIndex;
            this.endpoint = endpoint;
            this.automixEndpoint = automixEndpoint;
            this.continuation = continuation;
            this.lyricsBrowseId = lyricsBrowseId;
            this.relatedBrowseId = relatedBrowseId;
        }
    }

    public static JSONArray parseSearchSongs(JSONObject root, int limit) {
        JSONArray results = new JSONArray();
        if (root == null) return results;
        int targetLimit = Math.max(1, limit);
        Set<String> seenVideoIds = new HashSet<>();

        // Prefer YT Music's Top Result card + Songs + Videos shelves in order
        // before walking remaining shelves (avoids buried album/playlist clutter).
        JSONArray tabs = optArray(root, "contents", "tabbedSearchResultsRenderer", "tabs");
        if (tabs != null) {
            List<JSONObject> videoShelves = new ArrayList<>();
            for (int t = 0; t < tabs.length() && results.length() < targetLimit; t++) {
                JSONArray sections = optArray(
                        tabs.optJSONObject(t),
                        "tabRenderer",
                        "content",
                        "sectionListRenderer",
                        "contents"
                );
                if (sections == null) continue;
                for (int s = 0; s < sections.length() && results.length() < targetLimit; s++) {
                    JSONObject sec = sections.optJSONObject(s);
                    if (sec == null) continue;
                    JSONObject cardShelf = sec.optJSONObject("musicCardShelfRenderer");
                    if (cardShelf != null) {
                        JSONObject topTrack = parseMusicCardShelfSong(cardShelf);
                        if (topTrack != null) {
                            String vid = topTrack.optString("youtubeVideoId", "");
                            if (!vid.isEmpty() && seenVideoIds.add(vid)) {
                                try {
                                    topTrack.put("isTopResult", true);
                                } catch (JSONException ignored) {}
                                results.put(topTrack);
                            }
                        }
                        JSONArray cardContents = cardShelf.optJSONArray("contents");
                        if (cardContents != null) {
                            collectRenderersRecursive(cardContents, results, seenVideoIds, targetLimit);
                        }
                        continue;
                    }
                    JSONObject shelf = sec.optJSONObject("musicShelfRenderer");
                    if (shelf != null) {
                        String shelfTitle = joinRunsText(optArray(shelf, "title", "runs"))
                                .toLowerCase(Locale.US);
                        if (shelfTitle.contains("video")) {
                            videoShelves.add(shelf);
                            continue;
                        }
                        if (shelfTitle.contains("playlist")
                                || shelfTitle.contains("album")
                                || shelfTitle.contains("artist")
                                || shelfTitle.contains("podcast")
                                || shelfTitle.contains("episode")
                                || shelfTitle.contains("profile")) {
                            continue;
                        }
                        collectRenderersRecursive(shelf, results, seenVideoIds, targetLimit);
                    }
                }
            }
            for (JSONObject vs : videoShelves) {
                if (results.length() >= targetLimit) break;
                collectRenderersRecursive(vs, results, seenVideoIds, targetLimit);
            }
        }

        if (results.length() < targetLimit) {
            collectRenderersRecursive(root, results, seenVideoIds, targetLimit);
        }
        return results;
    }

    public static String extractCorrectedQuery(JSONObject root) {
        return extractCorrectedQueryRecursive(root);
    }

    private static String extractCorrectedQueryRecursive(Object node) {
        if (node == null) return "";
        if (node instanceof JSONObject obj) {
            JSONObject showing = obj.optJSONObject("showingResultsForRenderer");
            if (showing != null) {
                String q = joinRunsText(optArray(showing, "correctedQuery", "runs"));
                if (!q.isEmpty()) return q;
            }
            JSONObject didYouMean = obj.optJSONObject("didYouMeanRenderer");
            if (didYouMean != null) {
                String q = joinRunsText(optArray(didYouMean, "didYouMean", "runs"));
                if (!q.isEmpty()) return q;
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    String found = extractCorrectedQueryRecursive(obj.opt(names.optString(i)));
                    if (!found.isEmpty()) return found;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                String found = extractCorrectedQueryRecursive(arr.opt(i));
                if (!found.isEmpty()) return found;
            }
        }
        return "";
    }

    /**
     * Parses LRCLIB `/api/search` results and returns up to 2 `"trackName artistName"` queries
     * whose lyric text/metadata best matches the user's lyric search string.
     */
    public static List<String> parseLrclibMatchQueries(String jsonArrayText, String lyricQuery) {
        List<String> out = new ArrayList<>();
        if (jsonArrayText == null || jsonArrayText.trim().isEmpty()) return out;
        try {
            JSONArray arr = new JSONArray(jsonArrayText);
            if (arr.length() == 0) return out;

            String normQuery = lyricQuery == null
                    ? ""
                    : lyricQuery.toLowerCase(Locale.US).replaceAll("[^\\p{L}\\p{N}\\s]+", " ").replaceAll("\\s+", " ").trim();
            List<String> qTokens = new ArrayList<>();
            if (!normQuery.isEmpty()) {
                for (String tok : normQuery.split(" ")) {
                    if (tok.length() >= 2) qTokens.add(tok);
                }
            }

            final class ScoredQuery {
                final String query;
                final int score;
                ScoredQuery(String q, int s) { query = q; score = s; }
            }
            List<ScoredQuery> candidates = new ArrayList<>();
            Set<String> seenPairs = new HashSet<>();

            for (int i = 0; i < Math.min(arr.length(), 20); i++) {
                JSONObject row = arr.optJSONObject(i);
                if (row == null || row.optBoolean("instrumental", false)) continue;
                String trackName = row.optString("trackName", "").trim();
                String artistName = row.optString("artistName", "").trim();
                if (trackName.isEmpty() || artistName.isEmpty()) continue;

                String pairKey = (trackName + "::" + artistName).toLowerCase(Locale.US);
                if (!seenPairs.add(pairKey)) continue;

                String plain = row.optString("plainLyrics", "");
                String synced = row.optString("syncedLyrics", "");
                String lyricBlob = (plain + "\n" + synced + "\n" + trackName + " " + artistName)
                        .toLowerCase(Locale.US)
                        .replaceAll("\\[\\d+:\\d+(?:\\.\\d+)?\\]", " ")
                        .replaceAll("[^\\p{L}\\p{N}\\s]+", " ")
                        .replaceAll("\\s+", " ")
                        .trim();

                int score = Math.max(0, 20 - i);
                if (!normQuery.isEmpty() && lyricBlob.contains(normQuery)) {
                    score += 120;
                }
                if (!qTokens.isEmpty()) {
                    int matchedTokens = 0;
                    for (String tok : qTokens) {
                        if (lyricBlob.contains(tok)) matchedTokens++;
                    }
                    score += matchedTokens * 18;
                    if (matchedTokens == qTokens.size()) score += 45;
                }
                if (!plain.isEmpty() || !synced.isEmpty()) {
                    score += 10;
                }
                candidates.add(new ScoredQuery(trackName + " " + artistName, score));
            }

            Collections.sort(candidates, (a, b) -> Integer.compare(b.score, a.score));
            for (int i = 0; i < Math.min(2, candidates.size()); i++) {
                out.add(candidates.get(i).query);
            }
        } catch (JSONException ignored) {}
        return out;
    }

    public static NextPageResult parseNextPage(JSONObject root, WatchEndpointSpec requestEndpoint) {
        if (root == null) {
            return new NextPageResult("", new JSONArray(), 0, requestEndpoint, null, null, null, null);
        }

        JSONObject continuationPanel = optObj(root, "continuationContents", "playlistPanelContinuation");
        JSONObject singleCol = optObj(root, "contents", "singleColumnMusicWatchNextResultsRenderer");
        JSONObject tabbed = optObj(singleCol, "tabbedRenderer", "watchNextTabbedResultsRenderer");
        JSONArray tabs = tabbed != null ? tabbed.optJSONArray("tabs") : null;

        JSONObject musicQueueRenderer = null;
        String lyricsBrowseId = null;
        String relatedBrowseId = null;
        if (tabs != null) {
            if (tabs.length() > 0) {
                musicQueueRenderer = optObj(tabs.optJSONObject(0), "tabRenderer", "content", "musicQueueRenderer");
            }
            if (tabs.length() > 1) {
                String lid = optString(tabs.optJSONObject(1), "tabRenderer", "endpoint", "browseEndpoint", "browseId");
                if (!lid.isEmpty()) lyricsBrowseId = lid;
            }
            if (tabs.length() > 2) {
                String rid = optString(tabs.optJSONObject(2), "tabRenderer", "endpoint", "browseEndpoint", "browseId");
                if (!rid.isEmpty()) relatedBrowseId = rid;
            }
            if (relatedBrowseId == null) {
                relatedBrowseId = extractRelatedBrowseId(root);
            }
        }

        JSONObject playlistPanelRenderer = continuationPanel != null
                ? continuationPanel
                : optObj(musicQueueRenderer, "content", "playlistPanelRenderer");

        String title = "";
        JSONArray headerSubtitle = optArray(
                musicQueueRenderer,
                "header",
                "musicQueueHeaderRenderer",
                "subtitle",
                "runs"
        );
        if (headerSubtitle != null) {
            title = joinRunsText(headerSubtitle);
        }

        JSONArray items = new JSONArray();
        Set<String> seen = new HashSet<>();
        int currentIndex = -1;
        WatchEndpointSpec automixEndpoint = null;
        String continuation = extractPanelContinuation(playlistPanelRenderer);

        if (playlistPanelRenderer != null) {
            JSONArray contents = playlistPanelRenderer.optJSONArray("contents");
            if (contents != null) {
                for (int i = 0; i < contents.length(); i++) {
                    JSONObject entry = contents.optJSONObject(i);
                    if (entry == null) continue;
                    JSONObject panelVideo = entry.optJSONObject("playlistPanelVideoRenderer");
                    if (panelVideo != null) {
                        JSONObject track = parsePlaylistPanelVideo(panelVideo);
                        if (track != null) {
                            String vid = track.optString("youtubeVideoId", "");
                            if (!vid.isEmpty() && seen.add(vid)) {
                                if (panelVideo.optBoolean("selected", false) && currentIndex < 0) {
                                    currentIndex = items.length();
                                }
                                items.put(track);
                            }
                        }
                    } else if (i == contents.length() - 1) {
                        JSONObject watchPlaylistEndpoint = optObj(
                                entry,
                                "automixPreviewVideoRenderer",
                                "content",
                                "automixPlaylistVideoRenderer",
                                "navigationEndpoint",
                                "watchPlaylistEndpoint"
                        );
                        if (watchPlaylistEndpoint != null) {
                            String pid = watchPlaylistEndpoint.optString("playlistId", "").trim();
                            String params = watchPlaylistEndpoint.optString("params", "").trim();
                            if (!pid.isEmpty()) {
                                automixEndpoint = WatchEndpointSpec.fromPlaylistId(pid, params);
                            }
                        }
                    }
                }
            }
        }

        if (currentIndex < 0) {
            currentIndex = 0;
        }

        return new NextPageResult(
                title,
                items,
                currentIndex,
                requestEndpoint,
                automixEndpoint,
                continuation,
                lyricsBrowseId,
                relatedBrowseId
        );
    }

    private static String extractPanelContinuation(JSONObject panelRenderer) {
        if (panelRenderer == null) return null;
        JSONArray continuations = panelRenderer.optJSONArray("continuations");
        if (continuations == null || continuations.length() == 0) return null;
        for (int i = 0; i < continuations.length(); i++) {
            JSONObject c = continuations.optJSONObject(i);
            if (c == null) continue;
            String nextToken = optString(c, "nextContinuationData", "continuation").trim();
            if (!nextToken.isEmpty()) return nextToken;
            String radioToken = optString(c, "nextRadioContinuationData", "continuation").trim();
            if (!radioToken.isEmpty()) return radioToken;
        }
        return null;
    }

    public static String extractRelatedBrowseId(JSONObject nextResponse) {
        JSONObject singleCol = optObj(nextResponse, "contents", "singleColumnMusicWatchNextResultsRenderer");
        JSONObject tabbed = optObj(singleCol, "tabbedRenderer", "watchNextTabbedResultsRenderer");
        if (tabbed == null) return null;
        JSONArray tabs = tabbed.optJSONArray("tabs");
        if (tabs == null) return null;

        for (int i = 0; i < tabs.length(); i++) {
            JSONObject tabRenderer = optObj(tabs.optJSONObject(i), "tabRenderer");
            JSONObject browseEndpoint = optObj(tabRenderer, "endpoint", "browseEndpoint");
            if (browseEndpoint != null) {
                String browseId = browseEndpoint.optString("browseId", "");
                if (!browseId.isEmpty() && (browseId.startsWith("MPTRt_") || i == 2)) {
                    return browseId;
                }
            }
        }
        return null;
    }

    public static String extractAutomixPlaylistId(JSONObject nextResponse) {
        JSONArray panelContents = optArray(
                nextResponse,
                "contents",
                "singleColumnMusicWatchNextResultsRenderer",
                "tabbedRenderer",
                "watchNextTabbedResultsRenderer",
                "tabs"
        );
        if (panelContents == null || panelContents.length() == 0) return null;
        JSONObject firstTab = panelContents.optJSONObject(0);
        JSONArray queueItems = optArray(
                firstTab,
                "tabRenderer",
                "content",
                "musicQueueRenderer",
                "content",
                "playlistPanelRenderer",
                "contents"
        );
        if (queueItems == null) return null;
        for (int i = queueItems.length() - 1; i >= 0; i--) {
            JSONObject item = queueItems.optJSONObject(i);
            JSONObject watchPlaylistEndpoint = optObj(
                    item,
                    "automixPreviewVideoRenderer",
                    "content",
                    "automixPlaylistVideoRenderer",
                    "navigationEndpoint",
                    "watchPlaylistEndpoint"
            );
            if (watchPlaylistEndpoint != null) {
                String pid = watchPlaylistEndpoint.optString("playlistId", "");
                if (!pid.isEmpty()) return pid;
            }
        }
        return null;
    }

    public static JSONArray parseNextQueueAndRelated(JSONObject nextOrBrowseRoot, Set<String> seenVideoIds, int limit) {
        JSONArray out = new JSONArray();
        collectRenderersRecursive(nextOrBrowseRoot, out, seenVideoIds, limit);
        return out;
    }

    public static List<StreamCandidate> selectAudioCandidates(JSONObject playerResponse, String quality) {
        JSONObject streamingData = playerResponse != null ? playerResponse.optJSONObject("streamingData") : null;
        if (streamingData == null) return Collections.emptyList();

        JSONArray adaptive = streamingData.optJSONArray("adaptiveFormats");
        List<StreamCandidate> audioFormats = new ArrayList<>();
        if (adaptive != null) {
            for (int i = 0; i < adaptive.length(); i++) {
                JSONObject f = adaptive.optJSONObject(i);
                if (f == null) continue;
                if (f.has("width") && !f.isNull("width")) continue; // video track
                String mimeType = f.optString("mimeType", "");
                if (!mimeType.toLowerCase(Locale.US).startsWith("audio/")) continue;

                int bitrate = f.optInt("bitrate", 0);
                if (bitrate <= 0) continue;

                String url = nonEmpty(f.optString("url", null));
                String sigCipher = nonEmpty(f.optString("signatureCipher", null));
                String cipher = nonEmpty(f.optString("cipher", null));
                if (url == null && sigCipher == null && cipher == null) continue;

                audioFormats.add(new StreamCandidate(
                        f.optInt("itag", 0),
                        url,
                        sigCipher,
                        cipher,
                        mimeType,
                        bitrate,
                        f.optInt("audioSampleRate", 44100),
                        parseApproxDurationMs(f)
                ));
            }
        }

        List<StreamCandidate> candidates = new ArrayList<>();
        if (!audioFormats.isEmpty()) {
            int targetBitrate = AudioQualityConfig.targetBitrateForQuality(quality);

            Comparator<StreamCandidate> preferHigher = (a, b) -> {
                int directCmp = Boolean.compare(b.url != null, a.url != null);
                if (directCmp != 0) return directCmp;
                int bitCmp = Integer.compare(b.bitrate, a.bitrate);
                if (bitCmp != 0) return bitCmp;
                return Integer.compare(codecRank(b.mimeType), codecRank(a.mimeType));
            };

            List<StreamCandidate> belowOrEqual = new ArrayList<>();
            List<StreamCandidate> aboveTarget = new ArrayList<>();
            for (StreamCandidate candidate : audioFormats) {
                if (candidate.bitrate <= targetBitrate) {
                    belowOrEqual.add(candidate);
                } else {
                    aboveTarget.add(candidate);
                }
            }

            if (!belowOrEqual.isEmpty()) {
                belowOrEqual.sort(preferHigher);
                candidates.addAll(belowOrEqual);
            } else {
                aboveTarget.sort((a, b) -> {
                    int directCmp = Boolean.compare(b.url != null, a.url != null);
                    if (directCmp != 0) return directCmp;
                    return Integer.compare(a.bitrate, b.bitrate);
                });
                candidates.addAll(aboveTarget);
            }
        }

        // Progressive muxed formats (e.g., itag 18 AAC+MP4) as last-resort ExoPlayer audio fallback
        JSONArray progressive = streamingData.optJSONArray("formats");
        if (progressive != null) {
            List<StreamCandidate> progList = new ArrayList<>();
            for (int i = 0; i < progressive.length(); i++) {
                JSONObject f = progressive.optJSONObject(i);
                if (f == null) continue;
                String mimeType = f.optString("mimeType", "");
                if (!mimeType.toLowerCase(Locale.US).startsWith("audio/")
                        && !mimeType.toLowerCase(Locale.US).startsWith("video/")) {
                    continue;
                }
                int bitrate = f.optInt("bitrate", 128000);
                String url = nonEmpty(f.optString("url", null));
                String sigCipher = nonEmpty(f.optString("signatureCipher", null));
                String cipher = nonEmpty(f.optString("cipher", null));
                if (url == null && sigCipher == null && cipher == null) continue;

                progList.add(new StreamCandidate(
                        f.optInt("itag", 0),
                        url,
                        sigCipher,
                        cipher,
                        mimeType,
                        bitrate,
                        f.optInt("audioSampleRate", 44100),
                        parseApproxDurationMs(f)
                ));
            }
            progList.sort((a, b) -> Boolean.compare(b.url != null, a.url != null));
            candidates.addAll(progList);
        }
        return candidates;
    }

    private static long parseApproxDurationMs(JSONObject format) {
        String approxStr = format.optString("approxDurationMs", "");
        if (approxStr.isEmpty()) return 0L;
        try {
            return Long.parseLong(approxStr);
        } catch (NumberFormatException ignored) {
            return 0L;
        }
    }

    public static String extractHlsManifestUrl(JSONObject playerResponse) {
        if (playerResponse == null) return "";
        JSONObject streamingData = playerResponse.optJSONObject("streamingData");
        if (streamingData == null) return "";
        return streamingData.optString("hlsManifestUrl", "").trim();
    }

    public static boolean isLikelyPreview(StreamCandidate candidate, long expectedDurationMs) {
        if (expectedDurationMs < 90_000L || candidate.approxDurationMs <= 0L) return false;
        long cap = Math.min(90_000L, (expectedDurationMs * 9L) / 10L);
        return candidate.approxDurationMs >= 1L && candidate.approxDurationMs <= cap;
    }

    public static String toHighResThumbnail(String url) {
        if (url == null || url.isEmpty()) return "";
        String clean = url.trim();
        if (clean.startsWith("//")) {
            clean = "https:" + clean;
        } else if (clean.startsWith("http://")) {
            clean = "https://" + clean.substring(7);
        }
        if (clean.contains("googleusercontent.com")) {
            int eqIdx = clean.indexOf('=');
            if (eqIdx > 0) {
                String suffix = clean.substring(eqIdx);
                boolean isPortrait = suffix.contains("-p-");
                return clean.substring(0, eqIdx)
                        + (isPortrait ? "=w800-h800-p-l95-rj" : "=w800-h800-l95-rj");
            }
            return clean + "=w800-h800-l95-rj";
        }
        if (clean.contains("i.ytimg.com/vi/")) {
            int qIdx = clean.indexOf('?');
            String base = qIdx > 0 ? clean.substring(0, qIdx) : clean;
            if (base.endsWith("/default.jpg") || base.endsWith("/mqdefault.jpg")) {
                return base.substring(0, base.lastIndexOf('/') + 1) + "hqdefault.jpg";
            }
            return base;
        }
        return clean;
    }

    public static int parseDurationSeconds(String text) {
        if (text == null) return 0;
        String trimmed = text.trim();
        if (!TIME_PATTERN.matcher(trimmed).matches()) return 0;
        String[] parts = trimmed.split(":");
        try {
            if (parts.length == 2) {
                return Integer.parseInt(parts[0]) * 60 + Integer.parseInt(parts[1]);
            }
            if (parts.length == 3) {
                return Integer.parseInt(parts[0]) * 3600
                        + Integer.parseInt(parts[1]) * 60
                        + Integer.parseInt(parts[2]);
            }
        } catch (NumberFormatException ignored) {}
        return 0;
    }

    private static int codecRank(String mimeType) {
        if (mimeType == null) return 0;
        Matcher m = CODEC_PATTERN.matcher(mimeType);
        String codec = m.find() ? m.group(1) : mimeType;
        String lower = codec == null ? "" : codec.toLowerCase(Locale.US);
        if (lower.contains("opus")) return 3;
        if (lower.contains("mp4a")) return 2;
        return 1;
    }

    private static void collectRenderersRecursive(
            Object node,
            JSONArray results,
            Set<String> seenIds,
            int limit
    ) {
        if (node == null || results.length() >= limit) return;
        if (node instanceof JSONObject) {
            JSONObject obj = (JSONObject) node;

            JSONObject cardShelf = obj.optJSONObject("musicCardShelfRenderer");
            if (cardShelf != null) {
                JSONObject topTrack = parseMusicCardShelfSong(cardShelf);
                if (topTrack != null) {
                    String vid = topTrack.optString("youtubeVideoId", "");
                    if (!vid.isEmpty() && seenIds.add(vid)) {
                        results.put(topTrack);
                    }
                }
                if (results.length() >= limit) return;
            }

            JSONObject listRenderer = obj.optJSONObject("musicResponsiveListItemRenderer");
            if (listRenderer != null) {
                JSONObject track = parseMusicResponsiveListItem(listRenderer);
                if (track != null) {
                    String vid = track.optString("youtubeVideoId", "");
                    if (!vid.isEmpty() && seenIds.add(vid)) {
                        results.put(track);
                    }
                }
                if (results.length() >= limit) return;
            }

            JSONObject panelRenderer = obj.optJSONObject("playlistPanelVideoRenderer");
            if (panelRenderer != null) {
                JSONObject track = parsePlaylistPanelVideo(panelRenderer);
                if (track != null) {
                    String vid = track.optString("youtubeVideoId", "");
                    if (!vid.isEmpty() && seenIds.add(vid)) {
                        results.put(track);
                    }
                }
                if (results.length() >= limit) return;
            }

            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    String key = names.optString(i);
                    collectRenderersRecursive(obj.opt(key), results, seenIds, limit);
                    if (results.length() >= limit) return;
                }
            }
        } else if (node instanceof JSONArray) {
            JSONArray arr = (JSONArray) node;
            for (int i = 0; i < arr.length(); i++) {
                collectRenderersRecursive(arr.opt(i), results, seenIds, limit);
                if (results.length() >= limit) return;
            }
        }
    }

    private static boolean isNonTrackListMetadata(JSONArray metaRuns) {
        if (metaRuns == null || metaRuns.length() < 3) return false;
        JSONObject first = metaRuns.optJSONObject(0);
        JSONObject second = metaRuns.optJSONObject(1);
        if (first == null || second == null) return false;
        String sep = second.optString("text", "").trim();
        if (!"•".equals(sep) && !"·".equals(sep)) return false;
        if (first.optJSONObject("navigationEndpoint") != null) return false;
        String label = first.optString("text", "").trim().toLowerCase(Locale.US);
        return "playlist".equals(label)
                || "community playlist".equals(label)
                || "featured playlist".equals(label)
                || "album".equals(label)
                || "ep".equals(label)
                || "podcast".equals(label)
                || "episode".equals(label)
                || "audiobook".equals(label)
                || "artist".equals(label)
                || "profile".equals(label)
                || "channel".equals(label)
                || "station".equals(label)
                || "radio".equals(label);
    }

    private static JSONObject parseMusicResponsiveListItem(JSONObject renderer) {
        String playlistItemVideoId = optString(renderer, "playlistItemData", "videoId");
        String videoId = playlistItemVideoId;
        if (videoId.isEmpty()) {
            videoId = optString(
                    renderer,
                    "overlay",
                    "musicItemThumbnailOverlayRenderer",
                    "content",
                    "musicPlayButtonRenderer",
                    "playNavigationEndpoint",
                    "watchEndpoint",
                    "videoId"
            );
        }
        if (videoId.isEmpty()) {
            videoId = optString(renderer, "navigationEndpoint", "watchEndpoint", "videoId");
        }
        if (videoId.isEmpty()) return null;

        if (playlistItemVideoId.isEmpty()
                && !optString(renderer, "navigationEndpoint", "browseEndpoint", "browseId").isEmpty()) {
            return null;
        }

        JSONArray flexColumns = renderer.optJSONArray("flexColumns");
        if (flexColumns == null || flexColumns.length() == 0) return null;

        JSONArray titleRuns = optArray(
                flexColumns.optJSONObject(0),
                "musicResponsiveListItemFlexColumnRenderer",
                "text",
                "runs"
        );
        String title = joinRunsText(titleRuns);
        if (title.isEmpty()) return null;

        JSONArray metaRuns = flexColumns.length() > 1
                ? optArray(flexColumns.optJSONObject(1), "musicResponsiveListItemFlexColumnRenderer", "text", "runs")
                : null;
        if (playlistItemVideoId.isEmpty() && isNonTrackListMetadata(metaRuns)) {
            return null;
        }

        ParsedMetadata meta = parseRunsMetadata(metaRuns);
        String album = meta.album;
        if (flexColumns.length() > 2 && ("YouTube Music".equals(album) || album.isEmpty())) {
            String col3 = joinRunsText(optArray(
                    flexColumns.optJSONObject(2),
                    "musicResponsiveListItemFlexColumnRenderer",
                    "text",
                    "runs"
            ));
            String lowerCol3 = col3.toLowerCase(Locale.US);
            if (!col3.isEmpty() && !lowerCol3.endsWith("plays") && !lowerCol3.endsWith("views")) {
                album = col3;
            }
        }
        int durationSec = meta.durationSec;
        if (durationSec <= 0) {
            JSONArray fixedColumns = renderer.optJSONArray("fixedColumns");
            if (fixedColumns != null && fixedColumns.length() > 0) {
                String fixedDur = joinRunsText(optArray(
                        fixedColumns.optJSONObject(0),
                        "musicResponsiveListItemFixedColumnRenderer",
                        "text",
                        "runs"
                ));
                durationSec = parseDurationSeconds(fixedDur);
            }
        }
        String thumb = extractLastThumbnail(optArray(renderer, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails"));
        boolean explicit = hasExplicitBadge(renderer.optJSONArray("badges"));

        return buildTrackJson(
                videoId,
                title,
                meta.artist,
                album,
                thumb,
                durationSec,
                explicit,
                meta.popularity
        );
    }

    private static JSONObject parseMusicCardShelfSong(JSONObject renderer) {
        String videoId = optString(renderer, "onTap", "watchEndpoint", "videoId").trim();
        if (videoId.isEmpty()) {
            videoId = optString(
                    renderer,
                    "thumbnailOverlay",
                    "musicItemThumbnailOverlayRenderer",
                    "content",
                    "musicPlayButtonRenderer",
                    "playNavigationEndpoint",
                    "watchEndpoint",
                    "videoId"
            ).trim();
        }
        if (videoId.isEmpty()) {
            JSONArray titleRuns = optArray(renderer, "title", "runs");
            if (titleRuns != null) {
                for (int i = 0; i < titleRuns.length(); i++) {
                    String cand = optString(titleRuns.optJSONObject(i), "navigationEndpoint", "watchEndpoint", "videoId").trim();
                    if (!cand.isEmpty()) {
                        videoId = cand;
                        break;
                    }
                }
            }
        }
        if (videoId.isEmpty()) {
            JSONArray buttons = renderer.optJSONArray("buttons");
            if (buttons != null) {
                for (int i = 0; i < buttons.length(); i++) {
                    JSONObject btn = buttons.optJSONObject(i);
                    String cand = optString(btn, "buttonRenderer", "command", "watchEndpoint", "videoId").trim();
                    if (cand.isEmpty()) {
                        cand = optString(btn, "buttonRenderer", "navigationEndpoint", "watchEndpoint", "videoId").trim();
                    }
                    if (!cand.isEmpty()) {
                        videoId = cand;
                        break;
                    }
                }
            }
        }
        if (videoId.isEmpty()) return null;

        JSONArray titleRuns = optArray(renderer, "title", "runs");
        String title = joinRunsText(titleRuns);
        if (title.isEmpty()) return null;

        JSONArray subtitleRuns = optArray(renderer, "subtitle", "runs");
        if (isNonTrackListMetadata(subtitleRuns)) return null;
        ParsedMetadata meta = parseRunsMetadata(subtitleRuns);
        String thumb = extractLastThumbnail(
                optArray(renderer, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails")
        );
        boolean explicit = hasExplicitBadge(renderer.optJSONArray("subtitleBadges"));

        return buildTrackJson(
                videoId,
                title,
                meta.artist,
                meta.album,
                thumb,
                meta.durationSec,
                explicit,
                meta.popularity
        );
    }

    private static JSONObject parsePlaylistPanelVideo(JSONObject renderer) {
        String videoId = renderer.optString("videoId", "");
        if (videoId.isEmpty()) {
            videoId = optString(renderer, "navigationEndpoint", "watchEndpoint", "videoId");
        }
        if (videoId.isEmpty()) return null;

        JSONArray titleRuns = optArray(renderer, "title", "runs");
        String title = joinRunsText(titleRuns);
        if (title.isEmpty()) return null;

        JSONArray bylineRuns = optArray(renderer, "longBylineText", "runs");
        if (bylineRuns == null) {
            bylineRuns = optArray(renderer, "shortBylineText", "runs");
        }
        ParsedMetadata meta = parseRunsMetadata(bylineRuns);

        int durationSec = meta.durationSec;
        if (durationSec <= 0) {
            JSONArray lenRuns = optArray(renderer, "lengthText", "runs");
            if (lenRuns != null && lenRuns.length() > 0 && lenRuns.optJSONObject(0) != null) {
                durationSec = parseDurationSeconds(lenRuns.optJSONObject(0).optString("text", ""));
            }
        }

        String thumb = extractLastThumbnail(optArray(renderer, "thumbnail", "thumbnails"));
        boolean explicit = hasExplicitBadge(renderer.optJSONArray("badges"));

        return buildTrackJson(
                videoId,
                title,
                meta.artist,
                meta.album,
                thumb,
                durationSec,
                explicit,
                meta.popularity
        );
    }

    private static final class ParsedMetadata {
        final String artist;
        final String album;
        final int durationSec;
        final int popularity;

        ParsedMetadata(String artist, String album, int durationSec, int popularity) {
            this.artist = artist;
            this.album = album;
            this.durationSec = durationSec;
            this.popularity = popularity;
        }
    }

    private static ParsedMetadata parseRunsMetadata(JSONArray runs) {
        if (runs == null || runs.length() == 0) {
            return new ParsedMetadata("YouTube Music", "YouTube Music", 0, -1);
        }

        List<List<JSONObject>> groups = new ArrayList<>();
        List<JSONObject> current = new ArrayList<>();
        for (int i = 0; i < runs.length(); i++) {
            JSONObject r = runs.optJSONObject(i);
            if (r == null) continue;
            String text = r.optString("text", "");
            String trimmedText = text.trim();
            if ("•".equals(trimmedText) || "·".equals(trimmedText)) {
                if (!current.isEmpty()) {
                    groups.add(current);
                    current = new ArrayList<>();
                }
            } else if (!trimmedText.isEmpty()) {
                current.add(r);
            }
        }
        if (!current.isEmpty()) groups.add(current);

        int durationSec = 0;
        if (!groups.isEmpty()) {
            List<JSONObject> lastGroup = groups.get(groups.size() - 1);
            if (!lastGroup.isEmpty()) {
                int parsed = parseDurationSeconds(lastGroup.get(0).optString("text", ""));
                if (parsed > 0) {
                    durationSec = parsed;
                    groups.remove(groups.size() - 1);
                }
            }
        }

        int popularity = -1;
        for (List<JSONObject> group : groups) {
            for (JSONObject r : group) {
                int pop = parsePlayCountPopularity(r.optString("text", ""));
                if (pop > popularity) {
                    popularity = pop;
                }
            }
        }

        StringBuilder artistBuilder = new StringBuilder();
        if (!groups.isEmpty()) {
            // Skip leading label like "Song" or "Video" when first group lacks navigationEndpoint
            int artistGroupIndex = 0;
            if (groups.size() > 1 && groups.get(0).size() == 1) {
                String maybeType = groups.get(0).get(0).optString("text", "").trim().toLowerCase(Locale.US);
                if ("song".equals(maybeType) || "video".equals(maybeType) || "single".equals(maybeType)) {
                    artistGroupIndex = 1;
                }
            }
            if (artistGroupIndex < groups.size()) {
                for (JSONObject r : groups.get(artistGroupIndex)) {
                    String txt = r.optString("text", "").trim();
                    if (!txt.isEmpty() && !"&".equals(txt) && !",".equals(txt)) {
                        if (artistBuilder.length() > 0) artistBuilder.append(", ");
                        artistBuilder.append(txt);
                    }
                }
            }
            String album = "YouTube Music";
            int albumGroupIndex = artistGroupIndex + 1;
            if (albumGroupIndex < groups.size() && !groups.get(albumGroupIndex).isEmpty()) {
                String candidateAlbum = groups.get(albumGroupIndex).get(0).optString("text", "").trim();
                String lowerAlbum = candidateAlbum.toLowerCase(Locale.US);
                if (!candidateAlbum.isEmpty()
                        && !lowerAlbum.endsWith("plays")
                        && !lowerAlbum.endsWith("views")) {
                    album = candidateAlbum;
                }
            }
            String artist = artistBuilder.length() > 0 ? artistBuilder.toString() : "YouTube Music";
            return new ParsedMetadata(artist, album, durationSec, popularity);
        }

        return new ParsedMetadata("YouTube Music", "YouTube Music", durationSec, popularity);
    }

    private static int parsePlayCountPopularity(String rawText) {
        if (rawText == null) return -1;
        String clean = rawText.trim().toLowerCase(Locale.US).replace(",", "");
        if (!clean.contains("play") && !clean.contains("view")) return -1;
        java.util.regex.Matcher m = java.util.regex.Pattern
                .compile("([0-9]+(?:\\.[0-9]+)?)\\s*([kmb])?\\s*(?:plays?|views?)")
                .matcher(clean);
        if (!m.find()) return -1;
        double num;
        try {
            num = Double.parseDouble(m.group(1));
        } catch (NumberFormatException e) {
            return -1;
        }
        String suffix = m.group(2);
        if ("b".equals(suffix)) num *= 1_000_000_000.0;
        else if ("m".equals(suffix)) num *= 1_000_000.0;
        else if ("k".equals(suffix)) num *= 1_000.0;
        if (num <= 0) return -1;
        double logScore = Math.log10(num);
        int score = (int) Math.round((logScore - 2.0) * 12.5 + 30.0);
        return Math.max(25, Math.min(99, score));
    }

    private static String extractLastThumbnail(JSONArray thumbs) {
        if (thumbs == null || thumbs.length() == 0) return "";
        JSONObject best = null;
        int bestWidth = -1;
        for (int i = 0; i < thumbs.length(); i++) {
            JSONObject cand = thumbs.optJSONObject(i);
            if (cand == null) continue;
            String url = cand.optString("url", "").trim();
            if (url.isEmpty()) continue;
            int w = cand.optInt("width", 0);
            if (best == null || w >= bestWidth) {
                best = cand;
                bestWidth = w;
            }
        }
        if (best == null) return "";
        return toHighResThumbnail(best.optString("url", ""));
    }

    private static boolean hasExplicitBadge(JSONArray badges) {
        if (badges == null) return false;
        for (int i = 0; i < badges.length(); i++) {
            String iconType = optString(badges.optJSONObject(i), "musicInlineBadgeRenderer", "icon", "iconType");
            if ("MUSIC_EXPLICIT_BADGE".equals(iconType)) return true;
        }
        return false;
    }

    private static JSONObject buildTrackJson(
            String videoId,
            String title,
            String artist,
            String album,
            String artworkUrl,
            int durationSec,
            boolean explicit,
            int popularity
    ) {
        try {
            JSONObject obj = new JSONObject();
            obj.put("id", videoId);
            obj.put("title", title.trim());
            obj.put("artist", artist.isEmpty() ? "YouTube Music" : artist);
            obj.put("album", album.isEmpty() ? "YouTube Music" : album);
            obj.put("artworkUrl", artworkUrl.isEmpty()
                    ? "https://i.ytimg.com/vi/" + videoId + "/hqdefault.jpg"
                    : artworkUrl);
            obj.put("youtubeVideoId", videoId);
            obj.put("durationSec", durationSec > 0 ? durationSec : 200);
            obj.put("source", "youtube");
            obj.put("externalUrl", "https://music.youtube.com/watch?v=" + videoId);
            obj.put("explicit", explicit);
            if (popularity > 0) {
                obj.put("popularity", popularity);
            }
            return obj;
        } catch (JSONException e) {
            return null;
        }
    }

    private static JSONObject optObj(JSONObject root, String... path) {
        JSONObject cur = root;
        for (String key : path) {
            if (cur == null) return null;
            cur = cur.optJSONObject(key);
        }
        return cur;
    }

    private static JSONArray optArray(JSONObject root, String... path) {
        if (root == null || path.length == 0) return null;
        JSONObject cur = root;
        for (int i = 0; i < path.length - 1; i++) {
            cur = cur.optJSONObject(path[i]);
            if (cur == null) return null;
        }
        return cur.optJSONArray(path[path.length - 1]);
    }

    private static String optString(JSONObject root, String... path) {
        if (root == null || path.length == 0) return "";
        JSONObject cur = root;
        for (int i = 0; i < path.length - 1; i++) {
            String key = path[i];
            if ("0".equals(key)) return "";
            cur = cur.optJSONObject(key);
            if (cur == null) return "";
        }
        return cur.optString(path[path.length - 1], "");
    }

    private static String nonEmpty(String s) {
        if (s == null) return null;
        String trimmed = s.trim();
        return trimmed.isEmpty() ? null : trimmed;
    }

    public static JSONArray parseExploreCategories(JSONObject root) {
        JSONArray out = new JSONArray();
        if (root == null) return out;
        Set<String> seen = new HashSet<>();
        collectExploreButtonsRecursive(root, out, seen, 40);
        return out;
    }

    public static JSONObject parseBrowseCategory(JSONObject root, int limit) {
        JSONObject out = new JSONObject();
        JSONArray tracks = new JSONArray();
        JSONArray playlists = new JSONArray();
        if (root != null) {
            Set<String> seenTrackIds = new HashSet<>();
            collectRenderersRecursive(root, tracks, seenTrackIds, Math.max(1, limit));
            Set<String> seenPlaylistIds = new HashSet<>();
            collectTwoRowCardsRecursive(root, playlists, seenPlaylistIds, 16, true);
        }
        try {
            out.put("tracks", tracks);
            out.put("playlists", playlists);
        } catch (JSONException ignored) {}
        return out;
    }

    public static JSONArray parseHomeShelves(JSONObject homeRoot, JSONObject newReleasesRoot) {
        JSONArray shelves = new JSONArray();
        Set<String> seenTitles = new HashSet<>();
        if (homeRoot != null) {
            collectCarouselsRecursive(homeRoot, shelves, seenTitles, 16);
        }
        if (newReleasesRoot != null) {
            collectCarouselsRecursive(newReleasesRoot, shelves, seenTitles, 20);
        }
        return shelves;
    }

    public static JSONObject parsePlaylistBrowse(JSONObject browseRoot, int limit) {
        JSONObject out = new JSONObject();
        JSONArray tracks = new JSONArray();
        String title = "";
        String subtitle = "";
        String artworkUrl = "";
        if (browseRoot != null) {
            Set<String> seen = new HashSet<>();
            collectRenderersRecursive(browseRoot, tracks, seen, Math.max(1, limit));
            JSONObject header = optObj(browseRoot, "header", "musicDetailHeaderRenderer");
            if (header == null) {
                header = optObj(browseRoot, "header", "musicResponsiveHeaderRenderer");
            }
            if (header != null) {
                title = joinRunsText(optArray(header, "title", "runs"));
                subtitle = joinRunsText(optArray(header, "subtitle", "runs"));
                artworkUrl = extractLastThumbnail(
                        optArray(header, "thumbnail", "croppedSquareThumbnailRenderer", "thumbnail", "thumbnails")
                );
                if (artworkUrl.isEmpty()) {
                    artworkUrl = extractLastThumbnail(
                            optArray(header, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails")
                    );
                }
            }
            if (artworkUrl.isEmpty() && tracks.length() > 0) {
                JSONObject first = tracks.optJSONObject(0);
                if (first != null) artworkUrl = first.optString("artworkUrl", "");
            }
        }
        try {
            out.put("title", title);
            out.put("subtitle", subtitle);
            out.put("artworkUrl", artworkUrl);
            out.put("tracks", tracks);
        } catch (JSONException ignored) {}
        return out;
    }

    public static void collectPlaylistTracksPage(
            JSONObject browseRoot,
            JSONArray tracks,
            Set<String> seen,
            int limit
    ) {
        if (browseRoot == null || tracks.length() >= limit) return;
        collectRenderersRecursive(browseRoot, tracks, seen, Math.max(1, limit));
    }

    public static String extractPlaylistContinuationToken(Object node) {
        if (node == null) return null;
        if (node instanceof JSONObject obj) {
            String nextCont = optString(obj, "nextContinuationData", "continuation").trim();
            if (!nextCont.isEmpty()) return nextCont;
            String cmdCont = optString(obj, "continuationEndpoint", "continuationCommand", "token").trim();
            if (!cmdCont.isEmpty()) return cmdCont;
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    String found = extractPlaylistContinuationToken(obj.opt(names.optString(i)));
                    if (found != null && !found.isEmpty()) return found;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                String found = extractPlaylistContinuationToken(arr.opt(i));
                if (found != null && !found.isEmpty()) return found;
            }
        }
        return null;
    }

    public static JSONArray parseSearchPlaylists(JSONObject searchRoot, int limit) {
        JSONArray out = new JSONArray();
        if (searchRoot == null) return out;
        int targetLimit = Math.max(1, limit);
        Set<String> seenIds = new HashSet<>();
        collectSearchPlaylistsRecursive(searchRoot, out, seenIds, targetLimit);
        if (out.length() < targetLimit) {
            collectTwoRowCardsRecursive(searchRoot, out, seenIds, targetLimit, true);
        }
        return out;
    }

    private static void collectSearchPlaylistsRecursive(
            Object node,
            JSONArray out,
            Set<String> seenIds,
            int limit
    ) {
        if (node == null || out.length() >= limit) return;
        if (node instanceof JSONObject obj) {
            JSONObject listRenderer = obj.optJSONObject("musicResponsiveListItemRenderer");
            if (listRenderer != null) {
                JSONObject pl = parseResponsivePlaylistItem(listRenderer);
                if (pl != null && seenIds.add(pl.optString("id", ""))) {
                    out.put(pl);
                }
                if (out.length() >= limit) return;
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    collectSearchPlaylistsRecursive(obj.opt(names.optString(i)), out, seenIds, limit);
                    if (out.length() >= limit) return;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                collectSearchPlaylistsRecursive(arr.opt(i), out, seenIds, limit);
                if (out.length() >= limit) return;
            }
        }
    }

    private static JSONObject parseResponsivePlaylistItem(JSONObject renderer) {
        String browseId = optString(renderer, "navigationEndpoint", "browseEndpoint", "browseId").trim();
        String playlistId = optString(renderer, "navigationEndpoint", "watchPlaylistEndpoint", "playlistId").trim();
        if (playlistId.isEmpty() && browseId.startsWith("VL")) {
            playlistId = browseId.substring(2);
        }
        if (playlistId.isEmpty()) {
            JSONArray menuItems = optArray(renderer, "menu", "menuRenderer", "items");
            if (menuItems != null) {
                for (int i = 0; i < menuItems.length(); i++) {
                    JSONObject item = menuItems.optJSONObject(i);
                    String cand = optString(item, "menuNavigationItemRenderer", "navigationEndpoint", "watchPlaylistEndpoint", "playlistId").trim();
                    if (!cand.isEmpty()) {
                        playlistId = cand;
                        break;
                    }
                }
            }
        }
        if (browseId.startsWith("MPREb")
                || browseId.startsWith("OLAK")
                || browseId.startsWith("UC")
                || playlistId.startsWith("OLAK")
                || playlistId.startsWith("RDAMVM")) {
            return null;
        }
        boolean looksLikePlaylist = !playlistId.isEmpty()
                || browseId.startsWith("VL")
                || browseId.startsWith("RDCLAK");
        if (!looksLikePlaylist || (browseId.isEmpty() && playlistId.isEmpty())) {
            return null;
        }

        JSONArray flexColumns = renderer.optJSONArray("flexColumns");
        if (flexColumns == null || flexColumns.length() == 0) return null;
        String title = joinRunsText(optArray(
                flexColumns.optJSONObject(0),
                "musicResponsiveListItemFlexColumnRenderer",
                "text",
                "runs"
        ));
        if (title.isEmpty()) return null;

        String subtitle = flexColumns.length() > 1
                ? joinRunsText(optArray(
                        flexColumns.optJSONObject(1),
                        "musicResponsiveListItemFlexColumnRenderer",
                        "text",
                        "runs"
                ))
                : "Playlist";
        if (isLikelyNonPlaylistSubtitle(subtitle)) {
            return null;
        }
        String thumb = extractLastThumbnail(
                optArray(renderer, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails")
        );
        String id = !playlistId.isEmpty() ? playlistId : browseId;
        try {
            JSONObject card = new JSONObject();
            card.put("id", id);
            card.put("itemType", "playlist");
            card.put("title", title);
            card.put("subtitle", subtitle.isEmpty() ? "Playlist" : subtitle);
            card.put("artworkUrl", thumb);
            card.put("browseId", browseId.isEmpty() ? ("VL" + playlistId) : browseId);
            card.put("playlistId", playlistId);
            card.put("youtubeVideoId", "");
            return card;
        } catch (JSONException ignored) {
            return null;
        }
    }

    private static void collectExploreButtonsRecursive(
            Object node,
            JSONArray out,
            Set<String> seen,
            int limit
    ) {
        if (node == null || out.length() >= limit) return;
        if (node instanceof JSONObject obj) {
            JSONObject btn = obj.optJSONObject("musicNavigationButtonRenderer");
            if (btn != null) {
                String title = joinRunsText(optArray(btn, "buttonText", "runs"));
                String browseId = optString(btn, "clickCommand", "browseEndpoint", "browseId");
                String params = optString(btn, "clickCommand", "browseEndpoint", "params");
                if (!title.isEmpty() && (!browseId.isEmpty() || !params.isEmpty())) {
                    String dedupeKey = title.toLowerCase(Locale.US) + "|" + browseId + "|" + params;
                    if (seen.add(dedupeKey)) {
                        long rawColor = optObj(btn, "solid") != null
                                ? btn.optJSONObject("solid").optLong("leftStripeColor", 0L)
                                : 0L;
                        long colorValue = rawColor != 0L ? ((rawColor & 0x00FFFFFFL) | 0xFF000000L) : 0L;
                        try {
                            JSONObject cat = new JSONObject();
                            cat.put("id", browseId + (params.isEmpty() ? "" : "-" + Math.abs(params.hashCode())));
                            cat.put("title", title);
                            cat.put("colorValue", colorValue);
                            cat.put("browseId", browseId);
                            cat.put("params", params);
                            cat.put("artworkUrl", "");
                            cat.put("query", title);
                            out.put(cat);
                        } catch (JSONException ignored) {}
                    }
                }
                if (out.length() >= limit) return;
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    collectExploreButtonsRecursive(obj.opt(names.optString(i)), out, seen, limit);
                    if (out.length() >= limit) return;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                collectExploreButtonsRecursive(arr.opt(i), out, seen, limit);
                if (out.length() >= limit) return;
            }
        }
    }

    private static void collectCarouselsRecursive(
            Object node,
            JSONArray shelves,
            Set<String> seenTitles,
            int maxShelves
    ) {
        if (node == null || shelves.length() >= maxShelves) return;
        if (node instanceof JSONObject obj) {
            JSONObject carousel = obj.optJSONObject("musicCarouselShelfRenderer");
            if (carousel != null) {
                JSONObject shelf = parseCarouselShelf(carousel);
                if (shelf != null) {
                    String key = shelf.optString("title", "").toLowerCase(Locale.US);
                    if (!key.isEmpty() && seenTitles.add(key)) {
                        shelves.put(shelf);
                    }
                }
                if (shelves.length() >= maxShelves) return;
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    collectCarouselsRecursive(obj.opt(names.optString(i)), shelves, seenTitles, maxShelves);
                    if (shelves.length() >= maxShelves) return;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                collectCarouselsRecursive(arr.opt(i), shelves, seenTitles, maxShelves);
                if (shelves.length() >= maxShelves) return;
            }
        }
    }

    private static JSONObject parseCarouselShelf(JSONObject carousel) {
        JSONObject header = optObj(carousel, "header", "musicCarouselShelfBasicHeaderRenderer");
        if (header == null) return null;

        String title = joinRunsText(optArray(header, "title", "runs"));
        if (title.isEmpty()) return null;

        String strapline = joinRunsText(optArray(header, "strapline", "runs"));
        String headerThumb = extractLastThumbnail(
                optArray(header, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails")
        );
        String moreBrowseId = optString(header, "moreContentButton", "buttonRenderer", "navigationEndpoint", "browseEndpoint", "browseId");

        JSONArray contents = carousel.optJSONArray("contents");
        if (contents == null || contents.length() == 0) return null;

        JSONArray items = new JSONArray();
        Set<String> seenItems = new HashSet<>();
        for (int i = 0; i < contents.length(); i++) {
            JSONObject cell = contents.optJSONObject(i);
            if (cell == null) continue;
            JSONObject twoRow = cell.optJSONObject("musicTwoRowItemRenderer");
            if (twoRow != null) {
                JSONObject card = parseTwoRowCard(twoRow, false);
                if (card != null && seenItems.add(card.optString("id", ""))) {
                    items.put(card);
                }
                continue;
            }
            JSONObject listItem = cell.optJSONObject("musicResponsiveListItemRenderer");
            if (listItem != null) {
                JSONObject track = parseMusicResponsiveListItem(listItem);
                if (track != null) {
                    String vid = track.optString("youtubeVideoId", "");
                    if (!vid.isEmpty() && seenItems.add(vid)) {
                        try {
                            track.put("itemType", "track");
                            items.put(track);
                        } catch (JSONException ignored) {}
                    }
                }
            }
        }
        if (items.length() == 0) return null;

        String lowerTitle = title.toLowerCase(Locale.US);
        String shelfKind = "editorial";
        if (lowerTitle.startsWith("similar to")) {
            shelfKind = "similarToArtist";
        } else if (lowerTitle.contains("community") || lowerTitle.contains("playlist")) {
            shelfKind = "communityPlaylists";
        } else if (lowerTitle.contains("new release") || lowerTitle.contains("albums & singles")) {
            shelfKind = "newReleases";
        }

        try {
            JSONObject shelf = new JSONObject();
            shelf.put("id", shelfKind + "-" + Math.abs(lowerTitle.hashCode()));
            shelf.put("title", title);
            shelf.put("strapline", strapline);
            shelf.put("kind", shelfKind);
            shelf.put("headerArtworkUrl", headerThumb);
            shelf.put("moreBrowseId", moreBrowseId);
            shelf.put("items", items);
            return shelf;
        } catch (JSONException e) {
            return null;
        }
    }

    private static void collectTwoRowCardsRecursive(
            Object node,
            JSONArray out,
            Set<String> seenIds,
            int limit,
            boolean playlistsOnly
    ) {
        if (node == null || out.length() >= limit) return;
        if (node instanceof JSONObject obj) {
            JSONObject twoRow = obj.optJSONObject("musicTwoRowItemRenderer");
            if (twoRow != null) {
                JSONObject card = parseTwoRowCard(twoRow, playlistsOnly);
                if (card != null && seenIds.add(card.optString("id", ""))) {
                    out.put(card);
                }
                if (out.length() >= limit) return;
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    collectTwoRowCardsRecursive(obj.opt(names.optString(i)), out, seenIds, limit, playlistsOnly);
                    if (out.length() >= limit) return;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                collectTwoRowCardsRecursive(arr.opt(i), out, seenIds, limit, playlistsOnly);
                if (out.length() >= limit) return;
            }
        }
    }

    private static JSONObject parseTwoRowCard(JSONObject twoRow, boolean playlistsOnly) {
        String title = joinRunsText(optArray(twoRow, "title", "runs"));
        if (title.isEmpty()) return null;
        String subtitle = joinRunsText(optArray(twoRow, "subtitle", "runs"));
        String artworkUrl = extractLastThumbnail(
                optArray(twoRow, "thumbnailRenderer", "musicThumbnailRenderer", "thumbnail", "thumbnails")
        );
        boolean explicit = hasExplicitBadge(twoRow.optJSONArray("subtitleBadges"));

        String videoId = optString(twoRow, "navigationEndpoint", "watchEndpoint", "videoId");
        String browseId = optString(twoRow, "navigationEndpoint", "browseEndpoint", "browseId");
        String playlistId = optString(twoRow, "navigationEndpoint", "watchPlaylistEndpoint", "playlistId");
        if (playlistId.isEmpty()) {
            playlistId = optString(twoRow, "navigationEndpoint", "watchEndpoint", "playlistId");
        }
        if (playlistId.isEmpty() && browseId.startsWith("VL")) {
            playlistId = browseId.substring(2);
        }

        if (playlistsOnly) {
            if (browseId.isEmpty() && playlistId.isEmpty()) {
                return null;
            }
            if (browseId.startsWith("MPREb")
                    || browseId.startsWith("OLAK")
                    || browseId.startsWith("UC")
                    || playlistId.startsWith("OLAK")
                    || playlistId.startsWith("RDAMVM")
                    || isLikelyNonPlaylistSubtitle(subtitle)) {
                return null;
            }
            boolean hasPlaylistRoute = browseId.startsWith("VL")
                    || browseId.startsWith("RDCLAK")
                    || !playlistId.isEmpty();
            if (!hasPlaylistRoute) {
                return null;
            }
        }
        if (videoId.isEmpty() && browseId.isEmpty() && playlistId.isEmpty()) {
            return null;
        }

        String itemType = !videoId.isEmpty() && browseId.isEmpty() ? "track" : "playlist";
        String id = !videoId.isEmpty()
                ? videoId
                : (!playlistId.isEmpty() ? playlistId : browseId);
        try {
            JSONObject card = new JSONObject();
            card.put("id", id);
            card.put("itemType", itemType);
            card.put("title", title);
            card.put("subtitle", subtitle);
            card.put("artworkUrl", artworkUrl);
            card.put("youtubeVideoId", videoId);
            card.put("browseId", browseId);
            card.put("playlistId", playlistId);
            card.put("explicit", explicit);
            return card;
        } catch (JSONException e) {
            return null;
        }
    }

    public static JSONArray parseSearchSuggestions(JSONObject root) {
        JSONArray out = new JSONArray();
        if (root == null) return out;
        Set<String> seen = new HashSet<>();
        collectSearchSuggestionsRecursive(root, out, seen, 6);
        return out;
    }

    private static void collectSearchSuggestionsRecursive(
            Object node,
            JSONArray out,
            Set<String> seen,
            int limit
    ) {
        if (node == null || out.length() >= limit) return;
        if (node instanceof JSONObject obj) {
            JSONObject sug = obj.optJSONObject("searchSuggestionRenderer");
            if (sug != null) {
                String text = joinRunsText(optArray(sug, "suggestion", "runs"));
                if (text.isEmpty()) {
                    text = optString(sug, "navigationEndpoint", "searchEndpoint", "query").trim();
                }
                if (!text.isEmpty() && seen.add(text.toLowerCase(Locale.US))) {
                    out.put(text);
                }
                if (out.length() >= limit) return;
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    collectSearchSuggestionsRecursive(obj.opt(names.optString(i)), out, seen, limit);
                    if (out.length() >= limit) return;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                collectSearchSuggestionsRecursive(arr.opt(i), out, seen, limit);
                if (out.length() >= limit) return;
            }
        }
    }

    private static boolean isLikelyNonPlaylistSubtitle(String subtitle) {
        if (subtitle == null) return false;
        String lower = subtitle.trim().toLowerCase(Locale.US);
        if (lower.isEmpty()) return false;
        return lower.startsWith("single")
                || lower.startsWith("album")
                || lower.equals("ep")
                || lower.startsWith("ep ")
                || lower.startsWith("ep•")
                || lower.startsWith("ep·")
                || lower.startsWith("song")
                || lower.startsWith("video")
                || lower.startsWith("podcast")
                || lower.startsWith("artist")
                || lower.contains("• single")
                || lower.contains("· single")
                || lower.contains("• album")
                || lower.contains("· album")
                || lower.contains("• ep")
                || lower.contains("· ep");
    }

    public static String extractArtistBrowseId(JSONObject searchRoot, String artistName) {
        if (searchRoot == null) return "";
        List<String[]> candidates = new ArrayList<>();
        collectArtistBrowseCandidatesRecursive(searchRoot, candidates);
        if (candidates.isEmpty()) return "";
        String normTarget = artistName == null
                ? ""
                : artistName.trim().toLowerCase(Locale.US).replaceAll("\\s+", " ");
        if (normTarget.isEmpty()) return "";

        for (String[] pair : candidates) {
            String lc = pair[0].trim().toLowerCase(Locale.US).replaceAll("\\s+", " ");
            if (lc.equals(normTarget)) {
                return pair[1];
            }
        }
        return "";
    }

    private static void collectArtistBrowseCandidatesRecursive(Object node, List<String[]> out) {
        if (node == null || out.size() >= 12) return;
        if (node instanceof JSONObject obj) {
            String browseId = optString(obj, "navigationEndpoint", "browseEndpoint", "browseId");
            if (browseId.startsWith("UC")) {
                String title = joinRunsText(optArray(obj, "title", "runs"));
                if (title.isEmpty()) {
                    JSONArray flex = obj.optJSONArray("flexColumns");
                    if (flex != null && flex.length() > 0) {
                        title = joinRunsText(optArray(
                                flex.optJSONObject(0),
                                "musicResponsiveListItemFlexColumnRenderer",
                                "text",
                                "runs"
                        ));
                    }
                }
                if (!title.trim().isEmpty()) {
                    out.add(new String[] { title.trim(), browseId });
                }
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    collectArtistBrowseCandidatesRecursive(obj.opt(names.optString(i)), out);
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                collectArtistBrowseCandidatesRecursive(arr.opt(i), out);
            }
        }
    }

    public static JSONObject parseArtistBrowse(JSONObject browseRoot, String fallbackArtistName) {
        JSONObject out = new JSONObject();
        String name = fallbackArtistName == null ? "" : fallbackArtistName.trim();
        String artworkUrl = "";
        String monthlyAudience = "";
        String bio = "";
        JSONArray topTracks = new JSONArray();
        String topSongsBrowseId = "";
        JSONArray albums = new JSONArray();
        JSONArray singles = new JSONArray();
        JSONArray playlists = new JSONArray();
        JSONArray relatedArtists = new JSONArray();
        String albumsMoreBrowseId = "";
        String singlesMoreBrowseId = "";
        String playlistsMoreBrowseId = "";

        if (browseRoot != null) {
            JSONObject header = optObj(browseRoot, "header", "musicImmersiveHeaderRenderer");
            if (header == null) {
                header = optObj(browseRoot, "header", "musicVisualHeaderRenderer");
            }
            if (header != null) {
                String parsedName = joinRunsText(optArray(header, "title", "runs"));
                if (!parsedName.isEmpty()) name = parsedName;
                artworkUrl = extractLastThumbnail(
                        optArray(header, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails")
                );
                monthlyAudience = joinRunsText(optArray(header, "monthlyListenerCount", "runs"));
                if (monthlyAudience.isEmpty()) {
                    monthlyAudience = joinRunsText(optArray(
                            header,
                            "subscriptionButton",
                            "subscribeButtonRenderer",
                            "subscriberCountText",
                            "runs"
                    ));
                }
                if (monthlyAudience.isEmpty()) {
                    monthlyAudience = optString(
                            header,
                            "subscriptionButton",
                            "subscribeButtonRenderer",
                            "subscriberCountText",
                            "simpleText"
                    );
                }
                bio = cleanArtistBio(joinRunsText(optArray(header, "description", "runs")));
            }

            Set<String> seenVids = new HashSet<>();
            collectRenderersRecursive(browseRoot, topTracks, seenVids, 25);
            topSongsBrowseId = extractShelfMoreBrowseIdRecursive(browseRoot, "songs");

            JSONArray shelves = new JSONArray();
            Set<String> seenShelves = new HashSet<>();
            collectCarouselsRecursive(browseRoot, shelves, seenShelves, 14);
            for (int i = 0; i < shelves.length(); i++) {
                JSONObject shelf = shelves.optJSONObject(i);
                if (shelf == null) continue;
                String shelfTitle = shelf.optString("title", "").toLowerCase(Locale.US);
                String moreId = shelf.optString("moreBrowseId", "");
                JSONArray items = shelf.optJSONArray("items");
                if (items == null || items.length() == 0) continue;

                boolean hasArtistCards = false;
                for (int j = 0; j < items.length(); j++) {
                    JSONObject it = items.optJSONObject(j);
                    if (it != null && it.optString("browseId", "").startsWith("UC")) {
                        hasArtistCards = true;
                        break;
                    }
                }

                if (shelfTitle.contains("fans might also like")
                        || shelfTitle.contains("similar artist")
                        || hasArtistCards) {
                    for (int j = 0; j < items.length(); j++) {
                        JSONObject it = items.optJSONObject(j);
                        if (it == null) continue;
                        try {
                            JSONObject rel = new JSONObject();
                            rel.put("name", it.optString("title", ""));
                            rel.put("subtitle", it.optString("subtitle", ""));
                            rel.put("artworkUrl", it.optString("artworkUrl", ""));
                            rel.put("browseId", it.optString("browseId", ""));
                            if (!rel.optString("name", "").isEmpty()) {
                                relatedArtists.put(rel);
                            }
                        } catch (JSONException ignored) {}
                    }
                } else if (shelfTitle.contains("single") || shelfTitle.contains("ep")) {
                    appendJsonArray(singles, items);
                    if (singlesMoreBrowseId.isEmpty() && !moreId.isEmpty()) singlesMoreBrowseId = moreId;
                } else if (shelfTitle.contains("album")) {
                    appendJsonArray(albums, items);
                    if (albumsMoreBrowseId.isEmpty() && !moreId.isEmpty()) albumsMoreBrowseId = moreId;
                } else if (shelfTitle.contains("playlist") || shelfTitle.contains("featured on")) {
                    appendJsonArray(playlists, items);
                    if (playlistsMoreBrowseId.isEmpty() && !moreId.isEmpty()) playlistsMoreBrowseId = moreId;
                }
            }
        }

        try {
            out.put("name", name);
            out.put("artworkUrl", artworkUrl);
            out.put("monthlyAudience", monthlyAudience);
            out.put("bio", bio);
            out.put("topTracks", topTracks);
            out.put("topSongsBrowseId", topSongsBrowseId);
            out.put("albums", albums);
            out.put("singles", singles);
            out.put("playlists", playlists);
            out.put("relatedArtists", relatedArtists);
            out.put("albumsMoreBrowseId", albumsMoreBrowseId);
            out.put("singlesMoreBrowseId", singlesMoreBrowseId);
            out.put("playlistsMoreBrowseId", playlistsMoreBrowseId);
        } catch (JSONException ignored) {}
        return out;
    }

    private static void appendJsonArray(JSONArray target, JSONArray source) {
        for (int i = 0; i < source.length(); i++) {
            JSONObject item = source.optJSONObject(i);
            if (item != null) target.put(item);
        }
    }

    private static String extractShelfMoreBrowseIdRecursive(Object node, String keyword) {
        if (node == null) return "";
        if (node instanceof JSONObject obj) {
            JSONObject shelf = obj.optJSONObject("musicShelfRenderer");
            if (shelf != null) {
                String title = joinRunsText(optArray(shelf, "title", "runs")).toLowerCase(Locale.US);
                if (title.contains(keyword)) {
                    String bid = optString(shelf, "bottomEndpoint", "browseEndpoint", "browseId");
                    if (!bid.isEmpty()) return bid;
                }
            }
            JSONArray names = obj.names();
            if (names != null) {
                for (int i = 0; i < names.length(); i++) {
                    String found = extractShelfMoreBrowseIdRecursive(obj.opt(names.optString(i)), keyword);
                    if (!found.isEmpty()) return found;
                }
            }
        } else if (node instanceof JSONArray arr) {
            for (int i = 0; i < arr.length(); i++) {
                String found = extractShelfMoreBrowseIdRecursive(arr.opt(i), keyword);
                if (!found.isEmpty()) return found;
            }
        }
        return "";
    }

    public static String cleanArtistBio(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        return WIKI_ATTRIBUTION_PATTERN.matcher(raw).replaceFirst("").trim();
    }

    private static String joinRunsText(JSONArray runs) {
        if (runs == null || runs.length() == 0) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < runs.length(); i++) {
            JSONObject run = runs.optJSONObject(i);
            if (run != null) {
                sb.append(run.optString("text", ""));
            }
        }
        return sb.toString().trim();
    }
}
