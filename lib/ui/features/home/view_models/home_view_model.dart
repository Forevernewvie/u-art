import 'dart:async';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';

part 'home_view_model.g.dart';

@riverpod
class HomeViewModel extends _$HomeViewModel {
  int _refreshSeq = 0;

  @override
  Future<List<Performance>> build() async {
    final repo = ref.watch(performanceRepositoryProvider);
    return repo.getUpcomingPerformances();
  }

  Future<void> refresh() async {
    final seq = ++_refreshSeq;
    // Keep previous data visible while refreshing so RefreshIndicator stays mounted
    if (!state.hasValue) {
      state = const AsyncValue.loading();
    }
    final res = await AsyncValue.guard(() {
      final repo = ref.read(performanceRepositoryProvider);
      return repo.getUpcomingPerformances(forceRefresh: true);
    });
    if (!ref.mounted || seq != _refreshSeq) return;
    if (res.hasError && state.hasValue) {
      return;
    }
    state = res;
  }
}
