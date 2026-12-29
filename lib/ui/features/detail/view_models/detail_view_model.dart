import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/repositories/performance_repository.dart';

part 'detail_view_model.g.dart';

@riverpod
class DetailViewModel extends _$DetailViewModel {
  @override
  Future<PerformanceDetail> build(String id) {
    final repo = ref.watch(performanceRepositoryProvider);
    return repo.getPerformanceDetail(id);
  }
}
