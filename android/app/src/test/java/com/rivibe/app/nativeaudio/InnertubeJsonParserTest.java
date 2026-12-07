package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

public class InnertubeJsonParserTest {

    @Test
    public void parseSearchSongs_extractsNormalizedTracks() throws Exception {
        String sampleJson = "{"
                + "\"contents\":{\"tabbedSearchResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"musicShelfRenderer\":{\"contents\":[{"
                + "\"musicResponsiveListItemRenderer\":{"
                + "\"playlistItemData\":{\"videoId\":\"vid123abc\"},"
                + "\"flexColumns\":["
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Afterglow\"}]}}},"
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Troye Sivan\"},{\"text\":\" • \"},{\"text\":\"Blue Neighbourhood\"},{\"text\":\" • \"},{\"text\":\"3:35\"}]}}}"
                + "],"
                + "\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://lh3.googleusercontent.com/art=w120-h120\"}]}}},"
                + "\"badges\":[{\"musicInlineBadgeRenderer\":{\"icon\":{\"iconType\":\"MUSIC_EXPLICIT_BADGE\"}}}]"
                + "}"
                + "}]}}]}}}}]}}}";

        JSONArray parsed = InnertubeJsonParser.parseSearchSongs(new JSONObject(sampleJson), 10);
        assertEquals(1, parsed.length());
        JSONObject t = parsed.getJSONObject(0);
        assertEquals("vid123abc", t.getString("youtubeVideoId"));
        assertEquals("Afterglow", t.getString("title"));
        assertEquals("Troye Sivan", t.getString("artist"));
        assertEquals("Blue Neighbourhood", t.getString("album"));
        assertEquals(215, t.getInt("durationSec"));
        assertTrue(t.getString("artworkUrl").contains("w800-h800-l95-rj"));
        assertTrue(t.getBoolean("explicit"));
    }

    @Test
    public void selectAudioCandidates_ranksOpusHighestWithinTargetAndFiltersPreviews() throws Exception {
        String playerJson = "{"
                + "\"streamingData\":{\"adaptiveFormats\":["
                + "{\"itag\":137,\"mimeType\":\"video/mp4; codecs=\\\"avc1\\\"\",\"bitrate\":2000000,\"width\":1920,\"url\":\"https://v.example\"},"
                + "{\"itag\":140,\"mimeType\":\"audio/mp4; codecs=\\\"mp4a.40.2\\\"\",\"bitrate\":128000,\"approxDurationMs\":\"215000\",\"url\":\"https://m4a.example\"},"
                + "{\"itag\":251,\"mimeType\":\"audio/webm; codecs=\\\"opus\\\"\",\"bitrate\":135000,\"approxDurationMs\":\"215000\",\"url\":\"https://opus.example\"},"
                + "{\"itag\":139,\"mimeType\":\"audio/mp4; codecs=\\\"mp4a.40.5\\\"\",\"bitrate\":48000,\"approxDurationMs\":\"30000\",\"url\":\"https://prev.example\"}"
                + "]}}";

        List<InnertubeJsonParser.StreamCandidate> ranked =
                InnertubeJsonParser.selectAudioCandidates(new JSONObject(playerJson), "HIGHEST");

        assertEquals(3, ranked.size());
        assertEquals(251, ranked.get(0).itag);
        assertFalse(InnertubeJsonParser.isLikelyPreview(ranked.get(0), 215_000L));
        assertTrue(InnertubeJsonParser.isLikelyPreview(ranked.get(2), 215_000L));
    }

    @Test
    public void parsePlaylistPanelVideo_usesLengthTextFallback() throws Exception {
        String nextJson = "{"
                + "\"contents\":{\"singleColumnMusicWatchNextResultsRenderer\":{\"tabbedRenderer\":{\"watchNextTabbedResultsRenderer\":{\"tabs\":[{"
                + "\"tabRenderer\":{\"content\":{\"musicQueueRenderer\":{\"content\":{\"playlistPanelRenderer\":{\"contents\":[{"
                + "\"playlistPanelVideoRenderer\":{"
                + "\"videoId\":\"rel999\","
                + "\"title\":{\"runs\":[{\"text\":\"Neon Sky\"}]},"
                + "\"longBylineText\":{\"runs\":[{\"text\":\"Porter Robinson\"}]},"
                + "\"lengthText\":{\"runs\":[{\"text\":\"4:02\"}]},"
                + "\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://i.ytimg.com/vi/rel999/hqdefault.jpg\"}]}"
                + "}}]}}}}}},"
                + "{\"tabRenderer\":{\"endpoint\":{\"browseEndpoint\":{\"browseId\":\"FEmusic_lyrics\"}}}},"
                + "{\"tabRenderer\":{\"endpoint\":{\"browseEndpoint\":{\"browseId\":\"MPTRt_abc\"}}}}"
                + "]}}}}}";

        JSONObject root = new JSONObject(nextJson);
        assertEquals("MPTRt_abc", InnertubeJsonParser.extractRelatedBrowseId(root));

        Set<String> seen = new HashSet<>();
        JSONArray out = InnertubeJsonParser.parseNextQueueAndRelated(root, seen, 10);
        assertEquals(1, out.length());
        assertEquals(242, out.getJSONObject(0).getInt("durationSec"));

        String token = PoTokenGenerator.generateContentToken("Cgt123", "rel999");
        assertNotNull(token);
        assertFalse(token.isEmpty());
        assertFalse(token.contains("="));
        assertFalse(token.contains("+"));
        assertFalse(token.contains("/"));
    }

    @Test
    public void selectAudioCandidates_respectsAutoHighMediumAndLowBitrates() throws Exception {
        String playerJson = "{"
                + "\"streamingData\":{\"adaptiveFormats\":["
                + "{\"itag\":251,\"mimeType\":\"audio/webm; codecs=\\\"opus\\\"\",\"bitrate\":256000,\"approxDurationMs\":\"215000\",\"url\":\"https://high.example\"},"
                + "{\"itag\":250,\"mimeType\":\"audio/webm; codecs=\\\"opus\\\"\",\"bitrate\":145000,\"approxDurationMs\":\"215000\",\"url\":\"https://med.example\"},"
                + "{\"itag\":249,\"mimeType\":\"audio/webm; codecs=\\\"opus\\\"\",\"bitrate\":64000,\"approxDurationMs\":\"215000\",\"url\":\"https://low.example\"}"
                + "]}}";
        JSONObject root = new JSONObject(playerJson);

        List<InnertubeJsonParser.StreamCandidate> autoList =
                InnertubeJsonParser.selectAudioCandidates(root, "auto");
        assertEquals(251, autoList.get(0).itag);

        List<InnertubeJsonParser.StreamCandidate> highList =
                InnertubeJsonParser.selectAudioCandidates(root, "high");
        assertEquals(251, highList.get(0).itag);

        List<InnertubeJsonParser.StreamCandidate> medList =
                InnertubeJsonParser.selectAudioCandidates(root, "medium");
        assertEquals(250, medList.get(0).itag);

        List<InnertubeJsonParser.StreamCandidate> lowList =
                InnertubeJsonParser.selectAudioCandidates(root, "low");
        assertEquals(249, lowList.get(0).itag);
    }

    @Test
    public void youTubeClientConfig_buildContextUsesExplicitContentCountry() throws Exception {
        JSONObject indiaCtx = YouTubeClientConfig.WEB_REMIX.buildContext("CgTest", null, "in");
        assertEquals("IN", indiaCtx.getJSONObject("client").getString("gl"));

        JSONObject autoCtx = YouTubeClientConfig.WEB_REMIX.buildContext("CgTest", null, "AUTO");
        String gl = autoCtx.getJSONObject("client").getString("gl");
        assertEquals(2, gl.length());
    }

    @Test
    public void parseExploreCategories_andBrowseCategoryExtractTilesAndPlaylists() throws Exception {
        String exploreJson = "{"
                + "\"contents\":{\"singleColumnBrowseResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"gridRenderer\":{\"items\":[{"
                + "\"musicNavigationButtonRenderer\":{"
                + "\"buttonText\":{\"runs\":[{\"text\":\"Hindi\"}]},"
                + "\"solid\":{\"leftStripeColor\":-1482929},"
                + "\"clickCommand\":{\"browseEndpoint\":{\"browseId\":\"FEmusic_moods_and_genres_category\",\"params\":\"ggMPOg1uX1pMaVZ\"}}"
                + "}}]}}]}}}}]}}}";

        JSONArray cats = InnertubeJsonParser.parseExploreCategories(new JSONObject(exploreJson));
        assertEquals(1, cats.length());
        JSONObject hindi = cats.getJSONObject(0);
        assertEquals("Hindi", hindi.getString("title"));
        assertEquals("FEmusic_moods_and_genres_category", hindi.getString("browseId"));
        assertTrue(hindi.getLong("colorValue") != 0L);

        String catBrowseJson = "{"
                + "\"contents\":{\"singleColumnBrowseResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"musicCarouselShelfRenderer\":{\"contents\":[{"
                + "\"musicTwoRowItemRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Bollywood Hits\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"Playlist • 12K views\"}]},"
                + "\"thumbnailRenderer\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://example.invalid/thumb=w120-h120\"}]}}},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLRDCLAK5uy_abc\"}}"
                + "}}]}}]}}}}]}}}";

        JSONObject browse = InnertubeJsonParser.parseBrowseCategory(new JSONObject(catBrowseJson), 20);
        JSONArray playlists = browse.getJSONArray("playlists");
        assertEquals(1, playlists.length());
        assertEquals("Bollywood Hits", playlists.getJSONObject(0).getString("title"));
        assertEquals("RDCLAK5uy_abc", playlists.getJSONObject(0).getString("playlistId"));
    }

    @Test
    public void parseHomeShelves_andPlaylistBrowseExtractEditorialAndTracks() throws Exception {
        String homeJson = "{"
                + "\"contents\":{\"singleColumnBrowseResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{"
                + "\"musicCarouselShelfRenderer\":{"
                + "\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{"
                + "\"strapline\":{\"runs\":[{\"text\":\"SIMILAR TO\"}]},"
                + "\"title\":{\"runs\":[{\"text\":\"Similar to Arijit Singh\"}]},"
                + "\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://example.invalid/ar=w120-h120\"}]}}}"
                + "}},"
                + "\"contents\":[{\"musicTwoRowItemRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Pritam Mix\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"YouTube Music\"}]},"
                + "\"thumbnailRenderer\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://example.invalid/mix.jpg\"}]}}},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLRDAM123\"}}"
                + "}}]"
                + "}}]}}}}]}}}";

        JSONArray shelves = InnertubeJsonParser.parseHomeShelves(new JSONObject(homeJson), null);
        assertEquals(1, shelves.length());
        JSONObject shelf = shelves.getJSONObject(0);
        assertEquals("similarToArtist", shelf.getString("kind"));
        assertEquals("Similar to Arijit Singh", shelf.getString("title"));
        assertEquals(1, shelf.getJSONArray("items").length());
    }

    @Test
    public void parseSearchSuggestions_andArtistBrowseExtractShelvesAndRelatedArtists() throws Exception {
        String sugJson = "{"
                + "\"contents\":[{\"searchSuggestionsSectionRenderer\":{\"contents\":["
                + "{\"searchSuggestionRenderer\":{\"suggestion\":{\"runs\":[{\"text\":\"post malone\"}]}}},"
                + "{\"searchSuggestionRenderer\":{\"suggestion\":{\"runs\":[{\"text\":\"poster boy\"}]}}}"
                + "]}}]}";
        JSONArray suggestions = InnertubeJsonParser.parseSearchSuggestions(new JSONObject(sugJson));
        assertEquals(2, suggestions.length());
        assertEquals("post malone", suggestions.getString(0));
        assertEquals("poster boy", suggestions.getString(1));

        String artistSearchJson = "{"
                + "\"contents\":{\"musicCardShelfRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Post Malone\"}]},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC_post_malone\"}}"
                + "}}}";
        assertEquals(
                "UC_post_malone",
                InnertubeJsonParser.extractArtistBrowseId(new JSONObject(artistSearchJson), "Post Malone")
        );

        String artistBrowseJson = "{"
                + "\"header\":{\"musicImmersiveHeaderRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Post Malone\"}]},"
                + "\"monthlyListenerCount\":{\"runs\":[{\"text\":\"211M monthly audience\"}]},"
                + "\"description\":{\"runs\":[{\"text\":\"American singer and songwriter.\"}]},"
                + "\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://example.invalid/pm=w120-h120\"}]}}}"
                + "}},"
                + "\"contents\":{\"singleColumnBrowseResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":["
                + "{\"musicCarouselShelfRenderer\":{"
                + "\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{\"title\":{\"runs\":[{\"text\":\"Albums\"}]}}},"
                + "\"contents\":[{\"musicTwoRowItemRenderer\":{\"title\":{\"runs\":[{\"text\":\"F-1 Trillion\"}]},\"subtitle\":{\"runs\":[{\"text\":\"2024\"}]},\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"MPREb_f1\"}}}}]"
                + "}},"
                + "{\"musicCarouselShelfRenderer\":{"
                + "\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{\"title\":{\"runs\":[{\"text\":\"Singles & EPs\"}]}}},"
                + "\"contents\":[{\"musicTwoRowItemRenderer\":{\"title\":{\"runs\":[{\"text\":\"Cold\"}]},\"subtitle\":{\"runs\":[{\"text\":\"Single • 2025\"}]},\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"MPREb_cold\"}}}}]"
                + "}},"
                + "{\"musicCarouselShelfRenderer\":{"
                + "\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{\"title\":{\"runs\":[{\"text\":\"Playlists by Post Malone\"}]}}},"
                + "\"contents\":[{\"musicTwoRowItemRenderer\":{\"title\":{\"runs\":[{\"text\":\"Live Videos\"}]},\"subtitle\":{\"runs\":[{\"text\":\"Playlist • Post Malone\"}]},\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLPL_live\"}}}}]"
                + "}},"
                + "{\"musicCarouselShelfRenderer\":{"
                + "\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{\"title\":{\"runs\":[{\"text\":\"Fans might also like\"}]}}},"
                + "\"contents\":[{\"musicTwoRowItemRenderer\":{\"title\":{\"runs\":[{\"text\":\"Khalid\"}]},\"subtitle\":{\"runs\":[{\"text\":\"211M monthly audience\"}]},\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC_khalid\"}}}}]"
                + "}}"
                + "]}}}}]}}}";

        JSONObject parsed = InnertubeJsonParser.parseArtistBrowse(new JSONObject(artistBrowseJson), "Post Malone");
        assertEquals("Post Malone", parsed.getString("name"));
        assertEquals("211M monthly audience", parsed.getString("monthlyAudience"));
        assertEquals(1, parsed.getJSONArray("albums").length());
        assertEquals("F-1 Trillion", parsed.getJSONArray("albums").getJSONObject(0).getString("title"));
        assertEquals(1, parsed.getJSONArray("singles").length());
        assertEquals(1, parsed.getJSONArray("playlists").length());
        assertEquals(1, parsed.getJSONArray("relatedArtists").length());
        assertEquals("Khalid", parsed.getJSONArray("relatedArtists").getJSONObject(0).getString("name"));
    }

    @Test
    public void parseArtistBrowse_stripsWikipediaCreativeCommonsAttribution() throws Exception {
        String artistJson = "{"
                + "\"header\":{\"musicImmersiveHeaderRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Mohammed Irfan\"}]},"
                + "\"description\":{\"runs\":[{\"text\":\"Mohammed Irfan is an Indian playback singer.\\n\\nFrom Wikipedia (https://en.wikipedia.org/wiki/Mohamme...) under Creative Commons Attribution CC-BY-SA 3.0 (http://creativecommons.org/licenses/b...)\"}]},"
                + "\"subscriptionButton\":{\"subscribeButtonRenderer\":{\"subscriberCountText\":{\"runs\":[{\"text\":\"139K\"}]}}}"
                + "}},"
                + "\"contents\":{\"singleColumnBrowseResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{"
                + "\"musicCarouselShelfRenderer\":{"
                + "\"header\":{\"musicCarouselShelfBasicHeaderRenderer\":{\"title\":{\"runs\":[{\"text\":\"Fans might also like\"}]}}},"
                + "\"contents\":[{\"musicTwoRowItemRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Harshit Saxena\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"70.1K subscribers\"}]},"
                + "\"thumbnailRenderer\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://example.invalid/art.jpg\"}]}}},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC_harshit\"}}"
                + "}}]"
                + "}}]}}}}]}}}";

        JSONObject parsed = InnertubeJsonParser.parseArtistBrowse(new JSONObject(artistJson), "Mohammed Irfan");
        assertEquals("Mohammed Irfan", parsed.getString("name"));
        assertEquals("Mohammed Irfan is an Indian playback singer.", parsed.getString("bio"));
        assertEquals("139K", parsed.getString("monthlyAudience"));
        assertEquals(1, parsed.getJSONArray("relatedArtists").length());
    }

    @Test
    public void parseSearchPlaylists_andContinuationToken_extractsPlaylistsAndNextPage() throws Exception {
        String searchJson = "{"
                + "\"contents\":{\"tabbedSearchResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"musicShelfRenderer\":{\"contents\":[{"
                + "\"musicResponsiveListItemRenderer\":{"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLPL_bolt99\"}},"
                + "\"flexColumns\":["
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Bollywood Night Mix\"}]}}},"
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Playlist • YouTube Music\"}]}}}"
                + "],"
                + "\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://example.invalid/pl.jpg\"}]}}}"
                + "}"
                + "}],\"continuations\":[{\"nextContinuationData\":{\"continuation\":\"PAGE_2_TOKEN\"}}]}}]}}}}]}}}";

        JSONObject root = new JSONObject(searchJson);
        JSONArray playlists = InnertubeJsonParser.parseSearchPlaylists(root, 10);
        assertEquals(1, playlists.length());
        assertEquals("Bollywood Night Mix", playlists.getJSONObject(0).getString("title"));
        assertEquals("PL_bolt99", playlists.getJSONObject(0).getString("playlistId"));
        assertEquals("VLPL_bolt99", playlists.getJSONObject(0).getString("browseId"));
        assertEquals("PAGE_2_TOKEN", InnertubeJsonParser.extractPlaylistContinuationToken(root));

        String modernContJson = "{\"onResponseReceivedActions\":[{\"appendContinuationItemsAction\":{\"continuationItems\":[{\"continuationItemRenderer\":{\"continuationEndpoint\":{\"continuationCommand\":{\"token\":\"MODERN_PAGE_3\"}}}}]}}]}";
        assertEquals("MODERN_PAGE_3", InnertubeJsonParser.extractPlaylistContinuationToken(new JSONObject(modernContJson)));
    }

    @Test
    public void parseSearchPlaylists_excludesSinglesAlbumsAndArtistBrowseIds() throws Exception {
        String mixedSearchJson = "{"
                + "\"contents\":{\"tabbedSearchResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":[{\"musicCarouselShelfRenderer\":{\"contents\":["
                + "{\"musicTwoRowItemRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Alfaaz - Acoustic\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"Single • Hamza Malik\"}]},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"MPREb_single1\"}}"
                + "}},"
                + "{\"musicTwoRowItemRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Alfaaz Album\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"Album • Artist\"}]},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"OLAK5uy_alb1\"}}"
                + "}},"
                + "{\"musicTwoRowItemRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Alfaaz Mix\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"Playlist • YouTube Music\"}]},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLPL_valid1\"}}"
                + "}}"
                + "]}}]}}}}]}}}";

        JSONArray playlists = InnertubeJsonParser.parseSearchPlaylists(new JSONObject(mixedSearchJson), 10);
        assertEquals(1, playlists.length());
        assertEquals("Alfaaz Mix", playlists.getJSONObject(0).getString("title"));
        assertEquals("PL_valid1", playlists.getJSONObject(0).getString("playlistId"));
    }

    @Test
    public void extractArtistBrowseId_requiresMatchingNameInsteadOfBlindFallback() throws Exception {
        String unrelatedSearchJson = "{"
                + "\"contents\":{\"musicShelfRenderer\":{\"contents\":["
                + "{\"musicResponsiveListItemRenderer\":{"
                + "\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"\"}]}}}],"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC_empty_title\"}}"
                + "}},"
                + "{\"musicResponsiveListItemRenderer\":{"
                + "\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Hamza Malik\"}]}}}],"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC_hamza_malik\"}}"
                + "}}"
                + "]}}}";

        assertEquals(
                "",
                InnertubeJsonParser.extractArtistBrowseId(new JSONObject(unrelatedSearchJson), "Alfaaz")
        );
        assertEquals(
                "UC_hamza_malik",
                InnertubeJsonParser.extractArtistBrowseId(new JSONObject(unrelatedSearchJson), "Hamza Malik")
        );

        String prefixChannelJson = "{"
                + "\"contents\":{\"musicShelfRenderer\":{\"contents\":["
                + "{\"musicResponsiveListItemRenderer\":{"
                + "\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Alfaaz Music\"}]}}}],"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"UC_alfaaz_music_uploader\"}}"
                + "}}"
                + "]}}}";
        assertEquals(
                "",
                InnertubeJsonParser.extractArtistBrowseId(new JSONObject(prefixChannelJson), "Alfaaz")
        );
    }

    @Test
    public void parseSearchSongs_skipsNonTrackBrowseAndPodcastRows() throws Exception {
        String searchJson = "{"
                + "\"contents\":{\"musicShelfRenderer\":{\"contents\":["
                + "{\"musicResponsiveListItemRenderer\":{"
                + "\"flexColumns\":["
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Alfaaz Mix\"}]}}},"
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Playlist\"},{\"text\":\" • \"},{\"text\":\"Someone\"}]}}}"
                + "],"
                + "\"overlay\":{\"musicItemThumbnailOverlayRenderer\":{\"content\":{\"musicPlayButtonRenderer\":{\"playNavigationEndpoint\":{\"watchEndpoint\":{\"videoId\":\"vid_pl_1\"}}}}}},"
                + "\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLPL_123\"}}"
                + "}},"
                + "{\"musicResponsiveListItemRenderer\":{"
                + "\"flexColumns\":["
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Random Podcast\"}]}}},"
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Podcast\"},{\"text\":\" • \"},{\"text\":\"Some Host\"}]}}}"
                + "],"
                + "\"overlay\":{\"musicItemThumbnailOverlayRenderer\":{\"content\":{\"musicPlayButtonRenderer\":{\"playNavigationEndpoint\":{\"watchEndpoint\":{\"videoId\":\"vid_pod_1\"}}}}}}"
                + "}},"
                + "{\"musicResponsiveListItemRenderer\":{"
                + "\"playlistItemData\":{\"videoId\":\"vid_song_1\"},"
                + "\"flexColumns\":["
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Alfaaz\"}]}}},"
                + "{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Song\"},{\"text\":\" • \"},{\"text\":\"Hamza Malik\"},{\"text\":\" • \"},{\"text\":\"3:20\"}]}}}"
                + "]"
                + "}}"
                + "]}}}";

        JSONArray songs = InnertubeJsonParser.parseSearchSongs(new JSONObject(searchJson), 10);
        assertEquals(1, songs.length());
        assertEquals("vid_song_1", songs.getJSONObject(0).getString("youtubeVideoId"));
        assertEquals("Hamza Malik", songs.getJSONObject(0).getString("artist"));
    }

    @Test
    public void toHighResThumbnail_upgradesGoogleUserContentAndLowResYtimg() {
        assertEquals(
                "https://lh3.googleusercontent.com/art=w800-h800-l95-rj",
                InnertubeJsonParser.toHighResThumbnail("https://lh3.googleusercontent.com/art=w120-h120-l90-rj")
        );
        assertEquals(
                "https://lh3.googleusercontent.com/avatar=w800-h800-p-l95-rj",
                InnertubeJsonParser.toHighResThumbnail("https://lh3.googleusercontent.com/avatar=w120-h120-p-l90-rj")
        );
        assertEquals(
                "https://i.ytimg.com/vi/abc123/hqdefault.jpg",
                InnertubeJsonParser.toHighResThumbnail("https://i.ytimg.com/vi/abc123/mqdefault.jpg?sqp=-oaymwE")
        );
    }

    @Test
    public void parseNextPage_extractsOrderedItemsAutomixAndContinuation() throws Exception {
        String nextJson = "{"
                + "\"contents\":{\"singleColumnMusicWatchNextResultsRenderer\":{\"tabbedRenderer\":{\"watchNextTabbedResultsRenderer\":{\"tabs\":["
                + "{\"tabRenderer\":{\"content\":{\"musicQueueRenderer\":{"
                + "\"header\":{\"musicQueueHeaderRenderer\":{\"subtitle\":{\"runs\":[{\"text\":\"Radio Mix\"}]}}},"
                + "\"content\":{\"playlistPanelRenderer\":{\"contents\":["
                + "{\"playlistPanelVideoRenderer\":{\"videoId\":\"vidA\",\"selected\":false,\"title\":{\"runs\":[{\"text\":\"Song A\"}]},\"longBylineText\":{\"runs\":[{\"text\":\"Artist A\"}]},\"lengthText\":{\"runs\":[{\"text\":\"3:10\"}]}}},"
                + "{\"playlistPanelVideoRenderer\":{\"videoId\":\"vidB\",\"selected\":true,\"title\":{\"runs\":[{\"text\":\"Song B\"}]},\"longBylineText\":{\"runs\":[{\"text\":\"Artist B\"}]},\"lengthText\":{\"runs\":[{\"text\":\"3:45\"}]}}},"
                + "{\"automixPreviewVideoRenderer\":{\"content\":{\"automixPlaylistVideoRenderer\":{\"navigationEndpoint\":{\"watchPlaylistEndpoint\":{\"playlistId\":\"RDAMVMvidB\",\"params\":\"wAEB\"}}}}}}"
                + "],\"continuations\":[{\"nextContinuationData\":{\"continuation\":\"cont_token_1\"}}]}}}}}},"
                + "{\"tabRenderer\":{\"endpoint\":{\"browseEndpoint\":{\"browseId\":\"MPLYt_1\"}}}},"
                + "{\"tabRenderer\":{\"endpoint\":{\"browseEndpoint\":{\"browseId\":\"MPTRt_1\"}}}}"
                + "]}}}}}";

        InnertubeJsonParser.NextPageResult res = InnertubeJsonParser.parseNextPage(
                new JSONObject(nextJson),
                InnertubeJsonParser.WatchEndpointSpec.fromVideoId("vidB")
        );
        assertEquals("Radio Mix", res.title);
        assertEquals(2, res.items.length());
        assertEquals("vidA", res.items.getJSONObject(0).getString("youtubeVideoId"));
        assertEquals("vidB", res.items.getJSONObject(1).getString("youtubeVideoId"));
        assertEquals(1, res.currentIndex);
        assertNotNull(res.automixEndpoint);
        assertEquals("RDAMVMvidB", res.automixEndpoint.playlistId);
        assertEquals("wAEB", res.automixEndpoint.params);
        assertEquals("cont_token_1", res.continuation);
        assertEquals("MPLYt_1", res.lyricsBrowseId);
        assertEquals("MPTRt_1", res.relatedBrowseId);

        String contJson = "{"
                + "\"continuationContents\":{\"playlistPanelContinuation\":{\"contents\":["
                + "{\"playlistPanelVideoRenderer\":{\"videoId\":\"vidC\",\"title\":{\"runs\":[{\"text\":\"Song C\"}]},\"longBylineText\":{\"runs\":[{\"text\":\"Artist C\"}]},\"lengthText\":{\"runs\":[{\"text\":\"2:50\"}]}}}"
                + "],\"continuations\":[{\"nextRadioContinuationData\":{\"continuation\":\"cont_token_2\"}}]}}}";
        InnertubeJsonParser.NextPageResult contRes = InnertubeJsonParser.parseNextPage(
                new JSONObject(contJson),
                res.automixEndpoint
        );
        assertEquals(1, contRes.items.length());
        assertEquals("vidC", contRes.items.getJSONObject(0).getString("youtubeVideoId"));
        assertEquals("cont_token_2", contRes.continuation);
    }

    @Test
    public void parseSearchSongs_includesMusicCardShelfTopResult() throws Exception {
        String searchJson = "{"
                + "\"contents\":{\"tabbedSearchResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":["
                + "{\"musicCardShelfRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Blinding Lights\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"Song\"},{\"text\":\" • \"},{\"text\":\"The Weeknd\"},{\"text\":\" • \"},{\"text\":\"After Hours\"},{\"text\":\" • \"},{\"text\":\"3:20\"}]},"
                + "\"onTap\":{\"watchEndpoint\":{\"videoId\":\"vidTop1\"}},"
                + "\"thumbnail\":{\"musicThumbnailRenderer\":{\"thumbnail\":{\"thumbnails\":[{\"url\":\"https://lh3.googleusercontent.com/top=w120-h120\"}]}}}"
                + "}}"
                + "]}}}}]}}}";

        JSONArray songs = InnertubeJsonParser.parseSearchSongs(new JSONObject(searchJson), 10);
        assertEquals(1, songs.length());
        assertEquals("vidTop1", songs.getJSONObject(0).getString("youtubeVideoId"));
        assertEquals("Blinding Lights", songs.getJSONObject(0).getString("title"));
        assertEquals("The Weeknd", songs.getJSONObject(0).getString("artist"));
        assertEquals("After Hours", songs.getJSONObject(0).getString("album"));
        assertEquals(200, songs.getJSONObject(0).getInt("durationSec"));
    }

    @Test
    public void parseSearchSongs_ordersTopResultSongsVideos_extractsCorrectedQueryAndLrclibMatches() throws Exception {
        String searchJson = "{"
                + "\"contents\":{\"tabbedSearchResultsRenderer\":{\"tabs\":[{\"tabRenderer\":{\"content\":{\"sectionListRenderer\":{\"contents\":["
                + "{\"itemSectionRenderer\":{\"contents\":[{\"showingResultsForRenderer\":{\"correctedQuery\":{\"runs\":[{\"text\":\"blinding lights\"}]}}}]}},"
                + "{\"musicShelfRenderer\":{\"title\":{\"runs\":[{\"text\":\"Community playlists\"}]},\"contents\":[{\"musicResponsiveListItemRenderer\":{\"navigationEndpoint\":{\"browseEndpoint\":{\"browseId\":\"VLPL_1\"}},\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Hits\"}]},\"isTop\":false}}]}}]}},"
                + "{\"musicShelfRenderer\":{\"title\":{\"runs\":[{\"text\":\"Videos\"}]},\"contents\":[{\"musicResponsiveListItemRenderer\":{\"playlistItemData\":{\"videoId\":\"vidVideo1\"},\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Blinding Lights Live\"}]}}},{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"The Weeknd\"}]}}}]}}]}},"
                + "{\"musicCardShelfRenderer\":{"
                + "\"title\":{\"runs\":[{\"text\":\"Perfect\"}]},"
                + "\"subtitle\":{\"runs\":[{\"text\":\"Song\"},{\"text\":\" • \"},{\"text\":\"Ed Sheeran\"},{\"text\":\" • \"},{\"text\":\"Divide\"},{\"text\":\" • \"},{\"text\":\"4:23\"}]},"
                + "\"buttons\":[{\"buttonRenderer\":{\"command\":{\"watchEndpoint\":{\"videoId\":\"vidPerfect\"}}}}]"
                + "}},"
                + "{\"musicShelfRenderer\":{\"title\":{\"runs\":[{\"text\":\"Songs\"}]},\"contents\":[{\"musicResponsiveListItemRenderer\":{\"playlistItemData\":{\"videoId\":\"vidSong1\"},\"flexColumns\":[{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Thinking Out Loud\"}]}}},{\"musicResponsiveListItemFlexColumnRenderer\":{\"text\":{\"runs\":[{\"text\":\"Ed Sheeran\"}]}}}]}}]}}"
                + "]}}}}]}}}";

        JSONObject root = new JSONObject(searchJson);
        assertEquals("blinding lights", InnertubeJsonParser.extractCorrectedQuery(root));

        JSONArray songs = InnertubeJsonParser.parseSearchSongs(root, 10);
        assertEquals(3, songs.length());
        assertEquals("vidPerfect", songs.getJSONObject(0).getString("youtubeVideoId"));
        assertTrue(songs.getJSONObject(0).optBoolean("isTopResult", false));
        assertEquals("vidSong1", songs.getJSONObject(1).getString("youtubeVideoId"));
        assertEquals("vidVideo1", songs.getJSONObject(2).getString("youtubeVideoId"));

        String lrclibJson = "["
                + "{\"id\":1,\"trackName\":\"Other Song\",\"artistName\":\"Random\",\"instrumental\":false,\"plainLyrics\":\"hello world nothing matches\"},"
                + "{\"id\":2,\"trackName\":\"Perfect\",\"artistName\":\"Ed Sheeran\",\"instrumental\":false,\"plainLyrics\":\"I found a love for me, darling just dive right in\"}"
                + "]";
        List<String> queries = InnertubeJsonParser.parseLrclibMatchQueries(
                lrclibJson,
                "i found a love for me darling just dive right in"
        );
        assertFalse(queries.isEmpty());
        assertEquals("Perfect Ed Sheeran", queries.get(0));
    }

    @Test
    public void selectAudioCandidates_fallsBackToProgressiveFormatsAndExtractsHlsUrl() throws Exception {
        String playerJson = "{"
                + "\"streamingData\":{"
                + "\"hlsManifestUrl\":\"https://manifest.googlevideo.com/api/manifest/hls_variant/example.m3u8\","
                + "\"adaptiveFormats\":["
                + "{\"itag\":251,\"mimeType\":\"audio/webm; codecs=\\\"opus\\\"\",\"bitrate\":135000,\"approxDurationMs\":\"215000\",\"url\":\"https://adaptive.example\"}"
                + "],"
                + "\"formats\":["
                + "{\"itag\":18,\"mimeType\":\"video/mp4; codecs=\\\"avc1.42001E, mp4a.40.2\\\"\",\"bitrate\":512000,\"approxDurationMs\":\"215000\",\"url\":\"https://progressive.example\"}"
                + "]"
                + "}}";

        JSONObject root = new JSONObject(playerJson);
        List<InnertubeJsonParser.StreamCandidate> ranked =
                InnertubeJsonParser.selectAudioCandidates(root, "HIGHEST");
        assertEquals(2, ranked.size());
        assertEquals(251, ranked.get(0).itag);
        assertEquals(18, ranked.get(1).itag);
        assertEquals(
                "https://manifest.googlevideo.com/api/manifest/hls_variant/example.m3u8",
                InnertubeJsonParser.extractHlsManifestUrl(root)
        );

        String progressiveOnlyJson = "{"
                + "\"streamingData\":{"
                + "\"adaptiveFormats\":[],"
                + "\"formats\":["
                + "{\"itag\":18,\"mimeType\":\"video/mp4\",\"bitrate\":384000,\"url\":\"https://prog-only.example\"}"
                + "]"
                + "}}";
        List<InnertubeJsonParser.StreamCandidate> progOnly =
                InnertubeJsonParser.selectAudioCandidates(new JSONObject(progressiveOnlyJson), "HIGHEST");
        assertEquals(1, progOnly.size());
        assertEquals(18, progOnly.get(0).itag);
        assertEquals("", InnertubeJsonParser.extractHlsManifestUrl(new JSONObject(progressiveOnlyJson)));
    }

    @Test
    public void youtubeClientConfig_routesEndpointsAndHeadersPerClient() {
        assertEquals(
                YouTubeClientConfig.API_URL_YOUTUBE_WEB,
                YouTubeClientConfig.WEB_EMBEDDED_PLAYER.apiBaseUrl
        );
        assertEquals("https://www.youtube.com", YouTubeClientConfig.WEB_EMBEDDED_PLAYER.originHeader);
        assertEquals("https://www.youtube.com/", YouTubeClientConfig.WEB_EMBEDDED_PLAYER.refererHeader);

        assertEquals(
                YouTubeClientConfig.API_URL_YOUTUBE_WEB,
                YouTubeClientConfig.TVHTML5.apiBaseUrl
        );
        assertEquals(
                YouTubeClientConfig.API_URL_YOUTUBE_MOBILE,
                YouTubeClientConfig.IOS.apiBaseUrl
        );
        assertNull(YouTubeClientConfig.IOS.originHeader);
        assertNull(YouTubeClientConfig.IOS.refererHeader);

        assertEquals(
                YouTubeClientConfig.API_URL_YOUTUBE_MOBILE,
                YouTubeClientConfig.ANDROID_VR_NO_AUTH.apiBaseUrl
        );
        assertNull(YouTubeClientConfig.ANDROID_VR_NO_AUTH.originHeader);
        assertNull(YouTubeClientConfig.ANDROID_VR_NO_AUTH.refererHeader);

        assertTrue(YouTubeClientConfig.WEB_REMIX.originHeader.contains("music.youtube.com"));
        assertTrue(YouTubeClientConfig.WEB.apiBaseUrl.contains("www.youtube.com"));
        assertEquals(
                YouTubeClientConfig.API_URL_YOUTUBE_MOBILE,
                YouTubeClientConfig.MOBILE.apiBaseUrl
        );
    }

    @Test
    public void youtubeIframeEngine_describesStandardAndEmbedErrors() {
        assertFalse(YouTubeIframeEngine.describeIframeError(2).isEmpty());
        assertFalse(YouTubeIframeEngine.describeIframeError(5).isEmpty());
        assertFalse(YouTubeIframeEngine.describeIframeError(100).isEmpty());
        assertFalse(YouTubeIframeEngine.describeIframeError(150).isEmpty());
        String err153 = YouTubeIframeEngine.describeIframeError(153);
        assertFalse(err153.isEmpty());
        assertTrue(err153.contains("153") || err153.toLowerCase().contains("referer") || err153.toLowerCase().contains("embed"));
    }

    @Test
    public void youtubeIframeEngine_extractsClean11CharVideoIdAcrossInputs() {
        assertEquals("DRAQoxKXIa8", YouTubeIframeEngine.extractCleanVideoId("DRAQoxKXIa8"));
        assertEquals("DRAQoxKXIa8", YouTubeIframeEngine.extractCleanVideoId("yt-DRAQoxKXIa8"));
        assertEquals("DRAQoxKXIa8", YouTubeIframeEngine.extractCleanVideoId("https://www.youtube.com/watch?v=DRAQoxKXIa8&si=abc"));
        assertEquals("DRAQoxKXIa8", YouTubeIframeEngine.extractCleanVideoId("https://youtu.be/DRAQoxKXIa8?feature=shared"));
        assertEquals("", YouTubeIframeEngine.extractCleanVideoId(""));
        assertEquals("", YouTubeIframeEngine.extractCleanVideoId("not-a-valid-video-id"));
    }

    @Test
    public void innertubeClient_distinguishesAgeRestrictionFromBotDetectionAndPrioritizesIosAndroid() {
        assertTrue(InnertubeMusicClient.isAgeRestrictedReason("Sign in to confirm your age"));
        assertFalse(InnertubeMusicClient.isBotDetectionReason("Sign in to confirm your age"));
        assertTrue(InnertubeMusicClient.isBotDetectionReason("Sign in to confirm you’re not a bot"));
        assertEquals(YouTubeClientConfig.IOS, YouTubeClientConfig.STREAM_CLIENTS[0]);
        assertEquals(YouTubeClientConfig.MOBILE, YouTubeClientConfig.STREAM_CLIENTS[1]);
    }
}
