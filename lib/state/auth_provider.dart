import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/music_models.dart';
import '../services/account_db.dart';
import '../services/auth_sync_service.dart';
import '../services/storage_service.dart';
import 'app_providers.dart';
import 'library_provider.dart';

@immutable
class AuthState {
  const AuthState({
    this.user,
    this.isBusy = false,
    this.isSyncing = false,
    this.error,
  });

  final UserAccount? user;
  final bool isBusy;
  final bool isSyncing;
  final String? error;

  AuthState copyWith({
    UserAccount? user,
    bool clearUser = false,
    bool? isBusy,
    bool? isSyncing,
    String? error,
    bool clearError = false,
  }) {
    return AuthState(
      user: clearUser ? null : (user ?? this.user),
      isBusy: isBusy ?? this.isBusy,
      isSyncing: isSyncing ?? this.isSyncing,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class AuthNotifier extends Notifier<AuthState> {
  StorageService get _storage => ref.read(storageServiceProvider);
  AuthSyncService get _authSync => ref.read(authSyncServiceProvider);

  Timer? _syncDebounce;
  bool _disposed = false;

  @override
  AuthState build() {
    ref.onDispose(() {
      _disposed = true;
      _syncDebounce?.cancel();
    });
    final savedUser = _storage.loadActiveAccount();
    return AuthState(user: savedUser);
  }

  void clearError() {
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }

  Future<bool> signUp({
    required String displayName,
    required String email,
    required String password,
  }) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final lib = ref.read(libraryProvider);
      final account = await _authSync.signUp(
        displayName: displayName,
        email: email,
        password: password,
        backendUrl: lib.apiVault.effectiveBackendUrl,
      );
      if (_disposed) return false;

      // Save current guest playlists & liked songs straight into the new account.
      await _authSync.saveSnapshot(
        account: account,
        tasteProfile: lib.tasteProfile,
        playlists: lib.playlists,
        catalogTracks: lib.catalog,
        backendUrl: lib.apiVault.effectiveBackendUrl,
      );
      final stamped = account.copyWith(
        lastSyncedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _storage.saveActiveAccount(stamped);
      if (_disposed) return false;
      state = state.copyWith(user: stamped, isBusy: false, clearError: true);
      return true;
    } on AccountAuthException catch (e) {
      if (!_disposed) state = state.copyWith(isBusy: false, error: e.message);
      return false;
    } catch (e) {
      if (!_disposed) state = state.copyWith(isBusy: false, error: e.toString());
      return false;
    }
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final lib = ref.read(libraryProvider);
      final account = await _authSync.login(
        email: email,
        password: password,
        backendUrl: lib.apiVault.effectiveBackendUrl,
      );
      final snapshot = await _authSync.loadSnapshot(
        account: account,
        backendUrl: lib.apiVault.effectiveBackendUrl,
      );
      if (_disposed) return false;

      if (snapshot != null) {
        ref.read(libraryProvider.notifier).applyAccountSnapshot(snapshot);
      }
      // Persist merged snapshot back so any guest items created prior to login are saved too.
      final updatedLib = ref.read(libraryProvider);
      await _authSync.saveSnapshot(
        account: account,
        tasteProfile: updatedLib.tasteProfile,
        playlists: updatedLib.playlists,
        catalogTracks: updatedLib.catalog,
        backendUrl: updatedLib.apiVault.effectiveBackendUrl,
      );
      final stamped = account.copyWith(
        lastSyncedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _storage.saveActiveAccount(stamped);
      if (_disposed) return false;
      state = state.copyWith(user: stamped, isBusy: false, clearError: true);
      return true;
    } on AccountAuthException catch (e) {
      if (!_disposed) state = state.copyWith(isBusy: false, error: e.message);
      return false;
    } catch (e) {
      if (!_disposed) state = state.copyWith(isBusy: false, error: e.toString());
      return false;
    }
  }

  void scheduleSyncFromLibrary() {
    if (state.user == null) return;
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(syncNow());
    });
  }

  Future<void> syncNow() async {
    final user = state.user;
    if (user == null || _disposed) return;
    state = state.copyWith(isSyncing: true);
    try {
      final lib = ref.read(libraryProvider);
      await _authSync.saveSnapshot(
        account: user,
        tasteProfile: lib.tasteProfile,
        playlists: lib.playlists,
        catalogTracks: lib.catalog,
        backendUrl: lib.apiVault.effectiveBackendUrl,
      );
      final stamped = user.copyWith(
        lastSyncedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await _storage.saveActiveAccount(stamped);
      if (!_disposed) {
        state = state.copyWith(user: stamped, isSyncing: false);
      }
    } catch (_) {
      if (!_disposed) state = state.copyWith(isSyncing: false);
    }
  }

  Future<void> signOut() async {
    _syncDebounce?.cancel();
    await syncNow();
    await _storage.saveActiveAccount(null);
    ref.read(libraryProvider.notifier).resetForSignedOutSession();
    if (!_disposed) {
      state = const AuthState();
    }
  }

  Future<String> exportAccountRecoveryJson() async {
    await syncNow();
    return _authSync.exportAccountVaultJson();
  }

  Future<int> restoreAccountRecoveryJson(String rawJson) async {
    return _authSync.importAccountVaultJson(rawJson);
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(AuthNotifier.new);
