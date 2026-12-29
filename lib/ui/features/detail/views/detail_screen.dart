import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:add_2_calendar/add_2_calendar.dart';
import 'package:share_plus/share_plus.dart';
import 'package:u_art/data/models/performance.dart';
import '../view_models/detail_view_model.dart';
import '../../bookmark/view_models/bookmark_view_model.dart';

class DetailScreen extends ConsumerWidget {
  final String id;
  const DetailScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(detailViewModelProvider(id));
    final bookmarks = ref.watch(bookmarkProvider);
    final isBookmarked = bookmarks.contains(id);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: const BackButton(color: Colors.white),
        actions: [
          if (state.value case final PerformanceDetail detail)
            IconButton(
              icon: const Icon(Icons.share, color: Colors.white),
              tooltip: '공유하기',
              onPressed: () => _sharePerformance(context, detail),
            ),
          IconButton(
            icon: Icon(
              isBookmarked ? Icons.favorite : Icons.favorite_border,
              color: isBookmarked ? Colors.red : Colors.white,
            ),
            onPressed: () {
              ref.read(bookmarkProvider.notifier).toggleBookmark(id);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    isBookmarked ? '찜 목록에서 삭제되었습니다.' : '찜 목록에 추가되었습니다.',
                  ),
                  duration: const Duration(seconds: 1),
                ),
              );
            },
          ),
        ],
      ),
      body: state.when(
        data: (detail) {
          final bool hasBooking = detail.bookingLinks.isNotEmpty;

          return Stack(
            children: [
              SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 150),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Hero(
                      tag: 'poster_$id',
                      child: Stack(
                        children: [
                          CachedNetworkImage(
                            imageUrl: detail.posterUrl,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            errorWidget: (context, url, error) =>
                                const Icon(Icons.error),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  detail.genre,
                                  style: const TextStyle(
                                    color: Colors.amber,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white12,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  detail.state,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            detail.title,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 20),
                          _buildInfoRow(
                            Icons.calendar_today,
                            '공연기간',
                            '${detail.startDate} ~ ${detail.endDate}',
                          ),
                          _buildInfoRow(
                            Icons.schedule,
                            '공연시간',
                            detail.timeGuidance.trim().isNotEmpty
                                ? detail.timeGuidance
                                : '공연장 문의',
                          ),
                          _buildInfoRow(
                            Icons.timer_outlined,
                            '관람시간',
                            detail.runtime.trim().isNotEmpty
                                ? detail.runtime
                                : '공연장 문의',
                          ),
                          _buildInfoRow(
                            Icons.location_on,
                            '공연장소',
                            detail.venue,
                          ),
                          _buildInfoRow(
                            Icons.person,
                            '관람연령',
                            detail.ageLimit.trim().isNotEmpty
                                ? detail.ageLimit
                                : '전체 관람가',
                          ),
                          _buildInfoRow(
                            Icons.confirmation_number_outlined,
                            '티켓가격',
                            detail.price,
                          ),
                          _buildInfoRow(
                            Icons.groups,
                            '출연진',
                            detail.cast.trim().isNotEmpty
                                ? detail.cast
                                : '공연장/기획사 문의',
                          ),

                          const SizedBox(height: 24),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                _addToCalendar(
                                  context,
                                  detail.title,
                                  detail.venue,
                                  detail.startDate,
                                  detail.endDate,
                                );
                              },
                              icon: const Icon(
                                Icons.calendar_month,
                                color: Colors.white,
                              ),
                              label: const Text(
                                '내 캘린더에 일정 추가',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.white38),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),

                          if (detail.detailImages.isNotEmpty) ...[
                            const SizedBox(height: 32),
                            const Text(
                              '공연 상세 안내',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 16),
                            ...detail.detailImages.map(
                              (url) => Padding(
                                padding: const EdgeInsets.only(bottom: 8.0),
                                child: CachedNetworkImage(
                                  imageUrl: url,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  errorWidget: (context, url, error) =>
                                      const SizedBox.shrink(),
                                ),
                              ),
                            ),
                          ] else if (detail.venue.contains('중구') ||
                              detail.venue.contains('함월홀') ||
                              detail.venue.contains('달빛마루')) ...[
                            const SizedBox(height: 32),
                            const Text(
                              '공연 상세 안내',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E1E1E),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.white12),
                              ),
                              child: const Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.info_outline,
                                    color: Color(0xFF64FFDA),
                                    size: 20,
                                  ),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '중구문화의전당 공식 공연입니다.\n상세 프로그램 및 출연진 정보는 하단 공식 사이트 버튼을 통해 확인해 주세요.',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 14,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.95),
                        Colors.black.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                  child: ElevatedButton.icon(
                    onPressed: hasBooking
                        ? () => _handleBooking(context, detail.bookingLinks)
                        : () => _showNoBookingDialog(context, detail),
                    icon: Icon(
                      hasBooking
                          ? (detail.bookingLinks.any(
                                  (l) =>
                                      l.name.contains('안내') ||
                                      l.name.contains('공식'),
                                )
                                ? Icons.open_in_new
                                : Icons.confirmation_number)
                          : Icons.info_outline,
                      size: 22,
                    ),
                    label: Text(
                      hasBooking
                          ? (detail.bookingLinks.length > 1
                                ? '예매처 바로가기 (${detail.bookingLinks.length}곳)'
                                : (detail.bookingLinks.first.name.contains(
                                            '안내',
                                          ) ||
                                          detail.bookingLinks.first.name
                                              .contains('홈페이지')
                                      ? '공연장 안내 바로가기'
                                      : '지금 예매하기'))
                          : '현장 발권 / 공연장 문의 요망',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: hasBooking
                          ? Colors.white
                          : const Color(0xFF2C2C2E),
                      foregroundColor: hasBooking ? Colors.black : Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      elevation: 6,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(child: Text('오류 발생\n$error')),
      ),
    );
  }

  void _handleBooking(BuildContext context, List<BookingLink> links) {
    if (links.length == 1) {
      _launchUrl(links.first.url);
    } else {
      showModalBottomSheet(
        context: context,
        backgroundColor: const Color(0xFF1E1E1E),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      '예매처를 선택해주세요',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...links.map(
                    (link) => ListTile(
                      leading: const Icon(
                        Icons.open_in_new,
                        color: Colors.amber,
                      ),
                      title: Text(
                        link.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        link.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 11,
                        ),
                      ),
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: Colors.white54,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _launchUrl(link.url);
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }
  }

  void _showNoBookingDialog(BuildContext context, PerformanceDetail detail) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.info_outline, color: Color(0xFF64FFDA)),
            SizedBox(width: 8),
            Text(
              '예매 안내',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Text(
          '온라인 예매처가 별도로 등록되지 않은 공연입니다.\n\n공연장(${detail.venue}) 현장 발권 또는 유선 문의를 통해 관람 가능 여부를 확인해주시기 바랍니다.',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 14,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('확인', style: TextStyle(color: Color(0xFF64FFDA))),
          ),
        ],
      ),
    );
  }

  Future<void> _sharePerformance(
    BuildContext context,
    PerformanceDetail detail,
  ) async {
    final buffer = StringBuffer()
      ..writeln('[U-Art] ${detail.title}')
      ..writeln('기간: ${detail.startDate} ~ ${detail.endDate}')
      ..writeln('장소: ${detail.venue}')
      ..writeln('가격: ${detail.price}');
    if (detail.bookingLinks.isNotEmpty) {
      buffer.writeln('예매: ${detail.bookingLinks.first.url}');
    }
    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null
        ? (box.localToGlobal(Offset.zero) & box.size)
        : null;
    await SharePlus.instance.share(
      ShareParams(
        text: buffer.toString().trim(),
        subject: detail.title,
        sharePositionOrigin: origin,
      ),
    );
  }

  Future<void> _launchUrl(String urlString) async {
    final uri = Uri.tryParse(urlString);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return;
    }
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Widget _buildInfoRow(IconData icon, String label, String value) {
    if (value.isEmpty || value.trim() == '정보 없음') {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Colors.white54),
          const SizedBox(width: 12),
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 14),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w500,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _addToCalendar(
    BuildContext context,
    String title,
    String venue,
    String start,
    String end,
  ) {
    try {
      final normalizedStart = start.trim().replaceAll('.', '-');
      final normalizedEnd = end.trim().replaceAll('.', '-');
      final startDate = DateTime.parse(normalizedStart);
      final endDate = DateTime.parse(normalizedEnd);

      final event = Event(
        title: title,
        description: 'U-Art에서 추가된 공연입니다.',
        location: venue,
        startDate: startDate,
        endDate: endDate.add(const Duration(days: 1)),
        allDay: true,
      );

      Add2Calendar.addEvent2Cal(event).then((success) {
        if (!success && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('캘린더 접근 권한이 필요합니다. 설정에서 권한을 허용해주세요.')),
          );
        }
      });
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정 형식이 올바르지 않아 추가할 수 없습니다.')),
      );
    }
  }
}
