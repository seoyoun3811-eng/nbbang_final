// ─────────────────────────────────────────────
// lib/screens/input_method_screen.dart : "어떻게 정산할까요?" 입력 방식 고르는 화면
//
// 화면 클래스: InputMethodScreen / 실제 코드가 있는 State 클래스: _InputMethodScreenState
//
// [사용자가 하는 일]
//   - 영수증 촬영 / 사진 불러오기  → _pickReceipt(ImageSource)
//       사진을 Gemini에 보내 읽고(GeminiReceiptReader.read()),
//       실패하면 ML Kit로 다시 읽는다(ReceiptOcr.parse()).
//   - 직접 입력                    → _openManual()   (빈 영수증으로 ItemsScreen)
//   - 메뉴 검색                    → _openSearch()   (MenuSearchScreen)
//   - 메뉴판 촬영                  → _openMenuBoard() (MenuBoardScreen)
//   - 총액 나누기                  → _openTotalSplit() (TotalSplitScreen)
//   - '이어서 하기' 카드           → 작성하던 영수증(DraftStore.current)을 다시 연다
//
// [중요한 함수]
//   _openItems(ReceiptDraft) : 만들어진 영수증을 들고 ItemsScreen을 연다.
//     메뉴 검색·메뉴판 화면은 Navigator.pop으로 ReceiptDraft를 돌려주고,
//     여기서 await로 받아 _openItems()를 부른다.
//   _confirmReplace() : 작성하던 영수증이 있으면 새로 시작할지 묻는다.
//
// [중요한 변수]
//   _busy (bool) : 영수증 인식 중이면 true → 로딩 표시
//
// [다음 화면] ItemsScreen, MenuSearchScreen, MenuBoardScreen, TotalSplitScreen
// ─────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/receipt_draft.dart';
import '../theme.dart';
import '../services/gemini_receipt.dart';
import '../services/receipt_ocr.dart';
import 'items_screen.dart';
import 'menu_board_screen.dart';
import 'menu_search_screen.dart';
import 'total_split_screen.dart';

/// ② 입력 방식 선택 화면 (영수증 O / 영수증 X)
class InputMethodScreen extends StatefulWidget {
  final List<String> people;

  const InputMethodScreen({super.key, required this.people});

  @override
  State<InputMethodScreen> createState() => _InputMethodScreenState();
}

class _InputMethodScreenState extends State<InputMethodScreen> {
  bool _busy = false; // 영수증 인식 중

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ───────────── 작성 중인 영수증 ─────────────

  /// 간이 영수증 화면 열기. 돌아오면 화면 갱신 (이어서 하기 카드, 인원 수)
  Future<void> _openItems(ReceiptDraft draft) async {
    DraftStore.current = draft;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ItemsScreen(people: widget.people, draft: draft),
      ),
    );
    if (mounted) setState(() {});
  }

  /// 이전 영수증이 있으면 새로 시작해도 되는지 확인
  Future<bool> _confirmReplace() async {
    final draft = DraftStore.current;
    if (draft == null) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('새로 시작할까요?'),
        content: Text('작성 중인 영수증(${draft.summary})은 지워져요.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('새로 시작')),
        ],
      ),
    );
    return ok == true;
  }

  void _discardDraft() {
    setState(() => DraftStore.current = null);
  }

  // ───────────── 영수증 O ─────────────

  Future<void> _pickReceipt(ImageSource source) async {
    if (_busy) return;
    if (!await _confirmReplace() || !mounted) return;
    final picker = ImagePicker();
    final XFile? file;
    try {
      file = await picker.pickImage(
        source: source,
        maxWidth: 2000,
        imageQuality: 92,
      );
    } catch (e) {
      _showSnack('사진을 가져오지 못했어요: $e');
      return;
    }
    if (file == null || !mounted) return; // 취소함

    setState(() => _busy = true);
    ReceiptParseResult? result;
    String? notice;
    Object? aiError; // AI 실패 이유 (화면에 보여줌)
    try {
      // 1순위: Gemini로 읽기
      result = await GeminiReceiptReader.read(file.path);
    } catch (e) {
      debugPrint('Gemini 인식 실패: $e');
      aiError = e;
      // 2순위: 인터넷이 없거나 실패하면 기본 인식(ML Kit)으로 읽기
      try {
        result = await ReceiptOcr.parse(file.path);
      } catch (e2) {
        debugPrint('ML Kit 인식 실패: $e2');
        result = null;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);

    // AI가 실패했으면 이유를 보여줌 (원인 찾기용)
    if (aiError != null) {
      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('AI로 읽지 못했어요'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(GeminiReceiptReader.explain(aiError!)),
                const SizedBox(height: 6),
                const Text('대신 기본 인식으로 읽었어요. 꼭 확인해 주세요.'),
                const SizedBox(height: 12),
                SelectableText(
                  aiError.toString(),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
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
      if (!mounted) return;
    }

    if (result == null || result.items.isEmpty) {
      notice = '품목을 찾지 못했어요. 원본 사진을 보면서 직접 입력해 주세요';
    }
    if (notice != null) _showSnack(notice);

    await _openItems(ReceiptDraft(
      items: result?.items ?? [],
      store: result?.store,
      datetime: result?.datetime,
      paymentTotal: result?.total,
      imagePath: file.path,
      title: '간이 영수증',
    ));
  }

  // ───────────── 영수증 X ─────────────

  Future<void> _openManual() async {
    if (!await _confirmReplace() || !mounted) return;
    await _openItems(ReceiptDraft(title: '직접 입력'));
  }

  void _openTotalSplit() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TotalSplitScreen(people: widget.people),
      ),
    );
  }

  /// 메뉴판: 새로 찍거나 저장된 메뉴판에서 고르기
  Future<void> _openMenuBoard() async {
    if (!await _confirmReplace() || !mounted) return;
    final draft = await Navigator.push<ReceiptDraft>(
      context,
      MaterialPageRoute(builder: (_) => const MenuBoardScreen()),
    );
    if (draft == null || !mounted) return; // 그냥 뒤로 나옴
    await _openItems(draft);
  }

  Future<void> _openSearch() async {
    if (!await _confirmReplace() || !mounted) return;
    final draft = await Navigator.push<ReceiptDraft>(
      context,
      MaterialPageRoute(builder: (_) => const MenuSearchScreen()),
    );
    if (draft == null || !mounted) return; // 그냥 뒤로 나옴
    await _openItems(draft);
  }

  // ───────────── 화면 ─────────────

  /// 작성 중인 영수증 이어서 하기 카드
  Widget _buildDraftCard(ReceiptDraft draft) {
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openItems(draft),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.primary.withOpacity(0.35)),
          ),
          child: Row(
            children: [
              const Icon(Icons.history, color: AppColors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('이전 영수증 이어서 하기',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppColors.primary)),
                    const SizedBox(height: 2),
                    Text(draft.summary,
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.subText)),
                  ],
                ),
              ),
              IconButton(
                tooltip: '지우기',
                icon: const Icon(Icons.close, color: AppColors.subText),
                onPressed: _discardDraft,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final people = widget.people;

    return Scaffold(
      appBar: AppBar(title: const Text('정산하기')),
      body: SafeArea(
        child: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              children: [
                const Text('어떻게 정산할까요?',
                    style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: AppColors.text)),
                const SizedBox(height: 12),
                // 참여자 요약
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: AppColors.iconBox,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.groups_outlined,
                          size: 20, color: AppColors.subText),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${people.join(', ')} · ${people.length}명',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, color: AppColors.subText),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                if (DraftStore.current != null) ...[
                  _buildDraftCard(DraftStore.current!),
                  const SizedBox(height: 16),
                ],

                _buildReceiptCard(),
                const SizedBox(height: 24),

                _sectionLabel('메뉴별로 정산'),
                _buildMenuList([
                  _Option(Icons.edit_note_outlined, '메뉴 직접 입력',
                      '메뉴 이름과 가격을 직접 입력해요.', _openManual),
                  _Option(Icons.search, '메뉴 검색', '가게의 메뉴와 가격을 찾아요.',
                      _openSearch),
                  _Option(Icons.menu_book_outlined, '메뉴판 촬영',
                      '메뉴판 사진에서 메뉴를 불러와요.', _openMenuBoard),
                ]),
                const SizedBox(height: 24),

                _sectionLabel('간편하게 정산'),
                _buildMenuList([
                  _Option(Icons.account_balance_wallet_outlined, '총액 나누기',
                      '메뉴 입력 없이 결제 금액만 나눠요.', _openTotalSplit),
                ]),
              ],
            ),
            // 인식 중 로딩 표시
            if (_busy)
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
                          Text('AI가 영수증을 읽고 있어요...'),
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

  Widget _sectionLabel(String text) => Padding(
        padding: const EdgeInsets.only(left: 2, bottom: 10),
        child: Text(text,
            style: const TextStyle(fontSize: 14, color: AppColors.subText)),
      );

  /// "영수증으로 정산" 카드 (연한 남색)
  Widget _buildReceiptCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.secondary,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 2),
                child: Icon(Icons.receipt_long_outlined,
                    color: AppColors.primary),
              ),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('영수증으로 정산',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primary)),
                    SizedBox(height: 2),
                    Text('영수증에서 메뉴와 금액을 자동으로 불러와요.',
                        style: TextStyle(fontSize: 13, color: AppColors.primary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _receiptButton(Icons.photo_camera_outlined, '영수증 촬영',
                    () => _pickReceipt(ImageSource.camera)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _receiptButton(Icons.add_photo_alternate_outlined,
                    '사진 불러오기', () => _pickReceipt(ImageSource.gallery)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _receiptButton(IconData icon, String label, VoidCallback onTap) {
    return Material(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Column(
            children: [
              Icon(icon, color: AppColors.primary),
              const SizedBox(height: 8),
              Text(label,
                  style: const TextStyle(
                      fontSize: 15, color: AppColors.primary)),
            ],
          ),
        ),
      ),
    );
  }

  /// 흰 카드 안에 [아이콘 / 제목·설명 / >] 줄들
  Widget _buildMenuList(List<_Option> options) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: options[i].onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppColors.iconBox,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(options[i].icon, color: AppColors.text),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(options[i].label,
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 3),
                          Text(options[i].description,
                              style: const TextStyle(
                                  fontSize: 13, color: AppColors.subText)),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: AppColors.subText),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Option {
  final IconData icon;
  final String label;
  final String description;
  final VoidCallback onTap;
  const _Option(this.icon, this.label, this.description, this.onTap);
}
