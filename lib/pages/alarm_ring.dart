import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rolling_alarm/components/common/fitted_text.dart';
import 'package:rolling_alarm/components/common/haptics.dart';
import 'package:rolling_alarm/components/common/press_scale.dart';
import 'package:rolling_alarm/database/database.dart';
import 'package:rolling_alarm/enums/alarm_action_type_code.dart';
import 'package:rolling_alarm/enums/alarm_side_button_action.dart';
import 'package:rolling_alarm/enums/alarm_snooze_dismiss_layout.dart';
import 'package:rolling_alarm/enums/app_theme_mode.dart';
import 'package:rolling_alarm/providers/providers.dart';
import 'package:rolling_alarm/services/alarm.dart';
import 'package:rolling_alarm/services/audio.dart';
import 'package:rolling_alarm/services/notification.dart';
import 'package:rolling_alarm/services/review.dart';
import 'package:rolling_alarm/services/settings.dart';
import 'package:rolling_alarm/styles.dart';
import 'package:rolling_alarm/utils.dart';

class AlarmRingPage extends ConsumerStatefulWidget {
  final int routineId;
  final String routineName;
  final String? audioUri;
  final bool vibrate;
  final int volume;
  final bool fadeIn;

  /// When true, snooze/dismiss only stop audio and pop; no alarm side effects.
  final bool isPreview;

  const AlarmRingPage({
    super.key,
    required this.routineId,
    required this.routineName,
    this.audioUri,
    this.vibrate = true,
    this.volume = 100,
    this.fadeIn = false,
    this.isPreview = false,
  });

  @override
  ConsumerState<AlarmRingPage> createState() => _AlarmRingPageState();
}

class _AlarmRingPageState extends ConsumerState<AlarmRingPage>
    with SingleTickerProviderStateMixin {
  static const MethodChannel _alarmSoundChannel = MethodChannel(
    'com.casellaweb.rolling_alarm/alarm_sound',
  );

  late final AnimationController _pulseController;
  late final Animation<double> _pulse;
  late final ValueNotifier<double> _escalation;
  Timer? _escalationTimer;
  RoutineModel? _routine;

  /// 0.0 at open, climbs toward 1.0 so the coral pulse grows more aggressive.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    RA_Haptics.heavyUnawaited();
    unawaited(_loadRoutine());
    _escalation = ValueNotifier(0);
    // Fixed period with a single repeat() call. Do not retarget duration or
    // re-call repeat() while running: that either jumps (restart) or can race
    // into near-instant forward/reverse churn via status listeners.
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 780),
    );
    _pulse = CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut);
    _alarmSoundChannel.setMethodCallHandler(_onPlatformCall);
    unawaited(_startAlarmAudio());
    unawaited(_syncSideButtonActions());
  }

  void _startEscalationTimerIfNeeded() {
    if (_escalationTimer != null || _escalation.value >= 1) return;
    _escalationTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || _escalation.value >= 1) {
        if (_escalation.value >= 1) {
          _escalationTimer?.cancel();
          _escalationTimer = null;
        }
        return;
      }
      // Urgency grows through scale / glow only; pulse tempo stays steady.
      _escalation.value = (_escalation.value + 0.08).clamp(0.0, 1.0);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      if (_pulseController.isAnimating || _pulseController.value != 0.0) {
        _pulseController.stop();
        _pulseController.value = 0.0;
      }
      _escalationTimer?.cancel();
      _escalationTimer = null;
      if (_escalation.value != 0.0) {
        _escalation.value = 0.0;
      }
    } else {
      if (!_pulseController.isAnimating) {
        unawaited(_pulseController.repeat(reverse: true));
      }
      _startEscalationTimerIfNeeded();
    }
  }

  Future<void> _loadRoutine() async {
    if (widget.isPreview || widget.routineId <= 0) return;
    try {
      final routine = await ref
          .read(RA_DatabaseProvider)
          .getRoutineById(widget.routineId);
      if (mounted) setState(() => _routine = routine);
    } catch (_) {}
  }

  Future<Object?> _onPlatformCall(MethodCall call) async {
    if (call.method != 'sideButtonAction') return null;
    final raw = call.arguments;
    if (raw is! String) return null;
    final action = switch (raw) {
      'snooze' => RA_AlarmActionTypeCodeEnum.Snooze,
      'dismiss' => RA_AlarmActionTypeCodeEnum.Dismiss,
      _ => null,
    };
    if (action == null) return null;
    await _handleAction(action);
    return null;
  }

  Future<void> _syncSideButtonActions() async {
    if (!ref.read(IsProProvider)) {
      await _clearSideButtonActions();
      return;
    }
    final settings =
        ref.read(AlarmSideButtonsProvider).valueOrNull ??
        await RA_SettingsService.getSideButtons();
    try {
      await _alarmSoundChannel.invokeMethod('setSideButtonActions', {
        'volumeUp': _actionWireName(settings.volumeUp),
        'volumeDown': _actionWireName(settings.volumeDown),
      });
    } catch (_) {}
  }

  Future<void> _clearSideButtonActions() async {
    try {
      await _alarmSoundChannel.invokeMethod('setSideButtonActions', {
        'volumeUp': 'none',
        'volumeDown': 'none',
      });
    } catch (_) {}
  }

  String _actionWireName(AlarmSideButtonActionEnum action) {
    return switch (action) {
      AlarmSideButtonActionEnum.None => 'none',
      AlarmSideButtonActionEnum.Snooze => 'snooze',
      AlarmSideButtonActionEnum.Dismiss => 'dismiss',
    };
  }

  Future<void> _startAlarmAudio() async {
    if (await RA_AlarmService.isNativeAlarmPlaying()) return;
    await RA_tryAsync(
      () => RA_AudioService.startAlarm(
        audioUri: widget.audioUri,
        vibrate: widget.vibrate,
        volume: widget.volume,
        fadeIn: widget.fadeIn,
      ),
    );
  }

  Future<void> _handleAction(RA_AlarmActionTypeCodeEnum action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await RA_AudioService.stopAlarm();

      // Preview returns to the editor without snooze/dismiss side effects.
      if (widget.isPreview) return;

      final db = ref.read(RA_DatabaseProvider);
      final routine = await db.getRoutineById(widget.routineId);
      final state = await db.getRoutineState(widget.routineId);
      if (state == null) return;

      // handleTransition invokes dismissAlarmUI after IsRinging clears so the
      // activity leaves the lock-screen overlay without killing the engine.
      await RA_AlarmService.handleTransition(
        action: action,
        routineId: widget.routineId,
        db: db,
        routine: routine,
        state: state,
      );

      await RA_NotificationService.cancelNotification(widget.routineId);

      // Milestone in-app review check: strictly foreground manual dismissal,
      // non-blocking, and suppressed when another alarm is still ringing.
      if (action == RA_AlarmActionTypeCodeEnum.Dismiss) {
        final remainingRinging = await db.getRingingRoutineStates();
        unawaited(
          RA_ReviewService.recordForegroundDismissalAndMaybePrompt(
            hasOtherRingingAlarms: remainingRinging.isNotEmpty,
          ),
        );
      }
    } catch (_) {
      // Transition failures still dismiss the ring page.
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // Guard canPop: a provider listen may already have popped after
        // IsRinging cleared, and dismissAlarmUI must not race a bare pop.
        final nav = Navigator.of(context);
        if (nav.canPop()) {
          nav.pop();
        }
      }
    }
  }

  @override
  void dispose() {
    _escalationTimer?.cancel();
    _escalation.dispose();
    _pulseController.dispose();
    _alarmSoundChannel.setMethodCallHandler(null);
    unawaited(_clearSideButtonActions());
    unawaited(RA_AudioService.stopAlarm());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(AppThemeModeProvider);
    // Keep native key remapping in sync if Settings or Pro status change while ringing.
    ref.listen(AlarmSideButtonsProvider, (previous, next) {
      next.whenData((_) => unawaited(_syncSideButtonActions()));
    });
    ref.listen<bool>(IsProProvider, (previous, next) {
      unawaited(_syncSideButtonActions());
    });

    // Notification snooze/dismiss can clear ringing while this page is open.
    // Preview ignores live state so a real ring elsewhere cannot auto close it.
    ref.listen(ActiveRoutineStateProvider(widget.routineId), (previous, next) {
      if (widget.isPreview) return;
      next.whenData((state) {
        if (_busy) return;
        if (state == null || !state.IsRinging) {
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        }
      });
    });

    // Scaffold and action chrome stay stable; urgency glow / icon listen to
    // pulse + escalation notifiers, and the clock ticks in its own State.
    // Block system back so Home / Edit cannot cover a live ring.
    // Preview allows back so the editor returns without side effects.
    return PopScope(
      canPop: widget.isPreview,
      child: MediaQuery.withClampedTextScaling(
        minScaleFactor: 0.9,
        maxScaleFactor: 1.2,
        child: Scaffold(
          backgroundColor: RA_ColourStyles.offBlack,
          // Keep the whole ring chrome (glow + controls) above the OS
          // navigation / status bars. viewPadding covers edge-to-edge cases
          // where MediaQuery.padding.bottom is already consumed or zero.
          body: SafeArea(
            maintainBottomViewPadding: true,
            minimum: EdgeInsets.only(
              bottom: MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _RingUrgencyGlow(pulse: _pulse, escalation: _escalation),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxHeight < 600;
                    final topGap = compact
                        ? RA_ShapeStyles.space16
                        : RA_ShapeStyles.space32;
                    final bottomGap = compact
                        ? RA_ShapeStyles.space24
                        : RA_ShapeStyles.space48 + RA_ShapeStyles.space8;

                    return SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                SizedBox(height: topGap),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _RingPulseIcon(
                                      pulse: _pulse,
                                      escalation: _escalation,
                                      compact: compact,
                                    ),
                                    SizedBox(
                                      height: compact
                                          ? RA_ShapeStyles.space16
                                          : RA_ShapeStyles.space32,
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: RA_ShapeStyles.space24,
                                      ),
                                      child: RA_FittedText(
                                        widget.routineName,
                                        alignment: Alignment.center,
                                        style: RA_TextStyles.giantFont.copyWith(
                                          color: RA_ColourStyles.readableAccent(
                                            RA_ColourStyles.softCoral,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(
                                      height: RA_ShapeStyles.space8,
                                    ),
                                    Text(
                                      'ALARM RINGING',
                                      style: RA_TextStyles.mediumFont.copyWith(
                                        color: RA_ColourStyles.readableAccent(
                                          RA_ColourStyles.softCoral,
                                        ).withValues(alpha: 0.9),
                                        letterSpacing: 1.2,
                                      ),
                                    ),
                                    SizedBox(
                                      height: compact
                                          ? RA_ShapeStyles.space8
                                          : RA_ShapeStyles.space16,
                                    ),
                                    const _LiveClock(),
                                  ],
                                ),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(height: topGap),
                                    AnimatedOpacity(
                                      duration:
                                          MediaQuery.disableAnimationsOf(
                                            context,
                                          )
                                          ? Duration.zero
                                          : RA_ShapeStyles
                                                .stateTransitionDuration,
                                      opacity: _busy ? 0.45 : 1,
                                      child: IgnorePointer(
                                        ignoring: _busy,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: RA_ShapeStyles.space24,
                                          ),
                                          child: _RingActions(
                                            layout:
                                                ref
                                                    .watch(
                                                      AlarmSnoozeDismissLayoutProvider,
                                                    )
                                                    .valueOrNull ??
                                                AlarmSnoozeDismissLayoutEnum
                                                    .Sliders,
                                            routine: _routine,
                                            state: widget.isPreview
                                                ? null
                                                : ref
                                                      .watch(
                                                        ActiveRoutineStateProvider(
                                                          widget.routineId,
                                                        ),
                                                      )
                                                      .valueOrNull,
                                            onSnooze: () => unawaited(
                                              _handleAction(
                                                RA_AlarmActionTypeCodeEnum
                                                    .Snooze,
                                              ),
                                            ),
                                            onDismiss: () => unawaited(
                                              _handleAction(
                                                RA_AlarmActionTypeCodeEnum
                                                    .Dismiss,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: bottomGap),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Snooze/dismiss controls: stacked slide tracks or a side-by-side button row.
///
/// Labels include next fire time + duration when [routine] and [state] are
/// available, ticking each wall-clock second so relative durations stay fresh.
class _RingActions extends ConsumerStatefulWidget {
  final AlarmSnoozeDismissLayoutEnum layout;
  final RoutineModel? routine;
  final RoutineStateModel? state;
  final VoidCallback onSnooze;
  final VoidCallback onDismiss;

  const _RingActions({
    required this.layout,
    required this.routine,
    required this.state,
    required this.onSnooze,
    required this.onDismiss,
  });

  @override
  ConsumerState<_RingActions> createState() => _RingActionsState();
}

class _RingActionsState extends ConsumerState<_RingActions> {
  String? _nextSubtitle(RA_AlarmActionTypeCodeEnum action, DateTime now) {
    final routine = widget.routine;
    final state = widget.state;
    if (routine == null || state == null) return null;
    final next = RA_AlarmService.nextTriggerForAction(
      action: action,
      routine: routine,
      state: state,
      now: now,
    );
    return RA_Utils.formatRingActionNext(next, now: now);
  }

  @override
  Widget build(BuildContext context) {
    // Tick so "in 9m" and clock faces stay accurate while the page is open.
    final now =
        ref.watch(WallClockSecondProvider).valueOrNull ?? DateTime.now();
    final snoozeNext = _nextSubtitle(RA_AlarmActionTypeCodeEnum.Snooze, now);
    final dismissNext = _nextSubtitle(RA_AlarmActionTypeCodeEnum.Dismiss, now);
    final snoozeSemantics = snoozeNext == null
        ? 'Snooze alarm'
        : 'Snooze alarm, next ring $snoozeNext';
    final dismissSemantics = dismissNext == null
        ? 'Dismiss alarm'
        : 'Dismiss alarm, next ring $dismissNext';
    final slideSnoozeSemantics = snoozeNext == null
        ? 'Slide to snooze alarm'
        : 'Slide to snooze alarm, next ring $snoozeNext';
    final slideDismissSemantics = dismissNext == null
        ? 'Slide to dismiss alarm'
        : 'Slide to dismiss alarm, next ring $dismissNext';

    if (widget.layout == AlarmSnoozeDismissLayoutEnum.Buttons) {
      final snoozeButton = _RingActionButton(
        key: const Key('ra_ring_snooze'),
        label: 'Snooze',
        nextLabel: snoozeNext,
        semanticsLabel: snoozeSemantics,
        accent: RA_ColourStyles.secondary,
        glow: RA_ShapeStyles.tealGlow,
        icon: Icons.snooze,
        onPressed: widget.onSnooze,
      );
      final dismissButton = _RingActionButton(
        key: const Key('ra_ring_dismiss'),
        label: 'Dismiss',
        nextLabel: dismissNext,
        semanticsLabel: dismissSemantics,
        accent: RA_ColourStyles.softCoral,
        glow: RA_ShapeStyles.softCoralGlow,
        icon: Icons.alarm_off,
        onPressed: widget.onDismiss,
      );

      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 300) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                snoozeButton,
                const SizedBox(height: RA_ShapeStyles.space16),
                dismissButton,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: snoozeButton),
              const SizedBox(width: RA_ShapeStyles.space16),
              Expanded(child: dismissButton),
            ],
          );
        },
      );
    }

    return Column(
      children: [
        _SlideToAction(
          key: const Key('ra_ring_snooze'),
          label: 'Slide to snooze',
          nextLabel: snoozeNext,
          semanticsLabel: slideSnoozeSemantics,
          accent: RA_ColourStyles.secondary,
          glow: RA_ShapeStyles.tealGlow,
          thumbIcon: Icons.snooze,
          onComplete: widget.onSnooze,
        ),
        const SizedBox(height: RA_ShapeStyles.space16),
        _SlideToAction(
          key: const Key('ra_ring_dismiss'),
          label: 'Slide to dismiss',
          nextLabel: dismissNext,
          semanticsLabel: slideDismissSemantics,
          accent: RA_ColourStyles.softCoral,
          glow: RA_ShapeStyles.softCoralGlow,
          thumbIcon: Icons.alarm_off,
          onComplete: widget.onDismiss,
        ),
      ],
    );
  }
}

/// Full-width ring action button matching slide-track chrome height and accents.
class _RingActionButton extends StatelessWidget {
  final String label;
  final String? nextLabel;
  final String semanticsLabel;
  final Color accent;
  final List<BoxShadow> glow;
  final IconData icon;
  final VoidCallback onPressed;

  const _RingActionButton({
    super.key,
    required this.label,
    this.nextLabel,
    required this.semanticsLabel,
    required this.accent,
    required this.glow,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final hasNext = nextLabel != null && nextLabel!.isNotEmpty;
    final readable = RA_ColourStyles.readableAccent(accent);
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: RA_PressScale(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              RA_Haptics.heavyUnawaited();
              onPressed();
            },
            borderRadius: RA_ShapeStyles.largeBorderRadius,
            splashColor: accent.withValues(alpha: 0.2),
            highlightColor: accent.withValues(alpha: 0.1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: RA_ColourStyles.surface,
                borderRadius: RA_ShapeStyles.largeBorderRadius,
                border: Border.all(
                  color: accent.withValues(alpha: 0.45),
                  width: 1.5,
                ),
                boxShadow: glow,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight:
                      RA_ShapeStyles.minTouchTarget + RA_ShapeStyles.space16,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: RA_ShapeStyles.space8,
                    vertical: RA_ShapeStyles.space8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, color: readable, size: 26),
                      const SizedBox(width: RA_ShapeStyles.space8),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                label,
                                style: RA_TextStyles.smallFont.copyWith(
                                  color: readable,
                                ),
                                maxLines: 1,
                              ),
                            ),
                            if (hasNext)
                              Text(
                                nextLabel!,
                                style: RA_TextStyles.tinyFont.copyWith(
                                  color: readable.withValues(alpha: 0.85),
                                  fontSize: 12,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-bleed soft coral pulse border. Isolated so the action column does not
/// rebuild on every animation tick or escalation step.
class _RingUrgencyGlow extends StatelessWidget {
  final Animation<double> pulse;
  final ValueNotifier<double> escalation;

  const _RingUrgencyGlow({required this.pulse, required this.escalation});

  @override
  Widget build(BuildContext context) {
    final isLight = RA_ColourStyles.mode == AppThemeModeEnum.Light;
    final borderAccent = isLight
        ? RA_ColourStyles.readableAccent(RA_ColourStyles.softCoral)
        : RA_ColourStyles.softCoral;
    return AnimatedBuilder(
      animation: Listenable.merge([pulse, escalation]),
      builder: (context, _) {
        final t = pulse.value;
        final e = escalation.value;
        return IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(
                color: borderAccent.withValues(
                  alpha: isLight
                      ? (0.55 + (0.35 * t) + (0.1 * e)).clamp(0.0, 1.0)
                      : (0.35 + (0.55 * t) + (0.1 * e)).clamp(0.0, 1.0),
                ),
                width: 3 + (3 * t) + (2 * e),
              ),
              // Keep Light mode paper crisp so center title & pulse icon stay high contrast.
              boxShadow: [
                BoxShadow(
                  color: RA_ColourStyles.softCoral.withValues(
                    alpha: isLight
                        ? (0.06 + (0.10 * t) + (0.04 * e)).clamp(0.0, 1.0)
                        : (0.18 + (0.55 * t) + (0.2 * e)).clamp(0.0, 1.0),
                  ),
                  spreadRadius: isLight
                      ? 2.0 + (8.0 * t) + (4.0 * e)
                      : 4.0 + (22.0 * t) + (10.0 * e),
                  blurRadius: isLight
                      ? 10.0 + (16.0 * t) + (6.0 * e)
                      : 16.0 + (40.0 * t) + (16.0 * e),
                ),
              ],
            ),
            child: const SizedBox.expand(),
          ),
        );
      },
    );
  }
}

/// Isolated pulse icon so title and sliders are not rebuilt from Transform.scale.
class _RingPulseIcon extends StatelessWidget {
  final Animation<double> pulse;
  final ValueNotifier<double> escalation;
  final bool compact;

  const _RingPulseIcon({
    required this.pulse,
    required this.escalation,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final padding = compact ? RA_ShapeStyles.space16 : RA_ShapeStyles.space32;
    final iconSize = compact ? 52.0 : 80.0;
    final isLight = RA_ColourStyles.mode == AppThemeModeEnum.Light;
    final inkAccent = RA_ColourStyles.readableAccent(RA_ColourStyles.softCoral);
    return AnimatedBuilder(
      animation: Listenable.merge([pulse, escalation]),
      builder: (context, child) {
        final t = pulse.value;
        final e = escalation.value;
        return Transform.scale(
          scale: 0.9 + (0.18 * t) + (0.06 * e),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: RA_ColourStyles.softCoral.withValues(
                alpha: isLight
                    ? 0.08 + 0.08 * t + 0.04 * e
                    : 0.12 + 0.12 * t + 0.08 * e,
              ),
              border: Border.all(
                color: inkAccent.withValues(
                  alpha: (0.65 + 0.35 * t).clamp(0.0, 1.0),
                ),
                width: 2.5 + (1.5 * t) + e,
              ),
              boxShadow: isLight
                  ? [
                      BoxShadow(
                        color: RA_ColourStyles.softCoral.withValues(
                          alpha: (0.14 + (0.18 * t) + (0.06 * e)).clamp(
                            0.0,
                            1.0,
                          ),
                        ),
                        spreadRadius: 2 + (8 * t) + (4 * e),
                        blurRadius: 12 + (16 * t) + (6 * e),
                      ),
                    ]
                  : [
                      BoxShadow(
                        color: RA_ColourStyles.softCoral.withValues(
                          alpha: (0.35 + (0.55 * t) + (0.15 * e)).clamp(
                            0.0,
                            1.0,
                          ),
                        ),
                        spreadRadius: 4 + (16 * t) + (8 * e),
                        blurRadius: 16 + (32 * t) + (12 * e),
                      ),
                      BoxShadow(
                        color: RA_ColourStyles.softCoral.withValues(
                          alpha: (0.15 + (0.4 * t) + (0.2 * e)).clamp(0.0, 1.0),
                        ),
                        spreadRadius: 12 + (28 * t) + (16 * e),
                        blurRadius: 40 + (48 * t) + (20 * e),
                      ),
                    ],
            ),
            child: Padding(padding: EdgeInsets.all(padding), child: child),
          ),
        );
      },
      child: Icon(Icons.alarm, size: iconSize, color: inkAccent),
    );
  }
}

/// Per-second clock using tabular figures; does not rebuild the ring page.
class _LiveClock extends StatefulWidget {
  const _LiveClock();

  @override
  State<_LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<_LiveClock> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text(
      RA_Utils.formatClock(_now),
      style: RA_TextStyles.largeFont.copyWith(
        color: RA_ColourStyles.mutedPrimary,
        fontFeatures: RA_TextStyles.tabularFeatures,
      ),
    );
  }
}

/// Horizontal slide-to-confirm action with heavy haptic on completion.
class _SlideToAction extends StatefulWidget {
  final String label;
  final String? nextLabel;
  final String semanticsLabel;
  final Color accent;
  final List<BoxShadow> glow;
  final IconData thumbIcon;
  final VoidCallback onComplete;

  const _SlideToAction({
    super.key,
    required this.label,
    this.nextLabel,
    required this.semanticsLabel,
    required this.accent,
    required this.glow,
    required this.thumbIcon,
    required this.onComplete,
  });

  @override
  State<_SlideToAction> createState() => _SlideToActionState();
}

class _SlideToActionState extends State<_SlideToAction>
    with SingleTickerProviderStateMixin {
  double _progress = 0;
  bool _completed = false;
  bool _midHapticFired = false;
  bool _dragging = false;
  late final AnimationController _snapController;
  Animation<double>? _snapAnimation;

  static const double _thumbSize = RA_ShapeStyles.minTouchTarget;
  static const double _horizontalPadding = RA_ShapeStyles.space8;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: RA_ShapeStyles.slideSnapDuration,
    );
    _snapController.addListener(() {
      final anim = _snapAnimation;
      if (anim == null) return;
      setState(() => _progress = anim.value);
    });
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails details, double trackWidth) {
    if (_completed) return;
    _dragging = true;
    _snapController.stop();
    final maxTravel = (trackWidth - _thumbSize - (_horizontalPadding * 2))
        .clamp(1.0, double.infinity);
    setState(() {
      _progress = (_progress + details.delta.dx / maxTravel).clamp(0.0, 1.0);
    });
    if (!_midHapticFired && _progress >= 0.5) {
      _midHapticFired = true;
      RA_Haptics.heavyUnawaited();
    } else if (_progress < 0.4) {
      _midHapticFired = false;
    }
  }

  void _snapTo(double target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _snapController.stop();
      setState(() => _progress = target);
      return;
    }
    _snapAnimation = Tween<double>(begin: _progress, end: target).animate(
      CurvedAnimation(parent: _snapController, curve: Curves.easeOutCubic),
    );
    _snapController.reset();
    unawaited(_snapController.forward());
  }

  void _completeAction() {
    if (_completed) return;
    _completed = true;
    _snapTo(1);
    RA_Haptics.heavyUnawaited();
    widget.onComplete();
  }

  void _onDragEnd() {
    if (_completed) return;
    _dragging = false;
    if (_progress >= 0.92) {
      _completeAction();
      return;
    }
    _midHapticFired = false;
    RA_Haptics.heavyUnawaited();
    _snapTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      container: true,
      button: true,
      label: widget.semanticsLabel,
      hint: 'Double-tap or slide right to activate',
      onTap: _completeAction,
      excludeSemantics: true,
      child: FocusableActionDetector(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _completeAction();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              _completeAction();
              return null;
            },
          ),
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final travel = (width - _thumbSize - (_horizontalPadding * 2))
                .clamp(0.0, double.infinity);

            final hasNext =
                widget.nextLabel != null && widget.nextLabel!.isNotEmpty;
            final trackHeight = hasNext
                ? _thumbSize + RA_ShapeStyles.space24
                : _thumbSize + RA_ShapeStyles.space16;

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) => _onDragUpdate(d, width),
              onHorizontalDragEnd: (_) => _onDragEnd(),
              child: AnimatedContainer(
                duration: (_dragging || disableAnimations)
                    ? Duration.zero
                    : RA_ShapeStyles.stateTransitionDuration,
                curve: Curves.easeOut,
                constraints: BoxConstraints(minHeight: trackHeight),
                decoration: BoxDecoration(
                  color: RA_ColourStyles.surface,
                  borderRadius: RA_ShapeStyles.largeBorderRadius,
                  border: Border.all(
                    color: widget.accent.withValues(
                      alpha: 0.25 + (0.45 * _progress),
                    ),
                    width: 1.5,
                  ),
                  boxShadow: _progress > 0.4 ? widget.glow : null,
                ),
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Center(
                      child: Opacity(
                        opacity: (1.0 - _progress).clamp(0.2, 1.0),
                        child: Padding(
                          // Keep center copy clear of the sliding thumb.
                          padding: const EdgeInsets.symmetric(
                            horizontal: _thumbSize + RA_ShapeStyles.space8,
                            vertical: RA_ShapeStyles.space8,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  widget.label,
                                  style: RA_TextStyles.smallFont.copyWith(
                                    color: RA_ColourStyles.mutedPrimary,
                                  ),
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                ),
                              ),
                              if (hasNext)
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    widget.nextLabel!,
                                    style: RA_TextStyles.tinyFont.copyWith(
                                      color: RA_ColourStyles.mutedPrimary
                                          .withValues(alpha: 0.9),
                                      fontSize: 12,
                                    ),
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Transform.translate(
                      offset: Offset(
                        _horizontalPadding + (travel * _progress),
                        0,
                      ),
                      child: SizedBox(
                        width: _thumbSize,
                        height: _thumbSize,
                        child: Padding(
                          padding: const EdgeInsets.all(RA_ShapeStyles.space8),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color.lerp(
                                widget.accent.withValues(alpha: 0.85),
                                widget.accent,
                                _progress,
                              ),
                              borderRadius: RA_ShapeStyles.tinyBorderRadius,
                              boxShadow: widget.glow,
                            ),
                            child: Icon(
                              widget.thumbIcon,
                              color: RA_ColourStyles.onAccent,
                              size: 26,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
