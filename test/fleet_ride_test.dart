// رحلاتُ سائقي المؤسّسة — جهةُ التطبيق (طلبُ المالك 2026-12-25).
//
// ═══ ما يحرسه ═══
//
// (أ) `FleetRideView`: كلُّ زرٍّ يَعرضُه التطبيقُ يَقبلُه الخادمُ من تلك الحالةِ
//     على تلك الساق — يُقرأُ جدولُ `FROM` من `functions/fleet.js` لا يُكتَبُ
//     ثانيةً. زرٌّ لا يَقبلُه الخادمُ يَفشلُ عندَ السائقِ وحدَه.
// (ب) الموقعُ الحيُّ في طريقِ الذهابِ وحدَه، والاعتذارُ قبلَ الانطلاقِ وحدَه.
// (ج) الواجهة: المعروضُ بلا بياناتِ العميلة، والمقبولُ بها، والفشلُ لا يُقرأُ
//     «لا رحلات».
// (د) الربط: اللوحةُ تَعرضُ القسمَ لسائقِ النقلِ وحدَه وتَرفعُ الموقعَ عبرَ
//     الدالّةِ السحابيّةِ لا بكتابةٍ مباشرة، والاستعلامانِ ممّا تُجيزُه القواعد.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyiarah/utils/fleet_ride.dart';
import 'package:zyiarah/widgets/driver_transport_rides.dart';

String _read(String p) => File(p).readAsStringSync();

/// `FROM` في الخادم: ساق ← فعل ← الحالاتُ التي يَجوزُ منها.
Map<String, Map<String, Set<String>>> _serverFrom() {
  final src = _read('functions/fleet.js');
  final out = <String, Map<String, Set<String>>>{};
  for (final leg in ['outbound', 'return']) {
    final m = RegExp('^  $leg: \\{(.*)\\},\$', multiLine: true).firstMatch(src);
    expect(m, isNotNull, reason: 'FROM.$leg غير موجود في fleet.js');
    out[leg] = {
      for (final a in RegExp(r'(\w+): \[([^\]]*)\]').allMatches(m!.group(1)!))
        a.group(1)!: RegExp(r'"(\w+)"')
            .allMatches(a.group(2)!)
            .map((x) => x.group(1)!)
            .toSet(),
    };
  }
  return out;
}

FleetRideView _ride(String leg, String status, {String id = 'r1'}) =>
    FleetRideView.fromDoc(id, {
      'leg': leg,
      'status': status,
      'order_code': 'ZY-7',
      'zone_name': 'حي الروضة',
      'passenger_count': 2,
      'pickup_at': DateTime.utc(2026, 12, 26, 6),
      if (status != 'offered') ...{
        'client_name': 'نورة',
        'client_phone': '0500000000',
        'pickup': {'lat': 17.1, 'lng': 42.6, 'label': 'مقر المؤسسة'},
        'dropoff': {'lat': 17.2, 'lng': 42.7, 'label': 'بيت العميلة'},
      },
    })!;

const _statuses = [
  'offered', 'accepted', 'driving', 'arrived', 'completed', 'cancelled',
];

void main() {
  group('FleetRideView', () {
    test('كلُّ زرٍّ يَقبلُه الخادمُ من حالتِه على ساقِه', () {
      final from = _serverFrom();
      var buttons = 0;
      for (final leg in ['outbound', 'return']) {
        for (final st in _statuses) {
          final r = _ride(leg, st);
          final next = r.nextAction;
          if (next != null) {
            buttons++;
            if (next.action == 'accept') {
              expect(st, 'offered');
            } else {
              expect(from[leg]![next.action] ?? const <String>{}, contains(st),
                  reason: '$leg/$st ⇒ ${next.action} يَرفضُه الخادم');
            }
            expect(RegExp(r'[A-Za-z]').hasMatch(next.label), isFalse);
          }
          expect(r.canRelease, (from[leg]!['release'] ?? {}).contains(st),
              reason: 'اعتذار $leg/$st');
          expect(r.tracksLocation, (from[leg]!['location'] ?? {}).contains(st),
              reason: 'موقع $leg/$st');
        }
      }
      // ذهاب: قبول، انطلقت، أنزلت. عودة: قبول، انطلقت، وصلت، المقرّ.
      expect(buttons, 7);
    });

    test('كلُّ حالةٍ بيدِ السائقِ لها فعلٌ تالٍ يُنهيها — لا رحلةَ عالقة', () {
      for (final leg in ['outbound', 'return']) {
        var st = 'offered';
        final seen = <String>[];
        while (true) {
          final next = _ride(leg, st).nextAction;
          if (next == null) break;
          seen.add(next.action);
          st = next.action == 'accept' ? 'accepted' : next.action;
          expect(seen.length, lessThan(8));
        }
        expect(st, 'completed', reason: '$leg تَتوقّفُ عند $st');
      }
    });

    test('حالاتُ «رحلاتي» هي ما للسائقِ فيه فعل', () {
      final withAction = {
        for (final leg in ['outbound', 'return'])
          for (final st in _statuses)
            if (st != 'offered' && _ride(leg, st).nextAction != null) st,
      };
      expect(kFleetMineStatuses.toSet(), withAction);
    });

    test('قراءةٌ متسامحة: ساقٌ أو حالةٌ مجهولةٌ لا تُعرَض، والعددُ لا يَقلُّ عن واحد',
        () {
      expect(FleetRideView.fromDoc('x', {'leg': 'sideways', 'status': 'offered'}),
          isNull);
      expect(FleetRideView.fromDoc('x', {'leg': 'outbound'}), isNull);
      final r = FleetRideView.fromDoc(
          'x', {'leg': 'return', 'status': 'offered', 'passenger_count': 0})!;
      expect(r.passengerCount, 1);
      expect(r.passengersLabel, 'عاملة واحدة');
      expect(r.pickupAt, isNull);
      expect(r.clientPhone, isNull);
      expect(_ride('outbound', 'offered').passengersLabel, '2 عاملات');
    });

    test('الوجهةُ الآن: نقطةُ الركوبِ ثمّ نقطةُ النزول', () {
      expect(_ride('outbound', 'accepted').currentTarget!.label, 'مقر المؤسسة');
      expect(_ride('outbound', 'driving').currentTarget!.label, 'بيت العميلة');
      expect(_ride('return', 'driving').currentTarget!.label, 'مقر المؤسسة');
      expect(_ride('return', 'arrived').currentTarget!.label, 'بيت العميلة');
      expect(_ride('outbound', 'offered').currentTarget, isNull);
    });

    test('الترتيبُ: الأقربُ موعداً أوّلاً', () {
      final a = FleetRideView.fromDoc('a', {
        'leg': 'outbound', 'status': 'offered',
        'pickup_at': DateTime.utc(2026, 12, 27),
      })!;
      final b = FleetRideView.fromDoc('b', {
        'leg': 'outbound', 'status': 'offered',
        'pickup_at': DateTime.utc(2026, 12, 26),
      })!;
      final c = FleetRideView.fromDoc(
          'c', {'leg': 'outbound', 'status': 'offered'})!;
      expect(sortFleetRides([a, c, b]).map((r) => r.id), ['b', 'a', 'c']);
    });
  });

  group('الواجهة', () {
    Future<void> pump(
      WidgetTester tester, {
      required Stream<List<FleetRideView>> mine,
      required Stream<List<FleetRideView>> offered,
      Future<void> Function(String, String)? act,
      ValueChanged<String?>? onTracked,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: DriverTransportRides(
                driverId: 'd1',
                onTrackedRide: onTracked ?? (_) {},
                mine: mine,
                offered: offered,
                act: act,
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('المعروضُ بلا بياناتِ العميلة، وقبولُه نداءٌ واحد', (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        mine: Stream.value(const []),
        offered: Stream.value([_ride('outbound', 'offered', id: 'r9')]),
        act: (id, action) async => calls.add('$id:$action'),
      );
      expect(find.text('رحلات متاحة (1)'), findsOneWidget);
      expect(find.textContaining('حي الروضة'), findsOneWidget);
      expect(find.textContaining('نورة'), findsNothing);
      expect(find.text('اتصال'), findsNothing);
      expect(find.text('رحلاتي (0)'), findsNothing);
      await tester.tap(find.text('قبول الرحلة'));
      await tester.pump();
      await tester.pump();
      expect(calls, ['r9:accept']);
    });

    testWidgets('رحلتي في الطريق: العميلةُ والاتصالُ، والموقعُ يُبلَّغُ للّوحة',
        (tester) async {
      String? tracked = 'unset';
      await pump(
        tester,
        mine: Stream.value([_ride('outbound', 'driving', id: 'r5')]),
        offered: Stream.value(const []),
        onTracked: (id) => tracked = id,
      );
      expect(find.text('رحلاتي (1)'), findsOneWidget);
      expect(find.text('العميلة: نورة'), findsOneWidget);
      expect(find.text('اتصال'), findsOneWidget);
      expect(find.text('أنزلت العاملات عند العميلة'), findsOneWidget);
      expect(find.text('اعتذار'), findsNothing);
      expect(find.textContaining('أبقِ التطبيق مفتوحاً'), findsOneWidget);
      expect(tracked, 'r5');
    });

    testWidgets('المقبولةُ قبلَ الانطلاق: اعتذارٌ بتأكيد، ولا موقع', (tester) async {
      final calls = <String>[];
      String? tracked = 'unset';
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'accepted', id: 'r2')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
        onTracked: (id) => tracked = id,
      );
      expect(tracked, 'unset', reason: 'لا رحلةَ تُتتبَّع ⇒ لا تبليغ');
      await tester.tap(find.text('اعتذار'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty, reason: 'الاعتذارُ لا يُرسَلُ بلا تأكيد');
      await tester.tap(find.text('أعتذر'));
      await tester.pumpAndSettle();
      expect(calls, ['r2:release']);
    });

    testWidgets('فشلُ التحميلِ لا يُقرأُ «لا رحلات»', (tester) async {
      await pump(
        tester,
        mine: Stream.error(StateError('x')),
        offered: Stream.value(const []),
      );
      expect(find.text('تعذّر تحميل رحلاتك'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
    });
  });

  group('الربط', () {
    test('اللوحةُ تَعرضُ القسمَ لسائقِ النقلِ وحدَه وتَرفعُ الموقعَ عبرَ الخادم', () {
      final src = _read('lib/screens/driver_dashboard.dart');
      expect(src, contains('_isTransportDriver(snapshot.data))'));
      expect(src, contains("d['type'] == 'driver'"));
      expect(src, contains('onTrackedRide: _setTrackedRide'));
      expect(src, contains("'action': 'location'"));
      expect(src, contains('if (rid != null) _sendRideLocation(rid, pos);'));
      // تهدئةٌ: نداءٌ سحابيٌّ مع كلِّ نبضةِ GPS يُغرِقُ الخادم.
      expect(src, contains('const Duration(seconds: 15)'));
    });

    test('الاستعلامانِ ممّا تُجيزُه القواعد، ولا كتابةَ مباشرةً على الرحلات', () {
      final w = _read('lib/widgets/driver_transport_rides.dart');
      expect(w, contains(".where('driver_uid', isEqualTo: widget.driverId)"));
      expect(w, contains(".where('status', isEqualTo: 'offered')"));
      expect(w, contains("httpsCallable('updateFleetRide')"));
      final rules = _read('firestore.rules');
      final i = rules.indexOf('match /transport_rides/{rideId}');
      expect(i, greaterThan(0));
      final block = rules.substring(i, rules.indexOf('\n    }', i));
      expect(block, contains('resource.data.driver_uid == request.auth.uid'));
      expect(block, contains("resource.data.status == 'offered'"));
      expect(block, contains('allow write: if false;'));
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final s = f.readAsStringSync();
        expect(
            RegExp(r"collection\('transport_rides'\)[\s\S]{0,80}\.(set|update|add|delete)\(")
                .hasMatch(s),
            isFalse,
            reason: '${f.path} يَكتبُ على transport_rides مباشرةً');
      }
    });

    test('أفعالُ التطبيقِ كلُّها ممّا يَعرفُه الخادم', () {
      final server = _read('functions/fleet.js');
      final m = RegExp(r'const ACTIONS = Object\.freeze\(\[([^\]]*)\]\)')
          .firstMatch(server)!;
      final actions =
          RegExp(r'"(\w+)"').allMatches(m.group(1)!).map((x) => x.group(1)!).toSet();
      final used = <String>{'release', 'location'};
      for (final leg in ['outbound', 'return']) {
        for (final st in _statuses) {
          final n = _ride(leg, st).nextAction;
          if (n != null) used.add(n.action);
        }
      }
      expect(used, actions);
    });
  });
}
