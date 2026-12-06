// ─────────────────────────────────────────────
// lib/screens/people_screen.dart : 첫 화면, "누구와 정산할까요?"
//
// 화면 클래스: PeopleScreen / 실제 코드가 있는 State 클래스: _PeopleScreenState
//
// [사용자가 하는 일]
//   - 이름을 입력해서 정산할 사람을 추가한다           → _addPerson()
//   - 참여자 줄을 밀어서 삭제한다                     → _removePerson()
//   - 저장된 그룹 카드를 눌러 멤버를 한 번에 고른다     → _openGroup()
//     ('N명 선택 완료'를 눌러야만 반영되고, 창을 그냥 닫으면 아무것도 안 바뀜)
//   - 그룹 만들기·이름 바꾸기·삭제                    → _createGroup(), _renameGroup(), _deleteGroup()
//   - 내 이름 바꾸기                                 → _renameMe()
//   - 'N명으로 정산하기' 버튼을 누르면 다음 화면으로    → _goNext()
//
// [중요한 변수]
//   _people (List<String>) : 정산 참여자 목록.
//     다음 화면에 복사하지 않고 같은 리스트를 넘겨서,
//     뒤 화면에서 사람을 추가해도 돌아오면 여기에도 보인다.
//   _groups (List<FavoriteGroup>) : 저장된 그룹 목록 (가로 스크롤로 표시)
//
// [다음 화면] _goNext() → InputMethodScreen(입력 방식 선택)
// ─────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../models/favorite_group.dart';
import '../models/receipt_draft.dart';
import '../services/me.dart';
import '../services/favorites_storage.dart';
import '../theme.dart';
import 'input_method_screen.dart';

/// 정산하는 본인. 항상 목록에 포함되고 삭제할 수 없음
/// 지금 설정된 내 이름 (기본 '나', 목록에서 탭해서 바꿀 수 있음)
String get kMe => Me.name;

/// ① 누구랑 정산할지 고르는 화면
class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final _storage = FavoritesStorage();
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();

  final List<String> _people = [kMe];
  List<FavoriteGroup> _groups = [];

  @override
  void initState() {
    super.initState();
    _loadGroups();
    _controller.addListener(() => setState(() {})); // [추가] 버튼 활성/비활성 갱신
  }

  Future<void> _loadGroups() async {
    final groups = await _storage.loadGroups();
    if (!mounted) return;
    setState(() => _groups = groups);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ───────────── 인원 추가 / 삭제 ─────────────

  void _addPerson() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    if (_people.contains(name)) {
      _showSnack('"$name"은(는) 이미 추가되어 있어요');
      return;
    }
    setState(() => _people.add(name));
    _controller.clear();
    _focusNode.requestFocus(); // 키보드 유지해서 연속 입력
    _scrollToBottom();
  }

  void _removePerson(String name) {
    setState(() => _people.remove(name));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  // ───────────── 그룹 ─────────────

  /// 이 사람이 하나 이상의 그룹에 들어가 있는지 (별 색칠 여부)
  bool _isInAnyGroup(String name) =>
      _groups.any((g) => g.members.contains(name));

  /// [그룹 생성]: 이름만 정해서 빈 그룹을 만듦
  Future<FavoriteGroup?> _createGroup() async {
    final nameController = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('그룹 만들기'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(hintText: '예: 대학동기'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(context, nameController.text),
              child: const Text('만들기')),
        ],
      ),
    );

    final name = input?.trim() ?? '';
    if (name.isEmpty) return null;
    if (_groups.any((g) => g.name == name)) {
      _showSnack('"$name" 그룹이 이미 있어요');
      return null;
    }

    final group = FavoriteGroup(name: name, members: <String>[]);
    setState(() => _groups.add(group));
    await _storage.saveGroups(_groups);

    return group;
  }

  /// [+ 그룹 만들기]: 만든 뒤 바로 그룹 창 열기 (멤버 추가)
  Future<void> _createAndOpenGroup() async {
    final g = await _createGroup();
    if (g != null && mounted) await _openGroup(g);
  }

  /// 그룹 카드를 누르면: 이번 정산에 참여할 멤버 고르기
  /// - 처음엔 지금 참여자 목록에 있는 멤버가 선택돼 있음
  /// - [선택 완료]를 누르면 선택한 멤버는 참여자에 넣고, 선택을 푼 멤버는 뺌
  Future<void> _openGroup(FavoriteGroup group) async {
    final selected = group.members.where(_people.contains).toSet();

    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheet) {
          final allSelected = group.members.isNotEmpty &&
              selected.length == group.members.length;

          // 그룹에 새 멤버 넣기 (바로 저장, 이번 정산에도 선택)
          Future<void> addMember() async {
            final name = await _askName(
                title: '그룹에 멤버 추가', hint: '예: 홍길동', action: '추가');
            if (name == null || name == kMe) return;
            if (group.members.contains(name)) {
              setSheet(() => selected.add(name));
              return;
            }
            setSheet(() {
              group.members.add(name);
              selected.add(name);
            });
            setState(() {});
            await _storage.saveGroups(_groups);
          }

          // 그룹에서 멤버 빼기 (왼쪽으로 밀기)
          Future<void> removeMember(String name) async {
            setSheet(() {
              group.members.remove(name);
              selected.remove(name);
            });
            setState(() {});
            await _storage.saveGroups(_groups);
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 그룹 이름 + 그룹 관리
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.secondary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.groups_outlined,
                              color: AppColors.primary),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(group.name,
                                  style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold)),
                              Text('그룹 멤버 ${group.members.length}명',
                                  style: const TextStyle(
                                      fontSize: 13, color: AppColors.subText)),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () =>
                              Navigator.pop(sheetContext, 'manage'),
                          child: const Text('그룹 관리'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Text('이번 정산에 참여할 사람을 선택해 주세요.',
                        style: TextStyle(fontSize: 13, color: AppColors.text)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Text('${selected.length}명 선택',
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary)),
                        const Spacer(),
                        if (group.members.isNotEmpty)
                          TextButton(
                            onPressed: () => setSheet(() {
                              if (allSelected) {
                                selected.clear();
                              } else {
                                selected.addAll(group.members);
                              }
                            }),
                            child: Text(allSelected ? '전체 해제' : '전체 선택'),
                          ),
                      ],
                    ),

                    // 멤버 목록 (많으면 스크롤)
                    if (group.members.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Text('아직 멤버가 없어요. 아래에서 추가해 주세요',
                              style: TextStyle(color: AppColors.subText)),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            for (final m in group.members)
                              Dismissible(
                                key: ValueKey('${group.name}-$m'),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 20),
                                  decoration: BoxDecoration(
                                    color: Colors.red.shade50,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                ),
                                onDismissed: (_) => removeMember(m),
                                child: _buildMemberRow(
                                  m,
                                  selected.contains(m),
                                  () => setSheet(() {
                                    if (!selected.remove(m)) selected.add(m);
                                  }),
                                ),
                              ),
                          ],
                        ),
                      ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Divider(height: 1),
                    ),

                    // 그룹에 멤버 추가
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: TextButton.icon(
                        onPressed: addMember,
                        icon: const Icon(Icons.person_add_alt_outlined,
                            size: 20),
                        label: const Text('그룹에 멤버 추가'),
                        style: TextButton.styleFrom(
                          backgroundColor: AppColors.iconBox,
                          foregroundColor: AppColors.primary,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // 선택 완료
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, 'done'),
                        child: Text(
                          selected.isEmpty
                              ? '선택 완료'
                              : '${selected.length}명 선택 완료',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    if (!mounted) return;
    if (action == 'manage') {
      await _groupMenu(group);
      return;
    }
    if (action != 'done') return; // 창을 그냥 내리면 아무것도 안 바뀜

    setState(() {
      for (final m in group.members) {
        if (selected.contains(m) && !_people.contains(m)) _people.add(m);
        if (!selected.contains(m) && m != kMe) _people.remove(m);
      }
    });
  }

  /// 그룹 창의 멤버 한 줄 (선택하면 배경색 + 체크)
  Widget _buildMemberRow(String name, bool isSelected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: isSelected
            ? AppColors.secondary.withOpacity(0.55)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                PersonAvatar(name: name, size: 38),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(name,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600)),
                ),
                Icon(
                  isSelected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: isSelected ? AppColors.text : AppColors.border,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 이름 하나 입력 받는 창 (그룹 멤버 추가 등)
  Future<String?> _askName({
    required String title,
    required String hint,
    required String action,
  }) async {
    final controller = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 10,
          decoration: InputDecoration(hintText: hint, counterText: ''),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: Text(action)),
        ],
      ),
    );
    final name = input?.trim() ?? '';
    return name.isEmpty ? null : name;
  }

  /// 그룹 카드를 꾹 누르거나 [그룹 관리]: [편집] [삭제] 메뉴
  Future<void> _groupMenu(FavoriteGroup group) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(group.name,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('편집'),
              subtitle: const Text('그룹 이름 바꾸기'),
              onTap: () => Navigator.pop(sheetContext, 'edit'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('삭제', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(sheetContext, 'delete'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (!mounted) return;
    if (action == 'edit') await _renameGroup(group);
    if (action == 'delete') await _deleteGroup(group);
  }

  /// 그룹 이름 바꾸기
  Future<void> _renameGroup(FavoriteGroup group) async {
    final controller = TextEditingController(text: group.name);
    final input = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('그룹 이름 변경'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(hintText: '새 그룹 이름'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('변경')),
        ],
      ),
    );

    final newName = input?.trim() ?? '';
    if (newName.isEmpty || newName == group.name) return;
    if (_groups.any((g) => g.name == newName)) {
      _showSnack('"$newName" 그룹이 이미 있어요');
      return;
    }
    final index = _groups.indexOf(group);
    if (index == -1) return;
    setState(() {
      _groups[index] = FavoriteGroup(name: newName, members: group.members);
    });
    await _storage.saveGroups(_groups);
    _showSnack('그룹 이름을 "$newName"(으)로 바꿨어요');
  }

  /// 그룹 삭제 (꾹 누른 메뉴에서 호출)
  Future<void> _deleteGroup(FavoriteGroup group) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('"${group.name}" 그룹을 삭제할까요?'),
        content: group.members.isEmpty
            ? null
            : Text('멤버: ${group.members.join(', ')}'),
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
    setState(() => _groups.remove(group));
    await _storage.saveGroups(_groups);
  }

  /// ☆를 누르면: 이 사람을 넣을 그룹을 고르는 바텀시트
  Future<void> _openGroupPicker(String person) async {
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          Future<void> toggle(FavoriteGroup g, bool add) async {
            setState(() {
              if (add) {
                g.members.add(person);
              } else {
                g.members.remove(person);
              }
            });
            setSheetState(() {});
            await _storage.saveGroups(_groups);
          }

          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text('"$person"을(를) 넣을 그룹',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                ),
                if (_groups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    child: Text('아직 그룹이 없어요. 먼저 그룹을 만들어 주세요.',
                        style: TextStyle(color: Colors.grey)),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final g in _groups)
                        CheckboxListTile(
                          value: g.members.contains(person),
                          title: Text(g.name),
                          subtitle: Text(g.members.isEmpty
                              ? '멤버 없음'
                              : g.members.join(', ')),
                          onChanged: (v) => toggle(g, v ?? false),
                        ),
                    ],
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('새 그룹 만들기'),
                  onTap: () async {
                    final g = await _createGroup();
                    if (g != null) await toggle(g, true); // 새 그룹에 바로 넣기
                  },
                ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  // ───────────── 내 이름 바꾸기 ─────────────

  Future<void> _renameMe() async {
    final oldName = kMe;
    final controller = TextEditingController(text: oldName == '나' ? '' : oldName);
    final input = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('내 이름'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('정산 메시지에 이 이름으로 나와요',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 10,
              decoration: const InputDecoration(hintText: '예: 홍길동'),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('저장')),
        ],
      ),
    );

    final newName = input?.trim() ?? '';
    if (newName.isEmpty || newName == oldName) return;
    if (_people.contains(newName)) {
      _showSnack('"$newName"은(는) 이미 목록에 있어요');
      return;
    }

    await Me.save(newName);
    setState(() {
      final i = _people.indexOf(oldName);
      if (i != -1) _people[i] = newName;
    });
    // 작성 중인 영수증에 지정된 이름도 같이 바꾸기
    final draftItems = DraftStore.current?.items;
    if (draftItems != null) {
      for (final it in draftItems) {
        if (it.assigned.remove(oldName)) it.assigned.add(newName);
      }
    }
    _showSnack('내 이름을 "$newName"(으)로 바꿨어요');
  }

  // ───────────── 기타 ─────────────

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
      ));
  }

  Future<void> _goNext() async {
    FocusScope.of(context).unfocus();
    // 같은 목록을 넘겨서, 다음 화면에서 사람을 추가해도 여기에 반영되게 함
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InputMethodScreen(people: _people),
      ),
    );
    if (mounted) setState(() {}); // 돌아오면 추가된 사람 표시
  }

  // ───────────── 화면 ─────────────

  /// 이번 참여자 중에 이 그룹 멤버가 있으면 카드를 강조
  bool _isGroupActive(FavoriteGroup g) => g.members.any(_people.contains);

  @override
  Widget build(BuildContext context) {
    final canProceed = _people.length >= 2;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                children: [
                  const Text('누구와 정산할까요?',
                      style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: AppColors.text)),
                  const SizedBox(height: 6),
                  const Text('함께 결제한 사람들을 추가해 주세요.',
                      style: TextStyle(fontSize: 14, color: AppColors.subText)),
                  const SizedBox(height: 24),
                  _buildGroupHeader(),
                  const SizedBox(height: 8),
                  _buildGroupGrid(),
                  const SizedBox(height: 16),
                  _buildInputRow(),
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      const Text('정산 참여자',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 8),
                      Text('${_people.length}명',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildPeopleCard(),
                ],
              ),
            ),
            _buildNextButton(canProceed),
          ],
        ),
      ),
    );
  }

  /// "저장된 그룹" + [+ 그룹 만들기]
  Widget _buildGroupHeader() {
    return Row(
      children: [
        const Text('저장된 그룹',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        const Spacer(),
        TextButton(
          onPressed: _createAndOpenGroup,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: const Size(0, 32),
          ),
          child: const Text('+ 그룹 만들기'),
        ),
      ],
    );
  }

  /// 저장된 그룹 카드 (가로 한 줄, 옆으로 밀기)
  Widget _buildGroupGrid() {
    if (_groups.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: const Text(
          '자주 같이 정산하는 사람들을 그룹으로 저장해 두면\n다음부터 한 번에 고를 수 있어요.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, height: 1.5, color: AppColors.subText),
        ),
      );
    }

    // 한 줄로 두고 옆으로 밀어서 보기 (그룹이 늘어나도 높이 그대로)
    // 카드 너비를 화면의 약 2.3분의 1로 해서, 3번째 카드가 살짝 보여 밀 수 있다는 걸 알려줌
    return LayoutBuilder(
      builder: (context, constraints) {
        final cardWidth = (constraints.maxWidth - 10) / 2.3;
        return SizedBox(
          height: 78,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: _groups.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, i) => SizedBox(
              width: cardWidth,
              child: _buildGroupCard(_groups[i]),
            ),
          ),
        );
      },
    );
  }

  /// 그룹 카드 하나. 탭: 멤버 고르기 / 꾹: 이름 변경·삭제
  Widget _buildGroupCard(FavoriteGroup g) {
    final active = _isGroupActive(g);
    return Material(
      color: active ? AppColors.secondary : AppColors.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _openGroup(g),
        onLongPress: () => _groupMenu(g),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: active ? Colors.transparent : AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  const Icon(Icons.groups_outlined,
                      size: 18, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(g.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold)),
                  ),
                  const Icon(Icons.chevron_right,
                      size: 20, color: AppColors.primary),
                ],
              ),
              const SizedBox(height: 6),
              Text('멤버 ${g.members.length}명',
                  style:
                      const TextStyle(fontSize: 13, color: AppColors.subText)),
            ],
          ),
        ),
      ),
    );
  }

  /// 참여자 이름 입력 + [+ 추가]
  Widget _buildInputRow() {
    final enabled = _controller.text.trim().isNotEmpty;
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            focusNode: _focusNode,
            maxLength: 10,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _addPerson(), // 키보드 엔터로 추가
            decoration: const InputDecoration(
              hintText: '참여자 이름 입력',
              counterText: '',
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: enabled ? _addPerson : null,
            child: const Text('+ 추가'),
          ),
        ),
      ],
    );
  }

  /// 정산 참여자 목록 (흰 카드 하나에 줄로 구분)
  Widget _buildPeopleCard() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          for (var i = 0; i < _people.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, indent: 16, endIndent: 16),
            _buildPersonRow(_people[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildPersonRow(String name) {
    final isMe = name == kMe;
    final inGroup = _isInAnyGroup(name);

    return InkWell(
      onTap: isMe ? _renameMe : null, // 내 줄을 누르면 이름 바꾸기
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          children: [
            PersonAvatar(name: name, isMe: isMe),
            const SizedBox(width: 12),
            Flexible(
              child: Text(name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.bold)),
            ),
            if (isMe && name != '나') ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.secondary,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text('나',
                    style: TextStyle(fontSize: 11, color: AppColors.primary)),
              ),
            ],
            const Spacer(),
            if (isMe)
              IconButton(
                tooltip: '내 이름 바꾸기',
                onPressed: _renameMe,
                icon: const Icon(Icons.edit_outlined,
                    size: 18, color: AppColors.subText),
              )
            else ...[
              IconButton(
                tooltip: '그룹에 넣기',
                onPressed: () => _openGroupPicker(name),
                icon: Icon(
                  inGroup ? Icons.star_rounded : Icons.star_border_rounded,
                  color: Colors.amber.shade600,
                ),
              ),
              IconButton(
                tooltip: '삭제',
                onPressed: () => _removePerson(name),
                icon: const Icon(Icons.close,
                    size: 20, color: AppColors.subText),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 하단 고정 [N명으로 정산하기 →]
  Widget _buildNextButton(bool enabled) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: FilledButton(
          onPressed: enabled ? _goNext : null,
          child: enabled
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${_people.length}명으로 정산하기',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 6),
                    const Icon(Icons.arrow_forward, size: 18),
                  ],
                )
              : const Text('함께할 사람을 추가해 주세요',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        ),
      ),
    );
  }
}
