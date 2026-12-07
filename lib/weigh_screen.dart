import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'do_am_ca_phe.dart';
import 'history_screen.dart';
import 'models.dart';
import 'receipt_screen.dart';
import 'settings.dart';
import 'theme.dart';
import 'utils.dart';
import 'weight_cell.dart';

class WeighScreen extends StatefulWidget {
  final int id; // 0 = Cà tươi, 1 = Cà nhân
  final int currentTab;
  final ValueChanged<int> onTab;

  const WeighScreen({
    super.key,
    required this.id,
    required this.currentTab,
    required this.onTab,
  });

  @override
  State<WeighScreen> createState() => _WeighScreenState();
}

class _WeighScreenState extends State<WeighScreen> {
  final List<Block> blocks = [Block()];
  final tareCtrl = TextEditingController();
  final bagTareCtrl = TextEditingController();
  final doCtrl = TextEditingController();
  final tapCtrl = TextEditingController();
  final priceCtrl = TextEditingController();
  final _scrollController = ScrollController(); // For auto-scroll to focused block

  Timer? _saveTimer;
  Timer? _draftSaveTimer;
  int _autoNextDigits = 2;
  
  // Timestamp-based debounce per cell (milliseconds since epoch)
  final Map<String, int> _lastAutoAdvanceTime = {};

  static const _draftKeyPrefix = 'draft_';
  bool _hasUnsavedDraft = false;

  static const numberKeyboard = TextInputType.numberWithOptions(decimal: true);

  bool get isNhan => widget.id == 1;
  String get partName => kindNames[widget.id];
  Color get mainColor => kindColor(widget.id);
  Color get darkColor => kindDark(widget.id);

  @override
  void initState() {
    super.initState();
    _restoreSettings();
    _loadDraft();
    // Only auto-focus first cell on iOS web (where programmatic focus is needed)
    // On Android web and native, TextField handles focus on tap
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.id == 0 && blocks.isNotEmpty) {
        final isIOSWeb = kIsWeb && 
            (defaultTargetPlatform == TargetPlatform.iOS);
        if (isIOSWeb) {
          blocks[0].nodes[0].requestFocus();
        }
      }
    });
  }

  WeighSettings get _settings => WeighSettings(
    tareText: tareCtrl.text,
    bagTareText: bagTareCtrl.text,
    doAmText: doCtrl.text,
    tapText: tapCtrl.text,
    priceText: priceCtrl.text,
    autoNextText: '$_autoNextDigits',
  );

  Future<void> _restoreSettings() async {
    final s = await SettingsStore.load(widget.id);
    if (!mounted) return;
    setState(() {
      if (tareCtrl.text.isEmpty) tareCtrl.text = s.tareText;
      if (bagTareCtrl.text.isEmpty) bagTareCtrl.text = s.bagTareText;
      if (doCtrl.text.isEmpty) doCtrl.text = s.doAmText;
      if (tapCtrl.text.isEmpty) tapCtrl.text = s.tapText;
      if (priceCtrl.text.isEmpty) priceCtrl.text = s.priceText;
      _autoNextDigits = int.tryParse(s.autoNextText) ?? 2;
    });
  }

  void _persistSettingsSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _persistSettings);
  }

  void _persistSettings() {
    SettingsStore.save(widget.id, _settings);
  }

  // ----- Draft Management -----
  Future<void> _loadDraft() async {
    final prefs = await SharedPreferences.getInstance();
    final draftJson = prefs.getString('$_draftKeyPrefix${widget.id}');
    if (draftJson != null && draftJson.isNotEmpty) {
      final map = jsonDecode(draftJson) as Map<String, dynamic>;
      final cells = (map['cells'] as List).map((e) => (e as num).toDouble()).toList();
      _restoreBlocksFromCells(cells);
      tareCtrl.text = map['tare']?.toString() ?? '';
      bagTareCtrl.text = map['bagTare']?.toString() ?? '';
      doCtrl.text = map['doAm']?.toString() ?? '';
      tapCtrl.text = map['tap']?.toString() ?? '';
      priceCtrl.text = map['price']?.toString() ?? '';
      setState(() => _hasUnsavedDraft = true);
    }
  }

  void _saveDraftSoon() {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 800), _saveDraft);
  }

  Future<void> _saveDraft() async {
    if (blocks.every((b) => b.count == 0) &&
        tareCtrl.text.isEmpty && bagTareCtrl.text.isEmpty &&
        doCtrl.text.isEmpty && tapCtrl.text.isEmpty && priceCtrl.text.isEmpty) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final cells = blocks.expand((b) => b.values).toList();
    final map = {
      'cells': cells,
      'tare': tareCtrl.text,
      'bagTare': bagTareCtrl.text,
      'doAm': doCtrl.text,
      'tap': tapCtrl.text,
      'price': priceCtrl.text,
      'timestamp': DateTime.now().toIso8601String(),
    };
    await prefs.setString('$_draftKeyPrefix${widget.id}', jsonEncode(map));
    _hasUnsavedDraft = true;
  }

  Future<void> _clearDraft() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_draftKeyPrefix${widget.id}');
    _hasUnsavedDraft = false;
  }

  void _restoreBlocksFromCells(List<double> cells) {
    final oldBlocks = List<Block>.from(blocks);
    blocks.clear();

    int blockCount = (cells.length / Block.size).ceil();
    if (blockCount == 0) blockCount = 1;

    for (int b = 0; b < blockCount; b++) {
      final block = Block();
      for (int i = 0; i < Block.size; i++) {
        final idx = b * Block.size + i;
        if (idx < cells.length && cells[idx] > 0) {
          block.ctrls[i].text = fmtNum(cells[idx]);
        }
      }
      blocks.add(block);
    }

    for (final b in oldBlocks) {
      b.dispose();
    }
  }

  // ----- Computed Values -----
  int get bagCount => blocks.fold(0, (s, b) => s + b.count);
  double get grossTotal => blocks.fold(0.0, (s, b) => s + b.total);

  double get doAmInput => isNhan ? parseNumber(doCtrl.text) : 0;
  double get doPercent => isNhan ? phanTramTruTheoDoAm(doAmInput) : 0;

  String get _moTaTruDo {
    if (doCtrl.text.trim().isEmpty) {
      return 'Nhập độ ẩm, app tự tra bảng để trừ độ';
    }
    if (doAmInput > doAmToiDaTraBang) {
      return 'Vượt 25 độ, áp mức trừ tối đa ${fmtPct(phanTramTruToiDa)}%';
    }
    return 'Trừ độ ${fmtPct(doPercent)}% = ${fmtKg(calc.doKg)} kg';
  }

  double get tapPercent => isNhan ? parseNumber(tapCtrl.text) : 0;
  int? get tareBagsInput => bagTareCtrl.text.trim().isEmpty
      ? null
      : parseNumber(bagTareCtrl.text).round();

  Calc get calc => Calc(
    gross: grossTotal,
    bags: bagCount,
    tarePerBag: parseNumber(tareCtrl.text),
    tareBags: tareBagsInput,
    doPct: doPercent,
    tapPct: tapPercent,
    price: parseNumber(priceCtrl.text),
  );

  // ----- Event Handlers -----
  void _onChanged() {
    setState(() {
      // Check if last column is full
      if (blocks.last.lastColFull) {
        blocks.add(Block());
      }
    });
    _saveDraftSoon();
    _persistSettingsSoon();
  }

  void _focusNext(int bi, int i) {
    FocusNode? next;
    int nextBlockIndex = bi;
    
    if (i + 1 < Block.size) {
      next = blocks[bi].nodes[i + 1];
    } else if (bi + 1 < blocks.length) {
      // Move to next block
      next = blocks[bi + 1].nodes[0];
      nextBlockIndex = bi + 1;
    } else if (i == Block.size - 1) {
      // At end of last block - auto add new block and focus it
      setState(() {
        blocks.add(Block());
      });
      nextBlockIndex = bi + 1;
      // Wait for the new block to be built before requesting focus
      WidgetsBinding.instance.addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && nextBlockIndex < blocks.length) {
            _scrollToBlock(nextBlockIndex);
            blocks[nextBlockIndex].nodes[0].requestFocus();
          }
        });
      });
      return;
    }
    
    // If moving to a new block, scroll to it
    if (nextBlockIndex != bi) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToBlock(nextBlockIndex);
        next?.requestFocus();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => next?.requestFocus());
    }
  }

  void _handleEditingComplete(int bi, int i) {
    // Small delay to ensure text is fully committed to controller
    Future.delayed(const Duration(milliseconds: 50), () {
      if (!mounted) return;
      _checkAndAutoAdvance(bi, i);
    });
  }

  void _checkAndAutoAdvance(int bi, int i) {
    if (_autoNextDigits < 2) return;
    final text = blocks[bi].ctrls[i].text.trim();
    // EXACT match required
    if (text.length != _autoNextDigits) return;
    if (text.contains('.') || text.contains(',')) return;
    if (parseNumber(text) <= 0) return;
    
    // Timestamp-based debounce: 500ms minimum between auto-advances per cell
    final cellKey = '$bi-$i';
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastTime = _lastAutoAdvanceTime[cellKey] ?? 0;
    if (now - lastTime < 500) return;
    _lastAutoAdvanceTime[cellKey] = now;
    
    // Advance to next cell/block - _focusNext handles block transitions
    _focusNext(bi, i);
  }

  void _scheduleAutoAdvanceOnDigitCount(int bi, int i) {
    // Called from onChanged while typing - check if exact digit count reached
    if (_autoNextDigits < 2) return;
    final text = blocks[bi].ctrls[i].text.trim();
    if (text.length != _autoNextDigits) return;
    if (text.contains('.') || text.contains(',')) return;
    if (parseNumber(text) <= 0) return;
    
    // Debounce to prevent rapid firing during typing
    final cellKey = '$bi-$i';
    final now = DateTime.now().millisecondsSinceEpoch;
    final lastTime = _lastAutoAdvanceTime[cellKey] ?? 0;
    if (now - lastTime < 800) return;  // Longer debounce for typing-based advance
    _lastAutoAdvanceTime[cellKey] = now;
    
    // Advance immediately
    _focusNext(bi, i);
  }

  void _scrollToBlock(int blockIndex) {
    if (!_scrollController.hasClients) return;
    // Estimate position: each block ~300px, plus headers
    final double estimatedOffset = blockIndex * 320.0;
    _scrollController.animateTo(
      estimatedOffset.clamp(0.0, _scrollController.position.maxScrollExtent),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  void _addBlock() => setState(() => blocks.add(Block()));

  void _clearGrid() {
    final old = List<Block>.from(blocks);
    setState(() {
      blocks.clear();
      blocks.add(Block());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final b in old) {
        b.dispose();
      }
    });
    _clearDraft();
    _lastAutoAdvanceTime.clear();
  }

  void _resetSettings() {
    setState(() {
      tareCtrl.clear();
      bagTareCtrl.clear();
      doCtrl.clear();
      tapCtrl.clear();
      priceCtrl.clear();
    });
    _persistSettings();
  }

  void _startNewTicket() {
    _clearGrid();
    _resetSettings();
    _clearDraft();
    _lastAutoAdvanceTime.clear();
  }

  Future<void> _confirmReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Làm lại từ đầu?'),
        content: Text(
          'Toàn bộ số cân của phần $partName sẽ bị xóa và các thông số '
          'cài đặt (bì, số bao, độ ẩm, tạp, đơn giá) về 0.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xóa hết'),
          ),
        ],
      ),
    );
    if (ok == true) _startNewTicket();
  }

  // ----- Settings Sheet -----
  InputDecoration _dec(String label, {String? helper, IconData? icon}) =>
      InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 2,
        prefixIcon: icon == null
            ? null
            : Icon(icon, size: 18, color: kInk2),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 38,
          minHeight: 0,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(rCell),
          borderSide: BorderSide(color: mainColor, width: 2),
        ),
      );

  Widget _field(
    TextEditingController c,
    String label, {
    required VoidCallback onChanged,
    String? helper,
    IconData? icon,
    TextInputType? keyboard,
    List<TextInputFormatter>? formatters,
  }) {
    return TextField(
      controller: c,
      keyboardType: keyboard ?? numberKeyboard,
      inputFormatters: formatters,
      style: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: kInk,
        fontFeatures: kTabular,
      ),
      decoration: _dec(label, helper: helper, icon: icon),
      onChanged: (_) => onChanged(),
    );
  }

  void _openSettings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void changed() {
            setSheetState(() {});
            setState(() {});
            _persistSettingsSoon();
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SheetHandle(),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: mainColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(rCell),
                        ),
                        child: Icon(Icons.tune, size: 20, color: mainColor),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Cài đặt',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: kInk,
                              ),
                            ),
                            Text(
                              partName,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: kInk2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Pill('Số mạ đã nhập: $bagCount', color: mainColor),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const SectionLabel('Trọng lượng'),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _field(
                          tareCtrl,
                          'Bì mỗi bao (kg)',
                          onChanged: changed,
                          icon: Icons.inventory_2_outlined,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _field(
                          bagTareCtrl,
                          'Số bao bì để trừ',
                          onChanged: changed,
                          helper: 'Để trống = bằng số bao đã cân',
                          icon: Icons.layers_outlined,
                          keyboard: TextInputType.number,
                          formatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (isNhan) ...[
                    const SizedBox(height: 18),
                    const SectionLabel('Chất lượng'),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _field(
                            doCtrl,
                            'Độ ẩm (%)',
                            onChanged: changed,
                            helper: _moTaTruDo,
                            icon: Icons.water_drop_outlined,
                            formatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'[0-9.,]'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _field(
                            tapCtrl,
                            'Trừ tạp (%)',
                            onChanged: changed,
                            icon: Icons.filter_alt_outlined,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Trừ độ tự tra bảng theo độ ẩm (bảng 15 tới 25 độ).',
                      style: TextStyle(fontSize: 12, color: kInk2),
                    ),
                  ],
                  const SizedBox(height: 18),
                  const SectionLabel('Đơn giá'),
                  const SizedBox(height: 10),
                  _field(
                    priceCtrl,
                    'Đơn giá (đ/kg)',
                    onChanged: changed,
                    icon: Icons.sell_outlined,
                    keyboard: numberKeyboard,
                  ),
                  const SizedBox(height: 18),
                  const SectionLabel('Cách nhập'),
                  const SizedBox(height: 10),
                  const Text(
                    'Tự xuống ô sau khi nhập đủ:',
                    style: TextStyle(fontSize: 13, color: kInk2),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final lua in const <int, String>{
                        0: 'Tắt',
                        2: '2 số',
                        3: '3 số',
                        4: '4 số',
                      }.entries)
                        ChoiceChip(
                          label: Text(lua.value),
                          selected: _autoNextDigits == lua.key,
                          selectedColor: mainColor.withValues(alpha: 0.12),
                          side: BorderSide(
                            color: _autoNextDigits == lua.key
                                ? mainColor.withValues(alpha: 0.45)
                                : kLine,
                          ),
                          labelStyle: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: _autoNextDigits == lua.key
                                ? darkColor
                                : kInk,
                          ),
                          onSelected: (_) {
                            setSheetState(() => _autoNextDigits = lua.key);
                            setState(() {});
                            _persistSettingsSoon();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: mainColor),
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Xong'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Ticket _buildTicket() {
    final used = blocks.where((b) => b.count > 0);
    final now = DateTime.now();
    return Ticket(
      id: now.microsecondsSinceEpoch.toString(),
      kind: widget.id,
      customer: '',
      note: '',
      time: now,
      cells: [for (final b in used) ...b.values],
      tarePerBag: parseNumber(tareCtrl.text),
      tareBags: tareBagsInput,
      doPct: doPercent,
      doAm: doAmInput,
      tapPct: tapPercent,
      price: parseNumber(priceCtrl.text),
    );
  }

  Future<void> _calculate() async {
    FocusScope.of(context).unfocus();
    if (bagCount == 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Chưa có số cân nào')));
      return;
    }
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ReceiptScreen(ticket: _buildTicket(), isDraft: true),
      ),
    );
    if (saved == true) _startNewTicket();
  }

  @override
  void dispose() {
    _draftSaveTimer?.cancel();
    _saveDraft();
    _saveTimer?.cancel();
    _scrollController.dispose();
    _persistSettings();
    for (final b in blocks) {
      b.dispose();
    }
    tareCtrl.dispose();
    bagTareCtrl.dispose();
    doCtrl.dispose();
    tapCtrl.dispose();
    priceCtrl.dispose();
    super.dispose();
  }

  // ----- UI -----
  @override
  Widget build(BuildContext context) {
    final isWeb = kIsWeb;
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final isKeyboardOpen = keyboardHeight > 0;
    
    return Scaffold(
      backgroundColor: kBg,
      appBar: _appBar(),
      // Always allow system to handle keyboard on all platforms
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _summaryStrip(),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  // Only unfocus on actual scroll drag, not on tap
                  if (notification is ScrollStartNotification &&
                      notification.dragDetails != null) {
                    FocusScope.of(context).unfocus();
                  }
                  return false;
                },
                child: ListView(
                  controller: _scrollController,
                  // Always provide enough bottom padding to reach result bar
                  padding: EdgeInsets.fromLTRB(
                    6, 
                    1, 
                    6, 
                    100, // Fixed large bottom padding ensures full scroll access
                  ),
                  // Only dismiss keyboard on drag, NOT on tap
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  children: [
                    _hintSlot(),
                    for (int bi = 0; bi < blocks.length; bi++) _blockCard(bi),
                    // Extra spacer for web keyboard
                    if (isWeb && isKeyboardOpen)
                      SizedBox(height: keyboardHeight + 20),
                  ],
                ),
              ),
            ),
            _resultBar(),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _appBar() {
    return AppBar(
      backgroundColor: mainColor,
      foregroundColor: Colors.white,
      titleSpacing: 14,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(11),
            ),
            child: const Icon(Icons.coffee_outlined, size: 19, color: Colors.white),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'CÂN CÀ PHÊ',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.6,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                ),
                Text(
                  partName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Lịch sử và thống kê',
          icon: const Icon(Icons.history, size: 22),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const HistoryScreen()),
          ),
        ),
        IconButton(
          tooltip: 'Thêm khối mới',
          onPressed: _addBlock,
          icon: Stack(
            alignment: Alignment.center,
            children: [
              const Icon(Icons.layers_outlined, size: 23),
              Text(
                '${blocks.length}',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
        PopupMenuButton<String>(
          tooltip: 'Tùy chọn',
          icon: const Icon(Icons.more_vert, size: 22),
          onSelected: (v) {
            if (v == 'settings') _openSettings();
            if (v == 'reset') _confirmReset();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'settings', child: Text('Cài đặt')),
            PopupMenuItem(value: 'reset', child: Text('Xóa số cân')),
          ],
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(50),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: Container(
            height: 40,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(rPill),
            ),
            child: Row(
              children: [_tabButton('CÀ TƯƠI', 0), _tabButton('CÀ NHÂN', 1)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabButton(String label, int i) {
    final selected = widget.currentTab == i;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTab(i),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(rPill),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: selected ? darkColor : Colors.white.withValues(alpha: 0.9),
            ),
          ),
        ),
      ),
    );
  }

  Widget _summaryStrip() {
    final c = calc;

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 1, 6, 0),
      child: Row(
        children: [
          MiniStat(
            icon: Icons.shopping_bag_outlined,
            label: 'MẠ',
            value: '${c.bags}',
          ),
          Container(
            width: 1,
            height: 12,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            color: kLine,
          ),
          MiniStat(
            icon: Icons.scale_outlined,
            label: 'TỔNG',
            value: fmtNum(c.gross),
            unit: 'kg',
          ),
          const Spacer(),
          if (c.tareTotal > 0)
            Pill(
              'Bì ${fmtNum(c.tareTotal)} kg',
              color: mainColor,
              filled: false,
            ),
        ],
      ),
    );
  }

  Widget _hintSlot() {
    final show = bagCount == 0 && blocks.any((b) => !b.collapsed);
    return AnimatedSize(
      duration: const Duration(milliseconds: 160),
      alignment: Alignment.topCenter,
      child: show
          ? _emptyHint()
          : const SizedBox(width: double.infinity, height: 0),
    );
  }

  Widget _emptyHint() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: AppCard(
        color: mainColor.withValues(alpha: 0.06),
        borderColor: mainColor.withValues(alpha: 0.18),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          children: [
            Icon(Icons.touch_app_outlined, size: 14, color: mainColor),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Nhập số cân từng bao. Cân xong bấm TÍNH TIỀN để xem phiếu.',
                style: TextStyle(fontSize: 10, color: kInk, height: 1.1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _blockCard(int bi) {
    final s = blocks[bi];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: kSurface,
        borderRadius: BorderRadius.circular(rCard),
        border: Border.all(color: kLine),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 4, 0),
            child: Row(
              children: [
                Text(
                  'Khối ${bi + 1}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: kInk,
                  ),
                ),
                const SizedBox(width: 4),
                Pill('${s.count}/25', color: mainColor),
                const Spacer(),
                IconButton(
                  tooltip: s.collapsed ? 'Mở rộng' : 'Thu gọn',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 26,
                    height: 26,
                  ),
                  icon: Icon(
                    s.collapsed ? Icons.expand_more : Icons.expand_less,
                    size: 18,
                    color: kInk2,
                  ),
                  onPressed: () => setState(() => s.collapsed = !s.collapsed),
                ),
              ],
            ),
          ),
          if (!s.collapsed) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(rPill),
                child: LayoutBuilder(
                  builder: (context, box) => Stack(
                    children: [
                      Container(height: 2, color: kTint),
                      Container(
                        height: 2,
                        width: box.maxWidth * (s.count / Block.size),
                        color: mainColor.withValues(alpha: 0.65),
                      ),
                    ],
                  ),
                ),
              ),
             ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (int c = 0; c < Block.cols; c++)
                        SizedBox(
                          width: 68,
                          child: Column(
                           mainAxisSize: MainAxisSize.min,
                           children: [
                             _columnHead(bi, c),
                             for (int r = 0; r < Block.rows; r++)
                               Padding(
                                 padding: const EdgeInsets.only(
                                   bottom: 1,
                                   left: 1,
                                   right: 1,
                                 ),
                                  child: WeightCell(
                                    controller: s.ctrls[c * Block.rows + r],
                                    node: s.nodes[c * Block.rows + r],
                                    accent: mainColor,
                                    autofocus:
                                        widget.id == 0 && bi == 0 && c == 0 && r == 0,
                                    onChanged: (_) {
                                      _onChanged();
                                      _scheduleAutoAdvanceOnDigitCount(bi, c * Block.rows + r);
                                    },
                                    onEditingComplete: () =>
                                        _handleEditingComplete(bi, c * Block.rows + r),
                                  ),
                               ),
                           ],
                         ),
                       ),
                   ],
                 ),
               ),
             ),
             _columnTotals(s),
          ],
          _blockFooter(s),
        ],
      ),
    );
  }

  Widget _columnHead(int bi, int c) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 0),
        decoration: BoxDecoration(
          color: kTint,
          borderRadius: BorderRadius.circular(rPill),
        ),
        child: Text(
          '${bi * Block.size + (c + 1) * Block.rows}',
          style: const TextStyle(
            fontSize: 8,
            fontWeight: FontWeight.w800,
            color: kInk2,
            fontFeatures: kTabular,
          ),
        ),
      ),
    );
  }

  Widget _columnTotals(Block s) {
    if (s.count == 0) return const SizedBox.shrink();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        margin: const EdgeInsets.fromLTRB(2, 0, 2, 0),
        padding: const EdgeInsets.symmetric(vertical: 3),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: kLine)),
        ),
        child: Row(
          children: List.generate(Block.cols, (c) {
            return SizedBox(
              width: 68,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    s.colTotal(c) > 0 ? fmtNum(s.colTotal(c)) : '',
                    maxLines: 1,
                    style: numStyle(24, color: kNavy),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _blockFooter(Block s) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 2, 4, 2),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: kLine)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Text(
            'Tổng khối',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w700,
              color: kInk2,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(width: 2),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(fmtNum(s.total), style: numStyle(28)),
                  const SizedBox(width: 3),
                  const Text(
                    'kg',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: kInk2,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          Pill('${s.count} mạ', color: mainColor),
        ],
      ),
    );
  }

  Widget _resultBar() {
    final c = calc;
    return Container(
      decoration: const BoxDecoration(
        color: kSurface,
        border: Border(top: BorderSide(color: kLine)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                flex: 5,
                child: _resultValue(
                  label: 'KHỐI LƯỢNG THỰC',
                  value: fmtKg(c.net),
                  unit: 'kg',
                  color: kNavy,
                ),
              ),
              Container(
                width: 1,
                height: 32,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                color: kLine,
              ),
              Expanded(
                flex: 6,
                child: _resultValue(
                  label: 'THÀNH TIỀN',
                  value: fmtMoney(c.amount),
                  unit: 'đ',
                  color: kOrange,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 44,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: darkColor,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  onPressed: _calculate,
                  child: const Text('TÍNH TIỀN'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _resultValue({
    required String label,
    required String value,
    required String unit,
    required Color color,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: labelStyle(size: 9), maxLines: 1),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(value, style: numStyle(26, color: color)),
              const SizedBox(width: 3),
              Text(
                unit,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: kInk2,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}