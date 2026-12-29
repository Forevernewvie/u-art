import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../view_models/search_view_model.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _searchController = TextEditingController();
  final _focusNode = FocusNode();
  Timer? _debounceTimer;
  String _selectedGenre = '전체';
  String _selectedDistrict = '전체';

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _triggerSearch() {
    _debounceTimer?.cancel();
    ref
        .read(searchViewModelProvider.notifier)
        .search(
          _searchController.text,
          _selectedGenre,
          district: _selectedDistrict,
        );
  }

  void _scheduleSearch() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _triggerSearch();
    });
  }

  Future<void> _handleRefresh() async {
    final err = await ref.read(searchViewModelProvider.notifier).refresh();
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(searchViewModelProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('공연 검색')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchController,
              builder: (context, value, _) {
                return TextField(
                  controller: _searchController,
                  focusNode: _focusNode,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: '공연 검색',
                    hintText: '공연 제목 또는 공연장 검색 (예: 중구, 문예회관)',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: value.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear),
                            tooltip: '검색어 지우기',
                            onPressed: () {
                              _debounceTimer?.cancel();
                              _searchController.clear();
                              _focusNode.requestFocus();
                              _triggerSearch();
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: Colors.white12,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (_) => _scheduleSearch(),
                  onSubmitted: (_) => _triggerSearch(),
                );
              },
            ),
          ),
          Semantics(
            label: '장르 필터',
            child: FocusTraversalGroup(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: kSearchGenres.map((genre) {
                    final isSelected = _selectedGenre == genre;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: ChoiceChip(
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        label: Text(genre),
                        selected: isSelected,
                        onSelected: (selected) {
                          if (selected) {
                            setState(() => _selectedGenre = genre);
                            _triggerSearch();
                          }
                        },
                        selectedColor: Colors.white,
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.black : Colors.white,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: '지역 필터',
            child: FocusTraversalGroup(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: kSearchDistricts.map((district) {
                    final isSelected = _selectedDistrict == district;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: ChoiceChip(
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        label: Text(
                          district == '전체' ? '지역 전체' : district,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: isSelected,
                        onSelected: (selected) {
                          if (selected) {
                            setState(() => _selectedDistrict = district);
                            _triggerSearch();
                          }
                        },
                        selectedColor: const Color(0xFF64FFDA),
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.black : Colors.white70,
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: state.when(
              data: (performances) {
                if (performances.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: _handleRefresh,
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
                                    Icons.search_off,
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
                                        '해당 조건에 맞는 공연이 없습니다.',
                                        style: TextStyle(color: Colors.white70),
                                      ),
                                      Text(
                                        '다른 장르나 지역, 검색어로 찾아보시겠어요?',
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
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                      child: Semantics(
                        container: true,
                        liveRegion: true,
                        child: Text(
                          '검색 결과 ${performances.length}건',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _handleRefresh,
                        child: ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: performances.length,
                          itemBuilder: (context, index) {
                            final perf = performances[index];
                            final metaLine = perf.genre.isNotEmpty
                                ? '${perf.genre} • ${perf.venue}'
                                : perf.venue;
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 8,
                              ),
                              leading: ExcludeSemantics(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: CachedNetworkImage(
                                    imageUrl: perf.posterUrl,
                                    width: 60,
                                    height: 80,
                                    fit: BoxFit.cover,
                                    placeholder: (context, url) =>
                                        const SizedBox(
                                          width: 60,
                                          height: 80,
                                          child: ColoredBox(
                                            color: Color(0xFF1E1E1E),
                                          ),
                                        ),
                                    errorWidget: (context, url, error) =>
                                        const SizedBox(
                                          width: 60,
                                          height: 80,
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
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 4),
                                  Text(
                                    metaLine,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.amber,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    '${perf.startDate} ~ ${perf.endDate}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.white60,
                                    ),
                                  ),
                                ],
                              ),
                              trailing: const ExcludeSemantics(
                                child: Icon(
                                  Icons.chevron_right,
                                  color: Colors.white54,
                                ),
                              ),
                              onTap: () => context.pushNamed(
                                'search_detail',
                                pathParameters: {'id': perf.id},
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
                onRefresh: _handleRefresh,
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
                                '네트워크 오류가 발생했습니다.',
                                style: TextStyle(color: Colors.white70),
                              ),
                            ),
                            TextButton(
                              onPressed: () => ref
                                  .read(searchViewModelProvider.notifier)
                                  .refresh(),
                              child: const Text('재시도'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
