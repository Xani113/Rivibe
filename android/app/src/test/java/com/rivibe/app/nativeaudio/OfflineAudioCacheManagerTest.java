package com.rivibe.app.nativeaudio;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.util.Arrays;
import java.util.List;
import org.junit.Test;

public class OfflineAudioCacheManagerTest {

    private static OfflineAudioCacheManager.CacheEntry entry(
            String id,
            int plays,
            long lastPlayedMs,
            long bytes,
            boolean pinned
    ) {
        return new OfflineAudioCacheManager.CacheEntry(
                id,
                id,
                "Track " + id,
                "Artist",
                "Album",
                "",
                180,
                id + ".m4a",
                plays,
                lastPlayedMs,
                bytes,
                pinned
        );
    }

    @Test
    public void evictsLowestPlayCountUnpinnedEntriesWhenOverBudget() {
        long mb = 1024L * 1024L;
        List<OfflineAudioCacheManager.CacheEntry> current = Arrays.asList(
                entry("a", 1, 1000L, 12L * mb, false),   // lowest plays -> evict
                entry("b", 1, 5000L, 12L * mb, true),    // pinned -> keep
                entry("c", 5, 2000L, 12L * mb, false),   // higher plays -> keep
                entry("d", 2, 3000L, 12L * mb, false)    // evict second if needed
        );

        List<String> evict = OfflineAudioCacheManager.selectEvictionIds(
                current,
                10L * mb,
                35L * mb
        );

        assertEquals(Arrays.asList("a", "d"), evict);
        assertFalse(evict.contains("b"));
        assertFalse(evict.contains("c"));
    }

    @Test
    public void keepsAllEntriesWithinBudget() {
        long mb = 1024L * 1024L;
        List<OfflineAudioCacheManager.CacheEntry> current = Arrays.asList(
                entry("x", 2, 1000L, 8L * mb, false),
                entry("y", 4, 2000L, 8L * mb, false)
        );

        List<String> evict = OfflineAudioCacheManager.selectEvictionIds(
                current,
                5L * mb,
                50L * mb
        );

        assertTrue(evict.isEmpty());
    }
}
