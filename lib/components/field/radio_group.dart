import 'package:flutter/material.dart';
import 'package:rolling_alarm/components/common/haptics.dart';
import 'package:rolling_alarm/styles.dart';

/// Option model for [RA_RadioGroup].
class RA_RadioOption<T> {
  final T value;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  const RA_RadioOption({
    required this.value,
    required this.title,
    this.subtitle,
    this.trailing,
  });
}

/// Surface-wrapped radio list for enum-like choices.
Widget RA_RadioGroup<T>({
  required T groupValue,
  required List<RA_RadioOption<T>> options,
  required ValueChanged<T> onChanged,
}) {
  return ClipRRect(
    borderRadius: RA_ShapeStyles.largeBorderRadius,
    child: DecoratedBox(
      decoration: RA_ShapeStyles.elevatedSurface(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0)
              Divider(height: 1, thickness: 1, color: RA_ColourStyles.divider),
            _RadioTile<T>(
              option: options[i],
              groupValue: groupValue,
              onChanged: onChanged,
            ),
          ],
        ],
      ),
    ),
  );
}

class _RadioTile<T> extends StatelessWidget {
  static const double _radioSize = 22;

  final RA_RadioOption<T> option;
  final T groupValue;
  final ValueChanged<T> onChanged;

  const _RadioTile({
    required this.option,
    required this.groupValue,
    required this.onChanged,
  });

  TextStyle _titleStyle(bool selected) {
    return RA_TextStyles.smallFont.copyWith(
      height: 1.2,
      color: selected
          ? RA_ColourStyles.readableAccent(RA_ColourStyles.secondary)
          : RA_ColourStyles.primary,
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = option.value == groupValue;
    final titleStyle = _titleStyle(selected);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Material(
      color: selected
          ? RA_ColourStyles.secondary.withValues(alpha: 0.08)
          : Colors.transparent,
      animationDuration: disableAnimations
          ? Duration.zero
          : RA_ShapeStyles.stateTransitionDuration,
      child: InkWell(
        onTap: () {
          RA_Haptics.heavyUnawaited();
          onChanged(option.value);
        },
        splashColor: RA_ColourStyles.secondary.withValues(alpha: 0.18),
        highlightColor: RA_ColourStyles.secondary.withValues(alpha: 0.08),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: RA_ShapeStyles.minTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.all(RA_ShapeStyles.space16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AnimatedSwitcher(
                  duration: disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    key: ValueKey(selected),
                    size: _radioSize,
                    color: selected
                        ? RA_ColourStyles.secondary
                        : RA_ColourStyles.mutedPrimary,
                  ),
                ),
                const SizedBox(width: RA_ShapeStyles.space16),
                Expanded(
                  child: option.subtitle == null
                      ? ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: _radioSize,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(option.title, style: titleStyle),
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(option.title, style: titleStyle),
                            const SizedBox(height: RA_ShapeStyles.space8),
                            Text(
                              option.subtitle!,
                              style: RA_TextStyles.tinyFont.copyWith(
                                color: RA_ColourStyles.mutedPrimary,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                ),
                if (option.trailing != null) ...[
                  const SizedBox(width: RA_ShapeStyles.space8),
                  option.trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
