import 'dart:async';

import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:rolling_alarm/components/common/adjust_today_max_dialog.dart';
import 'package:rolling_alarm/components/common/app_theme_scope.dart';
import 'package:rolling_alarm/components/common/fade_switcher.dart';
import 'package:rolling_alarm/components/common/import_export_dialogs.dart';
import 'package:rolling_alarm/components/common/press_scale.dart';
import 'package:rolling_alarm/components/common/pro_badge.dart';
import 'package:rolling_alarm/components/common/section_label.dart';
import 'package:rolling_alarm/components/common/status_message.dart';
import 'package:rolling_alarm/components/field/duration_field.dart';
import 'package:rolling_alarm/components/field/radio_group.dart';
import 'package:rolling_alarm/components/field/text_field.dart';
import 'package:rolling_alarm/database/database.dart';
import 'package:rolling_alarm/enums/alarm_snooze_dismiss_layout.dart';
import 'package:rolling_alarm/enums/app_theme_mode.dart';
import 'package:rolling_alarm/enums/drift_compensation_type_code.dart';
import 'package:rolling_alarm/enums/log_action_type_code.dart';
import 'package:rolling_alarm/models/alarm_sound.dart';
import 'package:rolling_alarm/models/routine_template.dart';
import 'package:rolling_alarm/pages/alarm_ring.dart';
import 'package:rolling_alarm/pages/alarm_sound_picker.dart';
import 'package:rolling_alarm/pages/logs.dart';
import 'package:rolling_alarm/pages/routine_edit.dart';
import 'package:rolling_alarm/providers/providers.dart';
import 'package:rolling_alarm/services/export.dart';
import 'package:rolling_alarm/styles.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SlidersLayoutNotifier extends AlarmSnoozeDismissLayoutNotifier {
  @override
  Future<AlarmSnoozeDismissLayoutEnum> build() async =>
      AlarmSnoozeDismissLayoutEnum.Sliders;
}

Widget _wrapApp({
  required Widget home,
  List<Override> overrides = const [],
  bool disableAnimations = false,
}) {
  RA_ColourStyles.apply(AppThemeModeEnum.Dark);
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      theme: RA_AppTheme.themeData(),
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(disableAnimations: disableAnimations),
          child: RA_AppThemeScope(
            mode: AppThemeModeEnum.Dark,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: home,
    ),
  );
}

Future<void> _disposeWidgetTree(WidgetTester tester, RA_Database db) async {
  await tester.runAsync(() => GoogleFonts.pendingFonts());
  await tester.pump();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(Duration.zero);
  await tester.pump();
  await db.close();
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

    const alarmSoundChannel = MethodChannel(
      'com.casellaweb.rolling_alarm/alarm_sound',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(alarmSoundChannel, (MethodCall call) async {
          if (call.method == 'getSystemAlarmVolume') return 0.5;
          if (call.method == 'isAlarmPlaying') return false;
          if (call.method == 'listDeviceSounds') {
            return <Map<String, Object?>>[
              {'title': 'Morning Chime', 'uri': 'content://media/internal/1'},
            ];
          }
          return null;
        });

    const alarmUiSchedulerChannel = MethodChannel(
      'com.casellaweb.rolling_alarm/alarm_ui_scheduler',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          alarmUiSchedulerChannel,
          (MethodCall call) async => true,
        );

    const homeWidgetChannel = MethodChannel('home_widget');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          homeWidgetChannel,
          (MethodCall call) async => true,
        );

    const localNotificationsChannel = MethodChannel(
      'dexterous.com/flutter/local_notifications',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          localNotificationsChannel,
          (MethodCall call) async => true,
        );

    const androidAlarmManagerChannel = MethodChannel(
      'dev.fluttercommunity.plus/android_alarm_manager',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          androidAlarmManagerChannel,
          (MethodCall call) async => true,
        );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('UX-32: AlarmRingPage Slide Track TalkBack & Keyboard Accessibility', () {
    testWidgets(
      'semantic tap on ra_ring_dismiss invokes dismiss in Slide layout while visual tap does not',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final db = RA_Database.forTesting(NativeDatabase.memory());
        final now = DateTime.now();
        final id = await db.insertRoutineWithInitialState(
          routine: RoutinesCompanion(
            Name: const Value('Morning Meds'),
            IntervalSeconds: const Value(14400),
            SnoozeSeconds: const Value(300),
            DriftCompensationTypeCode: Value(
              DriftCompensationTypeCodeEnum.ActualDismissal.index,
            ),
          ),
          nextTriggerTime: now,
        );
        await db.updateRoutineState(
          id,
          const RoutineStatesCompanion(IsRinging: Value(true)),
        );

        try {
          await tester.pumpWidget(
            _wrapApp(
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
                AlarmSnoozeDismissLayoutProvider.overrideWith(
                  _SlidersLayoutNotifier.new,
                ),
                WallClockSecondProvider.overrideWith(
                  (ref) => Stream.value(now),
                ),
              ],
              home: AlarmRingPage(
                routineId: id,
                routineName: 'Morning Meds',
                isPreview: false,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          final dismissFinder = find.byKey(const Key('ra_ring_dismiss'));
          expect(dismissFinder, findsOneWidget);

          final node = tester.getSemantics(dismissFinder);
          expect(node.hint, equals('Double-tap or slide right to activate'));
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );

          // Accidental single visual tap must NOT dismiss the ringing alarm.
          await tester.tap(dismissFinder);
          await tester.pump(const Duration(milliseconds: 100));
          expect((await db.getRoutineState(id))!.IsRinging, isTrue);

          // TalkBack semantic tap MUST invoke onDismiss.
          tester.semantics.tap(
            find.semantics.byPredicate((n) => n.id == node.id),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final updated = await db.getRoutineState(id);
          expect(updated!.IsRinging, isFalse);
          final logs = await db.getLogEntriesForExport(limit: 10);
          expect(
            logs.any(
              (l) =>
                  l.RoutineId == id &&
                  l.LogActionTypeCode == LogActionTypeCodeEnum.Dismiss.index,
            ),
            isTrue,
          );
        } finally {
          semantics.dispose();
          await _disposeWidgetTree(tester, db);
        }
      },
    );

    testWidgets(
      'semantic tap on ra_ring_snooze invokes snooze in Slide layout',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final db = RA_Database.forTesting(NativeDatabase.memory());
        final now = DateTime.now();
        final id = await db.insertRoutineWithInitialState(
          routine: RoutinesCompanion(
            Name: const Value('Hydration'),
            IntervalSeconds: const Value(3600),
            SnoozeSeconds: const Value(300),
            DriftCompensationTypeCode: Value(
              DriftCompensationTypeCodeEnum.ActualDismissal.index,
            ),
          ),
          nextTriggerTime: now,
        );
        await db.updateRoutineState(
          id,
          const RoutineStatesCompanion(IsRinging: Value(true)),
        );

        try {
          await tester.pumpWidget(
            _wrapApp(
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
                AlarmSnoozeDismissLayoutProvider.overrideWith(
                  _SlidersLayoutNotifier.new,
                ),
                WallClockSecondProvider.overrideWith(
                  (ref) => Stream.value(now),
                ),
              ],
              home: AlarmRingPage(
                routineId: id,
                routineName: 'Hydration',
                isPreview: false,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));

          final snoozeFinder = find.byKey(const Key('ra_ring_snooze'));
          expect(snoozeFinder, findsOneWidget);

          final snoozeNode = tester.getSemantics(snoozeFinder);
          tester.semantics.tap(
            find.semantics.byPredicate((n) => n.id == snoozeNode.id),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));

          final updated = await db.getRoutineState(id);
          expect(updated!.IsRinging, isFalse);
          final logs = await db.getLogEntriesForExport(limit: 10);
          expect(
            logs.any(
              (l) =>
                  l.RoutineId == id &&
                  l.LogActionTypeCode == LogActionTypeCodeEnum.Snooze.index,
            ),
            isTrue,
          );
        } finally {
          semantics.dispose();
          await _disposeWidgetTree(tester, db);
        }
      },
    );

    testWidgets(
      'keyboard ActivateIntent triggers slide track activation in preview',
      (tester) async {
        final db = RA_Database.forTesting(NativeDatabase.memory());
        try {
          late BuildContext hostContext;
          await tester.pumpWidget(
            _wrapApp(
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
                AlarmSnoozeDismissLayoutProvider.overrideWith(
                  _SlidersLayoutNotifier.new,
                ),
                WallClockSecondProvider.overrideWith(
                  (ref) => Stream.value(DateTime.now()),
                ),
              ],
              home: Scaffold(
                body: Builder(
                  builder: (ctx) {
                    hostContext = ctx;
                    return const Text('Host');
                  },
                ),
              ),
            ),
          );
          await tester.pump();

          unawaited(
            Navigator.of(hostContext).push<void>(
              MaterialPageRoute(
                builder: (_) => const AlarmRingPage(
                  routineId: 0,
                  routineName: 'Preview',
                  isPreview: true,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));

          final dismissElement = tester.element(
            find.descendant(
              of: find.byKey(const Key('ra_ring_dismiss')),
              matching: find.byType(GestureDetector),
            ),
          );
          Actions.invoke(dismissElement, const ActivateIntent());
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));

          expect(find.byType(AlarmRingPage), findsNothing);
        } finally {
          await _disposeWidgetTree(tester, db);
        }
      },
    );
  });

  group('UX-33: Touch Target Floor & Accessible Stepper Labels', () {
    testWidgets(
      'RA_DurationField steppers meet >=44dp touch floor, expose tooltips, and fit 320dp without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _wrapApp(
            home: Scaffold(
              body: Padding(
                padding: RA_ShapeStyles.bodyPadding,
                child: RA_DurationField(
                  label: 'Every',
                  value: const Duration(hours: 2, minutes: 30, seconds: 15),
                  onChanged: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        for (final tooltip in const [
          'Increase Hours',
          'Decrease Hours',
          'Increase Minutes',
          'Decrease Minutes',
          'Increase Seconds',
          'Decrease Seconds',
        ]) {
          final finder = find.byTooltip(tooltip);
          expect(finder, findsOneWidget);
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(44));
          expect(size.height, greaterThanOrEqualTo(44));
        }
      },
    );

    testWidgets(
      'LogsPage header excludes decorative Pro badge from semantics and keeps >=44dp share button',
      (tester) async {
        final db = RA_Database.forTesting(NativeDatabase.memory());
        final now = DateTime.now();
        final routineId = await db.insertRoutine(
          RoutinesCompanion(
            Name: const Value('Dose'),
            IntervalSeconds: const Value(3600),
            DriftCompensationTypeCode: Value(
              DriftCompensationTypeCodeEnum.ActualDismissal.index,
            ),
          ),
        );
        await db.insertLogEntry(
          LogEntriesCompanion(
            RoutineId: Value(routineId),
            Timestamp: Value(now.subtract(const Duration(hours: 1))),
            LogActionTypeCode: Value(LogActionTypeCodeEnum.Dismiss.index),
          ),
        );

        try {
          await tester.pumpWidget(
            _wrapApp(
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
              ],
              home: const LogsPage(dbPath: ':memory:'),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          final badgeInAppBar = find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(RA_ProBadge),
          );
          expect(badgeInAppBar, findsOneWidget);
          expect(
            find.ancestor(
              of: badgeInAppBar,
              matching: find.byType(ExcludeSemantics),
            ),
            findsWidgets,
          );
          expect(
            find.ancestor(
              of: badgeInAppBar,
              matching: find.byType(GestureDetector),
            ),
            findsNothing,
          );

          final shareSize = tester.getSize(find.byTooltip('Share PDF Report'));
          expect(shareSize.width, greaterThanOrEqualTo(44));
          expect(shareSize.height, greaterThanOrEqualTo(44));
        } finally {
          await _disposeWidgetTree(tester, db);
        }
      },
    );
  });

  group('UX-34: Reduced Motion & Error Live Regions', () {
    testWidgets(
      'AlarmRingPage stops pulse animation when disableAnimations is true',
      (tester) async {
        final db = RA_Database.forTesting(NativeDatabase.memory());
        try {
          await tester.pumpWidget(
            _wrapApp(
              disableAnimations: true,
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
                AlarmSnoozeDismissLayoutProvider.overrideWith(
                  _SlidersLayoutNotifier.new,
                ),
                WallClockSecondProvider.overrideWith(
                  (ref) => Stream.value(DateTime.now()),
                ),
              ],
              home: const AlarmRingPage(
                routineId: 0,
                routineName: 'Reduced Motion Test',
                isPreview: true,
              ),
            ),
          );
          await tester.pump();

          // With reduced motion, pulse sits at steady 0.0 -> scale = 0.9.
          final iconTransformBefore = tester.widget<Transform>(
            find
                .ancestor(
                  of: find.byIcon(Icons.alarm),
                  matching: find.byType(Transform),
                )
                .first,
          );
          await tester.pump(const Duration(milliseconds: 390));
          final iconTransformAfter = tester.widget<Transform>(
            find
                .ancestor(
                  of: find.byIcon(Icons.alarm),
                  matching: find.byType(Transform),
                )
                .first,
          );
          expect(
            iconTransformAfter.transform.storage[0],
            closeTo(iconTransformBefore.transform.storage[0], 0.001),
          );
        } finally {
          await _disposeWidgetTree(tester, db);
        }
      },
    );

    testWidgets(
      'RA_PressScale, RA_FadeSwitcher, and RA_StatusMessage honour disableAnimations and liveRegion',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapApp(
              disableAnimations: true,
              home: Scaffold(
                body: Column(
                  children: [
                    const RA_PressScale(child: Text('No Scale')),
                    const RA_FadeSwitcher(child: Text('Switched')),
                    Expanded(
                      child: RA_StatusMessage.error(
                        title: 'Could not load',
                        message: 'Please retry.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pump();

          // RA_PressScale bypasses AnimatedScale when reduced motion is on.
          expect(find.byType(AnimatedScale), findsNothing);

          // RA_FadeSwitcher uses Duration.zero.
          final switcher = tester.widget<AnimatedSwitcher>(
            find.byType(AnimatedSwitcher),
          );
          expect(switcher.duration, equals(Duration.zero));

          // RA_StatusMessage.error uses Duration.zero and liveRegion: true.
          final tweenBuilder = tester.widget<TweenAnimationBuilder<double>>(
            find.byType(TweenAnimationBuilder<double>),
          );
          expect(tweenBuilder.duration, equals(Duration.zero));

          final statusNode = tester.getSemantics(find.byType(RA_StatusMessage));
          expect(
            statusNode.getSemanticsData().flagsCollection.isLiveRegion,
            isTrue,
          );
        } finally {
          semantics.dispose();
        }
      },
    );
  });

  group('UX-35: Form Ergonomics & RA_RadioGroup Ripple', () {
    testWidgets('RA_TextField forwards textInputAction and onSubmitted', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      String? submitted;

      await tester.pumpWidget(
        _wrapApp(
          home: Scaffold(
            body: RA_TextField(
              controller: controller,
              label: 'Routine Name',
              textInputAction: TextInputAction.done,
              onSubmitted: (value) => submitted = value,
            ),
          ),
        ),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.textInputAction, equals(TextInputAction.done));

      await tester.enterText(find.byType(TextField), 'Evening Meds');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(submitted, equals('Evening Meds'));
    });

    testWidgets(
      'RA_DurationField advances focus Hours -> Minutes -> Seconds on Next and unfocuses on Done',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            home: Scaffold(
              body: RA_DurationField(
                label: 'Every',
                value: const Duration(hours: 1, minutes: 2, seconds: 3),
                onChanged: (_) {},
              ),
            ),
          ),
        );

        final fields = tester
            .widgetList<TextField>(find.byType(TextField))
            .toList();
        expect(fields, hasLength(3));
        expect(fields[0].textInputAction, equals(TextInputAction.next));
        expect(fields[1].textInputAction, equals(TextInputAction.next));
        expect(fields[2].textInputAction, equals(TextInputAction.done));

        await tester.tap(find.byType(TextField).at(0));
        await tester.pump();
        expect(fields[0].focusNode!.hasFocus, isTrue);

        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();
        expect(fields[1].focusNode!.hasFocus, isTrue);

        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pump();
        expect(fields[2].focusNode!.hasFocus, isTrue);

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(fields[2].focusNode!.hasFocus, isFalse);
      },
    );

    testWidgets(
      'AdjustTodayMaxDialog and ImportDialog submit on TextInputAction.done, and SoundPicker uses search',
      (tester) async {
        late BuildContext hostCtx;
        await tester.pumpWidget(
          _wrapApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) {
                  hostCtx = ctx;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        final adjustFuture = RA_showAdjustTodayMaxDialog(
          hostCtx,
          currentMax: 3,
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '5');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(await adjustFuture, equals(5));

        String? imported;
        final importFuture = RA_showImportDialog(
          hostCtx,
          onImport: (text) async {
            imported = text;
            return true;
          },
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'RA1:sample');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await importFuture;
        expect(imported, equals('RA1:sample'));

        // Unmount previous ProviderScope before mounting with overrides.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(Duration.zero);

        final db = RA_Database.forTesting(NativeDatabase.memory());
        try {
          await tester.pumpWidget(
            _wrapApp(
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
              ],
              home: const AlarmSoundPickerPage(
                initial: RA_AlarmSound.deviceDefault,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));

          final searchField = tester.widget<TextField>(find.byType(TextField));
          expect(searchField.textInputAction, equals(TextInputAction.search));
        } finally {
          await _disposeWidgetTree(tester, db);
        }
      },
    );

    testWidgets(
      'RoutineEditPage name field uses TextInputAction.next and RA_RadioGroup hoists tint onto Material outside InkWell',
      (tester) async {
        final db = RA_Database.forTesting(NativeDatabase.memory());
        try {
          await tester.pumpWidget(
            _wrapApp(
              overrides: [
                RA_DatabaseProvider.overrideWithValue(db),
                IsProProvider.overrideWithValue(false),
              ],
              home: const RoutineEditPage(dbPath: ':memory:'),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          final nameField = tester.widget<TextField>(
            find.byType(TextField).first,
          );
          expect(nameField.textInputAction, equals(TextInputAction.next));
        } finally {
          await _disposeWidgetTree(tester, db);
        }

        await tester.pumpWidget(
          _wrapApp(
            home: Scaffold(
              body: RA_RadioGroup<int>(
                groupValue: 1,
                onChanged: (_) {},
                options: const [
                  RA_RadioOption(value: 1, title: 'Option One'),
                  RA_RadioOption(value: 2, title: 'Option Two'),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        // InkWell child must NOT be an AnimatedContainer painting over the splash.
        final inkWells = find.byType(InkWell);
        expect(inkWells, findsNWidgets(2));
        expect(
          find.descendant(
            of: inkWells.first,
            matching: find.byType(AnimatedContainer),
          ),
          findsNothing,
        );

        final selectedMaterial = tester.widget<Material>(
          find
              .ancestor(of: inkWells.first, matching: find.byType(Material))
              .first,
        );
        expect(
          selectedMaterial.color,
          equals(RA_ColourStyles.secondary.withValues(alpha: 0.08)),
        );
      },
    );
  });

  group('UX-36: Zero Em-Dash / En-Dash Hygiene in UI Strings', () {
    testWidgets('RA_SectionLabel error and templates use ASCII hyphens', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          home: Scaffold(
            body: RA_SectionLabel('Name', errorText: 'Needs value'),
          ),
        ),
      );
      expect(find.text('- Needs value'), findsOneWidget);
      expect(RA_RoutineTemplates.focusHydration.subtitle, contains('Mon-Fri'));
      expect(
        RA_RoutineTemplates.focusHydration.subtitle.contains(
          RegExp(r'[\u2013\u2014]'),
        ),
        isFalse,
      );

      final db = RA_Database.forTesting(NativeDatabase.memory());
      final id = await db.insertRoutine(
        RoutinesCompanion(
          Name: const Value('Meds'),
          IntervalSeconds: const Value(3600),
          DriftCompensationTypeCode: Value(
            DriftCompensationTypeCodeEnum.ActualDismissal.index,
          ),
        ),
      );
      final routine = await db.getRoutineById(id);
      String? subject;
      RA_ExportService.debugShareOverride = (params) async {
        subject = params.subject;
      };
      addTearDown(RA_ExportService.resetForTesting);
      try {
        await RA_ExportService.shareRoutinePreset(routine);
        expect(subject, equals('Meds - Rolling Alarm Routine'));
      } finally {
        await db.close();
      }
    });
  });
}
