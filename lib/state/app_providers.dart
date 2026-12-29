import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/account_db.dart';
import '../services/app_update_service.dart';
import '../services/auth_sync_service.dart';
import '../services/history_storage.dart';
import '../services/music_apis.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';
import 'library_provider.dart';

final storageServiceProvider = Provider<StorageService>((ref) {
  throw UnimplementedError('storageServiceProvider must be overridden in ProviderScope');
});

final nativeAudioBridgeProvider = Provider<NativeAudioBridge>((ref) {
  return MethodChannelNativeAudioBridge();
});

final musicApiServiceProvider = Provider<MusicApiService>((ref) {
  final bridge = ref.watch(nativeAudioBridgeProvider);
  return MusicApiService(bridge);
});

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  return AppUpdateService(ref.read(nativeAudioBridgeProvider));
});

final historyStorageProvider = Provider<HistoryStorage>((ref) => HistoryStorage());

final accountDbProvider = Provider<AccountDb>((ref) => AccountDb());

final authSyncServiceProvider = Provider<AuthSyncService>((ref) {
  return AuthSyncService(ref.read(accountDbProvider));
});

class HistoryRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final historyRevisionProvider =
    NotifierProvider<HistoryRevisionNotifier, int>(HistoryRevisionNotifier.new);

class HistoryLocalOnlyNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setLocalOnly(bool value) => state = value;
}

final historyLocalOnlyProvider =
    NotifierProvider<HistoryLocalOnlyNotifier, bool>(HistoryLocalOnlyNotifier.new);

class HistoryQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String value) => state = value;
}

final historyQueryProvider =
    NotifierProvider<HistoryQueryNotifier, String>(HistoryQueryNotifier.new);

final artistImageUrlProvider = FutureProvider.family<String, String>((ref, artistName) async {
  return ref.read(musicApiServiceProvider).fetchArtistImageUrl(artistName);
});

class HistoryLimitNotifier extends Notifier<int> {
  static const int pageSize = 100;

  @override
  int build() => pageSize;

  void loadMore() => state = (state + pageSize).clamp(pageSize, 2000);
}

final historyLimitProvider =
    NotifierProvider<HistoryLimitNotifier, int>(HistoryLimitNotifier.new);

final historyEntriesProvider = FutureProvider<List<PlayHistoryEntry>>((ref) async {
  ref.watch(historyRevisionProvider);
  final limit = ref.watch(historyLimitProvider);
  final storage = ref.read(historyStorageProvider);
  final recentTracks = ref.read(libraryProvider).recentTracks;
  if (recentTracks.isNotEmpty) {
    await storage.migrateFromRecentTracks(recentTracks);
  }
  return storage.fetchAll(limit: limit);
});
