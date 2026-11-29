import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/history_storage.dart';
import '../services/music_apis.dart';
import '../services/native_audio_bridge.dart';
import '../services/storage_service.dart';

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

final historyStorageProvider = Provider<HistoryStorage>((ref) => HistoryStorage());

class HistoryRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}

final historyRevisionProvider =
    NotifierProvider<HistoryRevisionNotifier, int>(HistoryRevisionNotifier.new);
