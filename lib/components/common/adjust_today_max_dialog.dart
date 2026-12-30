import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rolling_alarm/components/common/button.dart';
import 'package:rolling_alarm/styles.dart';

/// Asks the user to enter a new max limit for today.
///
/// Returns the new max number when submitted, `null` when cancelled.
Future<int?> RA_showAdjustTodayMaxDialog(
  BuildContext context, {
  required int currentMax,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _AdjustTodayMaxDialog(currentMax: currentMax),
  );
}

class _AdjustTodayMaxDialog extends StatefulWidget {
  final int currentMax;

  const _AdjustTodayMaxDialog({required this.currentMax});

  @override
  State<_AdjustTodayMaxDialog> createState() => _AdjustTodayMaxDialogState();
}

class _AdjustTodayMaxDialogState extends State<_AdjustTodayMaxDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentMax.toString());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _updateCount(int delta) {
    final val = int.tryParse(_controller.text) ?? widget.currentMax;
    final newVal = val + delta;
    if (newVal >= 0) {
      _controller.text = newVal.toString();
      _controller.selection = TextSelection.fromPosition(
        TextPosition(offset: _controller.text.length),
      );
    }
  }

  void _submit() {
    final val = int.tryParse(_controller.text);
    if (val != null && val >= 0) {
      Navigator.pop(context, val);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: RA_ColourStyles.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: RA_ShapeStyles.largeBorderRadius,
      ),
      contentPadding: const EdgeInsets.fromLTRB(
        RA_ShapeStyles.space24,
        RA_ShapeStyles.space16,
        RA_ShapeStyles.space24,
        RA_ShapeStyles.space8,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        RA_ShapeStyles.space8,
        0,
        RA_ShapeStyles.space8,
        RA_ShapeStyles.space8,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Enter the new max limit for today.',
              style: RA_TextStyles.smallFont.copyWith(height: 1.35),
            ),
            const SizedBox(height: RA_ShapeStyles.space16),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.remove),
                  onPressed: () => _updateCount(-1),
                  color: RA_ColourStyles.primary,
                ),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: RA_TextStyles.mediumFont,
                    textAlign: TextAlign.center,
                    decoration: InputDecoration(
                      hintText: 'e.g. 1',
                      hintStyle: RA_TextStyles.mediumFont.copyWith(
                        color: RA_ColourStyles.mutedPrimary,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(
                          color: RA_ColourStyles.faintPrimary,
                        ),
                        borderRadius: RA_ShapeStyles.tinyBorderRadius,
                      ),
                      focusedBorder: const OutlineInputBorder(
                        borderSide: BorderSide(
                          color: RA_ColourStyles.secondary,
                        ),
                        borderRadius: RA_ShapeStyles.tinyBorderRadius,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: RA_ShapeStyles.space16,
                        vertical: 12,
                      ),
                    ),
                    autofocus: true,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () => _updateCount(1),
                  color: RA_ColourStyles.primary,
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        RA_DialogButton('Cancel', () => Navigator.pop(context, null)),
        RA_DialogButton('Set', _submit, color: RA_ColourStyles.secondary),
      ],
    );
  }
}
