import 'package:flutter/material.dart';

class KopisDisclaimer extends StatelessWidget {
  final String? lastUpdatedDate;

  const KopisDisclaimer({super.key, this.lastUpdatedDate});

  @override
  Widget build(BuildContext context) {
    final updateLine = (lastUpdatedDate != null && lastUpdatedDate!.isNotEmpty)
        ? '· 최종 동기화 : $lastUpdatedDate\n'
        : '';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 40.0),
      child: Column(
        children: [
          const Text(
            '※ KOPIS(공연예술통합전산망) 제공 데이터 안내',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.white60,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            '$updateLine'
            '· 제공기관 : KOPIS 공연예술통합전산망 및 울산 관내 공연장\n'
            '· 실제 예매 현황·가격·일정은 각 공연장 및 공식 예매처에서 최종 확인해 주세요.',
            style: const TextStyle(
              fontSize: 12,
              color: Colors.white60,
              height: 1.4,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
