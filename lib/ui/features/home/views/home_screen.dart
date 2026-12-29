import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:carousel_slider/carousel_slider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:u_art/data/models/performance.dart';
import '../view_models/home_view_model.dart';
import 'widgets/kopis_disclaimer.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _isAutoPlaying = true;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(homeViewModelProvider);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14.0;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final carouselHeight = (450 + (textScale - 1.0).clamp(0.0, 1.0) * 90).clamp(
      240.0,
      (viewportHeight * 0.62).clamp(240.0, 560.0),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('U-Art'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: '공연 검색',
            onPressed: () => context.go('/search'),
          ),
        ],
      ),
      body: state.when(
        data: (performances) {
          if (performances.isEmpty) {
            return RefreshIndicator(
              onRefresh: () =>
                  ref.read(homeViewModelProvider.notifier).refresh(),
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
                              Icons.event_busy,
                              size: 64,
                              color: Colors.white54,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Semantics(
                            container: true,
                            liveRegion: true,
                            child: const Text('예정된 공연이 없습니다.'),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () => ref
                                .read(homeViewModelProvider.notifier)
                                .refresh(),
                            child: const Text('새로고침'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          final carouselItems = performances.take(5).toList();
          final listItems = performances;

          return RefreshIndicator(
            onRefresh: () => ref.read(homeViewModelProvider.notifier).refresh(),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Stack(
                      children: [
                        CarouselSlider(
                          options: CarouselOptions(
                            height: carouselHeight,
                            enlargeCenterPage: true,
                            viewportFraction: 0.8,
                            autoPlay:
                                _isAutoPlaying &&
                                !disableAnimations &&
                                carouselItems.length > 1,
                            enableInfiniteScroll: false,
                          ),
                          items: carouselItems.map((perf) {
                            return Semantics(
                              label:
                                  '${perf.title}, ${perf.genre}, ${perf.startDate} ~ ${perf.endDate}, ${perf.venue}',
                              hint: '공연 상세 보기',
                              button: true,
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: () => context.pushNamed(
                                    'home_detail',
                                    pathParameters: {'id': perf.id},
                                  ),
                                  child: ExcludeSemantics(
                                    child: Hero(
                                      tag: 'poster_${perf.id}',
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(16),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            CachedNetworkImage(
                                              imageUrl: perf.posterUrl,
                                              fit: BoxFit.cover,
                                              placeholder: (context, url) =>
                                                  const ColoredBox(
                                                    color: Color(0xFF1E1E1E),
                                                  ),
                                              errorWidget:
                                                  (
                                                    context,
                                                    url,
                                                    error,
                                                  ) => const ColoredBox(
                                                    color: Color(0xFF1E1E1E),
                                                    child: Center(
                                                      child: Icon(
                                                        Icons.broken_image,
                                                        color: Colors.white54,
                                                      ),
                                                    ),
                                                  ),
                                            ),
                                            Positioned(
                                              bottom: 0,
                                              left: 0,
                                              right: 0,
                                              child: ClipRect(
                                                child: BackdropFilter(
                                                  filter: ImageFilter.blur(
                                                    sigmaX: 10,
                                                    sigmaY: 10,
                                                  ),
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          16,
                                                        ),
                                                    color: Colors.black
                                                        .withValues(
                                                          alpha: 0.75,
                                                        ),
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          perf.genre,
                                                          style:
                                                              const TextStyle(
                                                                color: Colors
                                                                    .white70,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                fontSize: 12,
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          height: 4,
                                                        ),
                                                        Text(
                                                          perf.title,
                                                          style:
                                                              const TextStyle(
                                                                color: Colors
                                                                    .white,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 18,
                                                              ),
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        Text(
                                                          '${perf.startDate} ~ ${perf.endDate} | ${perf.venue}',
                                                          style:
                                                              const TextStyle(
                                                                color: Colors
                                                                    .white70,
                                                                fontSize: 12,
                                                              ),
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        if (carouselItems.length > 1 && !disableAnimations)
                          Positioned(
                            top: 8,
                            right: 16,
                            child: IconButton(
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.black.withValues(
                                  alpha: 0.65,
                                ),
                                foregroundColor: Colors.white,
                              ),
                              tooltip: _isAutoPlaying
                                  ? '자동 슬라이드 일시정지'
                                  : '자동 슬라이드 재생',
                              icon: Icon(
                                _isAutoPlaying ? Icons.pause : Icons.play_arrow,
                                size: 20,
                              ),
                              onPressed: () {
                                setState(
                                  () => _isAutoPlaying = !_isAutoPlaying,
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 8.0,
                    ),
                    child: Semantics(
                      header: true,
                      child: Text(
                        '최근 14일간 공연',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
                SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    final perf = listItems[index];
                    return ListTile(
                      leading: ExcludeSemantics(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: CachedNetworkImage(
                            imageUrl: perf.posterUrl,
                            width: 50,
                            height: 70,
                            fit: BoxFit.cover,
                            placeholder: (context, url) => const SizedBox(
                              width: 50,
                              height: 70,
                              child: ColoredBox(color: Color(0xFF1E1E1E)),
                            ),
                            errorWidget: (context, url, error) =>
                                const SizedBox(
                                  width: 50,
                                  height: 70,
                                  child: ColoredBox(
                                    color: Color(0xFF1E1E1E),
                                    child: Icon(
                                      Icons.broken_image,
                                      color: Colors.white54,
                                    ),
                                  ),
                                ),
                          ),
                        ),
                      ),
                      title: Text(
                        perf.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${perf.venue}\n${perf.startDate} ~ ${perf.endDate}',
                      ),
                      trailing: const ExcludeSemantics(
                        child: Icon(Icons.chevron_right),
                      ),
                      onTap: () => context.pushNamed(
                        'home_detail',
                        pathParameters: {'id': perf.id},
                      ),
                    );
                  }, childCount: listItems.length),
                ),
                SliverToBoxAdapter(
                  child: KopisDisclaimer(
                    lastUpdatedDate: _formatLatestUpdate(performances),
                  ),
                ),
              ],
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => RefreshIndicator(
          onRefresh: () => ref.read(homeViewModelProvider.notifier).refresh(),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const ExcludeSemantics(
                          child: Icon(
                            Icons.wifi_off,
                            size: 64,
                            color: Colors.white54,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Semantics(
                          container: true,
                          liveRegion: true,
                          child: const Text(
                            '공연 정보를 불러오지 못했습니다.\n네트워크 상태를 확인한 뒤 다시 시도해 주세요.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () => ref
                              .read(homeViewModelProvider.notifier)
                              .refresh(),
                          child: const Text('재시도'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _formatLatestUpdate(List<Performance> performances) {
    DateTime? latest;
    for (final perf in performances) {
      final parsed = DateTime.tryParse(perf.updatedAt ?? '');
      if (parsed == null) continue;
      final utc = parsed.toUtc();
      if (latest == null || utc.isAfter(latest)) {
        latest = utc;
      }
    }
    if (latest == null) return null;
    return formatDateDot(kstNow(latest));
  }
}
