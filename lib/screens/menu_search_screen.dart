// ─────────────────────────────────────────────
// lib/screens/menu_search_screen.dart : 먹은 메뉴를 말이나 글로 검색하는 화면
//
// 화면 클래스: MenuSearchScreen / 실제 코드가 있는 State 클래스: _MenuSearchScreenState
//
// [사용자가 하는 일]
//   - "스타벅스 아이스 아메리카노 2개"처럼 입력하고 검색   → _search()
//   - 마이크 버튼으로 말해서 입력 (끝나면 자동 검색)       → _toggleListen()
//   - 결과에서 사이즈(Tall 등)·온도(HOT/ICE)를 고른다
//   - '추가하기'를 누른다                                → _finish()
//
// [_search() 순서]
//   1. MenuBook.find() : 문장에 저장된 가게 이름이 있으면 그 메뉴판 가격으로 찾기
//   2. 없으면 MenuSearch.search() : Gemini에게 물어봄 (AI 예상 가격)
//   3. 가게 이름이 없으면 _askStore()로 물어보고 다시 검색
//
// [_finish()]
//   고른 메뉴를 ReceiptDraft로 만들어 Navigator.pop으로 InputMethodScreen에 돌려준다.
//   사이즈·온도를 안 고른 메뉴가 있으면 알려 주고, 첫 선택지로 채운다(fillDefaults()).
//
// [_Found 클래스] 검색 결과 한 줄
//   displayName : "ICE 카페 아메리카노 (Grande)" 같은 이름
//   price       : 사이즈 가격 + ICE 추가요금
//
// [중요한 변수]
//   _found (List<_Found>) : 검색 결과 목록
//   _fromSaved (bool)     : 저장된 메뉴판 가격으로 찾았는지
//
// [돌아가는 곳] _finish() → Navigator.pop(context, ReceiptDraft)
// ─────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../models/receipt_draft.dart';
import '../models/settle_item.dart';
import '../services/gemini_receipt.dart';
import '../services/menu_book.dart';
import '../services/menu_search.dart';
import '../utils/format.dart';

/// 영수증 없을 때: 말이나 글로 먹은 메뉴를 설명하면 AI가 품목과 가격을 찾아주는 화면
/// 결과를 고른 뒤 [간이 영수증으로]를 누르면 ReceiptDraft를 돌려줌
class MenuSearchScreen extends StatefulWidget {
  const MenuSearchScreen({super.key});

  @override
  State<MenuSearchScreen> createState() => _MenuSearchScreenState();
}

/// 검색 결과 한 줄: 담을지 여부 + 고른 사이즈·온도
class _Found {
  final MenuCandidate menu;
  bool selected = true;
  String? size; // 고른 사이즈 (선택지가 없으면 null)
  String? temp; // 고른 온도 HOT/ICE (선택지가 없으면 null)

  _Found(this.menu)
      : size = menu.size,
        temp = menu.temp;

  bool get needsSize => menu.sizes.isNotEmpty && size == null;
  bool get needsTemp => menu.temps.isNotEmpty && temp == null;
  bool get needsChoice => needsSize || needsTemp;

  /// 고른 사이즈 가격 + 아이스 추가요금
  int get price {
    var p = menu.basePrice;
    if (size != null) {
      p = menu.sizes.firstWhere((s) => s.name == size).price;
    }
    if (temp != null) {
      p += menu.temps.firstWhere((t) => t.name == temp).price;
    }
    return p;
  }

  int get total => price * menu.qty;

  /// 영수증에 들어갈 이름. 예: "ICE 카페 아메리카노 (Grande)"
  String get displayName {
    final b = StringBuffer();
    if (temp == 'ICE') b.write('ICE ');
    if (temp == 'HOT' && menu.temps.length > 1) b.write('HOT ');
    b.write(menu.name);
    if (size != null) b.write(' ($size)');
    return b.toString();
  }

  /// 아직 안 고른 건 첫 번째 선택지로 채움 (예: Tall, HOT)
  void fillDefaults() {
    if (needsSize) size = menu.sizes.first.name;
    if (needsTemp) temp = menu.temps.first.name;
  }

  SettleItem toItem() =>
      SettleItem(name: displayName, price: price, qty: menu.qty);
}

class _MenuSearchScreenState extends State<MenuSearchScreen> {
  final _controller = TextEditingController();
  final _speech = SpeechToText();

  final List<_Found> _found = [];
  String? _store;
  bool _searching = false;
  bool _listening = false;
  bool _speechReady = false;
  bool _fromSaved = false; // 저장된 메뉴판 가격으로 찾았는지

  @override
  void dispose() {
    _speech.stop();
    _controller.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // ───────────── 음성 입력 ─────────────

  Future<void> _toggleListen() async {
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
      return;
    }

    if (!_speechReady) {
      _speechReady = await _speech.initialize(
        onStatus: (status) {
          // 말이 끝나면 자동으로 멈춤
          if ((status == 'done' || status == 'notListening') && mounted) {
            setState(() => _listening = false);
          }
        },
        onError: (e) {
          if (mounted) setState(() => _listening = false);
        },
      );
      if (!_speechReady) {
        _snack('음성 인식을 쓸 수 없어요. 마이크 권한을 확인해 주세요');
        return;
      }
    }

    setState(() => _listening = true);
    await _speech.listen(
      localeId: 'ko_KR',
      listenFor: const Duration(seconds: 20),
      pauseFor: const Duration(seconds: 3),
      onResult: (r) {
        setState(() => _controller.text = r.recognizedWords);
        if (r.finalResult && _controller.text.trim().isNotEmpty) {
          _search(); // 말이 끝나면 바로 검색
        }
      },
    );
  }

  // ───────────── 검색 ─────────────

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty || _searching) return;
    FocusScope.of(context).unfocus();
    if (_listening) {
      await _speech.stop();
      _listening = false;
    }


    setState(() => _searching = true);
    late final MenuSearchResult result;
    var fromSaved = false;
    try {
      // 1) 문장에 저장된 메뉴판의 상호명이 있으면 → 그 메뉴판 가격으로 찾기
      final saved = await MenuBook.find(query);
      if (saved != null) {
        result = await MenuBook.match(saved, query);
        fromSaved = true;
      } else {
        // 2) 없으면 AI가 아는 가격으로 찾기
        final ai = await MenuSearch.search(query);
        // AI가 알아낸 가게 이름이 저장된 메뉴판이면 그 메뉴판으로 다시 찾기
        final saved2 = ai.store == null ? null : await MenuBook.find(ai.store!);
        if (saved2 != null) {
          result = await MenuBook.match(saved2, query);
          fromSaved = true;
        } else {
          result = ai;
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _searching = false);
        await _showError(e);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _searching = false);

    if (result.items.isEmpty) {
      _snack(fromSaved
          ? '"${result.store}" 메뉴판에서 그 메뉴를 찾지 못했어요'
          : '메뉴를 찾지 못했어요. 가게 이름과 메뉴를 같이 말해 주세요');
      return;
    }

    // 가게 이름을 빼먹었으면 물어봄 (가게마다 가격이 달라서)
    if (result.store == null) {
      final savedNames =
      (await MenuBook.loadAll()).map((m) => m.store).toList();
      if (!mounted) return;
      final store = await _askStore(query, savedNames);
      if (!mounted) return;
      if (store == null) return; // 다시 입력하기
      if (store.isNotEmpty) {
        // 입력칸에 가게 이름을 붙여서 다시 검색
        _controller.text = '$store $query';
        await _search();
        return;
      }
      // store == '' → 가게 없이 그대로 담기
    }

    setState(() {
      // 검색할 때마다 이번 결과로 새로 바꿈
      _store = result.store;
      _fromSaved = fromSaved;
      _found
        ..clear()
        ..addAll(result.items.map(_Found.new));
      // 입력한 문장은 지우지 않고 그대로 둠 (고쳐서 다시 검색할 수 있게)
    });
  }

  /// 가게 이름을 빼먹었을 때 물어보는 창
  /// 반환: 입력한 가게 이름 / '' (가게 없이 담기) / null (취소, 다시 입력)
  Future<String?> _askStore(String query, List<String> savedNames) {
    final controller = TextEditingController();
    // 저장해 둔 메뉴판 가게를 먼저, 그다음 자주 가는 프랜차이즈 예시
    final examples = [
      ...savedNames,
      ...['스타벅스', '이디야커피', '메가MGC커피', '투썸플레이스', '컴포즈커피']
          .where((e) => !savedNames.contains(e)),
    ];

    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('어느 가게예요?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '"$query"\n가게마다 가격이 달라서, 가게 이름을 알려주면 더 정확하게 찾을 수 있어요.',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: '예: 스타벅스, 이디야커피',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (_) => setDialog(() {}),
                  onSubmitted: (v) {
                    if (v.trim().isNotEmpty) Navigator.pop(context, v.trim());
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final ex in examples)
                      ActionChip(
                        avatar: savedNames.contains(ex)
                            ? const Icon(Icons.menu_book, size: 14)
                            : null,
                        label: Text(ex, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(context, ex),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('가게 없이 담기'),
            ),
            FilledButton(
              onPressed: controller.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, controller.text.trim()),
              child: const Text('이 가게로 찾기'),
            ),
          ],
        ),
      ),
    );
  }

  /// 검색 실패 이유를 보여줌 (쉬운 설명 + 원문)
  Future<void> _showError(Object e) {
    return showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('메뉴를 찾지 못했어요'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(GeminiReceiptReader.explain(e)),
              const SizedBox(height: 12),
              SelectableText(
                e.toString(),
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('확인')),
        ],
      ),
    );
  }

  Future<void> _finish() async {
    final chosen = _found.where((f) => f.selected).toList();
    if (chosen.isEmpty) {
      _snack('담을 메뉴를 하나 이상 골라 주세요');
      return;
    }

    // 사이즈나 아이스/핫을 안 고른 메뉴가 있으면 물어봄
    final missing = chosen.where((f) => f.needsChoice).length;
    if (missing > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('선택 안 한 메뉴 $missing개'),
          content: const Text(
              '사이즈나 ICE/HOT을 고르지 않은 메뉴가 있어요.\n'
                  '가장 작은 사이즈, 첫 번째 온도로 담을까요?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('직접 고르기')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('기본으로 담기')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      setState(() {
        for (final f in chosen) {
          f.fillDefaults();
        }
      });
    }

    final items = chosen.map((f) => f.toItem()).toList();
    Navigator.pop(
      context,
      ReceiptDraft(
        items: items,
        store: _store,
        title: '메뉴 검색',
        notice: _fromSaved
            ? '"$_store" 저장된 메뉴판 가격이에요.'
            : '가격은 AI가 예상한 값이에요. 매장마다 다를 수 있으니 확인해 주세요.',
      ),
    );
  }

  // ───────────── 화면 ─────────────

  @override
  Widget build(BuildContext context) {
    final selectedCount = _found.where((f) => f.selected).length;
    final selectedSum = _found
        .where((f) => f.selected)
        .fold(0, (a, f) => a + f.total);

    return Scaffold(
      appBar: AppBar(
        title: const Text('메뉴 검색',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          if (_found.isNotEmpty)
            TextButton(
              onPressed: () => setState(() {
                _found.clear();
                _store = null;
              }),
              child: const Text('모두 지우기'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _buildInput(),
                  const SizedBox(height: 8),
                  Text(
                    '예: "스타벅스 아이스 아메리카노 2잔이랑 카페라떼 하나"\n'
                        '다시 검색하면 결과가 새로 바뀌어요.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 16),
                  if (_searching)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Column(children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text('AI가 메뉴를 찾고 있어요...'),
                        ]),
                      ),
                    ),
                  if (_found.isNotEmpty) _buildResults(),
                ],
              ),
            ),
            _buildBottomBar(selectedCount, selectedSum),
          ],
        ),
      ),
    );
  }

  Widget _buildInput() {
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: _listening ? Colors.red.shade300 : Colors.grey.shade300),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              onChanged: (_) => setState(() {}), // 지우기(✕) 버튼 표시 갱신
              decoration: InputDecoration(
                hintText: _listening ? '듣고 있어요... 말해 주세요' : '먹은 메뉴를 말하거나 입력하세요',
                border: InputBorder.none,
              ),
            ),
          ),
          if (_controller.text.isNotEmpty && !_listening)
            IconButton(
              tooltip: '입력 지우기',
              onPressed: () => setState(() => _controller.clear()),
              icon: const Icon(Icons.clear, color: Colors.grey),
            ),
          IconButton(
            tooltip: '음성 입력',
            onPressed: _searching ? null : _toggleListen,
            icon: Icon(_listening ? Icons.stop_circle : Icons.mic,
                color: _listening ? Colors.red : primary),
          ),
          IconButton.filled(
            tooltip: '검색',
            onPressed: _searching ? null : _search,
            icon: const Icon(Icons.search),
          ),
        ],
      ),
    );
  }

  Widget _buildResults() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Row(children: [
              const Icon(Icons.storefront, size: 20, color: Colors.grey),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_store ?? '가게 이름 없음',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              if (_fromSaved)
                Container(
                  padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('저장된 메뉴판 가격',
                      style: TextStyle(
                          fontSize: 11, color: Colors.green.shade800)),
                ),
            ]),
          ),
          for (final f in _found) _buildFoundRow(f),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  /// 검색 결과 한 줄: 체크 + 이름/가격 + (필요하면) 아이스·핫, 사이즈 선택 칩
  Widget _buildFoundRow(_Found f) {
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: f.selected,
            onChanged: (v) => setState(() => f.selected = v ?? false),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: Text(f.displayName,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                  Text(f.price == 0 ? '-' : '${won(f.total)}원',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 2),
                Text(
                  f.price == 0
                      ? '가격 모름 × ${f.menu.qty}개 (간이 영수증에서 입력)'
                      : '${won(f.price)}원 × ${f.menu.qty}개',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),

                // ICE / HOT
                if (f.menu.temps.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final t in f.menu.temps)
                        ChoiceChip(
                          label: Text(t.price > 0
                              ? '${t.name} +${won(t.price)}'
                              : t.name),
                          selected: f.temp == t.name,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(() => f.temp = t.name),
                        ),
                    ],
                  ),
                ],

                // 사이즈 (가격 같이 표시)
                if (f.menu.sizes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final sz in f.menu.sizes)
                        ChoiceChip(
                          label: Text(sz.price > 0
                              ? '${sz.name} ${won(sz.price)}'
                              : sz.name),
                          selected: f.size == sz.name,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(() => f.size = sz.name),
                        ),
                    ],
                  ),
                ],

                // 아직 안 골랐으면 안내
                if (f.needsChoice)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      f.needsTemp && f.needsSize
                          ? 'ICE/HOT과 사이즈(옵션)를 골라 주세요'
                          : f.needsTemp
                          ? 'ICE/HOT을 골라 주세요'
                          : '사이즈(옵션)를 골라 주세요',
                      style: TextStyle(
                          fontSize: 12, color: primary.withOpacity(0.9)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(int count, int sum) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Colors.grey.shade200)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            Text('선택한 메뉴 $count개',
                style: TextStyle(color: Colors.grey.shade600)),
            const Spacer(),
            Text('${won(sum)}원',
                style:
                const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: FilledButton(
              onPressed: count > 0 ? _finish : null,
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
              child: const Text('간이 영수증으로',
                  style:
                  TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}