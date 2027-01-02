// حارس تصغير R8 لإصدار أندرويد.
//
// حتى 2027-01-02 كان android/app/proguard-rules.pro يُبقي io.flutter.** و
// com.google.firebase.** وcom.google.android.gms.** وkotlin.** وokhttp3.** وغيرها
// كاملةً بـ { *; }، فكان isMinifyEnabled مفعَّلاً اسمياً وعاطلاً فعلياً، وGoogle Play
// حذّر أنّ نسبة إخفاء الرموز 20% دون حدّه الأدنى 25% (مهلة فبراير 2027).
// لا شيء في analyze أو الاختبارات يرى ذلك: البناء أخضر والحزمة تُرفع.
//
// الحارس يثبّت ثلاثة أشياء: أنّ التصغير وتقليص الموارد مفعَّلان في بناء
// الإصدار، وأنّ مجموعة أهداف -keep class في الملف تساوي المجموعة المقصودة كاملةً
// (مقارنة المجموعة كلّها على طريقة amounts.test.js، فسطر -keep جديد يُسقطه ويُراجَع
// عمداً)، وأنّ أياً من حزم الإطار الواسعة لا تعود بـ { *; }.
// تُحذف أسطر التعليق قبل المسح لأنّ الملف يوثّق القرار بتسمية القواعد المحذوفة،
// ثمّ يُتحقّق أنّ الاسم ما زال في النصّ الخام كي لا يُفرغ الحذفُ الحارسَ.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _stripComments(String s) => s
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('#'))
    .join('\n');

void main() {
  final rules = File('android/app/proguard-rules.pro').readAsStringSync();
  final code = _stripComments(rules);
  final gradle = File('android/app/build.gradle.kts').readAsStringSync();

  test('بناء الإصدار يصغّر الرمز ويقلّص الموارد بملف التحسين', () {
    final release = RegExp(r'release\s*\{[\s\S]*?\n\s{8}\}')
        .firstMatch(gradle)
        ?.group(0);
    expect(release, isNotNull, reason: 'كتلة release في build.gradle.kts');
    expect(release, contains('isMinifyEnabled = true'));
    expect(release, contains('isShrinkResources = true'));
    expect(release, contains('proguard-android-optimize.txt'));
    expect(release, contains('"proguard-rules.pro"'));
  });

  test('مجموعة أهداف -keep class هي المقصودة كاملةً، لا أكثر ولا أقل', () {
    final targets = RegExp(r'^-keep(?:\s+public)?\s+class\s+(.+?)\s*(?:\{|$)',
            multiLine: true)
        .allMatches(code)
        .map((m) => m.group(1)!.trim())
        .toSet();
    expect(targets, <String>{
      'com.zyiarah.zyiarah.MainActivity',
      'com.dexterous.flutterlocalnotifications.**',
      '* extends com.google.gson.reflect.TypeToken',
      '* implements java.lang.reflect.Type',
      '* implements android.os.Parcelable',
      // jar خامٌ داخل moyasar 3.0.5 بلا قواعدَ مرفقةٍ ويَستخدمُ الانعكاس.
      'com.samsung.android.sdk.samsungpay.**',
    });
  });

  test('لا حزمة إطار واسعة تعود محفوظة بكاملها', () {
    const broad = [
      'io.flutter.',
      'com.google.firebase.',
      'com.google.android.gms.',
      'kotlin.',
      'kotlinx.',
      'okhttp3.',
      'okio.',
      'com.google.gson.**',
      'androidx.',
    ];
    final keeps = RegExp(r'^-keep\b.*$', multiLine: true)
        .allMatches(code)
        .map((m) => m.group(0)!);
    for (final k in keeps) {
      for (final b in broad) {
        expect(k.contains('class $b'), isFalse, reason: 'قاعدة واسعة: $k');
      }
    }
  });

  test('التوثيق يسمّي القواعد المحذوفة، فالحذف قبل المسح لم يُفرغ الحارس', () {
    expect(rules, contains('io.flutter.**'));
    expect(code, isNot(contains('io.flutter.**')));
  });
}
