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
//
// ═══ ما أضافَته مراجعةُ الميزة (2026-12-25) ═══
//
// (هـ) قراراتُ بثِّ الموقعِ النقيّة: مهلةُ الرفعِ بساعةٍ مُعامَلةٍ (١٤ ثانيةً لا،
//      ١٥ نعم، وبلا رفعٍ سابقٍ نعم) ولكلِّ رحلةٍ ساعتُها؛ والمُتتبَّعُ **كلُّ**
//      رحلاتِ الذهابِ الجاريةِ لا أُولاها؛ ورحلةٌ تَحتاجُ الموقعَ بلا بثٍّ حيٍّ
//      تَمرُّ بمسارِ الإذنِ لا ببدءٍ أعمى.
// (و) البطاقةُ لا تَدّعي ما لا يَجري: «موقعك يظهر للعميلة» والبثُّ حيٌّ وحدَه،
//     وإلّا «لا يُرسَل» ومعه زرُّ التفعيل.
// (ز) «انطلقت» بتأكيدٍ يَقولُ ما يَترتّبُ عليها، والتراجعُ لا يُرسِلُ شيئاً؛
//     و«وصلت» تَبقى ضغطةً واحدة.
// (ح) رفضُ القواعدِ يُقالُ مرّةً واحدةً بلا «إعادة المحاولة»، وبقيّةُ الأعطالِ
//     على نصِّها العامّ وزرِّها.
// (ط) الودجةُ بعدَ زوالِها: لا `setState` ولا سياق، وتُبلِّغُ مجموعةً فارغةً
//     فتَكُفُّ اللوحةُ عن الرفع.
// (ي) ربطُ اللوحة — لا تُبنى بلا Firebase فتُقرأُ نصّاً: التدفّقُ الميّتُ يُلغى
//     ويُصفَّرُ ولا يُعادُ بدؤه من مُعالِجِ موتِه، والمنحُ يَبدأُ بالوضعِ الذي
//     تَحتاجُه اللحظة، والرفعُ يَمرُّ بالمهلةِ لكلِّ رحلة، ومزامنةُ مهمّةِ
//     العاملةِ على حالِها.
//
// حارسُ المهلةِ القديمُ كان `contains('const Duration(seconds: 15)')`، وسطرُ
// فاصلِ أندرويد في إعداداتِ الموقعِ يُرضيه وحدَه — فحذفُ المهلةِ كلِّها يَمرُّ
// أخضر. الآن سلوكُ المهلةِ يُختبَرُ مباشرةً (هـ)، ونصُّ اللوحةِ يُشَدُّ إلى أنّ
// النداءَ داخلَ حلقةِ `takeDue` بعينِها (ي).
//
// ═══ ما أضافَه التحقّقُ المستقلّ (2026-12-25) ═══
//
// (ك) موتُ البثِّ لا يَصلُ دائماً باسمِ رفضِ الإذن: إطفاءُ خدمةِ الموقعِ يَصلُ
//     باسمِه، وسحبُ الإذنِ على iOS خطأَ تحديثٍ عامّاً. كان العلَمُ يَنزلُ في
//     فرعِ الرفضِ الصريحِ وحدَه، فبقيّةُ الموتِ تَتركُ البطاقةَ تَدّعي. الحكمُ
//     قرارٌ نقيٌّ يُختبَرُ سلوكُه (`fleetLocationFault`)، وربطُه في اللوحةِ
//     يُشَدُّ نصّاً: يُنادى لكلِّ خطأٍ غيرِ الرفضِ الصريح، والميّتُ يُلغى
//     ويَنزلُ علَمُه ولا يُعادُ بدؤه.
// (ل) «كلُّ موقعٍ يَمرُّ بالرفع» كان `contains('_sendRideLocations(pos);')`،
//     ويُرضيه النداءُ وهو مشروطٌ بمهمّةٍ نشطة — وسائقُ النقلِ لا مهمّةَ له،
//     فلا تُرفَعُ رحلةٌ والاختباراتُ خضراء. الآن مُعالِجُ الموقعِ يُقارَنُ كلُّه.
// (م) التراجعُ عن «تأكيد الانطلاق» كان يُختبَرُ في الذهابِ وحدَه، فشرطٌ يَجعلُ
//     التراجعَ يُرسِلُ في العودةِ يَمرُّ أخضر.

import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart'
    show
        LocationPermission,
        LocationServiceDisabledException,
        PermissionDeniedException,
        PositionUpdateException;
import 'package:zyiarah/utils/fleet_ride.dart';
import 'package:zyiarah/widgets/driver_transport_rides.dart';

String _read(String p) => File(p).readAsStringSync();

/// الشفرةُ بلا تعليقاتِها: أسطرُ التعليقِ الكاملةُ وذيولُ `//`. الأعضاءُ
/// المقروءةُ هنا لا رابطَ فيها، فلا `://` يُخشى عليه.
String _code(String s) => s
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .map((l) => l.replaceFirst(RegExp(r'\s+//.*$'), ''))
    .join('\n');

/// مسافاتٌ موحَّدة، فالمقارنةُ لا تَتبعُ تقطيعَ الأسطر.
String _squash(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// من أوّلِ قوسٍ بعدَ [signature] إلى القوسِ الذي يُغلِقُه. التوقيعُ يُعطى
/// كاملاً بمعاملاتِه، كي لا يُلتقَطَ قوسُ المعاملاتِ المُسمّاةِ جسماً.
String _block(String src, String signature) {
  final at = src.indexOf(signature);
  if (at < 0) fail('لم يُعثَر على «$signature»');
  if (src.indexOf(signature, at + 1) >= 0) fail('«$signature» مكرَّر');
  final open = src.indexOf('{', at + signature.length);
  var depth = 0;
  for (var i = open; i >= 0 && i < src.length; i++) {
    final c = src[i];
    if (c == '{') depth++;
    if (c == '}' && --depth == 0) return src.substring(open, i + 1);
  }
  fail('قوسُ «$signature» لا يُغلَق');
}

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

/// رفضُ القواعدِ كما يَصلُ من مستمعِ Firestore.
FirebaseException _firestoreError(String code) =>
    FirebaseException(plugin: 'cloud_firestore', code: code);

const _deniedText = 'حسابك غير مفعَّل كسائق نقل — راجع الإدارة';
const _sharedText = 'موقعك يظهر للعميلة الآن — أبقِ التطبيق مفتوحاً حتى تصل.';
const _notSharedText =
    'موقعك لا يُرسَل الآن، فخريطة العميلة لا تُظهر مكانك الحالي.';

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

  group('بثُّ الموقع — القراراتُ النقيّة', () {
    final t0 = DateTime.utc(2026, 12, 26, 6);
    DateTime after(int seconds) => t0.add(Duration(seconds: seconds));

    test('مهلةُ الرفع: ١٤ ثانيةً لا، ١٥ نعم، وبلا رفعٍ سابقٍ نعم', () {
      expect(kFleetLocationMinInterval, const Duration(seconds: 15));
      expect(fleetLocationDue(null, t0), isTrue);
      expect(fleetLocationDue(t0, after(14)), isFalse);
      expect(fleetLocationDue(t0, after(15)), isTrue);
      expect(
          fleetLocationDue(t0, t0.add(const Duration(milliseconds: 14999))),
          isFalse);
      // الحدُّ واحدٌ على المدى كلِّه، لا عندَ شاهدَين.
      for (var s = 0; s <= 60; s++) {
        expect(fleetLocationDue(t0, after(s)), s >= 15, reason: 'بعدَ $s ثانية');
      }
    });

    test('المهلةُ لا تَنزلُ عن نافذةِ الخادم (نحوَ عشرِ ثوانٍ)', () {
      // ما يَصلُ الخادمَ أسرعَ من نافذتِه يُتجاهَل، فمهلةٌ دونَها نداءٌ ضائع.
      expect(kFleetLocationMinInterval.inSeconds, greaterThanOrEqualTo(10));
    });

    test('ساعةٌ رجعت إلى الوراء لا تَحبسُ الرفع', () {
      expect(fleetLocationDue(t0, t0.subtract(const Duration(seconds: 1))),
          isTrue);
      expect(fleetLocationDue(t0, t0.subtract(const Duration(hours: 3))),
          isTrue);
    });

    test('لكلِّ رحلةٍ ساعتُها: رحلةٌ لا تَحبسُ أخرى', () {
      final throttle = FleetLocationThrottle();
      expect(throttle.takeDue({'a', 'b'}, t0), unorderedEquals(['a', 'b']));
      expect(throttle.takeDue({'a', 'b'}, after(14)), isEmpty);
      // رحلةٌ ثالثةٌ تَدخلُ التتبّع: تُرفَعُ فوراً ولو رُفِعت أختاها للتوّ.
      expect(throttle.takeDue({'a', 'b', 'c'}, after(14)), ['c']);
      expect(throttle.takeDue({'a', 'b', 'c'}, after(15)),
          unorderedEquals(['a', 'b']));
      expect(throttle.takeDue({'a', 'b', 'c'}, after(29)), ['c']);
      expect(throttle.takeDue({'a', 'b', 'c'}, after(30)),
          unorderedEquals(['a', 'b']));
    });

    test('ما أُخِذَ يُسجَّلُ مرفوعاً في لحظتِه — نبضةٌ تاليةٌ لا تُعيدُه', () {
      final throttle = FleetLocationThrottle();
      expect(throttle.takeDue({'a'}, t0), ['a']);
      expect(throttle.takeDue({'a'}, t0), isEmpty);
      expect(throttle.takeDue({'a'}, after(1)), isEmpty);
      expect(throttle.takeDue({'a'}, after(15)), ['a']);
      expect(throttle.takeDue({'a'}, after(16)), isEmpty);
    });

    test('ما خرجَ من التتبّعِ يُنسى، فعودتُه لا تَنتظر', () {
      final throttle = FleetLocationThrottle();
      throttle.takeDue({'a', 'b'}, t0);
      throttle.retainOnly({'b'});
      expect(throttle.takeDue({'a', 'b'}, after(5)), ['a'],
          reason: '«a» نُسيت فتُرفَع، و«b» ما زالت في مهلتِها');
    });

    test('لا رحلةَ تُتتبَّع ⇒ لا شيءَ يُرفَع', () {
      expect(FleetLocationThrottle().takeDue(const <String>{}, t0), isEmpty);
    });

    test('المُتتبَّعُ كلُّ رحلةِ ذهابٍ في الطريق — لا أُولاها', () {
      expect(
          fleetTrackedRideIds([
            _ride('outbound', 'driving', id: 'a'),
            _ride('return', 'driving', id: 'b'),
            _ride('outbound', 'accepted', id: 'c'),
            _ride('outbound', 'driving', id: 'd'),
            _ride('return', 'arrived', id: 'e'),
          ]),
          {'a', 'd'});
      expect(fleetTrackedRideIds(const []), isEmpty);
    });

    test('خطوةُ البثّ: رحلةٌ بلا بثٍّ حيٍّ تَمرُّ بالإذنِ لا ببدءٍ أعمى', () {
      for (final orderActive in [true, false]) {
        expect(
            fleetTrackingStep(
                ridesTracked: true,
                streamAlive: false,
                orderActive: orderActive),
            FleetTrackingStep.askPermission);
        expect(
            fleetTrackingStep(
                ridesTracked: true, streamAlive: true, orderActive: orderActive),
            FleetTrackingStep.track);
        // لا رحلةَ ولا بثّ: لا يُسأَلُ السائقُ عن إذنٍ لا يَحتاجُه شيء.
        expect(
            fleetTrackingStep(
                ridesTracked: false,
                streamAlive: false,
                orderActive: orderActive),
            FleetTrackingStep.none);
      }
      // فرغت المجموعة: خفيفٌ ما لم تَكُن مهمّةٌ نشطةٌ تَحتاجُ التتبّع.
      expect(
          fleetTrackingStep(
              ridesTracked: false, streamAlive: true, orderActive: false),
          FleetTrackingStep.light);
      expect(
          fleetTrackingStep(
              ridesTracked: false, streamAlive: true, orderActive: true),
          FleetTrackingStep.none);
    });

    test('رفضُ القواعدِ يُميَّزُ عن بقيّةِ أعطالِ البثّ', () {
      expect(fleetRideAccessDenied(_firestoreError('permission-denied')),
          isTrue);
      expect(fleetRideAccessDenied(_firestoreError('unavailable')), isFalse);
      expect(fleetRideAccessDenied(FirebaseException(plugin: 'cloud_firestore')),
          isFalse);
      expect(fleetRideAccessDenied(StateError('permission-denied')), isFalse);
      expect(fleetRideAccessDenied(TimeoutException('x')), isFalse);
      expect(fleetRideAccessDenied(null), isFalse);
    });

    // ——— (ك) متى يُعَدُّ البثُّ ميّتاً بعدَ خطأٍ فيه ———

    test('خطأُ البثّ: الرفضُ الصريحُ وإطفاءُ الخدمةِ موتٌ بلا سؤالِ الجهاز',
        () async {
      var asked = 0;
      Future<bool> service() async {
        asked++;
        return true;
      }

      Future<LocationPermission> permission() async {
        asked++;
        return LocationPermission.always;
      }

      // الجهازُ لو سُئلَ لَقالَ «كلُّ شيءٍ قائم»: نوعُ الخطأِ وحدَه يَحكم.
      expect(
          await fleetLocationFault(const PermissionDeniedException('x'),
              serviceEnabled: service, permission: permission),
          FleetLocationFault.permission);
      expect(
          await fleetLocationFault(const LocationServiceDisabledException(),
              serviceEnabled: service, permission: permission),
          FleetLocationFault.serviceOff);
      expect(asked, 0);
    });

    test('خطأٌ عامّ: يُسأَلُ الجهاز — الخدمةُ أوّلاً ثمّ الإذن', () async {
      // ما يَصلُ على iOS عند سحبِ الإذنِ وعند إطفاءِ الخدمةِ وعند العثرةِ
      // العابرةِ سواء، ومعه أنواعٌ ليست من `geolocator`.
      final errors = <Object>[
        const PositionUpdateException('x'),
        TimeoutException('x'),
        StateError('x'),
      ];
      const byPermission = <LocationPermission, FleetLocationFault?>{
        LocationPermission.always: null,
        LocationPermission.whileInUse: null,
        // جوابُ المتصفّحِ وحدَه، والرفضُ هناك يَصلُ باسمِه: لا يُوقَفُ به بثّ.
        LocationPermission.unableToDetermine: null,
        LocationPermission.denied: FleetLocationFault.permission,
        LocationPermission.deniedForever: FleetLocationFault.permission,
      };
      // قيمةُ إذنٍ تُضافُ إلى الحزمةِ تُراجَعُ هنا، ولا تَمرُّ بحكمٍ لم يُقرَّر.
      expect(byPermission.keys.toSet(), LocationPermission.values.toSet());

      for (final error in errors) {
        for (final entry in byPermission.entries) {
          final asked = <String>[];
          expect(
              await fleetLocationFault(
                error,
                serviceEnabled: () async {
                  asked.add('service');
                  return true;
                },
                permission: () async {
                  asked.add('permission');
                  return entry.key;
                },
              ),
              entry.value,
              reason: '$error مع ${entry.key}');
          expect(asked, ['service', 'permission'], reason: '$error');
        }
        // الخدمةُ مُطفأة: جملتُها هي الأدقّ، والإذنُ لا يُسأَلُ عنه — إطفاؤها
        // على iOS يُقرأُ في الإذنِ «مرفوضاً» كذلك.
        for (final granted in LocationPermission.values) {
          final asked = <String>[];
          expect(
              await fleetLocationFault(
                error,
                serviceEnabled: () async {
                  asked.add('service');
                  return false;
                },
                permission: () async {
                  asked.add('permission');
                  return granted;
                },
              ),
              FleetLocationFault.serviceOff,
              reason: '$error والخدمةُ مُطفأةٌ مع $granted');
          expect(asked, ['service'], reason: '$error');
        }
      }
    });

    test('تعذّرُ سؤالِ الجهازِ لا يُقرأُ «البثُّ قائم» ولا يَرمي', () async {
      Future<bool> on() async => true;
      Future<LocationPermission> granted() async => LocationPermission.always;
      const error = PositionUpdateException('x');
      // رميٌ من داخلِ المستقبَلِ ورميٌ قبلَ أن يُعادَ، و`Error` لا `Exception`:
      // كلُّها تُلتقَط — النداءُ مُسقَطٌ من مُعالِجِ الخطأ، ولا أحدَ يَلتقطُ
      // ما يَفلتُ منه.
      expect(
          await fleetLocationFault(error,
              serviceEnabled: () async => throw StateError('no channel'),
              permission: granted),
          FleetLocationFault.unknown);
      expect(
          await fleetLocationFault(error,
              serviceEnabled: () => throw StateError('no channel'),
              permission: granted),
          FleetLocationFault.unknown);
      expect(
          await fleetLocationFault(error,
              serviceEnabled: on,
              permission: () async => throw UnimplementedError()),
          FleetLocationFault.unknown);
      expect(
          await fleetLocationFault(error,
              serviceEnabled: on,
              permission: () => throw TimeoutException('x')),
          FleetLocationFault.unknown);
    });

    test('ما يُقالُ للسائق: لكلِّ سببٍ جملتُه، والمجهولُ بلا سببٍ مُدَّعى', () {
      final notices = [for (final f in FleetLocationFault.values) f.notice];
      expect(notices.toSet().length, FleetLocationFault.values.length);
      for (final notice in notices) {
        expect(notice, contains('تعطّل التتبّع'));
      }
      expect(FleetLocationFault.permission.notice, contains('إذن الموقع'));
      expect(FleetLocationFault.serviceOff.notice, contains('خدمة الموقع'));
      // جملةُ الخدمةِ لا تَتّهمُ الإذن، وجملةُ المجهولِ لا تُسمّي سبباً.
      expect(FleetLocationFault.serviceOff.notice, isNot(contains('إذن')));
      expect(FleetLocationFault.unknown.notice, isNot(contains('إذن')));
      expect(FleetLocationFault.unknown.notice, isNot(contains('خدمة')));
    });
  });

  group('الواجهة', () {
    Future<void> pump(
      WidgetTester tester, {
      required Stream<List<FleetRideView>> mine,
      required Stream<List<FleetRideView>> offered,
      Future<void> Function(String, String)? act,
      ValueChanged<Set<String>>? onTracked,
      ValueNotifier<bool>? live,
      VoidCallback? onEnable,
      ValueNotifier<bool>? shown,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      // البثُّ حيٌّ ما لم يَقُل الاختبارُ غيرَ ذلك، والودجةُ في الشجرةِ كذلك.
      final liveNow = live ?? ValueNotifier<bool>(true);
      if (live == null) addTearDown(liveNow.dispose);
      final shownNow = shown ?? ValueNotifier<bool>(true);
      if (shown == null) addTearDown(shownNow.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: SingleChildScrollView(
              child: ValueListenableBuilder<bool>(
                valueListenable: shownNow,
                builder: (context, visible, _) => visible
                    ? DriverTransportRides(
                        driverId: 'd1',
                        onTrackedRides: onTracked ?? (_) {},
                        locationLive: liveNow,
                        onEnableLocation: onEnable ?? () {},
                        mine: mine,
                        offered: offered,
                        act: act,
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    /// حدثُ بثٍّ ثمّ إطارُه: الأولى تُوصِلُ الحدثَ، والثانيةُ تَبني وتُبلِّغ.
    Future<void> settle(WidgetTester tester) async {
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
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.value([_ride('outbound', 'driving', id: 'r5')]),
        offered: Stream.value(const []),
        onTracked: reports.add,
      );
      expect(find.text('رحلاتي (1)'), findsOneWidget);
      expect(find.text('العميلة: نورة'), findsOneWidget);
      expect(find.text('اتصال'), findsOneWidget);
      expect(find.text('أنزلت العاملات عند العميلة'), findsOneWidget);
      expect(find.text('اعتذار'), findsNothing);
      // البثُّ حيّ ⇒ الجملةُ القائمةُ على حالِها.
      expect(find.text(_sharedText), findsOneWidget);
      expect(find.text('تفعيل الموقع'), findsNothing);
      expect(reports, [
        {'r5'}
      ]);
    });

    testWidgets('المقبولةُ قبلَ الانطلاق: اعتذارٌ بتأكيد، ولا موقع', (tester) async {
      final calls = <String>[];
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'accepted', id: 'r2')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
        onTracked: reports.add,
      );
      expect(reports, isEmpty, reason: 'لا رحلةَ تُتتبَّع ⇒ لا تبليغ');
      await tester.tap(find.text('اعتذار'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty, reason: 'الاعتذارُ لا يُرسَلُ بلا تأكيد');
      await tester.tap(find.text('رجوع'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty, reason: 'التراجعُ عن الحوارِ لا يُرسِلُ اعتذاراً');
      await tester.tap(find.text('اعتذار'));
      await tester.pumpAndSettle();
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
      expect(find.text(_deniedText), findsNothing,
          reason: 'عطلٌ عابرٌ ليس رفضَ قواعد');
    });

    // ——— (هـ) المجموعةُ المُتتبَّعة ———

    testWidgets('كلُّ رحلاتِ الذهابِ الجاريةِ تُبلَّغُ معاً، لا أُولاها',
        (tester) async {
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.value([
          _ride('outbound', 'driving', id: 'a'),
          _ride('outbound', 'driving', id: 'b'),
          _ride('return', 'driving', id: 'c'),
          _ride('outbound', 'accepted', id: 'd'),
        ]),
        offered: Stream.value(const []),
        onTracked: reports.add,
      );
      expect(find.text('رحلاتي (4)'), findsOneWidget);
      expect(reports, [
        {'a', 'b'}
      ]);
    });

    testWidgets('المجموعةُ تَتبعُ البثّ: تُبلَّغُ عند تغيّرِها وحدَه، وتَفرغُ',
        (tester) async {
      final mine = StreamController<List<FleetRideView>>();
      addTearDown(mine.close);
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: mine.stream,
        offered: Stream.value(const []),
        onTracked: reports.add,
      );
      expect(reports, isEmpty, reason: 'قبلَ أوّلِ حدثٍ لا يُبلَّغُ شيء');

      mine.add([
        _ride('outbound', 'driving', id: 'a'),
        _ride('outbound', 'driving', id: 'b'),
      ]);
      await settle(tester);
      expect(reports, [
        {'a', 'b'}
      ]);

      // لقطةٌ جديدةٌ بالمجموعةِ نفسِها: لا تبليغَ ثانياً.
      mine.add([
        _ride('outbound', 'driving', id: 'b'),
        _ride('outbound', 'driving', id: 'a'),
      ]);
      await settle(tester);
      expect(reports, hasLength(1));

      mine.add([_ride('outbound', 'driving', id: 'b')]);
      await settle(tester);
      expect(reports.last, {'b'});

      // اكتملت الأخيرةُ (تَخرجُ من «رحلاتي»): المجموعةُ فارغةٌ فيَكُفُّ الرفع.
      mine.add(const []);
      await settle(tester);
      expect(reports, hasLength(3));
      expect(reports.last, isEmpty);
    });

    testWidgets('فشلُ بثِّ «رحلاتي» يُفرِغُ المجموعة، وعودتُه تُعيدُها',
        (tester) async {
      final mine = StreamController<List<FleetRideView>>();
      addTearDown(mine.close);
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: mine.stream,
        offered: Stream.value(const []),
        onTracked: reports.add,
      );
      mine.add([_ride('outbound', 'driving', id: 'a')]);
      await settle(tester);
      expect(reports, [
        {'a'}
      ]);

      // ما لا يَراه السائقُ لا يُرفَعُ موقعُه عليه.
      mine.addError(StateError('x'));
      await settle(tester);
      expect(find.text('تعذّر تحميل رحلاتك'), findsOneWidget);
      expect(reports.last, isEmpty);

      mine.add([_ride('outbound', 'driving', id: 'a')]);
      await settle(tester);
      expect(reports.last, {'a'});
      expect(reports, hasLength(3));
    });

    // ——— (و) البطاقةُ الصادقة ———

    testWidgets('البثُّ ليس حيّاً: البطاقةُ تَقولُ «لا يُرسَل» وتَعرضُ زرَّ التفعيل',
        (tester) async {
      final live = ValueNotifier<bool>(false);
      addTearDown(live.dispose);
      var enables = 0;
      await pump(
        tester,
        mine: Stream.value([_ride('outbound', 'driving', id: 'r5')]),
        offered: Stream.value(const []),
        live: live,
        onEnable: () => enables++,
      );
      expect(find.text(_notSharedText), findsOneWidget);
      expect(find.text(_sharedText), findsNothing,
          reason: 'لا يُقالُ للسائقِ إنّ العميلةَ تَراه ولا شيءَ يُرسَل');
      expect(find.textContaining('يظهر للعميلة'), findsNothing);

      await tester.tap(find.text('تفعيل الموقع'));
      await tester.pump();
      expect(enables, 1, reason: 'الزرُّ يُشغّلُ مسارَ الإذنِ في اللوحة');

      // مُنِحَ الإذنُ وبدأ البثّ: البطاقةُ تَنقلبُ بلا إعادةِ تشغيل.
      live.value = true;
      await tester.pump();
      expect(find.text(_sharedText), findsOneWidget);
      expect(find.text(_notSharedText), findsNothing);
      expect(find.text('تفعيل الموقع'), findsNothing);

      // وماتَ البثُّ بعدَها: تَعودُ إلى الصدق.
      live.value = false;
      await tester.pump();
      expect(find.text(_notSharedText), findsOneWidget);
      expect(find.text(_sharedText), findsNothing);
      expect(find.text('تفعيل الموقع'), findsOneWidget);
    });

    testWidgets('رحلةٌ لا يُرفَعُ موقعُها: لا جملةَ موقعٍ ولا زرَّ تفعيل',
        (tester) async {
      final live = ValueNotifier<bool>(false);
      addTearDown(live.dispose);
      await pump(
        tester,
        mine: Stream.value([
          _ride('return', 'driving', id: 'r6'),
          _ride('outbound', 'accepted', id: 'r7'),
        ]),
        offered: Stream.value(const []),
        live: live,
      );
      expect(find.text('رحلاتي (2)'), findsOneWidget);
      expect(find.text(_notSharedText), findsNothing);
      expect(find.text(_sharedText), findsNothing);
      expect(find.text('تفعيل الموقع'), findsNothing);
    });

    // ——— (ز) «انطلقت» بتأكيد ———

    testWidgets('«انطلقت» في الذهاب: تأكيدٌ يَقولُ ما يَترتّب، والتراجعُ لا يُرسِلُ شيئاً',
        (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        mine: Stream.value([_ride('outbound', 'accepted', id: 'r1')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
      );
      final dialog = find.byType(AlertDialog);
      Finder said(String part) =>
          find.descendant(of: dialog, matching: find.textContaining(part));

      await tester.tap(find.text('انطلقت'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty, reason: 'لا يُرسَلُ شيءٌ قبلَ التأكيد');
      expect(dialog, findsOneWidget);
      expect(said('تأكيد الانطلاق'), findsOneWidget);
      expect(said('لا يمكنك الاعتذار عن الرحلة'), findsOneWidget);
      expect(said('يختفي زر «اعتذار»'), findsOneWidget);
      expect(said('تُبلَّغ العميلة أن الفريق في الطريق'), findsOneWidget);
      expect(said('يبدأ إرسال موقعك'), findsOneWidget);

      await tester.tap(find.text('رجوع'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(calls, isEmpty, reason: 'التراجعُ لا يُرسِلُ شيئاً');
      expect(find.text('اعتذار'), findsOneWidget, reason: 'الرحلةُ على حالِها');

      // والإغلاقُ بالنقرِ خارجَ الحوارِ تراجعٌ كذلك.
      await tester.tap(find.text('انطلقت'));
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(calls, isEmpty);

      await tester.tap(find.text('انطلقت'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('نعم، انطلقت'));
      await tester.pumpAndSettle();
      expect(calls, ['r1:driving']);
    });

    testWidgets(
        '«انطلقت» في العودة: التأكيدُ بلا ذكرِ العميلةِ ولا الموقع، والتراجعُ لا يُرسِلُ شيئاً',
        (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'accepted', id: 'r2')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
      );
      final dialog = find.byType(AlertDialog);
      Finder said(String part) =>
          find.descendant(of: dialog, matching: find.textContaining(part));

      await tester.tap(find.text('انطلقت'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(dialog, findsOneWidget);
      expect(said('لا يمكنك الاعتذار عن الرحلة'), findsOneWidget);
      expect(said('يختفي زر «اعتذار»'), findsOneWidget);
      // لا إشعارَ للعميلةِ ولا رفعَ موقعٍ في العودة، فلا يُوعَدُ بهما.
      expect(said('العميلة'), findsNothing);
      expect(said('موقعك'), findsNothing);

      // (م) التراجعُ واحدٌ للساقَين: كان يُختبَرُ في الذهابِ وحدَه، فشرطٌ
      // يَجعلُه يُرسِلُ في العودةِ يَمرُّ أخضر — والانطلاقُ لا رجعةَ فيه.
      await tester.tap(find.text('رجوع'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(calls, isEmpty, reason: 'التراجعُ في العودةِ لا يُرسِلُ شيئاً');
      expect(find.text('اعتذار'), findsOneWidget, reason: 'الرحلةُ على حالِها');

      // والإغلاقُ بالنقرِ خارجَ الحوارِ تراجعٌ في العودةِ كذلك.
      await tester.tap(find.text('انطلقت'));
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(calls, isEmpty);

      await tester.tap(find.text('انطلقت'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('نعم، انطلقت'));
      await tester.pumpAndSettle();
      expect(calls, ['r2:driving']);
    });

    testWidgets('«وصلت» تَبقى ضغطةً واحدةً بلا حوار', (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'driving', id: 'r3')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
      );
      await tester.tap(find.text('وصلت بيت العميلة'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pump();
      expect(calls, ['r3:arrived']);
    });

    testWidgets('الإتمامُ بتأكيدِه كما كان', (tester) async {
      final calls = <String>[];
      await pump(
        tester,
        mine: Stream.value([_ride('outbound', 'driving', id: 'r4')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
      );
      await tester.tap(find.text('أنزلت العاملات عند العميلة'));
      await tester.pumpAndSettle();
      expect(find.text('هل نزلت العاملات عند العميلة؟'), findsOneWidget);
      expect(calls, isEmpty);
      await tester.tap(find.text('رجوع'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(find.text('أنزلت العاملات عند العميلة'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('نعم'));
      await tester.pumpAndSettle();
      expect(calls, ['r4:completed']);
    });

    // ——— (ح) رفضُ القواعد ———

    testWidgets('رفضُ القواعدِ للبثَّين: يُقالُ مرّةً واحدةً بلا «إعادة المحاولة»',
        (tester) async {
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.error(_firestoreError('permission-denied')),
        offered: Stream.error(_firestoreError('permission-denied')),
        onTracked: reports.add,
      );
      expect(find.text(_deniedText), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsNothing,
          reason: 'إعادةُ المحاولةِ لا تُصلِحُ حساباً غيرَ مفعَّل');
      expect(find.text('تعذّر تحميل رحلاتك'), findsNothing);
      expect(find.text('تعذّر تحميل الرحلات المتاحة'), findsNothing);
      expect(reports, isEmpty);
    });

    testWidgets('رفضُ «المتاحة» وحدَها: الجملةُ مرّةً، و«رحلاتي» تُعرَضُ كما هي',
        (tester) async {
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'accepted', id: 'r2')]),
        offered: Stream.error(_firestoreError('permission-denied')),
      );
      expect(find.text(_deniedText), findsOneWidget);
      expect(find.text('رحلاتي (1)'), findsOneWidget);
      expect(find.text('اعتذار'), findsOneWidget);
      expect(find.text('تعذّر تحميل الرحلات المتاحة'), findsNothing);
      expect(find.text('إعادة المحاولة'), findsNothing);
    });

    testWidgets('رفضُ «رحلاتي» وحدَها: الجملةُ مرّةً، و«المتاحة» تُعرَضُ كما هي',
        (tester) async {
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.error(_firestoreError('permission-denied')),
        offered: Stream.value([_ride('outbound', 'offered', id: 'r9')]),
        onTracked: reports.add,
      );
      expect(find.text(_deniedText), findsOneWidget);
      expect(find.text('رحلات متاحة (1)'), findsOneWidget);
      expect(find.text('قبول الرحلة'), findsOneWidget);
      expect(find.text('تعذّر تحميل رحلاتك'), findsNothing);
      expect(find.text('إعادة المحاولة'), findsNothing);
      expect(reports, isEmpty);
    });

    testWidgets('عطلٌ آخرُ في Firestore يَبقى على نصِّه العامِّ وزرِّه',
        (tester) async {
      await pump(
        tester,
        mine: Stream.error(_firestoreError('unavailable')),
        offered: Stream.error(TimeoutException('x')),
      );
      expect(find.text(_deniedText), findsNothing);
      expect(find.text('تعذّر تحميل رحلاتك'), findsOneWidget);
      expect(find.text('تعذّر تحميل الرحلات المتاحة'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsNWidgets(2));
    });

    testWidgets('رفضٌ لبثٍّ وعطلٌ عابرٌ لآخر: كلٌّ بنصِّه', (tester) async {
      await pump(
        tester,
        mine: Stream.error(_firestoreError('permission-denied')),
        offered: Stream.error(_firestoreError('unavailable')),
      );
      expect(find.text(_deniedText), findsOneWidget);
      expect(find.text('تعذّر تحميل رحلاتك'), findsNothing);
      expect(find.text('تعذّر تحميل الرحلات المتاحة'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
    });

    // ——— (ط) الودجةُ بعدَ زوالِها ———

    testWidgets('زوالُ الودجةِ يُبلِّغُ مجموعةً فارغةً فتَكُفُّ اللوحةُ عن الرفع',
        (tester) async {
      final shown = ValueNotifier<bool>(true);
      addTearDown(shown.dispose);
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.value([_ride('outbound', 'driving', id: 'r5')]),
        offered: Stream.value(const []),
        onTracked: reports.add,
        shown: shown,
      );
      expect(reports, [
        {'r5'}
      ]);
      shown.value = false;
      await tester.pump();
      expect(find.text('رحلاتي (1)'), findsNothing);
      expect(reports, [
        {'r5'},
        <String>{},
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('زوالُ ودجةٍ لم تُبلِّغ برحلةٍ لا يُبلِّغُ شيئاً', (tester) async {
      final shown = ValueNotifier<bool>(true);
      addTearDown(shown.dispose);
      final reports = <Set<String>>[];
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'accepted', id: 'r2')]),
        offered: Stream.value(const []),
        onTracked: reports.add,
        shown: shown,
      );
      shown.value = false;
      await tester.pump();
      expect(reports, isEmpty);
    });

    testWidgets('تأكيدُ حوارٍ بعدَ زوالِ الودجة: لا يُرسَلُ شيءٌ ولا يُرمى',
        (tester) async {
      final shown = ValueNotifier<bool>(true);
      addTearDown(shown.dispose);
      final calls = <String>[];
      await pump(
        tester,
        mine: Stream.value([_ride('return', 'accepted', id: 'r2')]),
        offered: Stream.value(const []),
        act: (id, action) async => calls.add('$id:$action'),
        shown: shown,
      );
      await tester.tap(find.text('اعتذار'));
      await tester.pumpAndSettle();
      expect(find.text('اعتذار عن الرحلة'), findsOneWidget);

      // الحوارُ ابنُ المُلاحِ لا ابنُ الودجة: يَبقى وهي تَزول.
      shown.value = false;
      await tester.pump();
      expect(find.text('رحلاتي (1)'), findsNothing);
      expect(find.text('اعتذار عن الرحلة'), findsOneWidget);

      await tester.tap(find.text('أعتذر'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: '`setState` بعدَ التخلّصِ يَرمي');
      expect(calls, isEmpty);
    });

    testWidgets('ردٌّ يَصلُ بعدَ زوالِ الودجة — نجاحاً أو فشلاً — لا يُرمى',
        (tester) async {
      for (final fails in [false, true]) {
        final shown = ValueNotifier<bool>(true);
        addTearDown(shown.dispose);
        final gate = Completer<void>();
        await pump(
          tester,
          mine: Stream.value(const []),
          offered: Stream.value([_ride('outbound', 'offered', id: 'r9')]),
          act: (id, action) => gate.future,
          shown: shown,
        );
        await tester.tap(find.text('قبول الرحلة'));
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget,
            reason: 'النداءُ جارٍ');

        shown.value = false;
        await tester.pump();
        if (fails) {
          gate.completeError(TimeoutException('x'));
        } else {
          gate.complete();
        }
        await tester.pump();
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'fails=$fails');
      }
    });
  });

  group('الربط', () {
    late final String dash = _read('lib/screens/driver_dashboard.dart');
    // حالةُ اللوحةِ وحدَها: في الملفِّ ودجةٌ أخرى لها `dispose` خاصٌّ بها.
    late final String state = dash.substring(
        dash.indexOf('class _DriverDashboardState'),
        dash.indexOf('class _HoldToActButton extends StatefulWidget'));
    const startSignature =
        'Future<void> _startPositionStream({required bool tracking}) async';

    test('اللوحةُ تَعرضُ القسمَ لسائقِ النقلِ وحدَه وتَصِلُه ببثِّ الموقع', () {
      expect(dash, contains('_isTransportDriver(snapshot.data))'));
      expect(dash, contains("d['type'] == 'driver'"));
      expect('DriverTransportRides('.allMatches(dash).length, 1);
      final at = dash.indexOf('DriverTransportRides(');
      final mount = _squash(dash.substring(at, dash.indexOf('),', at)));
      expect(mount, contains('driverId: _currentDriverId!,'));
      expect(mount, contains('onTrackedRides: _setTrackedRides,'));
      expect(mount, contains('locationLive: _locationLive,'));
      expect(mount, contains('onEnableLocation: _ensureLocationPermission,'));
    });

    test('الرفعُ يَمرُّ بالمهلةِ لكلِّ رحلة — لا نداءَ خارجَ حلقةِ `takeDue`', () {
      // موضعٌ واحدٌ يَرفعُ الموقعَ في اللوحةِ كلِّها، وهو داخلَ الحلقة.
      expect("'action': 'location'".allMatches(dash).length, 1);
      final send =
          _squash(_code(_block(state, 'void _sendRideLocations(Position pos)')));
      const loop = 'for (final rideId in '
          '_rideThrottle.takeDue(_trackedRides, DateTime.now())) {';
      expect(send, contains(loop));
      expect('for ('.allMatches(send).length, 1);
      expect(send.indexOf("'action': 'location'"),
          greaterThan(send.indexOf(loop)));
      expect(send, contains("'rideId': rideId,"));
      expect(send, contains("httpsCallable('updateFleetRide')"));
      // المهلةُ قرارُ `fleet_ride.dart` وحدَه: لا فاصلَ يُعادُ حسابُه هنا.
      expect(send, isNot(contains('.difference(')));
      expect(send, isNot(contains('Duration(')));
      expect(
          state,
          contains('final FleetLocationThrottle _rideThrottle = '
              'FleetLocationThrottle();'));
    });

    test('كلُّ موقعٍ يَصلُ من التدفّقِ يَمرُّ بالرفع — بلا شرطِ مهمّةٍ نشطة', () {
      // (ل) مُعالِجُ الموقعِ يُقارَنُ **كلُّه**. الحارسُ السابقُ كان
      // `contains('_sendRideLocations(pos);')`، والنداءُ يَبقى حاضراً بنصِّه
      // وهو محشورٌ في فرعِ `if (oid != null) {…}` أو مسبوقٌ بشرطِه — وسائقُ
      // النقلِ لا مهمّةَ له، فلا تُرفَعُ رحلةٌ والاختباراتُ خضراء.
      final start = _squash(_code(_block(state, startSignature)));
      const open = ').listen((pos) { ';
      const close = ' }, onError: (e) {';
      expect(open.allMatches(start).length, 1);
      expect(close.allMatches(start).length, 1);
      expect(
          start.substring(
              start.indexOf(open) + open.length, start.indexOf(close)),
          'if (!_posHub.isClosed) _posHub.add(pos); '
          'final oid = _activeOrderId; '
          'if (oid != null) { _orderService '
          '.updateDriverLocation(oid, GeoPoint(pos.latitude, pos.longitude)) '
          r'.catchError((e) => debugPrint("Location sync write error: $e")); } '
          '_sendRideLocations(pos);');
    });

    test('تغيّرُ المجموعة: الخطوةُ من القرارِ النقيّ، وبلا `setState`', () {
      final set = _squash(
          _code(_block(state, 'void _setTrackedRides(Set<String> rideIds)')));
      expect(set, contains('_trackedRides = Set.unmodifiable(rideIds);'));
      expect(set, contains('_rideThrottle.retainOnly(_trackedRides);'));
      expect(
          set,
          contains('switch (fleetTrackingStep( '
              'ridesTracked: _trackedRides.isNotEmpty, '
              'streamAlive: _hasLocationStream, '
              'orderActive: _activeOrderId != null, )) {'));
      expect(
          set,
          contains('case FleetTrackingStep.track: '
              '_startPositionStream(tracking: true);'));
      expect(
          set,
          contains('case FleetTrackingStep.light: '
              '_startPositionStream(tracking: false);'));
      expect(
          set,
          contains('case FleetTrackingStep.askPermission: '
              '_ensureLocationPermission();'));
      // تُنادى من `dispose` الودجة، و`setState` على الأبِ حينَها يَرمي.
      expect(set, isNot(contains('setState(')));
    });

    test('تدفّقٌ ماتَ برفضِ الإذن: يُلغى ويُصفَّرُ ويَنزلُ علَمُه، ولا يُعادُ بدؤه',
        () {
      final raw = _block(
          _block(state, startSignature), 'if (e is PermissionDeniedException)');
      final death = _squash(_code(raw));
      expect(death, contains('if (gen != _posStreamGen) return;'));
      // الميّتُ يُؤخَذُ قبلَ تصفيرِ الحقل، وإلّا أُلغي `null` وبقي الاشتراكُ
      // الأصليُّ مفتوحاً فلا يَفتحُ `geolocator` غيرَه.
      final take = death.indexOf('final dead = _posSub;');
      expect(take, greaterThanOrEqualTo(0));
      expect(death.indexOf('_posSub = null;'), greaterThan(take));
      expect(death, contains('dead?.cancel();'));
      expect(death, contains('_posTracking = false;'));
      expect(death, contains('_locationLive.value = false;'));
      // لا بدءَ من هنا ولا إعادةَ بناء: كلاهما يُعيدُ المحاولةَ بلا إذنٍ فيَدور.
      for (final banned in [
        '_stopSync(',
        '_startPositionStream(',
        '_ensureLocationPermission(',
        'setState(',
      ]) {
        expect(death, isNot(contains(banned)),
            reason: 'مُعالِجُ موتِ التدفّقِ يُنادي $banned');
      }
      // السائقُ يُخبَرُ ويُعطى المَخرج — إحالةٌ يَضغطُها هو، لا نداء.
      expect(death, contains('showSnackBar('));
      expect(death, contains('onPressed: _ensureLocationPermission,'));
      // المنعُ أعلاه على شفرةٍ بلا تعليقات، والتعليقُ هو الذي يُسمّي ما أُزيل:
      // فلو لم يَحذف `_code` شيئاً لَسقطَ المنعُ على توثيقِه.
      expect(raw, contains('_stopSync'));
      // وجملتُه هي جملةُ السببِ نفسِه حين يُعرَفُ بسؤالِ الجهاز (ك).
      expect(
          death,
          contains(
              "content: const Text('${FleetLocationFault.permission.notice}'),"));
    });

    test('خطأُ بثٍّ غيرُ الرفضِ الصريح: يُحكَمُ فيه، والميّتُ يُلغى ويَنزلُ علَمُه',
        () {
      // (ك) كلُّ خطأٍ غيرِ الرفضِ الصريحِ يُسلَّمُ للحكمِ بجيلِ بثِّه. كان
      // يُكتَبُ في السجلِّ وحدَه، فموتٌ بإطفاءِ خدمةِ الموقعِ — أو بسحبِ الإذنِ
      // على iOS حيثُ لا يَصلُ باسمِه — يَتركُ العلَمَ مرفوعاً والبطاقةَ تَدّعي.
      expect(
          _squash(_code(_block(state, startSignature))),
          endsWith(r'} else { debugPrint("Location stream error: $e"); '
              '_stopStreamIfDead(e, gen); } }); }'));
      final raw = _block(state,
          'Future<void> _stopStreamIfDead(Object error, int gen) async');
      final body = _squash(_code(raw));
      // القرارُ كلُّه بترتيبِه: الحكمُ بسؤالَين **بلا نافذة**، ثمّ الجيلُ (نداءٌ
      // أحدثُ أو `dispose` سبقَ الجواب)، ثمّ الميّتُ يُؤخَذُ قبلَ تصفيرِ الحقلِ
      // (وغيابُه يَعني أنّ خطأً سابقاً نظّفَ وأخبر)، ثمّ العلَم، ثمّ الإلغاء.
      expect(
          body,
          startsWith('{ final fault = await fleetLocationFault( error, '
              'serviceEnabled: Geolocator.isLocationServiceEnabled, '
              'permission: Geolocator.checkPermission, ); '
              'if (fault == null) return; '
              'if (gen != _posStreamGen) return; '
              'final dead = _posSub; '
              'if (dead == null) return; '
              '_posSub = null; '
              '_locationLive.value = false; '
              'dead.cancel(); '
              'if (mounted) { ScaffoldMessenger.of(context).showSnackBar('));
      // السائقُ يُخبَرُ بسببِ الموتِ نفسِه ويُعطى المَخرج — إحالةٌ يَضغطُها هو.
      expect(body, contains('content: Text(fault.notice),'));
      expect(body, contains('onPressed: _ensureLocationPermission,'));
      // لا بدءَ من هنا ولا إعادةَ بناء، ولا نافذةَ إذنٍ من مُعالِجِ خطأ. ولا
      // تُمَسُّ المهمّةُ النشطةُ ولا وضعُها: بهما يَمنعُ `_startSync` بدءاً
      // أعمى مع كلِّ بناء، وهو وخدمةُ الموقعِ مُطفأةٌ يَفتحُ نافذةَ النظام.
      for (final banned in [
        '_stopSync(',
        '_startSync(',
        '_startPositionStream(',
        '_ensureLocationPermission(',
        'setState(',
        'requestPermission',
        '_activeOrderId',
        '_posTracking',
      ]) {
        expect(body, isNot(contains(banned)),
            reason: 'مُعالِجُ موتِ البثِّ يَمَسُّ $banned');
      }
      // المنعُ أعلاه على شفرةٍ بلا تعليقات، والتعليقُ هو الذي يُسمّي ما تُرِكَ
      // عن قصد: فلو لم يَحذف `_code` شيئاً لَسقطَ المنعُ على توثيقِه.
      for (final named in ['_activeOrderId', '_posTracking', '_startSync']) {
        expect(raw, contains(named), reason: 'التعليقُ لا يُسمّي $named');
      }
    });

    test('«البثُّ حيّ» مصدرٌ واحدٌ تُصغي إليه البطاقة', () {
      expect(
          state,
          contains('final ValueNotifier<bool> _locationLive = '
              'ValueNotifier<bool>(false);'));
      expect(state,
          contains('bool get _hasLocationStream => _locationLive.value;'));
      expect(state, isNot(contains('bool _hasLocationStream')),
          reason: 'علَمٌ ثانٍ يَفترقُ عمّا تَراه البطاقة');
      final start = _squash(_code(_block(state, startSignature)));
      // بعدَ التخلّصِ لا تدفّقَ يُنشأُ ولا مُصغٍ يُبلَّغ.
      expect(
          start,
          startsWith('{ if (!mounted) return; '
              'if (_posSub != null && _posTracking == tracking) return;'));
      expect(start, contains('_locationLive.value = true;'));
      final dispose = _squash(_code(_block(state, 'void dispose()')));
      expect(dispose, contains('_trackedRides = const <String>{};'));
      expect(dispose, contains('_locationLive.dispose();'));
    });

    test('منحُ الإذنِ يَبدأُ البثَّ بما تَحتاجُه اللحظة — رحلةٌ سبقت المنحَ لا تَنتظر',
        () {
      expect(
          _squash(state),
          contains('bool get _needsTracking => '
              '_activeOrderId != null || _trackedRides.isNotEmpty;'));
      final flow = _squash(_code(
          _block(state, 'Future<void> _requestLocationPermission() async')));
      expect('_startPositionStream('.allMatches(flow).length, 1);
      const start = '_startPositionStream(tracking: _needsTracking);';
      final granted = flow.indexOf('if (granted) {');
      expect(granted, greaterThanOrEqualTo(0));
      expect(flow.indexOf(start),
          inExclusiveRange(granted, flow.indexOf('} else {', granted)));
    });

    test('مسارُ الإذنِ واحدٌ في المرّة', () {
      expect(
          _squash(_code(
              _block(state, 'Future<void> _ensureLocationPermission() async'))),
          '{ if (_permissionFlowRunning) return; '
          '_permissionFlowRunning = true; '
          'try { await _requestLocationPermission(); } '
          'finally { _permissionFlowRunning = false; } }');
    });

    test('مزامنةُ مهمّةِ العاملةِ على حالِها', () {
      // بدءُ المهمّةِ أعمى كما كان، ولا يَمرُّ بمسارِ الإذن.
      expect(
          _squash(_code(_block(state, 'void _startSync(String orderId)'))),
          '{ if (_activeOrderId == orderId && _posTracking) return; '
          '_activeOrderId = orderId; '
          '_startPositionStream(tracking: true); }');
      // المهمّةُ تُصفَّرُ **قبلَ** قراءةِ الحاجة: لعاملةٍ بلا رحلاتٍ تَصيرُ
      // `_needsTracking` كاذبةً فيَعودُ التدفّقُ خفيفاً كما كان، ولسائقِ نقلٍ
      // في رحلةِ ذهابٍ تَبقى صادقةً فلا يُنزَلُ تدفّقُه.
      expect(
          _squash(_code(_block(state, 'void _stopSync()'))),
          '{ _activeOrderId = null; '
          'if (_hasLocationStream) '
          '_startPositionStream(tracking: _needsTracking); }');
      expect(state,
          contains('.addPostFrameCallback((_) => _startSync(focus.id));'));
      expect(
          'addPostFrameCallback((_) => _stopSync());'.allMatches(state).length,
          2);
    });

    test('الاستعلامانِ ممّا تُجيزُه القواعد، ولا كتابةَ مباشرةً على الرحلات', () {
      final w = _read('lib/widgets/driver_transport_rides.dart');
      expect(w, contains(".where('driver_uid', isEqualTo: widget.driverId)"));
      expect(w, contains(".where('status', whereIn: kFleetMineStatuses)"));
      expect(w, contains(".where('status', isEqualTo: 'offered')"));
      expect(w, contains("httpsCallable('updateFleetRide')"));
      // القواعدُ تُجيزُ للسائقِ قراءةَ رحلاتِه في هذه الحالاتِ الثلاثِ وحدَها،
      // وحالةٌ رابعةٌ في الاستعلامِ تَرفضُه كلَّه.
      expect(kFleetMineStatuses,
          unorderedEquals(['accepted', 'driving', 'arrived']));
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
