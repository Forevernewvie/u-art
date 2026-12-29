import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../view_models/bookmark_list_view_model.dart';

class BookmarkScreen extends ConsumerWidget {
  const BookmarkScreen({super.key});

  Future<void> _handleRefresh(BuildContext context, WidgetRef ref) async {
    try {
      final _ = await ref.refresh(bookmarkListViewModelProvider.future);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('찜 목록을 새로고침하지 못했습니다. 잠시 후 다시 시도해 주세요.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(bookmarkListViewModelProvider);
    final unavailableIds = ref
        .read(bookmarkListViewModelProvider.notifier)
        .unavailableIds;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
    final gridItemHeight = 270.0 + (textScale - 1.0).clamp(0.0, 1.5) * 90.0;

    return Scaffold(
      appBar: AppBar(title: const Text('찜 목록')),
      body: state.when(
        data: (performances) {
          final cleanupBanner = unavailableIds.isNotEmpty
              ? Material(
                  color: const Color(0xFF2C2C2E),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const ExcludeSemantics(
                          child: Icon(
                            Icons.info_outline,
                            size: 18,
                            color: Colors.amber,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            container: true,
                            liveRegion: true,
                            child: Text(
                              '찾을 수 없는 공연 ${unavailableIds.length}건이 있습니다.',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => ref
                              .read(bookmarkListViewModelProvider.notifier)
                              .removeUnavailableBookmarks(),
                          child: const Text('정리하기'),
                        ),
                      ],
                    ),
                  ),
                )
              : null;

          if (performances.isEmpty) {
            return Column(
              children: [
                ?cleanupBanner,
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () => _handleRefresh(context, ref),
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const ExcludeSemantics(
                                  child: Icon(
                                    Icons.favorite_border,
                                    size: 64,
                                    color: Colors.white54,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Semantics(
                                  container: true,
                                  liveRegion: true,
                                  child: const Column(
                                    children: [
                                      Text(
                                        '찜한 공연이 없습니다.',
                                        style: TextStyle(color: Colors.white70),
                                      ),
                                      Text(
                                        '마음에 드는 공연에 하트를 눌러보세요.',
                                        style: TextStyle(color: Colors.white70),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }

          return Column(
            children: [
              ?cleanupBanner,
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => _handleRefresh(context, ref),
                  child: GridView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                      mainAxisExtent: gridItemHeight,
                    ),
                    itemCount: performances.length,
                    itemBuilder: (context, index) {
                      final perf = performances[index];
                      return Semantics(
                        label:
                            '${perf.title}, ${perf.genre}, ${perf.startDate}',
                        hint: '공연 상세 보기',
                        button: true,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => context.pushNamed(
                              'bookmark_detail',
                              pathParameters: {'id': perf.id},
                            ),
                            child: ExcludeSemantics(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(12),
                                      child: CachedNetworkImage(
                                        imageUrl: perf.posterUrl,
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                        placeholder: (context, url) =>
                                            const ColoredBox(
                                              color: Color(0xFF1E1E1E),
                                            ),
                                        errorWidget: (context, url, error) =>
                                            const ColoredBox(
                                              color: Color(0xFF1E1E1E),
                                              child: Center(
                                                child: Icon(
                                                  Icons.broken_image,
                                                  color: Colors.white54,
                                                ),
                                              ),
                                            ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    perf.genre,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.amber,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    perf.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    perf.startDate,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white60,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, stack) => RefreshIndicator(
          onRefresh: () => _handleRefresh(context, ref),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const ExcludeSemantics(
                        child: Icon(
                          Icons.error_outline,
                          size: 64,
                          color: Colors.white54,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Semantics(
                        container: true,
                        liveRegion: true,
                        child: const Text(
                          '찜 목록을 불러오는 중 오류가 발생했습니다.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            ref.invalidate(bookmarkListViewModelProvider),
                        child: const Text('새로고침'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
