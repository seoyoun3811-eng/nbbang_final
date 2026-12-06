// ─────────────────────────────────────────────
// lib/screens/menu_pick_screen.dart : 저장된 메뉴판에서 먹은 메뉴를 고르는 화면
//
// 화면 클래스: MenuPickScreen / 실제 코드가 있는 State 클래스: _MenuPickScreenState
//
// [사용자가 하는 일]
//   - 메뉴마다 수량을 +/- 하고, 옵션(곱빼기 등)을 고른다
//   - 검색창으로 메뉴를 걸러 본다                     → _filter
//   - '추가하기'를 누른다                             → _finish()
//
// [_finish()]
//   고른 메뉴를 ReceiptDraft(제목 '메뉴판')로 만들어 Navigator.pop으로 돌려준다.
//   가격은 AI가 아니라 저장된 메뉴판 가격을 그대로 쓴다.
//
// [_Pick 클래스] 메뉴 한 줄 (수량, 고른 옵션)
// ─────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../models/receipt_draft.dart';
import '../models/saved_menu.dart';
import '../models/settle_item.dart';
import '../utils/format.dart';

/// 저장된 메뉴판에서 먹은 메뉴의 수량을 골라 간이 영수증으로 넘기는 화면
/// [간이 영수증으로]를 누르면 ReceiptDraft를 돌려줌
class MenuPickScreen extends StatefulWidget {
  final SavedMenu menu;

  const MenuPickScreen({super.key, required this.menu});

  @override
  State<MenuPickScreen> createState() => _MenuPickScreenState();
}

/// 메뉴 한 줄의 선택 상태
class _Pick {
  final MenuEntry entry;
  int qty = 0;
  String? option; // 고른 옵션 (옵션이 있는 메뉴만)

  _Pick(this.entry)
      : option = entry.options.isNotEmpty ? entry.options.first.name : null;

  int get price {
    if (option != null) {
      for (final o in entry.options) {
        if (o.name == option) return o.price;
      }
    }
    return entry.price;
  }

  int get total => price * qty;

  String get displayName =>
      option == null ? entry.name : '${entry.name} ($option)';
}

class _MenuPickScreenState extends State<MenuPickScreen> {
  late final List<_Pick> _picks =
      widget.menu.entries.map((e) => _Pick(e)).toList();
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  void _finish() {
    final chosen = _picks.where((p) => p.qty > 0).toList();
    if (chosen.isEmpty) return;
    Navigator.pop(
      context,
      ReceiptDraft(
        items: chosen
            .map((p) =>
                SettleItem(name: p.displayName, price: p.price, qty: p.qty))
            .toList(),
        store: widget.menu.store,
        title: '메뉴판',
        notice: '"${widget.menu.store}" 저장된 메뉴판 가격이에요.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _filter.text.trim().replaceAll(' ', '');
    final visible = q.isEmpty
        ? _picks
        : _picks
            .where((p) => p.entry.name.replaceAll(' ', '').contains(q))
            .toList();
    final count = _picks.fold(0, (a, p) => a + p.qty);
    final sum = _picks.fold(0, (a, p) => a + p.total);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.menu.store,
            style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 메뉴가 많을 때 이름으로 찾기
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: TextField(
                controller: _filter,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '메뉴 찾기',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                itemCount: visible.length,
                itemBuilder: (context, i) => _buildRow(visible[i]),
              ),
            ),
            _buildBottomBar(count, sum),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(_Pick p) {
    final picked = p.qty > 0;
    final primary = Theme.of(context).colorScheme.primary;

    return Card(
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: picked ? primary.withOpacity(0.5) : Colors.transparent),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.entry.name,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                      Text(
                        p.price == 0 ? '가격 모름 (시가)' : '${won(p.price)}원',
                        style: TextStyle(
                            fontSize: 13, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: p.qty > 0 ? () => setState(() => p.qty--) : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                SizedBox(
                  width: 24,
                  child: Text('${p.qty}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: picked ? primary : Colors.grey)),
                ),
                IconButton(
                  onPressed: () => setState(() => p.qty++),
                  icon: Icon(Icons.add_circle, color: primary),
                ),
              ],
            ),
            // 옵션 (보통/곱빼기 등)
            if (p.entry.options.isNotEmpty)
              Wrap(
                spacing: 6,
                children: [
                  for (final o in p.entry.options)
                    ChoiceChip(
                      label: Text(o.price > 0
                          ? '${o.name} ${won(o.price)}'
                          : o.name),
                      selected: p.option == o.name,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => p.option = o.name),
                    ),
                ],
              ),
          ],
        ),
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
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}
