import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:rolling_alarm/database/database.dart';
import 'package:rolling_alarm/enums/drift_compensation_type_code.dart';
import 'package:rolling_alarm/enums/log_action_type_code.dart';
import 'package:rolling_alarm/services/widget.dart';

void main() {
  final homeWidgetCalls = <MethodCall>[];
  final uiSchedulerCalls = <MethodCall>[];

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

    const homeWidgetChannel = MethodChannel('home_widget');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(homeWidgetChannel, (MethodCall call) async {
          homeWidgetCalls.add(call);
          return true;
        });

    const uiSchedulerChannel = MethodChannel(
      'com.casellaweb.rolling_alarm/alarm_ui_scheduler',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(uiSchedulerChannel, (MethodCall call) async {
          uiSchedulerCalls.add(call);
          return null;
        });
  });

  group('RA_WidgetService', () {
    late RA_Database db;

    setUp(() {
      db = RA_Database.forTesting(NativeDatabase.memory());
      homeWidgetCalls.clear();
      uiSchedulerCalls.clear();
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'updateWidgetState pushes joined active routines, handles null state, and redraws after all writes',
      () async {
        final now = DateTime.now();
        final nextTrigger = now.add(const Duration(hours: 2));

        final activeWithState = await db.insertRoutineWithInitialState(
          routine: RoutinesCompanion(
            Name: const Value('Hydrate'),
            IntervalSeconds: const Value(3600),
            DriftCompensationTypeCode: Value(
              DriftCompensationTypeCodeEnum.ActualDismissal.index,
            ),
            IsActive: const Value(true),
          ),
          nextTriggerTime: nextTrigger,
        );
        await db.insertLogEntry(
          LogEntriesCompanion(
            RoutineId: Value(activeWithState),
            Timestamp: Value(now),
            LogActionTypeCode: Value(LogActionTypeCodeEnum.Dismiss.index),
          ),
        );
        await db.insertLogEntry(
          LogEntriesCompanion(
            RoutineId: Value(activeWithState),
            Timestamp: Value(now),
            LogActionTypeCode: Value(LogActionTypeCodeEnum.Dismiss.index),
          ),
        );

        final activeNoState = await db.insertRoutine(
          RoutinesCompanion(
            Name: const Value('No State Yet'),
            IntervalSeconds: const Value(1800),
            DriftCompensationTypeCode: Value(
              DriftCompensationTypeCodeEnum.ActualDismissal.index,
            ),
            IsActive: const Value(true),
          ),
        );

        // Inactive routine must be ignored.
        await db.insertRoutineWithInitialState(
          routine: RoutinesCompanion(
            Name: const Value('Inactive'),
            IntervalSeconds: const Value(3600),
            DriftCompensationTypeCode: Value(
              DriftCompensationTypeCodeEnum.ActualDismissal.index,
            ),
            IsActive: const Value(false),
          ),
          nextTriggerTime: nextTrigger,
        );

        await RA_WidgetService.updateWidgetState(db: db);

        final saved = <String, Object?>{};
        for (final call in homeWidgetCalls) {
          if (call.method == 'saveWidgetData') {
            final args = call.arguments as Map<Object?, Object?>;
            saved[args['id'] as String] = args['data'];
          }
        }

        final expectedClock = DateFormat('hh:mm a').format(nextTrigger.toLocal());
        expect(saved['routine_${activeWithState}_name'], equals('Hydrate'));
        expect(
          saved['routine_${activeWithState}_next_alarm_time'],
          equals(expectedClock),
        );
        expect(
          saved['routine_${activeWithState}_interval_time'],
          equals('1h'),
        );
        expect(
          saved['routine_${activeWithState}_dismissals_today'],
          equals('2'),
        );

        expect(saved['routine_${activeNoState}_name'], equals('No State Yet'));
        expect(
          saved['routine_${activeNoState}_next_alarm_time'],
          equals('--:--'),
        );
        expect(
          saved['routine_${activeNoState}_interval_time'],
          equals('30m'),
        );
        expect(
          saved['routine_${activeNoState}_dismissals_today'],
          equals('0'),
        );
        expect(saved.length, equals(8));

        // updateWidget must be called strictly AFTER all saveWidgetData calls.
        final lastSaveIndex = homeWidgetCalls.lastIndexWhere(
          (c) => c.method == 'saveWidgetData',
        );
        final updateIndex = homeWidgetCalls.indexWhere(
          (c) => c.method == 'updateWidget',
        );
        expect(updateIndex, greaterThan(lastSaveIndex));
        expect(
          uiSchedulerCalls.any((c) => c.method == 'refreshWidgets'),
          isTrue,
        );
      },
    );
  });
}
