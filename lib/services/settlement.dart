// ─────────────────────────────────────────────
// lib/services/settlement.dart : 1인당 금액을 계산하는 곳
//
// [Settlement.split(items, people, roundUnit, paymentTotal)] 계산 순서
//   1. 품목마다 금액을 먹은 사람 수로 나눠서 각자에게 더한다.
//      ('모두'이거나 아무도 지정 안 됐으면 전체 인원으로 나눔)
//   2. 결제금액이 상품 합계와 다르면(할인 등) 결제금액 ÷ 상품 합계 비율을 곱한다.
//      → 많이 먹은 사람이 할인도 많이 받는다.
//   3. 1원 단위로 올림한다. (1e-6을 빼고 올림 → 소수점 오차로 1원 더 붙는 것 방지)
//
// [SettlementResult] 계산 결과
//   perPerson  : 사람별 금액 (Map<String, int>)
//   roundedSum : 올림한 뒤 합계
//   diff       : 올림 때문에 결제금액보다 많아진 금액 → 결과 화면에 안내
//
// 예) 피자 30,000원(모두 3명) + 콜라 3,000원(2명), 결제금액 31,000원
//     → 나 9,394원 / 민수 10,804원 / 지영 10,804원 (합 31,002원, 2원 차이)
// ─────────────────────────────────────────────

import '../models/settle_item.dart';

/// 정산 계산 결과
class SettlementResult {
  final Map<String, int> perPerson; // 사람별 최종 금액 (올림 적용)
  final int itemsTotal; // 상품 금액 합계
  final int baseTotal; // 실제로 나눈 기준 금액 (결제금액 또는 상품 합계)
  final int roundedSum; // 올림 적용 후 전체 합

  SettlementResult({
    required this.perPerson,
    required this.itemsTotal,
    required this.baseTotal,
    required this.roundedSum,
  });

  /// 올림 때문에 기준 금액보다 더 걷히는 금액
  int get diff => roundedSum - baseTotal;
}

class Settlement {
  /// 품목별로 지정된 사람들에게 금액을 나눠서 사람별 합계를 구함
  ///
  /// paymentTotal: 결제금액. 주어지면 상품 합계와 달라도
  ///   각자 몫을 비율대로 맞춰서 전체 합이 결제금액과 같아지게 함
  /// roundUnit: 1(그대로), 10(10원 올림), 100(100원 올림)
  static SettlementResult split({
    required List<SettleItem> items,
    required List<String> people,
    required int roundUnit,
    int? paymentTotal,
  }) {
    final raw = {for (final p in people) p: 0.0};
    var itemsTotal = 0;

    for (final it in items) {
      if (it.total <= 0) continue;
      itemsTotal += it.total;

      final targets = (it.assignedAll || it.assigned.isEmpty)
          ? people
          : it.assigned.where(people.contains).toList();
      if (targets.isEmpty) continue;

      final share = it.total / targets.length;
      for (final t in targets) {
        raw[t] = raw[t]! + share;
      }
    }

    // 결제금액 기준으로 비율 맞추기
    var baseTotal = itemsTotal;
    if (paymentTotal != null && paymentTotal > 0 && itemsTotal > 0) {
      baseTotal = paymentTotal;
      if (paymentTotal != itemsTotal) {
        final ratio = paymentTotal / itemsTotal;
        raw.updateAll((k, v) => v * ratio);
      }
    }

    final unit = roundUnit < 1 ? 1 : roundUnit;
    // 부동소수점 오차로 1원 더 올라가는 것을 막기 위해 아주 작은 값을 빼고 올림
    final perPerson = raw.map((k, v) {
      final c = ((v - 1e-6) / unit).ceil();
      return MapEntry(k, (c < 0 ? 0 : c) * unit);
    });
    final roundedSum = perPerson.values.fold(0, (a, b) => a + b);

    return SettlementResult(
      perPerson: perPerson,
      itemsTotal: itemsTotal,
      baseTotal: baseTotal,
      roundedSum: roundedSum,
    );
  }
}
