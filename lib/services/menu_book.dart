// ─────────────────────────────────────────────
// lib/services/menu_book.dart : 찍어서 저장한 메뉴판을 관리하는 곳
//
// [저장] shared_preferences의 'menu_book' 키에 JSON으로 저장
//   loadAll()              : 저장된 메뉴판 전부 불러오기
//   upsert(menu, oldStore) : 메뉴판 저장 (같은 가게면 덮어쓰기)
//   delete(store)          : 메뉴판 삭제
//
// [find(text)] 문장 안에 저장된 가게 이름이 있는지 찾기
//   긴 이름부터 비교해서 '행복분식 2호점'과 '행복분식'을 헷갈리지 않게 한다.
//
// [readBoard(imagePaths)] 메뉴판 사진 여러 장 → Gemini가 메뉴·가격 읽기 (90초 제한)
//
// [match(menu, query)] 저장된 메뉴판에서 주문 찾기 (40초 제한)
//   메뉴판을 "1. 제육볶음" 같은 번호 목록으로 AI에게 보내고,
//   AI는 번호와 수량만 답한다. 가격은 저장된 메뉴판 값을 쓴다.
//   (AI가 없는 번호를 말하면 버림 → 없는 메뉴를 지어내도 걸러짐)
// ─────────────────────────────────────────────

import 'dart:convert';
import 'dart:io';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/saved_menu.dart';
import 'gemini_receipt.dart';
import 'menu_search.dart';

/// 저장된 메뉴판 모음 (폰에 저장)
/// - 메뉴판 사진을 Gemini로 읽기
/// - 상호명으로 저장 / 불러오기 / 삭제
/// - 메뉴 검색 문장에서 저장된 상호명 찾기 → 그 메뉴판 가격으로 주문 정리
class MenuBook {
  static const _key = 'menu_book';

  /// 비교용으로 공백 빼고 소문자로 ("행복 분식" == "행복분식")
  static String norm(String s) => s.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  // ───────────── 저장 ─────────────

  static Future<List<SavedMenu>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      final menus = list
          .whereType<Map>()
          .map((m) => SavedMenu.fromJson(Map<String, dynamic>.from(m)))
          .where((m) => m.store.trim().isNotEmpty)
          .toList();
      menus.sort((a, b) => b.updatedAt.compareTo(a.updatedAt)); // 최근 것 먼저
      return menus;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveAll(List<SavedMenu> menus) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _key, jsonEncode(menus.map((m) => m.toJson()).toList()));
  }

  /// 같은 상호명이 있으면 덮어쓰고, 없으면 추가
  /// oldStore: 상호명을 바꿔서 저장할 때 원래 이름 (그 메뉴판을 지움)
  static Future<void> upsert(SavedMenu menu, {String? oldStore}) async {
    final menus = await loadAll();
    menus.removeWhere((m) =>
        norm(m.store) == norm(menu.store) ||
        (oldStore != null && norm(m.store) == norm(oldStore)));
    menu.updatedAt = DateTime.now();
    menus.add(menu);
    await _saveAll(menus);
  }

  static Future<void> delete(String store) async {
    final menus = await loadAll();
    menus.removeWhere((m) => norm(m.store) == norm(store));
    await _saveAll(menus);
  }

  /// 문장 안에 저장된 상호명이 들어 있으면 그 메뉴판을 돌려줌
  /// (이름이 긴 것부터 비교해서 "행복분식"과 "행복분식 2호점"이 헷갈리지 않게)
  static Future<SavedMenu?> find(String text) async {
    final t = norm(text);
    if (t.isEmpty) return null;
    final menus = await loadAll();
    menus.sort((a, b) => b.store.length.compareTo(a.store.length));
    for (final m in menus) {
      final s = norm(m.store);
      if (s.isNotEmpty && (t.contains(s) || s == t)) return m;
    }
    return null;
  }

  // ───────────── 메뉴판 사진 읽기 ─────────────

  static const _boardPrompt = '''
너는 한국 식당 메뉴판을 읽는 도우미야. 사진들은 한 가게의 메뉴판이야 (여러 장일 수 있어).
메뉴판에 있는 메뉴와 가격을 모두 읽어서 아래 JSON 형식으로만 답해. 설명이나 다른 글은 절대 쓰지 마.

{
  "store": "가게 이름 (메뉴판에 없으면 null)",
  "items": [
    {
      "name": "메뉴 이름",
      "price": 가격(정수, 원),
      "options": [ { "name": "옵션 이름", "price": 그 옵션 가격(정수) } ]
    }
  ]
}

규칙:
- 메뉴판에 적힌 메뉴 이름과 가격을 그대로 써. 추측하지 마.
- 같은 메뉴가 크기나 양에 따라 가격이 다르면(예: 보통/곱빼기, 소/중/대, 1인분/2인분) options에 모두 넣고, price는 가장 작은 것의 가격으로 써.
  옵션이 없으면 options는 []로 써.
- 가격이 "시가"이거나 안 보이면 price를 null로 써.
- 금액은 쉼표와 '원'을 빼고 정수로 써. "8.0"처럼 천 원 단위로 적혀 있으면 8000으로 바꿔.
- 여러 장에 같은 메뉴가 겹치면 한 번만 써.
- 메뉴판이 아니면 items를 빈 배열로 해.
''';

  static Future<SavedMenu> readBoard(List<String> imagePaths) async {
    final parts = <Part>[TextPart(_boardPrompt)];
    for (final path in imagePaths) {
      final bytes = await File(path).readAsBytes();
      final mime =
          path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
      parts.add(InlineDataPart(mime, bytes));
    }

    final text = await GeminiReceiptReader.askJson(
      parts,
      timeout: const Duration(seconds: 90), // 메뉴판은 메뉴가 많아서 더 기다림
    );

    final data = _decode(text);
    final entries = <MenuEntry>[];
    if (data['items'] is List) {
      for (final raw in data['items'] as List) {
        if (raw is! Map) continue;
        final name = _str(raw['name']);
        if (name == null) continue;
        final options = <MenuEntryOption>[];
        if (raw['options'] is List) {
          for (final o in raw['options'] as List) {
            if (o is! Map) continue;
            final n = _str(o['name']);
            if (n != null) {
              options.add(MenuEntryOption(name: n, price: _int(o['price']) ?? 0));
            }
          }
        }
        entries.add(MenuEntry(
          name: name,
          price: _int(raw['price']) ??
              (options.isNotEmpty ? options.first.price : 0),
          options: options,
        ));
      }
    }
    return SavedMenu(store: _str(data['store']) ?? '', entries: entries);
  }

  // ───────────── 저장된 메뉴판에서 주문 찾기 ─────────────

  /// "김치찌개 2개 제육 하나" → 저장된 메뉴판의 메뉴와 수량으로 정리
  /// 가격은 AI가 아니라 저장된 메뉴판 가격을 그대로 씀
  static Future<MenuSearchResult> match(SavedMenu menu, String query) async {
    final list = StringBuffer();
    for (var i = 0; i < menu.entries.length; i++) {
      final e = menu.entries[i];
      list.write('${i + 1}. ${e.name}');
      if (e.options.isNotEmpty) {
        list.write(' (옵션: ${e.options.map((o) => o.name).join(', ')})');
      }
      list.write('\n');
    }

    final prompt = '''
너는 식당 주문을 정리하는 도우미야. 아래는 "${menu.store}"의 메뉴판이야.

$list
사용자가 말한 주문을 이 메뉴판에서 찾아서 아래 JSON 형식으로만 답해. 설명이나 다른 글은 절대 쓰지 마.

{ "items": [ { "index": 메뉴 번호(정수), "qty": 수량(정수), "option": "옵션 이름 (말하지 않았으면 null)" } ] }

규칙:
- 줄임말이나 비슷한 이름도 가장 가까운 메뉴로 찾아. 예: "제육" → "제육볶음"
- 메뉴판에 없는 메뉴는 넣지 마.
- 수량을 말하지 않았으면 1이야. "두 개", "2인분", "하나씩"은 숫자로 바꿔.
- 옵션은 위 목록에 있는 이름 그대로 써.
- 가게 이름 같은 메뉴가 아닌 말은 무시해.

사용자 입력: "$query"
''';

    final text = await GeminiReceiptReader.askJson([TextPart(prompt)]);
    final data = _decode(text);

    final items = <MenuCandidate>[];
    if (data['items'] is List) {
      for (final raw in data['items'] as List) {
        if (raw is! Map) continue;
        final index = _int(raw['index']);
        if (index == null || index < 1 || index > menu.entries.length) continue;
        final e = menu.entries[index - 1];
        var qty = _int(raw['qty']) ?? 1;
        if (qty < 1) qty = 1;
        final option = _str(raw['option']);
        items.add(MenuCandidate(
          name: e.name,
          qty: qty,
          basePrice: e.price,
          sizes: e.options.map((o) => MenuOption(o.name, o.price)).toList(),
          temps: const [],
          size: e.options.any((o) => o.name == option) ? option : null,
        ));
      }
    }
    return MenuSearchResult(store: menu.store, items: items);
  }

  // ───────────── 공용 ─────────────

  static Map<String, dynamic> _decode(String text) {
    var cleaned = text.trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start != -1 && end > start) cleaned = cleaned.substring(start, end + 1);
    return jsonDecode(cleaned) as Map<String, dynamic>;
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
