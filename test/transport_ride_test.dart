// نقلُ العاملاتِ عبر مواصلات — جهةُ التطبيق.
//
// ═══ ما يحرسه ═══
//
// (أ) `TransportLegView`: قراءةُ ما يَكتبُه الخادمُ على الطلبِ بلا Firebase —
//     ولا حرفَ لاتينيّاً خامّاً في واجهةٍ عربيّة.
// (ب) مرآةُ الحالاتِ: مجموعتا الحيِّ والنهائيِّ هنا تُساويانِ ما في
//     `functions/transport.js` حرفاً — تُقرأُ من الملفِّ لا تُكتَبُ ثانيةً.
// (ج) `transportSettingsPayload`: الفراغُ قرارٌ وخطأُ الكتابةِ ليس قراراً،
//     والمفاتيحُ المكتوبةُ **مجموعةً كاملةً** تُساوي ما يَقرؤه الخادمُ
//     (`normalizeConfig`) — نمطُ «قرارٌ يُقرأُ بافتراضٍ صامتٍ ويَعرفُه محرِّرٌ
//     واحد» المسجَّلُ في CLAUDE.md أربعَ مرّات.
// (د) الربطُ: شاشةُ الإدارةِ تُنادي `retryTransportRide` وتَعرضُ البطاقة،
//     وشاشةُ العاملةِ تَعرضُ السيارة، وشاشةُ الإعداداتِ تَكتبُ المستندَ عبرَ
//     البوّابةِ لا بيدِها.
// (هـ) التحويلُ والإعادةُ يَقولانِ الحقيقة: تحويلُ ساقٍ **حيّةٍ** يُؤكَّدُ قبلَ
//     النداء (كلُّ زرٍّ مشدودٌ إلى جوابِه، وإغلاقُ الحوارِ بلا زرٍّ ليس موافقة)،
//     والحوارُ لا يَعِدُ بإبقاءِ الرحلةِ الحاليّةِ لساقٍ ما زالت `requesting`،
//     و«حُوِّلت ✅» لـ`ok == true` وحدَه — والعائدُ كان يُهمَل.
// (و) شاشةُ تتبّعِ العميلة: الزرّانِ يَبلُغانِ رقماً يُطلَبُ (النائبُ `000000000`
//     غائبٌ)، والاسمُ لا يُكذِّبُ الرقم، وشارةُ «اتصال ضعيف» حيث يُنتظَرُ موقعٌ
//     وحدَه.
// (ز) تصنيفُ الموظَّفِ يُقرأُ صارماً ويُحدَّدُ عندَ الإنشاءِ وحدَه: فرعُ التعديلِ
//     لا يَكتبُه، والغائبُ «غير مصنَّف» لا سائقٌ مُفترَض.
//
// شرائحُ الشفرةِ في فحوصِ الربطِ تُحَدُّ **بالبنية** (موازنةُ أقواس) لا بعدِّ
// أحرف، وتُقرأُ بعدَ حجبِ التعليقات — وكلُّ فحصٍ سالبٍ هناك يُقابِلُه إثباتٌ
// أنّ الشريحةَ ما زالت تَرى ما حولَه، فلا يَمُرُّ أخضرَ على شريحةٍ جوفاء.

import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyiarah/utils/phone_format.dart';
import 'package:zyiarah/utils/transport_ride.dart';
import 'package:zyiarah/utils/transport_settings.dart';

import 'helpers/strip_comments.dart';

String _read(String p) => File(p).readAsStringSync();

/// المسافاتُ والأسطرُ الجديدةُ مسافةً واحدة — فلا يَكسِرُ الفحصَ التفافُ سطر.
String _flat(String s) => s.replaceAll(RegExp(r'\s+'), ' ');

/// نهايةُ نصٍّ دارتيٍّ يَبدأُ عندَ `i` (علامةُ اقتباسِه): يَفهمُ الثلاثيَّ
/// والخامَّ والهروبَ و`${…}` المتداخل، فلا يُخِلُّ قوسٌ داخلَ نصٍّ بالموازنة.
int _stringEnd(String s, int i) {
  final q = s[i];
  final quote = s.startsWith(q * 3, i) ? q * 3 : q;
  final isRaw = i > 0 &&
      s[i - 1] == 'r' &&
      (i < 2 || !RegExp(r'[A-Za-z0-9_$]').hasMatch(s[i - 2]));
  var j = i + quote.length;
  while (j < s.length) {
    if (!isRaw && s[j] == r'\') {
      j += 2;
    } else if (!isRaw && s.startsWith(r'${', j)) {
      j = _spanEnd(s, j + 1, '{', '}');
    } else if (s.startsWith(quote, j)) {
      return j + quote.length;
    } else {
      j++;
    }
  }
  return s.length;
}

/// من القوسِ الفاتحِ عندَ `i` إلى ما بعدَ غلقِه المقابل — حدٌّ بنيويٌّ لا عدُّ
/// أحرف. يُنادى على نصٍّ حُجِبَت تعليقاتُه.
int _spanEnd(String s, int i, String open, String close) {
  expect(i >= 0 && i < s.length && s[i] == open, isTrue,
      reason: 'لا «$open» عندَ الموضعِ $i — المِرساةُ التي قبلَه اختفت');
  var depth = 0;
  var j = i;
  while (j < s.length) {
    final c = s[j];
    if (c == "'" || c == '"') {
      j = _stringEnd(s, j);
      continue;
    }
    if (c == open) depth++;
    if (c == close && --depth == 0) return j + 1;
    j++;
  }
  fail('قوسٌ «$open» بلا غلقٍ من الموضعِ $i');
}

/// جسمُ دالّةٍ من توقيعِها. قائمةُ المعامَلاتِ تُوازَنُ **أوّلاً** ثمّ يُؤخَذُ
/// أوّلُ `{` بعدَها: أوّلُ `{` بعدَ الاسمِ قد يَكونُ قوسَ المعامَلاتِ المُسمّاة
/// (`{String? via}`) — فخٌّ مسجَّلٌ في هذا المستودع.
String _methodBody(String code, String signature) {
  final i = code.indexOf(signature);
  expect(i, greaterThan(-1), reason: 'التوقيعُ «$signature» اختفى');
  expect(code.indexOf(signature, i + 1), -1,
      reason: '«$signature» ليس فريداً');
  final paramsEnd = _spanEnd(code, code.indexOf('(', i), '(', ')');
  final open = code.indexOf('{', paramsEnd);
  return code.substring(open, _spanEnd(code, open, '{', '}'));
}

/// مجموعةٌ من ثابتٍ جافاسكربتيٍّ `Object.freeze(["a", "b"])` في الخادم.
Set<String> _jsSet(String src, String name) {
  final m = RegExp('const $name = Object\\.freeze\\(\\[([^\\]]*)\\]\\)')
      .firstMatch(src);
  expect(m, isNotNull, reason: '$name غير موجود في transport.js');
  return RegExp(r'"(\w+)"')
      .allMatches(m!.group(1)!)
      .map((x) => x.group(1)!)
      .toSet();
}

void main() {
  group('TransportLegView', () {
    test('يَقرأُ ساقاً كاملةً، ويَرُدُّ null لما لم يُطلَب', () {
      final order = {
        'transport': {
          'outbound': {
            'state': 'accepted',
            'gen': 2,
            'driver': {'name': 'سالم', 'phone': '0509', 'plate': 'أ ب ج 123'},
            'pickup_at': Timestamp.fromMillisecondsSinceEpoch(1700000000000),
            'eta_minutes': 7,
          },
        },
      };
      final v = TransportLegView.fromOrder(order, 'outbound')!;
      expect(v.state, 'accepted');
      expect(v.isLive, isTrue);
      expect(v.isFinal, isFalse);
      expect(v.canRetry, isFalse);
      expect(v.driverLine, 'سالم — أ ب ج 123');
      expect(v.driverPhone, '0509');
      expect(v.etaMinutes, 7);
      expect(v.pickupAt, isNotNull);
      expect(v.legLabel, 'الذهاب');
      expect(v.provider, isNull);
      expect(v.providerLabel, isNull);
      expect(TransportLegView.fromOrder(order, 'return'), isNull);
      expect(TransportLegView.fromOrder({}, 'outbound'), isNull);
      expect(
          TransportLegView.fromOrder({'transport': 'x'}, 'outbound'), isNull);
    });

    test('الفشلُ والإلغاءُ وحدَهما يُجيزانِ الإعادة، والمكتملُ نهائيّ', () {
      TransportLegView of(String st) => TransportLegView.fromOrder({
            'transport': {
              'return': {
                'state': st,
                'error': st == 'failed' ? 'HTTP 503' : ''
              },
            },
          }, 'return')!;
      expect(of('failed').canRetry, isTrue);
      expect(of('failed').error, 'HTTP 503');
      expect(of('cancelled').canRetry, isTrue);
      expect(of('completed').canRetry, isFalse);
      expect(of('completed').isFinal, isTrue);
      expect(of('requested').canRetry, isFalse);
      expect(of('cancelled').error, isNull, reason: 'الفراغُ ليس خطأً');
    });

    test('كلُّ حالةٍ يَعرفُها الخادمُ لها تسميةٌ عربيّةٌ لا لاتينيّة', () {
      final server = _read('functions/transport.js');
      final all = {
        ..._jsSet(server, 'LIVE_STATES'),
        ..._jsSet(server, 'FINAL_STATES')
      };
      for (final st in all) {
        final label = transportStateLabel(st);
        expect(label, isNot('غير معروفة'), reason: 'حالةُ $st بلا تسمية');
        expect(RegExp(r'[A-Za-z]').hasMatch(label), isFalse,
            reason: 'تسميةُ $st تَحملُ حروفاً لاتينيّة');
      }
      expect(transportStateLabel('teleported'), 'غير معروفة');
    });
  });

  group('الناقلُ والتحويل', () {
    TransportLegView of(String st, String provider) =>
        TransportLegView.fromOrder({
          'transport': {
            'outbound': {'state': st, 'provider': provider},
          },
        }, 'outbound')!;

    test('الناقلُ يُسمّى بالعربيّة', () {
      expect(of('accepted', 'fleet').providerLabel, 'سائقو المؤسسة');
      expect(of('accepted', 'fleet').isOwnFleet, isTrue);
      expect(of('accepted', 'mowasalat').providerLabel, 'مواصلات');
      expect(of('accepted', 'mowasalat').isOwnFleet, isFalse);
      expect(of('accepted', 'x').providerLabel, 'غير معروف');
    });

    test('التحويلُ قبلَ التحرّكِ وحدَه — مرآةُ UNDERWAY_STATES', () {
      final server = _read('functions/transport.js');
      final underway = _jsSet(server, 'UNDERWAY_STATES');
      expect(underway, isNotEmpty);
      for (final st in {...kTransportLiveStates, ...kTransportFinalStates}) {
        expect(of(st, 'fleet').canTransfer, !underway.contains(st),
            reason: 'حالةُ $st');
      }
    });

    test('شاشةُ الإدارةِ تَعرضُ الناقلَ وتُحوِّلُ بـvia', () {
      final src = _read('lib/screens/admin/admin_order_details_screen.dart');
      expect(src, contains('leg.providerLabel'));
      expect(src, contains('leg.canTransfer && leg.provider != null && _canEditOrders'));
      expect(src, contains("via: leg.isOwnFleet ? 'partner' : 'fleet'"));
      final index = _read('functions/index.js');
      expect(index, contains('via === "fleet" || via === "partner"'));
    });
  });

  group('مرآةُ الحالاتِ مع الخادم', () {
    test('kTransportLiveStates/kTransportFinalStates تُساويانِ transport.js',
        () {
      final server = _read('functions/transport.js');
      expect(kTransportLiveStates, _jsSet(server, 'LIVE_STATES'));
      expect(kTransportFinalStates, _jsSet(server, 'FINAL_STATES'));
    });

    test('المهلةُ الافتراضيّةُ تُطابقُ الخادم', () {
      final server = _read('functions/transport.js');
      final m =
          RegExp(r'const DEFAULT_LEAD_MINUTES = (\d+);').firstMatch(server);
      expect(int.parse(m!.group(1)!), kTransportDefaultLeadMinutes);
    });
  });

  group('transportSettingsPayload', () {
    TransportSettingsResult build({
      bool enabled = true,
      String provider = 'mowasalat',
      String lat = '17.15',
      String lng = '42.62',
      String label = 'المقرّ',
      String lead = '45',
      String url = 'https://api.example',
      String policy = 'partner_only',
      String ownMinutes = '',
    }) =>
        transportSettingsPayload(
          enabled: enabled,
          provider: provider,
          lat: lat,
          lng: lng,
          label: label,
          leadMinutes: lead,
          baseUrl: url,
          dispatchPolicy: policy,
          ownAcceptMinutes: ownMinutes,
        );

    test('مستندٌ صالحٌ كاملُ المفاتيح، والأرقامُ العربيّةُ تُقبَل', () {
      final r = build(lat: '١٧٫١٥', lng: '٤٢٫٦٢', lead: '٣٠');
      expect(r.ok, isTrue, reason: r.error);
      final p = r.payload!;
      expect((p['hq_location'] as GeoPoint).latitude, 17.15);
      expect((p['hq_location'] as GeoPoint).longitude, 42.62);
      expect(p['lead_minutes'], 30);
      expect(p['provider'], 'mowasalat');
      expect(p['enabled'], isTrue);
    });

    test('الفراغُ قرار: مهلةٌ فارغةٌ = الافتراضيّ، واسمٌ فارغٌ = «مقر المؤسسة»',
        () {
      final r = build(lead: '', label: '  ');
      expect(r.ok, isTrue, reason: r.error);
      expect(r.payload!['lead_minutes'], kTransportDefaultLeadMinutes);
      expect(r.payload!['hq_label'], 'مقر المؤسسة');
    });

    test(
        'خطأُ الكتابةِ ليس قراراً: إحداثيٌّ أو مهلةٌ لا تَنحلُّ تُرفَضُ باسمِها',
        () {
      expect(build(lat: 'abc').error, contains('خط عرض'));
      expect(build(lng: '200').error, contains('خط طول'));
      expect(build(lat: '', lng: '42').error, contains('خط عرض'),
          reason: 'إحداثيٌّ واحدٌ بلا الآخر ليس مقرّاً');
      expect(build(lead: 'x').error, contains('مهلة'));
      expect(build(lead: '0').error, contains('مهلة'));
      expect(build(provider: 'uber').error, contains('مزوّد'));
    });

    test('التفعيلُ يَشترطُ مقرّاً، ومواصلات يَشترطُ عنوان https', () {
      expect(build(lat: '', lng: '').error, contains('موقع المقرّ'));
      final off = build(enabled: false, lat: '', lng: '', url: '');
      expect(off.ok, isTrue, reason: off.error);
      expect(off.payload!['hq_location'], isNull);
      expect(build(url: '').error, contains('https'));
      expect(build(url: 'http://x').error, contains('https'));
      final sim = build(provider: 'simulator', url: '');
      expect(sim.ok, isTrue, reason: sim.error);
    });

    test('سياسةُ الإسناد: مرآةُ الخادم، والعنوانُ يُطلَبُ بحسبِها', () {
      final server = _read('functions/transport.js');
      expect(kTransportDispatchPolicies.toSet(),
          _jsSet(server, 'DISPATCH_POLICIES'));
      final m = RegExp(r'const DEFAULT_OWN_ACCEPT_MINUTES = (\d+);')
          .firstMatch(server);
      expect(int.parse(m!.group(1)!), kTransportDefaultOwnAcceptMinutes);

      expect(build(policy: 'uber').error, contains('سياسة'));
      for (final p in kTransportDispatchPolicies) {
        expect(RegExp(r'[A-Za-z]').hasMatch(transportPolicyLabel(p)), isFalse);
      }
    });

    test(
        'عنوانُ الشريك: كلُّ مكتوبٍ يَبدأُ بـhttps تحتَ كلِّ سياسة، والفراغُ حيثُ الشريكُ اختياريّ',
        () {
      // **«سائقو المؤسّسةِ فقط» كانت لا تُسأَلُ عن العنوان** — فـ`http://…`
      // أو نصٌّ عابرٌ يُخزَّنُ، والخادمُ لا يُهملُه: يَبني مزوّدَ مواصلات منه
      // عندَ «حوّلها إلى مواصلات» وعندَ إلغاءِ ساقٍ قديمة، ويُرسِلُ إليه مفتاحَ
      // الواجهةِ وإحداثيّاتِ العميلة. فالفراغُ قرارٌ والمكتوبُ خطأً ليس قراراً.
      for (final policy in kTransportDispatchPolicies) {
        for (final bad in const ['http://api.example', 'anything', 'api.example']) {
          final r = build(policy: policy, url: bad);
          expect(r.ok, isFalse, reason: '$policy قَبِلَت «$bad»');
          expect(r.error, contains('https'), reason: '$policy / $bad');
        }
        final good = build(policy: policy, url: '  https://api.example  ');
        expect(good.ok, isTrue, reason: '$policy: ${good.error}');
        expect(good.payload!['api_base_url'], 'https://api.example');
        expect(good.payload!['dispatch_policy'], policy);
      }
      // الفراغ: خطأٌ حيثُ مواصلات هي الناقلُ الوحيد، وقرارٌ حيثُ هي اختياريّة.
      expect(build(url: '').error, contains('https'));
      expect(build(url: '   ').error, contains('https'));
      for (final optional in const ['own_first', 'own_only']) {
        for (final blank in const ['', '   ']) {
          final r = build(policy: optional, url: blank);
          expect(r.ok, isTrue, reason: '$optional: ${r.error}');
          expect(r.payload!['api_base_url'], '');
        }
        // والرسالةُ تَقولُ المَخرجَين كليهما حيثُ الفراغُ جائز.
        expect(build(policy: optional, url: 'http://x').error,
            contains('فارغاً'));
      }
      expect(build(url: 'http://x').error, isNot(contains('فارغاً')),
          reason: 'تحتَ «مواصلات فقط» الفراغُ ليس مَخرجاً فلا يُعرَض');
      // خارجَ «مواصلات مفعَّلة» لا يُسأَلُ عن العنوانِ كما كان.
      expect(build(provider: 'simulator', policy: 'own_only', url: 'anything').ok,
          isTrue);
      expect(build(enabled: false, policy: 'own_only', url: 'anything').ok,
          isTrue);
    });

    test('مهلةُ قبولِ سائقِ المؤسّسةِ تُفحَصُ حيثُ تُستعمَلُ وحدَه', () {
      // **حقلٌ مخفيٌّ كان يَحجبُ حفظَ الإعداداتِ كلِّها.** الشاشةُ تَرسمُ الحقلَ
      // تحتَ كلِّ سياسةٍ غيرِ «مواصلات فقط»، والمتحكِّمُ يَحفظُ ما كُتِبَ فيه
      // وهو ظاهر؛ فمَن كتبَ صفراً ثمّ عادَ إلى «مواصلات فقط» رُفِضَ حفظُه —
      // أيُّ حفظ — برسالةٍ عن حقلٍ لا يَراه.
      // `1441` أوّلُ ما فوقَ الحدّ، و`1440` نفسُها مقبولةٌ أدناه: الحدُّ الأعلى
      // مشدودٌ من جهتَيه لا من بعيد (`2000`).
      const invalid = ['0', '1441', '2000', 'x', '-3', '1.5'];
      for (final bad in invalid) {
        final hidden = build(ownMinutes: bad);
        expect(hidden.ok, isTrue,
            reason: '«مواصلات فقط» رَفضَت الحفظَ بسببِ الحقلِ المخفيّ: «$bad»');
        expect(hidden.payload!['own_accept_minutes'],
            kTransportDefaultOwnAcceptMinutes,
            reason: 'قيمةٌ لا تَصلُحُ تَعودُ إلى الافتراضيِّ لا تُخزَّن');
        for (final used in const ['own_first', 'own_only']) {
          expect(build(policy: used, ownMinutes: bad).error,
              contains('مهلة قبول'),
              reason: '$used تَستعملُ المهلةَ فخطؤها يُرفَضُ باسمِه: «$bad»');
        }
      }
      for (final policy in kTransportDispatchPolicies) {
        // الفراغُ قرارٌ تحتَ كلِّ سياسة، والصالحةُ تُحفَظُ كما هي — ومنها
        // تحتَ «مواصلات فقط»، كي لا تَضيعَ عندَ العودةِ إلى سياسةٍ تَستعملُها.
        expect(build(policy: policy).payload!['own_accept_minutes'],
            kTransportDefaultOwnAcceptMinutes);
        expect(build(policy: policy, ownMinutes: '  ').payload!['own_accept_minutes'],
            kTransportDefaultOwnAcceptMinutes);
        expect(build(policy: policy, ownMinutes: '٢٠').payload!['own_accept_minutes'],
            20);
        expect(build(policy: policy, ownMinutes: '1').payload!['own_accept_minutes'],
            1);
        expect(
            build(policy: policy, ownMinutes: '1440').payload!['own_accept_minutes'],
            1440);
      }
    });

    test('والشاشةُ تُخفي حقلَ المهلةِ تحتَ «مواصلات فقط» — وهو ما يُسوِّغُ القاعدة',
        () {
      // لو صارَ الحقلُ ظاهراً تحتَ كلِّ سياسةٍ لَزالَ سببُ التسامحِ، فيُراجَع.
      final src = _read('lib/screens/admin/admin_settings_screen.dart');
      expect(src, contains("if (_transportPolicy != 'partner_only')"));
      expect(src, contains('ownAcceptMinutes: _transportOwnMinutesCtrl.text'));
    });

    test('المفاتيحُ المكتوبةُ مجموعةً كاملةً = ما يَقرؤه الخادم', () {
      final written = build().payload!.keys.toSet();
      final server = _read('functions/transport.js');
      final i = server.indexOf('function normalizeConfig(');
      final j = server.indexOf('\n}', i);
      final body = server.substring(i, j);
      final read = RegExp(r'\bd\.(\w+)')
          .allMatches(body)
          .map((m) => m.group(1)!)
          .toSet();
      expect(written, read,
          reason:
              'محرِّرُ الإعداداتِ والخادمُ اختلفا على مفاتيحِ system_configs/transport');
    });
  });

  group('الربط', () {
    test(
        'شاشةُ الإدارةِ تَعرضُ البطاقةَ وتُنادي retryTransportRide على الفشلِ وحدَه',
        () {
      final src = _read('lib/screens/admin/admin_order_details_screen.dart');
      expect(src, contains("httpsCallable('retryTransportRide')"));
      expect(src, contains('_buildTransportCard(data)'));
      expect(src, contains("if (data['transport'] is Map)"));
      expect(src, contains('if (leg.canRetry && _canEditOrders)'),
          reason:
              'زرُّ الإعادةِ على رحلةٍ حيّةٍ يُلغيها — يُعرَضُ للفشلِ والإلغاءِ فقط');
      // الحالةُ تُعرَضُ بتسميتِها العربيّةِ لا بالحقلِ الخامّ.
      expect(src, contains('leg.stateLabel'));
    });

    test('شاشةُ العاملةِ تَعرضُ سيارةَ الذهابِ ثمّ العودةِ بعدَ الإنجاز', () {
      final src = _read('lib/screens/driver_dashboard.dart');
      expect(src, contains('_buildTransportAlert(data, status)'));
      expect(src, contains("status == 'completed' ? 'return' : 'outbound'"));
    });

    test('شاشةُ الإعداداتِ تَكتبُ المستندَ عبرَ البوّابةِ لا بيدِها', () {
      final src = _read('lib/screens/admin/admin_settings_screen.dart');
      expect(src, contains('transportSettingsPayload('));
      expect(src, contains("doc('transport')"));
      // لا مفتاحَ من مفاتيحِ المستندِ مكتوباً بيدٍ في الشاشة (يُقرأُ فقط).
      expect(RegExp(r"'hq_location':\s").hasMatch(src), isFalse,
          reason: 'كتابةٌ يدويّةٌ لمفتاحِ النقلِ خارجَ البوّابة');
    });

    test(
        'المستندُ لا يَحملُ سرّاً: لا مفتاحَ واجهةٍ في الشاشةِ ولا في البوّابة',
        () {
      for (final f in [
        'lib/screens/admin/admin_settings_screen.dart',
        'lib/utils/transport_settings.dart',
      ]) {
        final src = _read(f);
        expect(RegExp(r"'api_key'|apiKey").hasMatch(src), isFalse,
            reason: '$f يَكتبُ مفتاحاً سرّيّاً في مستندٍ مقروءٍ لكلِّ مسجَّل');
      }
    });
  });

  // ═══ (و) شاشةُ تتبّعِ العميلة ════════════════════════════════════════════

  group('شاشةُ التتبّع — مَن يَبلُغُه زرّا الاتصالِ والواتساب', () {
    Map<String, dynamic> ride(String state,
            {String? name = 'سالم', String? phone = '0551234567'}) =>
        {
          'state': state,
          'provider': 'fleet',
          'driver': {
            if (name != null) 'name': name,
            if (phone != null) 'phone': phone,
          },
        };

    Map<String, dynamic> order({
      Object? team = 'عاملة 1',
      Object? teamPhone = '000000000',
      String status = 'on_the_way',
      Map<String, dynamic>? outbound,
      Map<String, dynamic>? back,
    }) =>
        {
          'status': status,
          if (team != null) 'assigned_driver': team,
          if (teamPhone != null) 'driver_phone': teamPhone,
          if (outbound != null || back != null)
            'transport': {
              if (outbound != null) 'outbound': outbound,
              if (back != null) 'return': back,
            },
        };

    test(
        'النائبُ 000000000 غائبٌ: الزرّانِ يَبلُغانِ سائقَ الرحلةِ الحيّة، والبطاقةُ تَقولُ مَن يَرِنُّ هاتفُه',
        () {
      // الخادمُ يَكتبُ `driver_phone: d.phone || "000000000"` والعاملاتُ عددٌ
      // بلا جوّالات — فالقراءةُ السابقةُ («غيرُ فارغٍ ⇒ هو الرقم») كانت تَطلبُ
      // `tel:000000000` ورقمُ السائقِ الحقيقيُّ على المستندِ نفسِه.
      for (final st in kTransportLiveStates) {
        final v = TrackingTeamView.fromOrder(order(outbound: ride(st)));
        final c = v.contact;
        expect(c, isNotNull,
            reason: 'ساقُ ذهابٍ $st برقمِ سائقٍ ولا رقمَ يُطلَب');
        expect(c!.phone, '0551234567', reason: st);
        expect(c.isRideDriver, isTrue, reason: st);
        expect(c.who, 'سائق الرحلة');
        expect(c.name, 'سالم');
        // الاسمُ المعروضُ ما زال اسمَ الفريق — فيُقالُ تحتَه مَن يَبلُغُه الزرّان،
        // ولا تُقدَّمُ «عاملة 1» على أنّها مَن يُجيبُ الهاتف.
        expect(v.name, 'عاملة 1');
        expect(v.nameIsRideDriver, isFalse);
        expect(v.title, 'الفريق المعيَّن');
        expect(v.contactNote, 'الاتصال والواتساب يصلان إلى سائق الرحلة: سالم');
      }
    });

    test(
        'رقمُ الفريقِ غائبٌ ما لم يَنحلَّ إلى جوّالٍ سعوديّ — القاعدةُ saudiMobile لا قائمةُ أصفار',
        () {
      const raws = <Object?>[
        '000000000', '0000000000', '0', '', '   ', 'N/A', null,
        '0112345678', '920001234', 12345,
        '0551234567', '+966 55 123 4567', '٠٥٥١٢٣٤٥٦٧', '966551234567',
        '00966551234567', 551234567,
      ];
      var absent = 0;
      var dialable = 0;
      for (final raw in raws) {
        final canonical = saudiMobile(raw?.toString());
        if (canonical == null) {
          absent++;
        } else {
          dialable++;
        }
        // بلا رحلة: رقمُ الفريقِ وحدَه يُقرِّر.
        final alone = TrackingTeamView.fromOrder(order(teamPhone: raw));
        expect(alone.contact?.phone, canonical, reason: 'رقمُ الفريق «$raw»');
        // ومع رحلةٍ حيّة: الفريقُ يَغلِبُ إن كان له جوّال، وإلّا السائق.
        final withRide = TrackingTeamView.fromOrder(order(
            teamPhone: raw, outbound: ride('driving', phone: '0509998888')));
        expect(withRide.contact!.phone, canonical ?? '0509998888',
            reason: '«$raw» مع رحلة');
        expect(withRide.contact!.isRideDriver, canonical == null,
            reason: '«$raw» مع رحلة');
      }
      // الخاصّيّةُ ليست جوفاءَ في أيٍّ من الاتّجاهَين، والنائبُ بعينِه غائب.
      expect(absent, greaterThanOrEqualTo(8));
      expect(dialable, greaterThanOrEqualTo(5));
      expect(saudiMobile('000000000'), isNull);
      expect(saudiMobile('0551234567'), '0551234567');
    });

    test('جوّالُ الفريقِ يَغلِبُ سائقَ الرحلة، ويُطلَبُ بصيغتِه القانونيّة', () {
      final v = TrackingTeamView.fromOrder(
          order(teamPhone: '+966 50 111 2222', outbound: ride('driving')));
      expect(v.contact!.phone, '0501112222');
      expect(v.contact!.isRideDriver, isFalse);
      expect(v.contact!.who, 'الفريق');
      expect(v.contact!.name, 'عاملة 1');
      expect(v.name, 'عاملة 1');
      expect(v.title, 'الفريق المعيَّن');
      expect(v.contactNote, isNull,
          reason: 'الاسمُ والرقمُ لصاحبٍ واحد — لا حاجةَ إلى سطر');
    });

    test(
        'لا رقمَ يُطلَبُ ⇒ لا جهةَ اتصال، فيَظهرُ «رقم الفريق غير متوفر» لا أصفار',
        () {
      // بلا نقلٍ أصلاً.
      expect(TrackingTeamView.fromOrder(order()).contact, isNull);
      expect(
          TrackingTeamView.fromOrder(order(teamPhone: null)).contact, isNull);
      expect(TrackingTeamView.fromOrder({}).contact, isNull);
      // ساقٌ حيّةٌ ورقمُ سائقِها نائبٌ أو خالٍ من الأرقام.
      for (final bad in const <String?>[
        '000000000', '0000', '0', '', '  ', 'N/A', '—', null,
      ]) {
        final v = TrackingTeamView.fromOrder(
            order(outbound: ride('driving', phone: bad)));
        expect(v.contact, isNull, reason: 'رقمُ سائقٍ «$bad» عُدَّ رقماً يُطلَب');
        expect(v.contactNote, isNull, reason: '«$bad»');
      }
      // ساقٌ انتهت: سائقُها ليس في الطريق، فلا يُطلَب.
      for (final st in kTransportFinalStates) {
        expect(TrackingTeamView.fromOrder(order(outbound: ride(st))).contact,
            isNull,
            reason: 'ساقٌ $st');
      }
    });

    test(
        'رقمُ سائقِ الرحلة: القانونيُّ إن كان جوّالاً سعوديّاً، وكما كُتب إن لم يَكُن',
        () {
      String? dial(String raw) => TrackingTeamView.fromOrder(
              order(outbound: ride('accepted', phone: raw)))
          .contact
          ?.phone;
      expect(dial('+966 55 123 4567'), '0551234567');
      expect(dial('٠٥٥١٢٣٤٥٦٧'), '0551234567');
      expect(dial('00966551234567'), '0551234567');
      expect(dial('551234567'), '0551234567');
      // الشريكُ يُرسِلُ رقمَ سائقِه بصيغتِه — رقمٌ موحَّدٌ أو دوليٌّ ليس جوّالاً
      // سعوديّاً ولا نائباً، فيُطلَبُ كما كُتب، بأرقامٍ لاتينيّة.
      expect(dial('920001234'), '920001234');
      expect(dial('٩٢٠٠٠١٢٣٤'), '920001234');
      expect(dial('+971501234567'), '+971501234567');
    });

    test(
        'الرحلةُ الجارية: الذهابُ حتى يَكتملَ الطلبُ ثمّ العودة — والمنتهيةُ ليست جارية',
        () {
      final back = ride('driving', name: 'ماجد', phone: '0507770000');
      // قبلَ الاكتمالِ تُقرأُ ساقُ الذهابِ وحدَها.
      final during =
          order(status: 'in_progress', outbound: ride('arrived'), back: back);
      expect(liveRideLeg(during)!.leg, 'outbound');
      expect(TrackingTeamView.fromOrder(during).contact!.phone, '0551234567');
      // وبعدَه ساقُ العودة.
      final after =
          order(status: 'completed', outbound: ride('completed'), back: back);
      expect(liveRideLeg(after)!.leg, 'return');
      final v = TrackingTeamView.fromOrder(after);
      expect(v.contact!.phone, '0507770000');
      expect(v.contact!.name, 'ماجد');
      expect(v.contactNote, 'الاتصال والواتساب يصلان إلى سائق الرحلة: ماجد');
      // ساقُ ذهابٍ حيّةٌ على طلبٍ مكتملٍ لا تُقرأ، وساقٌ منتهيةٌ ليست رحلة.
      expect(
          liveRideLeg(order(status: 'completed', outbound: ride('driving'))),
          isNull);
      expect(liveRideLeg(order(outbound: ride('failed'))), isNull);
      expect(liveRideLeg(order()), isNull);
    });

    test(
        'الاسمُ لا يُكذِّبُ الرقم: «None» والفراغُ ليسا فريقاً، وسائقُ الرحلةِ لا يُسمّى «الفريق المعيَّن»',
        () {
      for (final none in const <Object?>['None', '', '   ', null]) {
        final v = TrackingTeamView.fromOrder(
            order(team: none, outbound: ride('driving')));
        expect(v.name, 'سالم', reason: 'اسمُ الفريق «$none»');
        expect(v.nameIsRideDriver, isTrue);
        expect(v.title, 'سائق الرحلة');
        expect(v.contact!.isRideDriver, isTrue);
        expect(v.contactNote, isNull, reason: 'الاسمُ والرقمُ للسائقِ معاً');
        // وبلا رحلة: لا اسمَ يُعرَض («لم يُعيَّن فريق بعد»).
        final alone = TrackingTeamView.fromOrder(order(team: none));
        expect(alone.name, isNull, reason: '«$none»');
        expect(alone.title, 'الفريق المعيَّن');
        expect(alone.contact, isNull);
      }
      // سائقٌ بلا اسمٍ يُطلَبُ رقمُه: السطرُ يُسمّي صاحبَ الرقمِ بصفتِه.
      final nameless = TrackingTeamView.fromOrder(
          order(outbound: ride('driving', name: null)));
      expect(nameless.name, 'عاملة 1');
      expect(nameless.title, 'الفريق المعيَّن');
      expect(nameless.contactNote, 'الاتصال والواتساب يصلان إلى سائق الرحلة');
    });

    test('السطرُ يَظهرُ حين يَختلفُ صاحبُ الاسمِ عن صاحبِ الرقمِ وحدَه', () {
      var differing = 0;
      var agreeing = 0;
      for (final team in const <Object?>['عاملة 1', 'None', null]) {
        for (final teamPhone in const <Object?>[
          '000000000', '0501112222', null,
        ]) {
          for (final outbound in [
            null,
            ride('driving'),
            ride('driving', name: null),
            ride('driving', phone: null),
            ride('completed'),
          ]) {
            final v = TrackingTeamView.fromOrder(
                order(team: team, teamPhone: teamPhone, outbound: outbound));
            final c = v.contact;
            final differs = c != null && c.isRideDriver != v.nameIsRideDriver;
            final why = '$team / $teamPhone / $outbound';
            expect(v.contactNote != null, differs, reason: why);
            if (differs) {
              differing++;
              expect(v.contactNote, contains(c.who), reason: why);
            } else if (c != null) {
              agreeing++;
            }
            // ولا «سائق الرحلة» عنواناً إلّا واسمُه هو المعروض.
            expect(v.title == 'سائق الرحلة', v.nameIsRideDriver, reason: why);
          }
        }
      }
      expect(differing, greaterThan(0));
      expect(agreeing, greaterThan(0));
    });
  });

  group('شارةُ «اتصال ضعيف» — حيث يُنتظَرُ موقعٌ وحدَه', () {
    final now = DateTime(2026, 12, 25, 12);
    const statuses = [
      'pending', 'scheduled', 'assigned', 'accepted', 'on_the_way',
      'in_progress', 'completed', 'cancelled',
    ];
    Map<String, dynamic> leg(String state) =>
        {'state': state, 'provider': 'fleet'};
    Map<String, dynamic> order(String status,
            {Duration age = const Duration(minutes: 30),
            Map<String, dynamic>? transport}) =>
        {
          'status': status,
          'last_location_update': Timestamp.fromDate(now.subtract(age)),
          if (transport != null) 'transport': transport,
        };

    test('رحلةُ نقلٍ على الطلب: الشارةُ والطلبُ «في الطريق» وحدَه', () {
      // السيّارةُ تَختمُ `last_location_update` مع كلِّ موقعٍ ثمّ **تَسكُتُ
      // بالتصميم** حين تَصِل — فكانت «اتصال ضعيف» تَظهرُ بعدَ خمسِ دقائقَ من
      // الإنزالِ وتَبقى طوالَ الخدمةِ وبعدَها، ولا شيءَ يُنتظَرُ تتبُّعُه.
      for (final st in {...kTransportLiveStates, ...kTransportFinalStates}) {
        for (final status in statuses) {
          final o = order(status, transport: {'outbound': leg(st)});
          expect(trackingWeakSignal(o, now: now), status == 'on_the_way',
              reason: 'طلبٌ $status وساقُ ذهابٍ $st');
        }
      }
    });

    test(
        'بلا ساقِ ذهابٍ أصلاً — عاملةٌ تُبلِّغُ من تطبيقِها — السلوكُ كما كان لكلِّ حالة',
        () {
      for (final status in statuses) {
        expect(trackingWeakSignal(order(status), now: now), isTrue,
            reason: status);
        // خريطةُ نقلٍ فيها عودةٌ بلا ذهابٍ ليست «ساقَ ذهاب».
        expect(
            trackingWeakSignal(
                order(status, transport: {'return': leg('requested')}),
                now: now),
            isTrue,
            reason: '$status + عودةٌ وحدَها');
        expect(trackingWeakSignal(order(status, transport: {}), now: now),
            isTrue,
            reason: '$status + خريطةٌ فارغة');
      }
    });

    test('الحدُّ خمسُ دقائقَ كما كان، وما ليس ختماً زمنيّاً ليس موقعاً قديماً',
        () {
      expect(kTrackingStaleMinutes, 5);
      final shapes = <Map<String, dynamic> Function(Duration)>[
        (age) => order('on_the_way',
            age: age, transport: {'outbound': leg('driving')}),
        (age) => order('in_progress', age: age),
      ];
      for (final shape in shapes) {
        expect(
            trackingWeakSignal(
                shape(const Duration(minutes: 4, seconds: 59)),
                now: now),
            isFalse);
        expect(trackingWeakSignal(shape(const Duration(minutes: 5)), now: now),
            isTrue);
        expect(trackingWeakSignal(shape(Duration.zero), now: now), isFalse);
        // ساعةُ جهازٍ متأخّرة: ختمٌ «في المستقبل» ليس قديماً.
        expect(
            trackingWeakSignal(shape(const Duration(minutes: -10)), now: now),
            isFalse);
      }
      for (final bad in <Object?>[null, '2026-12-25', 1700000000, now]) {
        expect(
            trackingWeakSignal(
                {'status': 'on_the_way', 'last_location_update': bad},
                now: now),
            isFalse,
            reason: '$bad');
      }
      expect(trackingWeakSignal({'status': 'on_the_way'}, now: now), isFalse);
    });
  });

  // ═══ (هـ) التحويلُ والإعادة ══════════════════════════════════════════════

  group('التحويلُ والإعادةُ يَقولانِ الحقيقة', () {
    TransportLegView leg(String st,
            {String provider = 'fleet', String which = 'outbound'}) =>
        TransportLegView.fromOrder({
          'transport': {
            which: {'state': st, 'provider': provider},
          },
        }, which)!;
    final allStates = {...kTransportLiveStates, ...kTransportFinalStates};

    test(
        'حوارُ التأكيدِ لتحويلِ ساقٍ حيّةٍ وحدَه — لا للإعادةِ ولا لما فشلَ أو أُلغي',
        () {
      for (final st in allStates) {
        for (final via in const <String?>[null, 'fleet', 'partner']) {
          expect(transportTransferPrompt(leg(st), via) != null,
              via != null && kTransportLiveStates.contains(st),
              reason: 'حالةُ $st و via=$via');
        }
      }
      // الزرُّ يُعرَضُ على ما لم يَتحرّك؛ فهذه هي الأزرارُ التي يَسبقُها الحوار.
      expect(
          allStates.where((st) => leg(st).canTransfer && leg(st).isLive).toSet(),
          {'requesting', 'requested', 'accepted'});
      // وما فشلَ أو أُلغي يُحوَّلُ بضغطةٍ كما كان: لا شيءَ حيّاً يُفقَد.
      for (final st in const ['failed', 'cancelled']) {
        expect(leg(st).canTransfer, isTrue);
        expect(transportTransferPrompt(leg(st), 'partner'), isNull);
        expect(transportTransferPrompt(leg(st), 'fleet'), isNull);
      }
    });

    test(
        'الحوارُ يُسمّي الاتّجاهَ، ويَقولُ متى تُلغى الحاليّةُ وأنّ التعذّرَ لا يُغيّرُ شيئاً',
        () {
      final toPartner = transportTransferPrompt(leg('accepted'), 'partner')!;
      expect(toPartner.title, 'تحويل رحلة الذهاب إلى مواصلات');
      expect(
          toPartner.body,
          contains(
              'تُطلب رحلة جديدة من مواصلات بدل الرحلة الحالية (سائقو المؤسسة).'));
      expect(toPartner.body,
          contains('لا تُلغى الرحلة الحالية إلا بعد حجز الرحلة الجديدة'));
      expect(
          toPartner.body,
          contains(
              'وإن تعذّر الحجز لدى مواصلات بقيت الرحلة الحالية كما هي ولم يتغير شيء.'));
      // سائقٌ مؤكَّدٌ يُستبدَلُ به طلبٌ جديد — يُقالُ قبلَ الضغطِ لا بعدَه.
      expect(toPartner.body, contains('للرحلة الحالية سائق مؤكّد'));

      final toFleet = transportTransferPrompt(
          leg('requested', provider: 'mowasalat', which: 'return'), 'fleet')!;
      expect(toFleet.title, 'تحويل رحلة العودة إلى سائقي المؤسسة');
      expect(toFleet.body,
          contains('من سائقي المؤسسة بدل الرحلة الحالية (مواصلات).'));
      expect(
          toFleet.body,
          contains(
              'وإن تعذّر الحجز لدى سائقي المؤسسة بقيت الرحلة الحالية كما هي ولم يتغير شيء.'));
      expect(toFleet.body, isNot(contains('سائق مؤكّد')),
          reason: 'لا سائقَ مؤكَّداً لساقٍ ما زالت تَنتظر');

      // واجهةٌ عربيّة: لا `fleet`/`partner` خامّاً في حوار. والوعدُ بالإبقاءِ في
      // حوارِ كلِّ ساقٍ حيّةٍ **عدا** ما زالت `requesting`: تلك لا رحلةَ لها عندَ
      // الناقلِ تُحفَظ، فلا شيءَ من الوعدِ في حوارِها (الاختبارُ التالي).
      const keepPromise = [
        'إلا بعد حجز الرحلة الجديدة',
        'بقيت الرحلة الحالية كما هي',
        'ولم يتغير شيء',
      ];
      for (final st in kTransportLiveStates) {
        for (final via in const ['fleet', 'partner']) {
          for (final provider in const ['fleet', 'mowasalat', 'simulator']) {
            final p = transportTransferPrompt(leg(st, provider: provider), via)!;
            final why = '$st / $via / $provider';
            expect(RegExp(r'[A-Za-z]').hasMatch('${p.title}${p.body}'), isFalse,
                reason: why);
            for (final promise in keepPromise) {
              expect(p.body.contains(promise), st != 'requesting',
                  reason: '$why: «$promise»');
            }
          }
        }
      }
    });

    test(
        'ساقٌ ما زالت «جارٍ الطلب» لا يُوعَدُ لها بالإبقاء: لا رحلةَ لها عندَ الناقلِ تُحفَظ',
        () {
      // الخادمُ يَحتفظُ بالرحلةِ السابقةِ حتى تُحجَزَ البديلةُ متى كان لها معرّفُ
      // رحلةٍ عندَ الناقل. وساقٌ `requesting` حُجِزَ مكانُها ولم يُجِبِ الناقلُ
      // بعد: يَحلُّ الطلبُ الجديدُ محلَّها، وتعذُّرُه يُنهيها `failed`. فجملةُ
      // «بقيت الرحلة الحالية كما هي ولم يتغير شيء» هناك وعدٌ لا يَفي به الخادم.
      final toPartner = transportTransferPrompt(leg('requesting'), 'partner')!;
      expect(toPartner.title, 'تحويل رحلة الذهاب إلى مواصلات');
      expect(
          toPartner.body,
          'تُطلب رحلة جديدة من مواصلات بدل الرحلة الحالية (سائقو المؤسسة).\n\n'
          'الرحلة الحالية ما زالت قيد الطلب ولم يُؤكَّد حجزها بعد، فيحلّ الطلب '
          'الجديد محلّها؛ وإن تعذّر الحجز لدى مواصلات بقيت رحلة الذهاب بلا حجز '
          'مؤكّد.');
      final toFleet = transportTransferPrompt(
          leg('requesting', provider: 'mowasalat', which: 'return'), 'fleet')!;
      expect(toFleet.title, 'تحويل رحلة العودة إلى سائقي المؤسسة');
      expect(
          toFleet.body,
          'تُطلب رحلة جديدة من سائقي المؤسسة بدل الرحلة الحالية (مواصلات).\n\n'
          'الرحلة الحالية ما زالت قيد الطلب ولم يُؤكَّد حجزها بعد، فيحلّ الطلب '
          'الجديد محلّها؛ وإن تعذّر الحجز لدى سائقي المؤسسة بقيت رحلة العودة '
          'بلا حجز مؤكّد.');

      // والجملةُ لهذه الحالةِ وحدَها: ما له رحلةٌ عندَ الناقلِ يُوعَدُ بإبقائِها.
      for (final st in kTransportLiveStates.difference({'requesting'})) {
        for (final via in const ['fleet', 'partner']) {
          final body = transportTransferPrompt(leg(st), via)!.body;
          expect(body, isNot(contains('قيد الطلب')), reason: '$st / $via');
          expect(body, isNot(contains('بلا حجز مؤكّد')), reason: '$st / $via');
        }
      }

      // شاهدُ الخادم: الحجزُ (`claimLeg`) يَكتبُ `requesting` بلا معرّفِ رحلة،
      // والمعرّفُ يُكتَبُ بعدَ جوابِ الناقلِ وحدَه. فإن صارَ الحجزُ يَحملُه زالَ
      // ما تَقومُ عليه الجملةُ أعلاه فتُراجَع.
      bool claimCarriesNoRideId(String js) {
        final i = js.indexOf('async function claimLeg(');
        final j = i < 0 ? -1 : js.indexOf('\n}', i);
        if (j < 0) return false;
        final claim = js.substring(i, j);
        return claim.contains('state: "requesting"') &&
            !claim.contains('provider_ride_id');
      }

      final server = _read('functions/transport.js');
      expect(claimCarriesNoRideId(server), isTrue,
          reason: 'حجزُ الساقِ في transport.js لم يَعُد `requesting` بلا معرّفِ رحلة');
      expect(server, contains('provider_ride_id: res.rideId,'),
          reason: 'المعرّفُ يُكتَبُ عندَ جوابِ الناقل');
      // والشاهدُ يَعَضّ: حجزٌ يَحملُ المعرّفَ يُسقِطُه — يُجرَّبُ على نسخةٍ في
      // الذاكرة، فملفُّ الخادمِ لا يُمَسّ.
      expect(
          claimCarriesNoRideId(server.replaceFirst('state: "requesting",',
              'state: "requesting", provider_ride_id: prev.provider_ride_id,')),
          isFalse,
          reason: 'شاهدٌ عقيم: لا يَرى معرّفَ رحلةٍ في الحجز');
    });

    test(
        '«حُوِّلت ✅» لـok == true وحدَه؛ وما عداه أحمرُ يَقولُ إنّه لم يَكتمل وأين السبب',
        () {
      // النداءُ يَعودُ بلا رميٍ في ثلاثِ نتائج، وكانت الشاشةُ تُهمِلُ العائدَ
      // فتَقولُ النجاحَ للثلاث — ومنها ساقٌ انتهت `failed` وسببُها على البطاقة.
      final okRetry =
          transportRetryNotice({'ok': true, 'outcome': 'requested', 'gen': 3});
      expect(okRetry.ok, isTrue);
      expect(okRetry.text, 'أُعيد طلب الرحلة ✅');
      // الخريطةُ العائدةُ من النداءِ `Map<Object?, Object?>` على الجوّال.
      final okTransfer = transportRetryNotice(
          <Object?, Object?>{'ok': true, 'outcome': 'requested'},
          via: 'partner');
      expect(okTransfer.ok, isTrue);
      expect(okTransfer.text, 'حُوِّلت الرحلة ✅');

      final failedRetry =
          transportRetryNotice({'ok': false, 'outcome': 'failed', 'gen': 4});
      expect(failedRetry.ok, isFalse);
      expect(failedRetry.text, 'لم يكتمل طلب الرحلة — السبب على البطاقة');
      final failedTransfer =
          transportRetryNotice({'ok': false, 'outcome': 'failed'}, via: 'fleet');
      expect(failedTransfer.ok, isFalse);
      expect(failedTransfer.text, 'لم يكتمل التحويل — السبب على البطاقة');

      // `superseded`: الطلبُ تَغيّرَ والنداءُ في الطريق — لا «سببَ» مكتوباً له
      // على البطاقة، فالجملةُ تَقولُ ذلك ولا تُحيلُ إلى سببٍ غيرِ مكتوب.
      final late = transportRetryNotice(
          {'ok': false, 'outcome': 'superseded'},
          via: 'fleet');
      expect(late.ok, isFalse);
      expect(late.text, startsWith('لم يكتمل التحويل'));
      expect(late.text, contains('تغيّر الطلب'));
      expect(late.text, contains('البطاقة'));
      expect(late.text, isNot(contains('السبب على البطاقة')));
      expect(
          transportRetryNotice({'ok': false, 'outcome': 'superseded'}).text,
          startsWith('لم يكتمل طلب الرحلة'));
    });

    test(
        'النجاحُ صارمٌ: ما ليس `true` بعينِها — ومنه عائدٌ ليس خريطةً — ليس نجاحاً',
        () {
      const notOk = <Object?>[
        null, 'ok', 7, true, <Object?>[], <String, Object?>{},
        {'ok': 'true'}, {'ok': 1}, {'ok': null}, {'ok': false},
        {'outcome': 'requested'}, {'outcome': 'requested', 'gen': 2},
      ];
      for (final data in notOk) {
        for (final via in const <String?>[null, 'fleet', 'partner']) {
          final n = transportRetryNotice(data, via: via);
          expect(n.ok, isFalse, reason: '$data / via=$via عُدَّ نجاحاً');
          expect(n.text, isNot(contains('✅')), reason: '$data');
          expect(n.text, contains('لم يكتمل'), reason: '$data');
        }
      }
    });
  });

  // ═══ (ز) تصنيفُ الموظَّف ═════════════════════════════════════════════════

  group('تصنيفُ الموظَّف — قراءةٌ صارمةٌ للمخزَّن', () {
    test(
        'worker كادرُ تنظيف، driver سائقُ نقل، وكلُّ ما عداهما «غير مصنَّف» بلونٍ محايد',
        () {
      final worker = StaffTypeView.of('worker');
      expect(worker.label, 'كادر تنظيف');
      expect(worker.type, 'worker');
      expect(worker.isWorker, isTrue);
      expect(worker.isDriver, isFalse);
      final driver = StaffTypeView.of('driver');
      expect(driver.label, 'سائق نقل');
      expect(driver.type, 'driver');
      expect(driver.isDriver, isTrue);
      expect(driver.isWorker, isFalse);

      // الغائبُ كان يُقرأُ `?? 'driver'`: مستندٌ بلا تصنيفٍ يُعرَضُ «سائق نقل»
      // ويُعَدُّ معهم في الرأس، والخادمُ لا يَرى سائقاً.
      for (final raw in <Object?>[
        null, '', ' ', 'Driver', 'DRIVER', ' driver', 'worker ', 'cleaner',
        'None', 7, true, <String>[],
      ]) {
        final v = StaffTypeView.of(raw);
        expect(v.label, 'غير مصنَّف', reason: '«$raw»');
        expect(v.type, isNull, reason: '«$raw»');
        expect(v.isDriver, isFalse, reason: '«$raw» عُدَّ سائقَ نقل');
        expect(v.isWorker, isFalse, reason: '«$raw» عُدَّ كادرَ تنظيف');
        // محايد: لا لونَ السائقِ ولا لونَ الكادر، ولا أيقونةَ أحدِهما.
        expect(v.accent, Colors.blueGrey, reason: '«$raw»');
        expect(v.ink, Colors.blueGrey, reason: '«$raw»');
        expect(v.accent, isNot(anyOf(worker.accent, driver.accent)));
        expect(v.ink, isNot(anyOf(worker.ink, driver.ink)));
        expect(v.icon, isNot(anyOf(worker.icon, driver.icon)));
      }
      expect(worker.accent, isNot(driver.accent));
      expect(worker.icon, isNot(driver.icon));
      for (final v in [worker, driver, StaffTypeView.of(null)]) {
        expect(RegExp(r'[A-Za-z]').hasMatch(v.label), isFalse);
      }
    });
  });

  // ═══ ربطُ (هـ) و(و) و(ز) بالشاشات ═══════════════════════════════════════
  //
  // قاعدةٌ صحيحةٌ لا تُنادى تَترُكُ اختباراتِها خضراءَ والعطلَ قائماً — فكلُّ
  // قرارٍ أعلاه يُشَدُّ موضعُ ندائِه، بشريحةٍ محدودةٍ بالبنيةِ لا بعدِّ أحرف.

  group('الربط — التحويلُ يُؤكَّدُ ثمّ يَصدُق (شاشةُ تفاصيلِ الطلب)', () {
    final raw = _read('lib/screens/admin/admin_order_details_screen.dart');
    final code = stripComments(raw);

    test(
        'الحوارُ قبلَ حالةِ التحميلِ وقبلَ النداء، والأخضرُ مشروطٌ بـok، والرفضُ المرميُّ كما كان',
        () {
      final body =
          _flat(_methodBody(code, 'Future<void> _retryTransportRide('));
      // الترتيبُ هو الإصلاح: حوارٌ بعدَ `_isLoading = true` يَترُكُ الشاشةَ
      // مُعلَّقةً عندَ التراجع، وحوارٌ بعدَ النداءِ لا يَمنعُ شيئاً.
      final steps = <String>[
        'final prompt = transportTransferPrompt(leg, via);',
        'if (prompt != null) {',
        'final confirm = await showDialog<bool>(',
        'if (confirm != true || !mounted) return;',
        'setState(() => _isLoading = true);',
        "final result = await FirebaseFunctions.instance .httpsCallable('retryTransportRide') "
            ".call({'orderId': widget.orderId, 'leg': leg.leg, if (via != null) 'via': via});",
        'await _fetchOrder();',
        'final notice = transportRetryNotice(result.data, via: via);',
        'content: Text(notice.text, style: GoogleFonts.tajawal()),',
        'backgroundColor: notice.ok ? Colors.green : Colors.red.shade700,',
        // فرعا الفشلِ يُطفئانِ التحميلَ: لا `_fetchOrder` هناك يُطفئُه، فبدونِه
        // تَبقى الشاشةُ دوّارةً بعدَ رفضِ الخادم — وكلٌّ مشدودٌ إلى فرعِه.
        '} on FirebaseFunctionsException catch (e) { if (mounted) { '
            'setState(() => _isLoading = false);',
        "content: Text(e.message ?? 'تعذّر إعادة طلب الرحلة', style: GoogleFonts.tajawal()),",
        '} catch (e) { if (mounted) { setState(() => _isLoading = false);',
      ];
      var last = -1;
      for (final step in steps) {
        final at = body.indexOf(step);
        expect(at, greaterThan(-1),
            reason: 'زالَ من _retryTransportRide: $step');
        expect(at, greaterThan(last), reason: 'اختلَّ الترتيبُ عندَ: $step');
        last = at;
      }
      // لا تحميلَ ولا نداءَ ولا إعادةَ قراءةٍ قبلَ جوابِ الحوار.
      final beforeAnswer = body.substring(
          0, body.indexOf('if (confirm != true || !mounted) return;'));
      for (final early in const [
        '_isLoading',
        'httpsCallable',
        '_fetchOrder',
        'ScaffoldMessenger',
      ]) {
        expect(beforeAnswer, isNot(contains(early)),
            reason: '«$early» قبلَ جوابِ الحوار');
      }
      expect(beforeAnswer, contains('title: Text(prompt.title,'));
      expect(beforeAnswer,
          contains('content: Text(prompt.body, style: GoogleFonts.tajawal()),'));
      // كلُّ زرٍّ مشدودٌ إلى جوابِه: تبديلُ الجوابَين يَجعلُ «تراجع» يُحوِّل.
      expect(
          beforeAnswer,
          contains('onPressed: () => Navigator.pop(ctx, false), '
              "child: Text('تراجع',"));
      expect(
          beforeAnswer,
          contains('onPressed: () => Navigator.pop(ctx, true), '
              "child: Text('تحويل',"));
      // تشغيلٌ واحدٌ للتحميلِ وإطفاءانِ، واحدٌ في كلِّ فرعِ فشل — ولا ذِكرَ ثالثاً
      // يُخفي غيابَ أحدِهما.
      expect('setState(() => _isLoading = true);'.allMatches(body).length, 1);
      expect('setState(() => _isLoading = false);'.allMatches(body).length, 2);
      expect('_isLoading'.allMatches(body).length, 3);

      // أخضرُ واحدٌ في الدالّةِ كلِّها وهو المشروط، والباقي أحمر.
      expect('Colors.green'.allMatches(body).length, 1,
          reason: 'أخضرُ ثانٍ غيرُ مشروطٍ بـok');
      expect('Colors.red.shade700'.allMatches(body).length, 3,
          reason: 'عدمُ الاكتمالِ والرفضُ المرميُّ والخطأُ غيرُ المتوقَّع، كلٌّ أحمر');
      // نصُّ النجاحِ من القاعدةِ لا مكتوبٌ في الشاشة — فلا يُقالُ بلا `ok`.
      expect(body, isNot(contains('✅')));
      // والفحصُ السالبُ ليس على حرفٍ لا يَرِد: ترويسةُ الدالّةِ تَقتبسُ النصَّ
      // القديمَ بحرفِه، والقاعدةُ هي مَن يَحملُه اليوم.
      expect(raw, contains('حُوِّلت الرحلة ✅'));
      expect(_read('lib/utils/transport_ride.dart'),
          contains("'حُوِّلت الرحلة ✅'"));
      // نداءٌ مُغيِّرٌ للحالة: لا مهلةَ عميلٍ عليه (`_statefulCallFiles`).
      expect(body, isNot(contains('.timeout(')));
    });

    test('جوابُ الحوار: خروجانِ لا ثالثَ لهما، وإغلاقُه بلا زرٍّ ليس موافقة',
        () {
      final body =
          _flat(_methodBody(code, 'Future<void> _retryTransportRide('));
      // لمسُ الحاجزِ وزرُّ الرجوعِ يُغلقانِ الحوارَ بـ`null`، و`null` ليس
      // موافقة: فحصُ الجوابِ يَلي غلقَ النداءِ **مباشرةً**، فلا شيءَ بينَهما
      // يُبدِّلُ الجواب (`?? true`، `.then(…)`، مقارنةٌ تَقلِبُه).
      const call = 'final confirm = await showDialog<bool>(';
      final at = body.indexOf(call);
      expect(at, greaterThan(-1), reason: 'زالَ حوارُ التأكيد');
      expect('showDialog'.allMatches(body).length, 1, reason: 'حوارٌ ثانٍ');
      final end = _spanEnd(body, at + call.length - 1, '(', ')');
      const check = 'if (confirm != true || !mounted) return;';
      expect(body.substring(end), startsWith('; $check }'),
          reason: 'بينَ غلقِ الحوارِ وفحصِ جوابِه ما يُبدِّلُ الجواب');
      // ولا افتراضَ على الجوابِ قبلَ فحصِه…
      expect(body.substring(0, body.indexOf(check)), isNot(contains('??')),
          reason: 'افتراضٌ على جوابِ الحوار: إغلاقُه بلا زرٍّ صارَ جواباً');
      // …والفحصُ السالبُ ليس على دالّةٍ خلت من `??`: الوحيدةُ فيها بعدَ الجواب.
      expect('??'.allMatches(body).length, 1);
      expect(body.indexOf("e.message ?? 'تعذّر إعادة طلب الرحلة'"),
          greaterThan(end));

      // خروجانِ من الحوارِ لا ثالثَ لهما، كلاهما داخلَه وكلٌّ بجوابِه — وزرٌّ
      // ثالثٌ يَخرجُ بأيِّ صيغةِ `pop` يُراجَع.
      final dialog = body.substring(at, end);
      expect('Navigator.pop(ctx, false)'.allMatches(dialog).length, 1);
      expect('Navigator.pop(ctx, true)'.allMatches(dialog).length, 1);
      expect(RegExp(r'[pP]op\w*\(').allMatches(body).length, 2,
          reason: 'خروجٌ ثالثٌ من الحوارِ بجوابٍ غيرِ مشدودٍ إلى زرّ');
    });

    test('الزرّانِ يُمرِّرانِ الساقَ نفسَها: الإعادةُ بلا via والتحويلُ بها', () {
      final flat = _flat(code);
      expect(flat, contains('onTap: () => _retryTransportRide(leg),'));
      expect(
          flat,
          contains("onTap: () => _retryTransportRide(leg, "
              "via: leg.isOwnFleet ? 'partner' : 'fleet'),"));
      expect('_retryTransportRide('.allMatches(flat).length, 3,
          reason: 'إعلانٌ وموضعا نداء — وموضعٌ ثالثٌ يُراجَع');
    });
  });

  group('الربط — التصنيفُ يُحدَّدُ عندَ الإنشاءِ وحدَه (شاشةُ الكوادر)', () {
    final raw = _read('lib/screens/admin/admin_drivers_screen.dart');
    final code = stripComments(raw);
    final flat = _flat(code);

    test('فرعُ التعديلِ لا يَكتبُ `type` ولا يَذكُرُه، وفرعُ الإنشاءِ كما كان',
        () {
      // `createAccountViaAdmin` يَكتبُ التصنيفَ ثلاثةَ حقولٍ معاً عندَ الإنشاء، وهذا المحرِّرُ
      // كان يُعيدُ كتابةَ `drivers.type` وحدَه عندَ كلِّ حفظ.
      const editOpen = 'if (docId != null) {';
      final i = code.indexOf(editOpen);
      expect(i, greaterThan(-1), reason: 'زالَ فرعُ التعديل');
      expect(code.indexOf(editOpen, i + 1), -1, reason: 'فرعُ تعديلٍ ثانٍ');
      final editEnd = _spanEnd(code, i + editOpen.length - 1, '{', '}');
      final edit = code.substring(i, editEnd);
      expect(edit,
          contains(".collection('drivers').doc(docId).update(data);"));
      expect(edit, contains("'license_info': licenseCtrl.text.trim(),"));
      expect(edit, contains('ZyiarahAuditService.actionUpdateDriver'));
      expect(RegExp(r'\btype\b').hasMatch(edit), isFalse,
          reason: 'فرعُ التعديلِ عادَ يَذكُرُ التصنيف');
      expect(edit, isNot(contains('createDriverAccountViaAdmin')));

      // وبعدَه مباشرةً فرعُ الإنشاء، وهو ما يَحملُ التصنيفَ المختار.
      expect(code.substring(editEnd).trimLeft(), startsWith('else {'));
      final createOpen = code.indexOf('{', editEnd);
      final create =
          code.substring(createOpen, _spanEnd(code, createOpen, '{', '}'));
      expect(create, contains('createDriverAccountViaAdmin('));
      expect(create, contains('role: type,'));
      expect(create,
          contains("details: {'name': name, 'email': email, 'type': type},"));
      expect(create, isNot(contains('.update(')));
      // الفحصُ السالبُ أعلاه ليس على ملفٍّ خلا من الكلمة — والعدُّ **تامٌّ** لا
      // حدٌّ أدنى: خمسةُ مواضعَ للمفتاحِ، والمكتوبُ منها واحدٌ هو سجلُّ تدقيقِ
      // الإنشاء. فمفتاحٌ سادسٌ في أيِّ موضعٍ من الملفّ، بأيِّ علامتَي اقتباس، يُرى.
      expect(RegExp(r'''['"]type['"]''').allMatches(code).length, 5);
      expect(RegExp(r'''['"]type['"]\s*:''').allMatches(code).length, 1);
    });

    test(
        'معالجُ الحفظِ لا يَذكُرُ التصنيفَ خارجَ فرعِ الإنشاء، وكتاباتُه كتابتا التعديلِ لا غير',
        () {
      // فرعُ التعديلِ المشدودُ أعلاه لا يَكفي: كتابةٌ بلا أقواسٍ قبلَ `if/else`
      // أو بعدَه تَقعُ خارجَ الشريحتَين وتَكتبُ التصنيفَ عندَ كلِّ حفظ. فالقاعدةُ
      // على المعالجِ كلِّه.
      const open = 'onPressed: () async { '
          'final email = emailCtrl.text.trim().toLowerCase();';
      final h = flat.indexOf(open);
      expect(h, greaterThan(-1), reason: 'زالَ معالجُ الحفظ');
      expect(flat.indexOf(open, h + 1), -1, reason: 'معالجُ حفظٍ ثانٍ');
      final hOpen = flat.indexOf('{', h);
      final handler = flat.substring(hOpen, _spanEnd(flat, hOpen, '{', '}'));

      const editOpen = 'if (docId != null) {';
      final e = handler.indexOf(editOpen);
      expect(e, greaterThan(-1), reason: 'فرعُ التعديلِ خارجَ معالجِ الحفظ');
      expect(handler.indexOf(editOpen, e + 1), -1);
      final editEnd = _spanEnd(handler, e + editOpen.length - 1, '{', '}');
      final edit = handler.substring(e, editEnd);
      expect(handler.substring(editEnd), startsWith(' else {'));
      final createOpen = handler.indexOf('{', editEnd);
      final createEnd = _spanEnd(handler, createOpen, '{', '}');
      final create = handler.substring(createOpen, createEnd);

      // خارجَ فرعِ الإنشاء يُذكَرُ `type` مرّةً واحدة: فحصُ صلاحيّةِ **الإنشاء**
      // (`docId == null`). وما عداه — قبلَ الفرعَين أو بعدَهما، بمفتاحٍ حرفيٍّ أو
      // ثابت — ذِكرٌ للتصنيفِ في مسارٍ يَبلُغُه التعديل.
      const createGate =
          "if (docId == null && type == 'worker' && _role == 'orders_manager') {";
      final outside =
          handler.substring(0, createOpen) + handler.substring(createEnd);
      expect(createGate.allMatches(outside).length, 1,
          reason: 'فحصُ صلاحيّةِ الإنشاءِ تَغيّرَ — يُراجَعُ ما يَقرؤه من التصنيف');
      expect(
          RegExp(r'\btype\b')
              .allMatches(outside.replaceFirst(createGate, ''))
              .length,
          0,
          reason: 'معالجُ الحفظِ يَذكُرُ التصنيفَ خارجَ فرعِ الإنشاء');
      // والفحصُ السالبُ ليس على شريحةٍ جوفاء: الفرعُ المقتطَعُ هو مَن يَحملُه.
      expect(RegExp(r'\btype\b').allMatches(create).length, 3);

      // والكتاباتُ في المعالجِ كتابتا التعديلِ لا غير، كلٌّ بوجهتِها — فكتابةٌ
      // ثالثةٌ (ولو بمفتاحٍ لا يُقرأُ «type» في المصدر) تُراجَع.
      expect('FirebaseFirestore.instance'.allMatches(handler).length, 2);
      expect('.update('.allMatches(handler).length, 2);
      expect('.update('.allMatches(edit).length, 2);
      expect(handler, isNot(contains('.set(')));
      expect(
          edit,
          contains('await FirebaseFirestore.instance'
              ".collection('drivers').doc(docId).update(data);"));
      expect(
          edit,
          contains('await FirebaseFirestore.instance'
              ".collection('users').doc(docId).update({ 'name': name, "
              "'photo_url': photoUrl, });"));
      // والتصنيفُ عندَ الخادمِ ثلاثةُ حقول (`drivers.type` و`users.role` و
      // `users.staff_role`): لا أحدَ منها في فرعِ التعديل.
      expect(RegExp(r'\b(type|role|staff_role)\b').hasMatch(edit), isFalse,
          reason: 'فرعُ التعديلِ يَذكُرُ أحدَ حقولِ التصنيف');
      expect(create, contains('role: type,'));
    });

    test('القائمةُ تُبنى للإنشاءِ وحدَه، والتعديلُ يَعرضُ المخزَّنَ للقراءةِ مع تلميح',
        () {
      const dropdown = 'DropdownButtonFormField<String>(';
      expect(dropdown.allMatches(flat).length, 1);
      const gate = 'if (docId == null) Container(';
      final g = flat.indexOf(gate);
      expect(g, greaterThan(-1), reason: 'القائمةُ بلا شرطِ الإنشاء');
      expect(flat.indexOf(gate, g + 1), -1);
      final open = g + gate.length - 1;
      final end = _spanEnd(flat, open, '(', ')');
      final createOnly = flat.substring(open, end);
      expect(createOnly, contains(dropdown));
      expect(createOnly, contains('value: type,'));
      expect(createOnly, contains("DropdownMenuItem(value: 'driver',"));
      expect(createOnly, contains("DropdownMenuItem(value: 'worker',"));
      expect(createOnly, contains('setDialogState(() => type = val);'));

      // وفرعُ `else` بعدَها مباشرةً: المخزَّنُ بتسميتِه الصارمةِ، بلا ما يُغيِّرُه.
      expect(flat.substring(end).trimLeft(), startsWith('else Container('));
      final roOpen = flat.indexOf('(', end);
      final readOnly =
          flat.substring(roOpen, _spanEnd(flat, roOpen, '(', ')'));
      expect(readOnly, contains('Text(storedType.label,'));
      expect(readOnly, contains('Icon(storedType.icon,'));
      expect(
          readOnly,
          contains(
              '"يُحدَّد التصنيف عند إنشاء الحساب، وتصنيف مختلف يلزمه حساب جديد."'));
      for (final editable in const ['Dropdown', 'onChanged', 'TextField', 'onTap']) {
        expect(readOnly, isNot(contains(editable)),
            reason: 'فرعُ القراءةِ يَحملُ «$editable»');
      }
      // المخزَّنُ يُقرأُ صارماً، وقيمةُ القائمةِ قيمةُ إنشاءٍ لا غير.
      expect(flat,
          contains("final StaffTypeView storedType = StaffTypeView.of(currentData?['type']);"));
      expect(flat, contains("String type = 'worker';"));
    });

    test(
        'الشارةُ والعدّادُ من القارئِ الصارمِ نفسِه — وبطاقةُ الرأسِ «سائقو النقل»',
        () {
      expect(flat,
          contains("final StaffTypeView staff = StaffTypeView.of(driver['type']);"));
      // نصُّ الشارةِ ولونُ حبرِها من القارئِ نفسِه: لونٌ مكتوبٌ بيدٍ يَتفرّعُ على
      // `isWorker` يُعيدُ غيرَ المصنَّفِ بلونِ السائق.
      expect(
          flat,
          contains('child: Text( staff.label, '
              'style: GoogleFonts.tajawal(color: staff.ink,'));
      expect(flat, contains('color: staff.accent.withValues(alpha: 0.1),'));
      expect(flat, contains('Icon(staff.icon,'));
      // وكلُّ ما تَقرؤه البطاقةُ من القارئِ مظهرٌ جاهز — **المجموعةُ كاملةً**،
      // فتفرّعٌ بيدٍ على `isWorker`/`isDriver`/`type` في البطاقةِ يُراجَع.
      expect(
          RegExp(r'\bstaff\.(\w+)')
              .allMatches(flat)
              .map((m) => m.group(1))
              .toSet(),
          {'label', 'accent', 'ink', 'icon'});
      // الغائبُ لا يُفترَضُ سائقاً: لا افتراضَ في القراءة، ولا تسميةَ مكتوبةً
      // بيدٍ في الشاشةِ تَتفرّعُ على `isWorker` (التسميتانِ في القائمةِ وحدَها).
      expect(raw, isNot(contains("?? 'driver'")));
      expect('سائق نقل'.allMatches(code).length, 1);
      expect('كادر تنظيف'.allMatches(code).length, 1);
      expect(code, contains('Text("سائق نقل (ينقل العاملات)")'));
      expect(code, contains('Text("كادر تنظيف (Cleaning)")'));

      // بطاقةُ الرأسِ تَعُدُّ `type == 'driver'` — وكانت تُسمّيهم «سائقون
      // سابقون» بعدَ أن عادوا سائقي نقلٍ عاملين.
      expect(
          flat,
          contains("int drivers = docs.where((d) => "
              "StaffTypeView.of((d.data() as Map)['type']).isDriver).length;"));
      expect(
          flat,
          contains("int workers = docs.where((d) => "
              "StaffTypeView.of((d.data() as Map)['type']).isWorker).length;"));
      // والعدّانِ يَبلُغانِ البطاقةَ كما حُسِبا: الخريطةُ العائدةُ تَحملُهما بلا
      // جمعٍ فوقَهما، ولا إسنادَ ثانياً بينَ الحسابِ والعودة — فغيرُ المصنَّفِ لا
      // يَعودُ إلى عدِّ السائقين من بابٍ خلفيّ.
      final stats = _flat(_methodBody(
          code, 'Map<String, int> _calculateQuickStats('));
      expect(
          stats,
          contains("return {'total': total, 'drivers': drivers, "
              "'workers': workers, 'active': active};"));
      expect(
          RegExp(r'\b(drivers|workers)\s*(=(?!=)|[-+*/]=|\+\+|--)')
              .allMatches(stats)
              .length,
          2,
          reason: 'عدٌّ أُعيدَ إسنادُه بعدَ حسابِه من القارئِ الصارم');
      expect(
          flat,
          contains('_buildMinimalStatCard("سائقو النقل", '
              "stats['drivers'].toString(), Colors.orangeAccent),"));
      expect(raw, isNot(contains('سائقون سابقون')));
    });

    test('لوحةُ الويب: التعديلُ لا يَبلُغُ التصنيفَ، وكتاباتُ الكادرِ خمسٌ معلومة',
        () {
      // للكادرِ محرِّرٌ ثانٍ في اللوحة، و«قاعدةٌ مُنفَّذةٌ في محرِّرٍ واحدٍ من
      // اثنَين» هي الشكلُ الذي تَكرّرَ هنا — فدعوى الدليلِ «التصنيفُ يُحدَّدُ عندَ
      // إنشاءِ الحسابِ وحدَه» مشدودةٌ بما تَكتبُه اللوحةُ فعلاً، لا بالتطبيقِ وحدَه.
      final panel = stripComments(_read('admin_panel/src/pages/Drivers.tsx'));
      final edit = _methodBody(panel, 'const handleSaveEdit = async (');
      expect(
          "updateDoc(doc(db, 'drivers', editDriver.id), {".allMatches(edit),
          hasLength(1),
          reason: 'كتابةُ التعديلِ في اللوحةِ تَغيّرت');
      expect(RegExp(r'\b(type|role|staff_role)\b').hasMatch(edit), isFalse,
          reason: 'تعديلُ اللوحةِ صارَ يَذكُرُ التصنيفَ أو الدور');
      // وكلُّ كتابةٍ لمستندِ كادرٍ في الصفحة، بترتيبِها: إنشاءٌ يَكتبُ الدورَ
      // والنوعَ معاً، وثلاثُ تحديثاتٍ لا تَمسُّهما. سادسةٌ تُراجَعُ بدلَ أن تَمرّ.
      final writes = RegExp(r"\b(setDoc|updateDoc)\(\s*doc\(db, '(drivers|users)', "
              r'(\w+(?:\.\w+)?)\)')
          .allMatches(panel)
          .map((m) => '${m.group(1)} ${m.group(2)} ${m.group(3)}')
          .toList();
      expect(writes, [
        'setDoc users uid',
        'setDoc drivers uid',
        'updateDoc drivers editDriver.id',
        'updateDoc drivers driverId',
        'updateDoc drivers driver.id',
      ]);
      final flatPanel = _flat(panel);
      expect(flatPanel,
          contains("updateDoc(doc(db, 'drivers', driverId), { photo_url: url });"));
      expect(
          flatPanel,
          contains("updateDoc(doc(db, 'drivers', driver.id), "
              'driverActivationFields(!nowSuspended));'));
      // وحقولُ التفعيلِ من وحدتِها، ولا تصنيفَ فيها.
      final activation = stripComments(
          _read('admin_panel/src/utils/driverActivation.ts'));
      expect(RegExp(r'\b(type|role|staff_role)\s*:').hasMatch(activation), isFalse,
          reason: 'حقولُ التفعيلِ صارت تَحملُ تصنيفاً');
      // والإنشاءُ يَكتبُ التصنيفَ المختارَ في الحقولِ الثلاثةِ معاً.
      expect('role: staffType,'.allMatches(panel), hasLength(2));
      expect('type: staffType,'.allMatches(panel), hasLength(1));
      expect(panel, contains('const staffType = newDriver.type;'));
    });
  });

  group('الربط — شاشةُ التتبّعِ تَقرأُ القرارَ من الوحدة', () {
    final raw = _read('lib/screens/order_tracking_screen.dart');
    final code = stripComments(raw);
    final flat = _flat(code);

    test('الزرّانِ يَطلُبانِ رقمَ جهةِ الاتصالِ أو يَقولانِ إنّه غيرُ متوفر', () {
      expect(flat, contains('final team = TrackingTeamView.fromOrder(data);'));
      expect(
          flat,
          contains('final contact = team.contact; if (contact != null) { '
              '_whatsappDriver(contact.phone, contact.who); } else { '
              'ScaffoldMessenger.of(context).showSnackBar( '
              "const SnackBar(content: Text('عذراً، رقم الفريق غير متوفر حالياً')),"));
      expect(
          flat,
          contains('final contact = team.contact; if (contact != null) { '
              '_callDriver(contact.phone, contact.who); } else { '
              'ScaffoldMessenger.of(context).showSnackBar( '
              "const SnackBar(content: Text('عذراً، رقم اتصال الفريق غير متوفر حالياً')),"));
      // موضعا نداءٍ لا غير، والرقمُ المُمرَّرُ هو ما يُطلَب.
      expect('_whatsappDriver('.allMatches(flat).length, 2);
      expect('_callDriver('.allMatches(flat).length, 2);
      expect(flat, contains(r"Uri.parse('tel:$phone')"));
      expect(flat, contains('final number = whatsappNumber(phone);'));
      expect(flat, contains(r"'تعذّر فتح الاتصال — رقم $who: $phone'"));
    });

    test('البطاقةُ تَعرضُ العنوانَ والاسمَ والسطرَ من القرارِ نفسِه', () {
      expect(flat, contains('_buildDriverInfo(data, team),'));
      expect(flat, contains('final contactNote = team.contactNote;'));
      expect(flat, contains('Text(team.title,'));
      expect(flat, contains('Text(team.name ?? "لم يُعيَّن فريق بعد",'));
      expect(flat, contains('if (contactNote != null) Padding('));
      expect(flat, contains('child: Text(contactNote,'));
    });

    test('شارةُ «اتصال ضعيف» من trackingWeakSignal — والشاشةُ لا تَقرأُ الحقولَ الخامّ',
        () {
      expect(flat, contains('_buildStaleStatus(data),'));
      expect(
          flat,
          contains('Widget _buildStaleStatus(Map<String, dynamic> data) { '
              'if (trackingWeakSignal(data, now: DateTime.now())) {'));
      expect(flat, contains('"اتصال ضعيف"'));
      // القراءةُ الخامُّ هي العطلُ بعينِه: `driver_phone` غيرُ فارغٍ دائماً،
      // و`last_location_update` قديمٌ بالتصميم بعدَ وصولِ السيّارة.
      for (final field in const [
        'driver_phone',
        'assigned_driver',
        'last_location_update',
      ]) {
        expect(raw, isNot(contains(field)),
            reason: 'شاشةُ التتبّعِ عادت تَقرأُ `$field` خامّاً');
      }
      expect(flat, isNot(contains('.inMinutes')),
          reason: 'حسابُ قِدَمِ الموقعِ في الوحدةِ لا في الشاشة');
    });

    test('الشارةُ تُرسَمُ داخلَ شرطِ القرارِ وحدَه، وما عداه لا يَرسمُ شيئاً',
        () {
      // نداءُ القاعدةِ المشدودُ أعلاه لا يَكفي: دالّةٌ تَعودُ بلا شيءٍ داخلَ
      // الشرطِ وتَرسمُ الشارةَ تحتَ شرطٍ آخرَ بعدَه تُبقي النداءَ في مكانِه
      // والتحذيرَ الكاذبَ قائماً. فيُشَدُّ ما يَرسمُه كلُّ فرع.
      final body = _flat(_methodBody(code, 'Widget _buildStaleStatus('));
      const head = '{ if (trackingWeakSignal(data, now: DateTime.now())) {';
      expect(body, startsWith('$head return Container('),
          reason: 'فرعُ «نعم» لا يَبدأُ برسمِ الشارة');
      final ifOpen = head.length - 1;
      final ifEnd = _spanEnd(body, ifOpen, '{', '}');
      final shown = body.substring(ifOpen, ifEnd);
      expect(shown, contains('Icon(Icons.wifi_off,'));
      expect(shown, contains('Text("اتصال ضعيف",'));
      // وبعدَ الشرطِ عودةٌ واحدةٌ بلا شيء — لا فرعَ ثانياً ولا رسمَ.
      expect(body.substring(ifEnd), ' return const SizedBox(); }',
          reason: 'ما بعدَ شرطِ القرارِ يَرسمُ أو يَتفرّع');
      expect(RegExp(r'\breturn\b').allMatches(body).length, 2);
      // والشارةُ ونداءُ قرارِها مرّةً واحدةً في الشاشةِ كلِّها.
      expect('اتصال ضعيف'.allMatches(code).length, 1);
      expect('trackingWeakSignal('.allMatches(code).length, 1);
    });
  });
}
