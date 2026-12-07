import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';
import 'utils.dart';

/// Ô nhập số cân dùng chung cho màn hình cân và màn hình sửa số cân.
///
/// Ô trống: nền xám nhạt. Có số: nền trắng, viền màu phần. Đang nhập: viền đậm 2px.
/// Viền focus do chính TextField vẽ, không rebuild theo focus, nhờ vậy bàn phím
/// ảo và con trỏ không bị ngắt giữa lúc nhập.
class WeightCell extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode node;
  final Color accent;
  final bool autofocus;
  final ValueChanged<String> onChanged;
  final VoidCallback onEditingComplete;

  const WeightCell({
    super.key,
    required this.controller,
    required this.node,
    required this.accent,
    required this.onChanged,
    required this.onEditingComplete,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = controller.text.trim();
    final filled = parseNumber(text) > 0;

    // Font to, ô rộng hơn
    const size = 20.0;

    return Container(
      height: 34,
      width: 68,  // Giảm từ 72 xuống 68
      decoration: BoxDecoration(
        color: filled ? kSurface : kTint,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: filled ? accent.withValues(alpha: 0.45) : kLine,
        ),
      ),
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            // Ensure focus on tap (especially important for iOS Safari web)
            node.requestFocus();
          },
          child: TextField(
            controller: controller,
            focusNode: node,
            autofocus: autofocus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.next,
            textAlign: TextAlign.center,
            cursorColor: accent,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            style: TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w700,
              color: kNavy,
              fontFeatures: kTabular,
            ),
            decoration: InputDecoration(
              isDense: true,
              filled: false,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: accent, width: 2),
              ),
            ),
            onChanged: onChanged,
            onEditingComplete: () {
              // Remove trailing zeros when editing completes
              _removeTrailingZeros(controller);
              onEditingComplete();
            },
          ),
        ),
      ),
    );
  }
}

/// Remove trailing zeros from decimal part
/// VD: "62.0" → "62", "62.50" → "62.5", "62." → "62"
void _removeTrailingZeros(TextEditingController controller) {
  final text = controller.text.trim();
  if (text.isEmpty) return;
  
  // Don't process if ends with decimal separator (still typing)
  if (text.endsWith('.') || text.endsWith(',')) return;
  
  String normalized = text.replaceAll(',', '.');
  final parts = normalized.split('.');
  if (parts.length != 2) return;
  
  String integerPart = parts[0];
  String decimalPart = parts[1].replaceAll(RegExp(r'0+$'), '');
  
  String result = decimalPart.isEmpty ? integerPart : '$integerPart.$decimalPart';
  
  if (result != text) {
    // Use compose to avoid triggering onChanged
    controller.value = controller.value.copyWith(
      text: result,
      selection: TextSelection.collapsed(offset: result.length),
      composing: TextRange.empty,
    );
  }
}

/// Formatter loại bỏ số 0 thừa sau dấu chấm (deprecated - now handled onEditingComplete)
/// VD: "62.0" → "62", "62.50" → "62.5", "62." → "62"
class _TrailingZeroRemover extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue; // No-op - handled onEditingComplete instead
  }
}
