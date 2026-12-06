// ─────────────────────────────────────────────
// lib/services/menu_search.dart : 메뉴 검색을 AI에게 물어보는 곳
//
// [MenuSearch.search(query)] (40초 제한)
//   "스타벅스 아아 2개" 같은 문장을 Gemini에게 보내서
//   가게 이름, 메뉴 이름, 수량, 가격, 사이즈 목록(sizes), 온도 목록(temps)을 받는다.
//   - "아아" → 카페 아메리카노 + ICE 처럼 줄임말도 풀어서 받는다.
//   - 가게 이름을 말하지 않았으면 store는 null (AI가 추측하지 않게 함)
//   - 가격은 AI가 알고 있는 값이라 실제와 다를 수 있다 (화면에 'AI 예상 가격' 안내)
//
// [클래스]
//   MenuCandidate    : 메뉴 후보 하나 (이름, 수량, 기본 가격, 사이즈·온도 선택지)
//   MenuOption       : 사이즈나 온도 선택지 하나 (이름, 가격)
//   MenuSearchResult : 검색 결과 전체 (가게 이름 + 메뉴 목록)
// ─────────────────────────────────────────────

import 'dart:convert';

import 'package:firebase_ai/firebase_ai.dart';

import 'gemini_receipt.dart';

/// 선택지 하나 (사이즈: 이름+가격 / 온도: 이름+추가요금)
class MenuOption {
  final String name; // 예: "Tall", "ICE"
  final int price; // 사이즈면 그 사이즈 가격, 온도면 추가요금
  const MenuOption(this.name, this.price);
}

/// 메뉴 검색으로 찾은 메뉴 하나 (사이즈·온도 선택지 포함)
class MenuCandidate {
  final String name; // 온도·사이즈를 뺀 메뉴 이름 (예: "카페 아메리카노")
  final int qty;
  final int basePrice; // 사이즈가 없을 때 가격 (모르면 0)
  final List<MenuOption> sizes; // 비어 있으면 사이즈 선택 없음
  final List<MenuOption> temps; // 비어 있으면 온도 선택 없음
  final String? size; // 사용자가 말한 사이즈 (없으면 null → 선택 필요)
  final String? temp; // 사용자가 말한 온도 "HOT"/"ICE" (없으면 null → 선택 필요)

  const MenuCandidate({
    required this.name,
    required this.qty,
    required this.basePrice,
    required this.sizes,
    required this.temps,
    this.size,
    this.temp,
  });
}

class MenuSearchResult {
  final String? store;
  final List<MenuCandidate> items;
  const MenuSearchResult({this.store, required this.items});
}

/// "스타벅스 아메리카노 2개" 같은 말을 Gemini로 가게 이름 + 메뉴(사이즈·온도 선택지 포함)로 바꿈
///
/// 가격은 Gemini가 알고 있는 일반적인 가격(예상값)이라 실제와 다를 수 있음
class MenuSearch {
  static String _prompt(String query) => '''
너는 한국 식당·카페 메뉴와 가격을 잘 아는 도우미야.
사용자가 먹은 것을 말로 설명하면, 가게 이름과 메뉴를 정리해서 아래 JSON 형식으로만 답해. 설명이나 다른 글은 절대 쓰지 마.

{
  "store": "가게 또는 프랜차이즈 이름 (말하지 않았으면 null)",
  "items": [
    {
      "name": "메뉴 이름 (온도와 사이즈는 빼고)",
      "qty": 수량(정수),
      "price": 기본 가격(정수, 원. 사이즈가 있으면 가장 작은 사이즈 가격),
      "sizes": [ { "name": "사이즈 이름", "price": 그 사이즈 가격(정수) } ],
      "temps": [ { "name": "HOT 또는 ICE", "extra": 추가요금(정수, 없으면 0) } ],
      "size": "사용자가 말한 사이즈 이름 (말하지 않았으면 null)",
      "temp": "사용자가 말한 온도 HOT 또는 ICE (말하지 않았으면 null)"
    }
  ]
}

규칙:
- 프랜차이즈라면 공식 메뉴 이름으로 써. 예: "아아" → name은 "카페 아메리카노", temp는 "ICE"
- name에는 "아이스", "핫", 사이즈를 넣지 마. 그건 temp와 size로 따로 써.
- 그 가게에서 사이즈를 고를 수 있는 메뉴면 sizes에 그 가게의 사이즈를 작은 것부터 모두 넣고, 사이즈별 가격을 써.
  예: 스타벅스 음료는 Tall, Grande, Venti. 사이즈 선택이 없는 메뉴(케이크, 빵 등)는 sizes를 []로 써.
- 따뜻한 것과 차가운 것을 고를 수 있는 메뉴면 temps에 HOT과 ICE를 둘 다 넣어. 아이스가 더 비싸면 ICE의 extra에 차액을 써.
  한 가지로만 나오는 메뉴(프라푸치노, 에이드, 음식 등)는 temps를 []로 써.
- 사용자가 사이즈나 온도를 말했으면 size, temp에 위 목록에 있는 이름 그대로 써. 말하지 않았으면 null로 써.
- 가격은 한국 매장 기준 가장 일반적인 정가로 써. 모르면 null로 써.
- 수량을 말하지 않았으면 qty는 1이야. "두 잔", "2개", "하나씩" 같은 표현을 숫자로 바꿔.
- 메뉴가 아닌 말은 무시해.
- 사용자가 가게 이름을 말하지 않았으면 store는 반드시 null로 써. 메뉴만 보고 가게를 추측하지 마.

사용자 입력: "$query"
''';

  static Future<MenuSearchResult> search(String query) async {
    final text = await GeminiReceiptReader.askJson([TextPart(_prompt(query))]);
    return _parse(text);
  }

  // ───────────── JSON → 결과 ─────────────

  static MenuSearchResult _parse(String text) {
    var cleaned = text.trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start != -1 && end > start) cleaned = cleaned.substring(start, end + 1);
    final data = jsonDecode(cleaned) as Map<String, dynamic>;

    final items = <MenuCandidate>[];
    final rawItems = data['items'];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is! Map) continue;
        final name = _str(raw['name']);
        if (name == null) continue;

        final sizes = <MenuOption>[];
        if (raw['sizes'] is List) {
          for (final s in raw['sizes'] as List) {
            if (s is! Map) continue;
            final n = _str(s['name']);
            if (n != null) sizes.add(MenuOption(n, _int(s['price']) ?? 0));
          }
        }

        final temps = <MenuOption>[];
        if (raw['temps'] is List) {
          for (final t in raw['temps'] as List) {
            if (t is! Map) continue;
            final n = _str(t['name'])?.toUpperCase();
            if (n == 'HOT' || n == 'ICE') {
              temps.add(MenuOption(n!, _int(t['extra']) ?? 0));
            }
          }
        }

        // 말한 사이즈·온도가 목록에 있을 때만 선택된 것으로 봄
        final size = _str(raw['size']);
        final temp = _str(raw['temp'])?.toUpperCase();

        var qty = _int(raw['qty']) ?? 1;
        if (qty < 1) qty = 1;

        items.add(MenuCandidate(
          name: name,
          qty: qty,
          basePrice: _int(raw['price']) ??
              (sizes.isNotEmpty ? sizes.first.price : 0),
          sizes: sizes,
          temps: temps,
          size: sizes.any((s) => s.name == size) ? size : null,
          temp: temps.any((t) => t.name == temp) ? temp : null,
        ));
      }
    }
    return MenuSearchResult(store: _str(data['store']), items: items);
  }

  static String? _str(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty || s == 'null' ? null : s;
  }

  static int? _int(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is double) return v.round();
    return int.tryParse(v.toString().replaceAll(RegExp(r'[^0-9]'), ''));
  }
}