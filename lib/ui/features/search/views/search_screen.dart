import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:rxdart/rxdart.dart';
import '../view_models/search_view_model.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _searchController = TextEditingController();
  final _searchSubject = PublishSubject<String>();
  StreamSubscription<String>? _searchSubscription;
  String _selectedGenre = '전체';
  String _selectedDistrict = '전체';

  @override
  void initState() {
    super.initState();
    _searchSubscription = _searchSubject
        .debounceTime(const Duration(milliseconds: 300))
        .listen((query) {
          if (!mounted) return;
          ref
              .read(searchViewModelProvider.notifier)
              .search(query, _selectedGenre, district: _selectedDistrict);
        });
  }

  @override
  void dispose() {
    _searchSubscription?.cancel();
    _searchController.dispose();
    _searchSubject.close();
    super.dispose();
  }

  void _triggerSearch() {
    ref
        .read(searchViewModelProvider.notifier)
        .search(
          _searchController.text,
          _selectedGenre,
          district: _selectedDistrict,
        );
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
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: '공연 제목 또는 공연장 검색 (예: 중구, 문예회관)',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        tooltip: '검색어 지우기',
                        onPressed: () {
                          setState(() => _searchController.clear());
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
              onChanged: (val) {
                setState(() {});
                _searchSubject.add(val);
              },
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: kSearchGenres.map((genre) {
                final isSelected = _selectedGenre == genre;
                return Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: ChoiceChip(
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
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: kSearchDistricts.map((district) {
                final isSelected = _selectedDistrict == district;
                return Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: ChoiceChip(
                    visualDensity: VisualDensity.compact,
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
          const SizedBox(height: 8),
          Expanded(
            child: state.when(
              data: (performances) {
                if (performances.isEmpty) {
                  return const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.search_off, size: 64, color: Colors.white24),
                        SizedBox(height: 16),
                        Text(
                          '해당 조건에 맞는 공연이 없습니다.',
                          style: TextStyle(color: Colors.white54),
                        ),
                        Text(
                          '다른 장르나 지역, 검색어로 찾아보시겠어요?',
                          style: TextStyle(color: Colors.white54),
                        ),
                      ],
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () =>
                      ref.read(searchViewModelProvider.notifier).refresh(),
                  child: ListView.builder(
                    itemCount: performances.length,
                    itemBuilder: (context, index) {
                      final perf = performances[index];
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 8,
                        ),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: CachedNetworkImage(
                            imageUrl: perf.posterUrl,
                            width: 60,
                            height: 80,
                            fit: BoxFit.cover,
                            errorWidget: (context, url, error) =>
                                const Icon(Icons.error),
                          ),
                        ),
                        title: Text(
                          perf.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            Text(
                              '${perf.genre} • ${perf.venue}',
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
                                color: Colors.white54,
                              ),
                            ),
                          ],
                        ),
                        trailing: const Icon(
                          Icons.chevron_right,
                          color: Colors.white54,
                        ),
                        onTap: () => context.pushNamed(
                          'search_detail',
                          pathParameters: {'id': perf.id},
                        ),
                      );
                    },
                  ),
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, stack) => Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.wifi_off, size: 64, color: Colors.white24),
                    const SizedBox(height: 16),
                    const Text(
                      '네트워크 오류가 발생했습니다.',
                      style: TextStyle(color: Colors.white54),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(searchViewModelProvider.notifier).refresh(),
                      child: const Text('재시도'),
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
