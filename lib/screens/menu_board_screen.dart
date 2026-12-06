// ─────────────────────────────────────────────
// lib/screens/menu_board_screen.dart : 메뉴판 목록 화면 + 메뉴판 수정 화면
//   ※ 이 파일 안에 화면이 2개 있다.
//
// [화면 1] MenuBoardScreen / State 클래스: _MenuBoardScreenState
//   저장된 메뉴판 목록을 보여주고, 새 메뉴판을 찍는다.
//   - '새 메뉴판 찍기'      → _newBoard()
//       _pickPhotos()로 사진 여러 장 → MenuBook.readBoard()로 Gemini가 메뉴·가격 읽기
//       → MenuEditScreen에서 확인·저장 → 바로 MenuPickScreen으로 메뉴 고르기
//   - 저장된 메뉴판 누르기  → _pick()   (MenuPickScreen으로 메뉴 고르기)
//   - 수정 / 삭제           → _edit(), _delete()
//   _menus (List<SavedMenu>) : 저장된 메뉴판 목록
//   _reading (bool)          : 메뉴판 읽는 중이면 true → 로딩 표시
//
// [화면 2] MenuEditScreen / State 클래스: _MenuEditScreenState
//   AI가 읽은 메뉴판을 사람이 확인하고 고치는 화면.
//   - '저장' → _save() : 상호명을 확인하고 MenuBook.upsert()로 폰에 저장
//     (같은 이름이 이미 있으면 덮어쓸지 묻는다)
//
// [돌아가는 곳] 메뉴를 다 고르면 ReceiptDraft를 Navigator.pop으로 InputMethodScreen에 돌려준다.
// ─────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../models/receipt_draft.dart';
import '../models/saved_menu.dart';
import '../services/gemini_receipt.dart';
import '../services/menu_book.dart';
import '../utils/format.dart';
import 'menu_pick_screen.dart';

/// 메뉴판 화면: 저장된 메뉴판 목록 + 새 메뉴판 찍기
/// 메뉴를 고르고 [간이 영수증으로]를 누르면 ReceiptDraft를 돌려줌
class MenuBoardScreen extends StatefulWidget {
  const MenuBoardScreen({super.key});

  @override
  State<MenuBoardScreen> createState() => _MenuBoardScreenState();
}

class _MenuBoardScreenState extends State<MenuBoardScreen> {
  List<SavedMenu> _menus = [];
  bool _loading = true;
  bool _reading = false; // 메뉴판 읽는 중

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final menus = await MenuBook.loadAll();
    if (!mounted) return;
    setState(() {
      _menus = menus;
      _loading = false;
    });
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  // ───────────── 새 메뉴판 찍기 ─────────────

  Future<void> _newBoard() async {
    final paths = await _pickPhotos();
    if (paths.isEmpty || !mounted) return;

    setState(() => _reading = true);
    SavedMenu? menu;
    Object? error;
    try {
      menu = await MenuBook.readBoard(paths);
    } catch (e) {
      error = e;
    }
    if (!mounted) return;
    setState(() => _reading = false);

    if (error != null) {
      await _showError(error);
      // 읽지 못해도 직접 입력할 수 있게 빈 메뉴판으로 이어감
      menu = SavedMenu(store: '');
    }
    if (!mounted) return;
    if (menu!.entries.isEmpty && error == null) {
      _snack('메뉴를 찾지 못했어요. 직접 입력하거나 다시 찍어 주세요');
    }

    // 상호명 쓰고 메뉴 확인 → 저장
    final saved = await Navigator.push<SavedMenu>(
      context,
      MaterialPageRoute(
        builder: (_) => MenuEditScreen(menu: menu!, isNew: true),
      ),
    );
    await _reload();
    if (saved == null || !mounted) return;

    // 저장한 메뉴판에서 바로 메뉴 고르기
    await _pick(saved);
  }

  /// 메뉴판 사진 고르기 (카메라는 여러 장 이어서 찍기, 갤러리는 여러 장 선택)
  Future<List<String>> _pickPhotos() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('사진 촬영'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('갤러리에서 선택 (여러 장 가능)'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (source == null) return [];

    final picker = ImagePicker();
    final paths = <String>[];
    try {
      if (source == ImageSource.gallery) {
        final files = await picker.pickMultiImage(maxWidth: 2000, imageQuality: 90);
        paths.addAll(files.map((f) => f.path));
      } else {
        // 메뉴판이 여러 장이면 계속 찍기
        while (true) {
          final f = await picker.pickImage(
              source: ImageSource.camera, maxWidth: 2000, imageQuality: 90);
          if (f == null) break;
          paths.add(f.path);
          if (!mounted) break;
          final more = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text('${paths.length}장 찍었어요'),
              content: const Text('메뉴판이 더 있으면 이어서 찍어 주세요.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('한 장 더')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('다 찍었어요')),
              ],
            ),
          );
          if (more != true) break;
        }
      }
    } catch (e) {
      _snack('사진을 가져오지 못했어요: $e');
    }
    return paths;
  }

  Future<void> _showError(Object e) {
    return showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('메뉴판을 읽지 못했어요'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(GeminiReceiptReader.explain(e)),
              const SizedBox(height: 6),
              const Text('다음 화면에서 직접 입력할 수 있어요.'),
              const SizedBox(height: 12),
              SelectableText(e.toString(),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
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

  // ───────────── 저장된 메뉴판 ─────────────

  Future<void> _pick(SavedMenu menu) async {
    final draft = await Navigator.push<ReceiptDraft>(
      context,
      MaterialPageRoute(builder: (_) => MenuPickScreen(menu: menu)),
    );
    if (draft != null && mounted) Navigator.pop(context, draft);
  }

  Future<void> _edit(SavedMenu menu) async {
    await Navigator.push<SavedMenu>(
      context,
      MaterialPageRoute(builder: (_) => MenuEditScreen(menu: menu)),
    );
    await _reload();
  }

  Future<void> _delete(SavedMenu menu) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('"${menu.store}" 메뉴판을 삭제할까요?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('삭제')),
        ],
      ),
    );
    if (ok != true) return;
    await MenuBook.delete(menu.store);
    await _reload();
  }

  // ───────────── 화면 ─────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('메뉴판',
            style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SizedBox(
                  height: 56,
                  child: FilledButton.icon(
                    onPressed: _reading ? null : _newBoard,
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('새 메뉴판 찍기',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '한 번 찍어서 상호명으로 저장하면, 다음에는 메뉴 검색에서 '
                  '"상호명 + 메뉴"로 말해도 저장된 가격으로 찾아줘요.',
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 20),
                const Text('저장된 메뉴판',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (_loading)
                  const Center(child: CircularProgressIndicator())
                else if (_menus.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text('아직 저장된 메뉴판이 없어요',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey)),
                  )
                else
                  for (final m in _menus) _buildMenuTile(m),
              ],
            ),
            if (_reading)
              Container(
                color: Colors.black38,
                child: const Center(
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 14),
                          Text('AI가 메뉴판을 읽고 있어요...'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildMenuTile(SavedMenu m) {
    final d = m.updatedAt;
    return Card(
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: const Icon(Icons.storefront),
        title: Text(m.store,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('메뉴 ${m.entries.length}개 · ${d.year}.${d.month}.${d.day} 저장'),
        onTap: () => _pick(m),
        trailing: PopupMenuButton<String>(
          onSelected: (v) {
            if (v == 'edit') _edit(m);
            if (v == 'delete') _delete(m);
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'edit', child: Text('편집')),
            PopupMenuItem(value: 'delete', child: Text('삭제')),
          ],
        ),
      ),
    );
  }
}

// ═════════════ 메뉴판 편집 (상호명 + 메뉴/가격) ═════════════

/// 읽은 메뉴판을 확인하고 상호명을 써서 저장하는 화면
/// 저장하면 SavedMenu를 돌려줌
class MenuEditScreen extends StatefulWidget {
  final SavedMenu menu;
  final bool isNew;

  const MenuEditScreen({super.key, required this.menu, this.isNew = false});

  @override
  State<MenuEditScreen> createState() => _MenuEditScreenState();
}

class _MenuEditScreenState extends State<MenuEditScreen> {
  late final TextEditingController _store =
      TextEditingController(text: widget.menu.store);
  late final String _originalStore = widget.menu.store;

  // 저장 전까지는 복사본을 고침 (취소하면 원래 그대로)
  late final List<MenuEntry> _entries = widget.menu.entries
      .map((e) => MenuEntry(
            name: e.name,
            price: e.price,
            options: e.options
                .map((o) => MenuEntryOption(name: o.name, price: o.price))
                .toList(),
          ))
      .toList();

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final store = _store.text.trim();
    if (store.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('상호명을 입력해 주세요')));
      return;
    }

    // 다른 메뉴판과 상호명이 겹치면 덮어쓸지 확인
    final sameName = MenuBook.norm(store) == MenuBook.norm(_originalStore);
    if (widget.isNew || !sameName) {
      final existing = await MenuBook.find(store);
      if (existing != null &&
          MenuBook.norm(existing.store) == MenuBook.norm(store) &&
          mounted) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('"$store" 메뉴판이 이미 있어요'),
            content: const Text('새로 읽은 메뉴판으로 바꿀까요?'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('취소')),
              FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('바꾸기')),
            ],
          ),
        );
        if (ok != true) return;
      }
    }

    final menu = SavedMenu(
      store: store,
      entries: _entries.where((e) => e.name.trim().isNotEmpty).toList(),
    );
    await MenuBook.upsert(menu,
        oldStore: widget.isNew ? null : _originalStore);
    if (mounted) Navigator.pop(context, menu);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isNew ? '메뉴판 확인' : '메뉴판 편집',
            style: const TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    controller: _store,
                    autofocus: widget.isNew && _store.text.isEmpty,
                    decoration: const InputDecoration(
                      labelText: '상호명',
                      hintText: '예: 행복분식',
                      helperText: '메뉴 검색에서 이 이름으로 찾을 수 있어요',
                      prefixIcon: Icon(Icons.storefront),
                      border: OutlineInputBorder(),
                      filled: true,
                      fillColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text('메뉴 ${_entries.length}개 · 틀린 건 눌러서 고칠 수 있어요',
                      style: TextStyle(
                          fontSize: 13, color: Colors.grey.shade700)),
                  const SizedBox(height: 6),
                  for (final e in _entries) _buildEntry(e),
                  OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _entries.add(MenuEntry(name: ''))),
                    icon: const Icon(Icons.add),
                    label: const Text('메뉴 추가'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 46),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                height: 54,
                child: FilledButton(
                  onPressed: _save,
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(widget.isNew ? '저장하고 메뉴 고르기' : '저장',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _priceField(int price, ValueChanged<int> onChanged) {
    return SizedBox(
      width: 100,
      child: TextFormField(
        initialValue: price == 0 ? '' : '$price',
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textAlign: TextAlign.right,
        decoration: const InputDecoration(
            hintText: '가격', suffixText: '원', isDense: true),
        onChanged: (v) => onChanged(int.tryParse(v) ?? 0),
      ),
    );
  }

  Widget _buildEntry(MenuEntry e) {
    return Card(
      key: ObjectKey(e),
      elevation: 0,
      color: Colors.white,
      margin: const EdgeInsets.symmetric(vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 4, 8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: e.name,
                    decoration: const InputDecoration(
                        hintText: '메뉴 이름',
                        isDense: true,
                        border: InputBorder.none),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    onChanged: (v) => e.name = v.trim(),
                  ),
                ),
                if (e.options.isEmpty)
                  _priceField(e.price, (v) => e.price = v),
                IconButton(
                  tooltip: '메뉴 삭제',
                  icon: const Icon(Icons.close, size: 18, color: Colors.grey),
                  onPressed: () => setState(() => _entries.remove(e)),
                ),
              ],
            ),
            // 옵션 (보통/곱빼기 등)
            for (final o in e.options)
              Row(
                key: ObjectKey(o),
                children: [
                  const SizedBox(width: 12),
                  const Icon(Icons.subdirectory_arrow_right,
                      size: 16, color: Colors.grey),
                  const SizedBox(width: 4),
                  Expanded(
                    child: TextFormField(
                      initialValue: o.name,
                      decoration: const InputDecoration(
                          hintText: '옵션', isDense: true),
                      onChanged: (v) => o.name = v.trim(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _priceField(o.price, (v) {
                    o.price = v;
                    // 기본 가격은 가장 싼 옵션 가격으로
                    e.price = e.options
                        .map((x) => x.price)
                        .where((p) => p > 0)
                        .fold<int>(0, (a, p) => a == 0 || p < a ? p : a);
                  }),
                  IconButton(
                    tooltip: '옵션 삭제',
                    icon: const Icon(Icons.close, size: 16, color: Colors.grey),
                    onPressed: () => setState(() {
                      e.options.remove(o);
                      if (e.options.isEmpty) e.price = o.price;
                    }),
                  ),
                ],
              ),
            if (e.price > 0 && e.options.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text('기본 ${won(e.price)}원',
                      style:
                          TextStyle(fontSize: 11, color: Colors.grey.shade500)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
