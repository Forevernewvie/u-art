import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:add_2_calendar/add_2_calendar.dart';
import 'package:share_plus/share_plus.dart';
import 'package:u_art/data/models/performance.dart';
import 'package:u_art/data/services/notification_service.dart';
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

    final overlayButtonStyle = IconButton.styleFrom(
      backgroundColor: Colors.black.withValues(alpha: 0.6),
      foregroundColor: Colors.white,
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: BackButton(style: overlayButtonStyle),
        actions: [
          if (state.value case final PerformanceDetail detail)
            Builder(
              builder: (buttonCtx) => IconButton(
                style: overlayButtonStyle,
                icon: const Icon(Icons.share, color: Colors.white),
                tooltip: '공유하기',
                onPressed: () => _sharePerformance(buttonCtx, detail),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: IconButton(
              style: overlayButtonStyle,
              isSelected: isBookmarked,
              tooltip: isBookmarked ? '찜 해제' : '찜하기',
              icon: const Icon(Icons.favorite_border),
              selectedIcon: const Icon(Icons.favorite, color: Colors.red),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await ref.read(bookmarkProvider.notifier).toggleBookmark(id);
                if (!context.mounted) return;
                final nowBookmarked = ref.read(bookmarkProvider).contains(id);
                final permissionDenied = ref
                    .read(notificationServiceProvider)
                    .lastPermissionDenied;
                final message = nowBookmarked
                    ? (permissionDenied
                          ? '찜 목록에 추가되었습니다. D-1 알림을 받으려면 기기 설정에서 알림 권한을 허용해 주세요.'
                          : '찜 목록에 추가되었습니다.')
                    : '찜 목록에서 삭제되었습니다.';
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(message),
                    duration: Duration(
                      seconds: (nowBookmarked && permissionDenied) ? 4 : 3,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      body: state.when(
        data: (detail) {
          final bool hasBooking = detail.bookingLinks.isNotEmpty;

          return Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Hero(
                        tag: 'poster_$id',
                        child: Semantics(
                          image: true,
                          label: '${detail.title} 공연 포스터',
                          child: CachedNetworkImage(
                            imageUrl: detail.posterUrl,
                            width: double.infinity,
                            fit: BoxFit.cover,
                            placeholder: (context, url) => const SizedBox(
                              height: 280,
                              width: double.infinity,
                              child: ColoredBox(color: Color(0xFF1E1E1E)),
                            ),
                            errorWidget: (context, url, error) =>
                                const SizedBox(
                                  height: 240,
                                  width: double.infinity,
                                  child: ColoredBox(
                                    color: Color(0xFF1E1E1E),
                                    child: Center(
                                      child: Text('포스터 이미지를 불러올 수 없습니다.'),
                                    ),
                                  ),
                                ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(20.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                if (detail.genre.isNotEmpty)
                                  Semantics(
                                    label: '장르: ${detail.genre}',
                                    excludeSemantics: true,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.withValues(
                                          alpha: 0.2,
                                        ),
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
                                  ),
                                Semantics(
                                  label: '공연 상태: ${detail.state}',
                                  excludeSemantics: true,
                                  child: Container(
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
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Semantics(
                              header: true,
                              child: Text(
                                detail.title,
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            _buildInfoRow(
                              context,
                              Icons.calendar_today,
                              '공연기간',
                              '${detail.startDate} ~ ${detail.endDate}',
                            ),
                            _buildInfoRow(
                              context,
                              Icons.schedule,
                              '공연시간',
                              detail.timeGuidance.trim().isNotEmpty
                                  ? detail.timeGuidance
                                  : '공연장 문의',
                            ),
                            _buildInfoRow(
                              context,
                              Icons.timer_outlined,
                              '관람시간',
                              detail.runtime.trim().isNotEmpty
                                  ? detail.runtime
                                  : '공연장 문의',
                            ),
                            _buildInfoRow(
                              context,
                              Icons.location_on,
                              '공연장소',
                              detail.venue,
                            ),
                            _buildInfoRow(
                              context,
                              Icons.person,
                              '관람연령',
                              detail.ageLimit.trim().isNotEmpty
                                  ? detail.ageLimit
                                  : '공연장 문의',
                            ),
                            _buildInfoRow(
                              context,
                              Icons.confirmation_number_outlined,
                              '티켓가격',
                              detail.price,
                            ),
                            _buildInfoRow(
                              context,
                              Icons.groups,
                              '출연진',
                              detail.cast,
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
                                icon: const ExcludeSemantics(
                                  child: Icon(
                                    Icons.calendar_month,
                                    color: Colors.white,
                                  ),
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
                              Semantics(
                                header: true,
                                child: const Text(
                                  '공연 상세 안내',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 16),
                              ...detail.detailImages.asMap().entries.map(
                                (entry) => Padding(
                                  padding: const EdgeInsets.only(bottom: 8.0),
                                  child: Semantics(
                                    image: true,
                                    label:
                                        '${detail.title} 상세 안내 이미지 ${entry.key + 1}/${detail.detailImages.length}',
                                    child: CachedNetworkImage(
                                      imageUrl: entry.value,
                                      width: double.infinity,
                                      fit: BoxFit.cover,
                                      placeholder: (context, url) =>
                                          const SizedBox(
                                            height: 120,
                                            child: ColoredBox(
                                              color: Color(0xFF1E1E1E),
                                            ),
                                          ),
                                      errorWidget: (context, url, error) =>
                                          const SizedBox.shrink(),
                                    ),
                                  ),
                                ),
                              ),
                            ] else if (detail.venue.contains('중구문화의전당') ||
                                detail.venue.contains('함월홀') ||
                                detail.venue.contains('달빛마루')) ...[
                              const SizedBox(height: 32),
                              Semantics(
                                header: true,
                                child: const Text(
                                  '공연 상세 안내',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                  ),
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
                                    ExcludeSemantics(
                                      child: Icon(
                                        Icons.info_outline,
                                        color: Color(0xFF64FFDA),
                                        size: 20,
                                      ),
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
              ),
              Container(
                width: double.infinity,
                color: Colors.black,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                    child: ElevatedButton.icon(
                      onPressed: hasBooking
                          ? () => _handleBooking(context, detail.bookingLinks)
                          : () => _showNoBookingDialog(context, detail),
                      icon: ExcludeSemantics(
                        child: Icon(
                          hasBooking
                              ? (detail.bookingLinks.length == 1 &&
                                        (detail.bookingLinks.first.name
                                                .contains('안내') ||
                                            detail.bookingLinks.first.name
                                                .contains('홈페이지'))
                                    ? Icons.open_in_new
                                    : Icons.confirmation_number)
                              : Icons.info_outline,
                          size: 22,
                        ),
                      ),
                      label: Text(
                        hasBooking
                            ? (detail.bookingLinks.length > 1
                                  ? '예매처 바로가기 (${detail.bookingLinks.length}곳)'
                                  : (() {
                                      final linkName =
                                          detail.bookingLinks.first.name;
                                      if (linkName.contains('불가') ||
                                          linkName.contains('마감') ||
                                          linkName.contains('종료')) {
                                        return '예매 마감 / 안내 확인';
                                      }
                                      if (linkName.contains('안내') ||
                                          linkName.contains('홈페이지')) {
                                        return '공연장 안내 바로가기';
                                      }
                                      return '지금 예매하기';
                                    })())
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
                        foregroundColor: hasBooking
                            ? Colors.black
                            : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        elevation: 6,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const ExcludeSemantics(
                  child: Icon(Icons.wifi_off, size: 64, color: Colors.white54),
                ),
                const SizedBox(height: 16),
                Semantics(
                  container: true,
                  liveRegion: true,
                  child: const Text(
                    '공연 상세 정보를 불러오지 못했습니다.',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => ref.invalidate(detailViewModelProvider(id)),
                  child: const Text('재시도'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _handleBooking(BuildContext context, List<BookingLink> links) {
    if (links.length == 1) {
      _launchUrl(context, links.first.url);
    } else {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF1E1E1E),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) {
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  vertical: 20,
                  horizontal: 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Semantics(
                        header: true,
                        child: const Text(
                          '예매처를 선택해주세요',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ...links.map((link) {
                      final host = Uri.tryParse(link.url)?.host ?? '외부 예매처 링크';
                      return ListTile(
                        leading: const ExcludeSemantics(
                          child: Icon(Icons.open_in_new, color: Colors.amber),
                        ),
                        title: Text(
                          link.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Semantics(
                          label: host,
                          excludeSemantics: true,
                          child: Text(
                            host,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        trailing: const ExcludeSemantics(
                          child: Icon(
                            Icons.chevron_right,
                            color: Colors.white54,
                          ),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _launchUrl(context, link.url);
                        },
                      );
                    }),
                  ],
                ),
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
        scrollable: true,
        title: const Row(
          children: [
            ExcludeSemantics(
              child: Icon(Icons.info_outline, color: Color(0xFF64FFDA)),
            ),
            SizedBox(width: 8),
            Flexible(
              child: Text(
                '예매 안내',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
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
    BuildContext buttonContext,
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
    final renderObject = buttonContext.findRenderObject();
    final origin = renderObject is RenderBox
        ? (renderObject.localToGlobal(Offset.zero) & renderObject.size)
        : null;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: buffer.toString().trim(),
          title: detail.title,
          subject: detail.title,
          sharePositionOrigin: origin,
        ),
      );
    } catch (e) {
      if (buttonContext.mounted) {
        ScaffoldMessenger.of(
          buttonContext,
        ).showSnackBar(const SnackBar(content: Text('공유 시트를 열지 못했습니다.')));
      }
    }
  }

  Future<void> _launchUrl(BuildContext context, String urlString) async {
    final uri = Uri.tryParse(urlString);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('올바르지 않은 예매처 주소입니다.')));
      }
      return;
    }
    try {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('예매처 페이지를 열 수 없습니다.')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('예매처 페이지를 여는 중 오류가 발생했습니다.')),
        );
      }
    }
  }

  Widget _buildInfoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    if (value.isEmpty || value.trim() == '정보 없음') {
      return const SizedBox.shrink();
    }
    final isLargeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: MergeSemantics(
        child: isLargeText
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ExcludeSemantics(
                        child: Icon(icon, size: 18, color: Colors.white54),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                  ),
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(icon, size: 20, color: Colors.white54),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 80,
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 14,
                      ),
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
    final startDate = parseStrictDateDot(start);
    final endDate = parseStrictDateDot(end);
    if (startDate == null || endDate == null || endDate.isBefore(startDate)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('일정 형식이 올바르지 않아 추가할 수 없습니다.')),
      );
      return;
    }

    final isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final eventStart = isIos
        ? DateTime(startDate.year, startDate.month, startDate.day)
        : DateTime.utc(startDate.year, startDate.month, startDate.day);
    // iOS EKEvent all-day endDate is inclusive; Android CalendarContract endDate is exclusive
    final eventEnd = isIos
        ? DateTime(endDate.year, endDate.month, endDate.day)
        : DateTime.utc(endDate.year, endDate.month, endDate.day + 1);

    final event = Event(
      title: title,
      description: 'U-Art에서 추가된 공연입니다.',
      location: venue,
      startDate: eventStart,
      endDate: eventEnd,
      allDay: true,
    );

    Add2Calendar.addEvent2Cal(event)
        .then((success) {
          if (!success && context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('캘린더 일정 추가가 취소되었거나 사용할 수 없습니다.')),
            );
          }
        })
        .catchError((_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('캘린더 앱을 여는 중 오류가 발생했습니다.')),
            );
          }
        });
  }
}
