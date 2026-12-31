// حارس دائم: **CLAUDE.md تطابق الشفرة** — لا تعود أخطاؤها الأربعة.
//
// CLAUDE.md ليست وثيقة للقراءة فقط: كل جلسة مساعد تقرأها أولاً وتبني عليها.
// فالمعلومة الخاطئة فيها ليست سهواً تحريرياً — هي تعليمة تُنفَّذ. وُجدت أربع
// منها في فحص 2026-10-03، وهذا الحارس يمنع رجوعها:
//
//   ١. «استخدم ZyiarahFirebaseService.instance» — لا وجود لـ.instance
//      (المُنشئ factory و_instance خاص)، فأي شفرة تتبع التوثيق **لا تُصرَّف**.
//   ٢. «لا تستخدم Text() للعربية، استخدم arabic_reshaper» — خطأ للواجهة:
//      Flutter يشكّل العربية أصلاً، والتشكيل المسبق يُفسد النص بتشكيل مزدوج.
//      reshaper يلزم في خدمة PDF وحدها (حزمة pdf ترسم بلا تشكيل).
//   ٣. «~37 functions» والعدد ٦٢.
//   ٤. توثيق zyiarah_capacity_service.dart كخدمة عاملة وهي شفرة ميتة.
//
// الفحوص أدناه تقارن الوثيقة بالشفرة لا بثابت مكتوب، فتبقى صحيحة مع تغيّر
// المشروع: إن أُضيفت دالة خادمية سقط فحص العدد حتى تُحدَّث الوثيقة، وإن استورد
// ملفٌ آخر arabic_reshaper سقط فحص العربية حتى يُراجَع القرار.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _doc = 'CLAUDE.md';

String _read(String path) => File(path).readAsStringSync();

/// هل يَبدأُ هذا السيرُ بدفعٍ إلى **فرع**؟ (الدمجُ في main دفعٌ إلى فرع.)
/// قاعدةُ GitHub: `push` بمرشِّحِ `tags` وحدَه لا يَعملُ لدفعِ الفروع، وأيُّ
/// `push` سواه — بلا مرشِّح، أو بـ`branches`، أو بـ`paths` — يَعمل.
bool _startsOnBranchPush(String yaml) {
  final lines = yaml.split('\n');
  final at = lines.indexWhere((l) => l.startsWith('on:'));
  if (at < 0) return false;
  // الصيغةُ السطريّة: `on: push` أو `on: [push, workflow_dispatch]` — بلا مرشِّح.
  final inline = lines[at].substring(3).split('#').first;
  if (RegExp(r'\bpush\b').hasMatch(inline)) return true;
  int? level; // إزاحةُ أسماءِ المُشغِّلات تحت `on:`
  var inPush = false, sawPush = false, tags = false, branches = false;
  for (final l in lines.skip(at + 1)) {
    final t = l.trimLeft();
    if (t.isEmpty || t.startsWith('#')) continue;
    final lead = l.length - t.length;
    if (lead == 0) break; // المفتاحُ العلويُّ التالي
    level ??= lead;
    if (lead == level) {
      inPush = RegExp(r'^(-\s*)?push\b').hasMatch(t);
      sawPush = sawPush || inPush;
    } else if (inPush) {
      if (RegExp(r'^tags(-ignore)?\s*:').hasMatch(t)) tags = true;
      if (RegExp(r'^branches(-ignore)?\s*:').hasMatch(t)) branches = true;
    }
  }
  return sawPush && (branches || !tags);
}

void main() {
  group('CLAUDE.md تطابق الشفرة', () {
    test('لا تدّعي وجود ZyiarahFirebaseService.instance', () {
      final doc = _read(_doc);
      expect(
        doc.contains('ZyiarahFirebaseService.instance'),
        isFalse,
        reason: 'لا يوجد getter بهذا الاسم — شفرة تتبع هذا التوثيق لا تُصرَّف. '
            'النداء الصحيح ZyiarahFirebaseService().',
      );

      // والسبب يُفحَص من المصدر لا من الذاكرة: الخدمة factory بـ_instance خاص.
      final svc = _read('lib/services/firebase_service.dart');
      expect(svc, contains('factory ZyiarahFirebaseService() => _instance;'));
      expect(
        RegExp(r'static\s+\w+\s+get\s+instance').hasMatch(svc),
        isFalse,
        reason: 'إن أُضيف getter باسم instance فعلاً، فراجِع هذا الحارس '
            'والوثيقة معاً — لا تُسقط أحدهما وحده.',
      );
    });

    test('لا تنهى عن استخدام Text() للنصوص العربية', () {
      final doc = _read(_doc);
      expect(
        doc.contains('do not use plain `Text()`'),
        isFalse,
        reason:
            'Flutter يشكّل العربية ويرتّبها اتجاهياً أصلاً؛ النهي عن Text() '
            'يدفع لتشكيل مسبق يُفسد النص.',
      );
      expect(
        doc.contains('plain `Text()` is **correct** for Arabic'),
        isTrue,
        reason: 'القاعدة الصحيحة يجب أن تبقى منصوصة، لا أن تُحذف الخاطئة فقط.',
      );
    });

    test('arabic_reshaper محصور في بوّابة الـPDF — والوثيقة تقول ذلك', () {
      // **انتقلَ الحصرُ من ملفٍّ إلى بوّابةٍ (2026-10-06).** كان المُشكِّلُ
      // في `zyiarah_pdf_service` وحدَه، والتشكيلُ **لا يَكفي**: الخطُّ
      // المُضمَّنُ لا يَملكُ أشكالَ الانفصالِ فتَسقطُ حروفٌ من الفاتورة،
      // و`pdf_report_util` لم يُشكّلْ أصلاً. فصارَ في
      // `lib/utils/arabic_pdf_text.dart` بوّابةً واحدةً يُنادِيها المسارانِ
      // (`test/arabic_pdf_text_test.dart`). والحصرُ ما زال حصراً: ملفٌّ
      // ثالثٌ يَستوردُ المُشكِّلَ يُسقطُ الفحص.
      final importers = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => f.readAsStringSync().contains('arabic_reshaper'))
          .map((f) => f.path)
          .toList()
        ..sort();

      expect(
        importers,
        ['lib/utils/arabic_pdf_text.dart'],
        reason: 'reshaper يلزم لمخرجات PDF وحدها، ومن بوّابةٍ واحدة. إن ظهر '
            'في ملف واجهة فهو تشكيل مزدوج يُفسد النص؛ وإن ظهر في ملفِّ PDF '
            'آخر فهو تخطٍّ لردِّ أشكالِ الانفصال — أو قرار جديد يستوجب '
            'تحديث الوثيقة.',
      );

      expect(_read(_doc), contains('arabic_pdf_text.dart'));
    });

    test('عدد الدوال الخادمية في الوثيقة يطابق index.js', () {
      final actual = RegExp(r'^exports\.', multiLine: true)
          .allMatches(_read('functions/index.js'))
          .length;

      expect(
        _read(_doc),
        contains('**$actual exported functions'),
        reason: 'index.js يصدّر $actual دالة. حدِّث الرقم في CLAUDE.md '
            'مع كل إضافة أو حذف.',
      );
    });

    test('ما تَدّعيه الوثيقةُ عن CI يُقرَأُ من ci.yml', () {
      // كُتبَ هنا يوماً أنّ «المجموعةَ ليست في CI أصلاً (وظيفةُ Cloud
      // Functions Tests تُشغّلُ npm test لا test:emulator)» — **وهو خطأٌ
      // يومَ كُتب**: الخطوةُ أُضيفت قبلَ الدعوى بسبعِ ساعات. ودعوى كهذه
      // يَتصرّفُ عليها القارئُ (وظيفةٌ مكرَّرة، أو ظنُّ أنّ القواعدَ غيرُ
      // مَحروسةٍ على الدمج)، فصارت تُقرَأُ من مصدرِها.
      final doc = _read(_doc);
      final ci = _read('.github/workflows/ci.yml');
      // (أ) ما تَدّعيه الوثيقةُ عن تشغيلِ المُحاكي يَجبُ أن يُطابقَ الواقع.
      final runsEmulator = ci.contains('test:emulator');
      expect(runsEmulator, isTrue,
          reason: 'لم تَعُدْ CI تُشغّلُ فحوصَ المُحاكي — فالقواعدُ بلا حارسٍ '
              'على الدمج، ويَجبُ أن تَقولَ الوثيقةُ ذلك صراحة');
      // الدعوى مسموحةٌ **مُقتَبَسةً** (في سياقِ تصحيحِها) لا مُدَّعاة.
      // والاختبارُ **احتواءٌ لا بادئة**: أوّلُ صياغةٍ نظرت حرفَين إلى الوراء
      // فلم تَرَ `«` لأنّها قبلَ كلمةٍ أخرى من الاقتباس — وهو درسُ «الحجبُ
      // بالحالةِ لا بالبادئة» المسجَّلُ هنا في تعليقاتِ XML وJSX.
      bool insideQuote(String text, int at) {
        final o = text.lastIndexOf('«', at);
        final c = text.lastIndexOf('»', at);
        return o > c;
      }

      for (final lie in ['المجموعةُ ليست في CI', 'ليست في CI أصلاً']) {
        for (final m in RegExp(RegExp.escape(lie)).allMatches(doc)) {
          expect(insideQuote(doc, m.start), isTrue,
              reason: 'الوثيقةُ تَقولُ «$lie» دعوى، وCI تُشغّلُها فعلاً');
        }
      }
      // (ب) وكلُّ ملفٍّ في `test:emulator` موجودٌ فعلاً — فقائمةٌ تَذكرُ
      //     ملفّاً زائلاً تَجعلُ الوظيفةَ تَفشلُ على كلِّ دمج.
      final pkg = File('functions/package.json').readAsStringSync();
      final line = RegExp(r'"test:emulator"\s*:\s*"([^"]+)"').firstMatch(pkg);
      expect(line, isNotNull, reason: 'سكربتُ المُحاكي اختفى');
      final files = RegExp(r'node (test/[\w.]+\.js)')
          .allMatches(line!.group(1)!)
          .map((m) => m.group(1)!)
          .toList();
      expect(files.length, greaterThanOrEqualTo(4),
          reason: 'انهارَ استخراجُ ملفّاتِ المُحاكي');
      for (final f in files) {
        expect(File('functions/$f').existsSync(), isTrue,
            reason: 'functions/$f مذكورٌ في test:emulator ولا وجودَ له');
      }
    });

    test('ما تَدّعيه الوثيقةُ عن بناءِ المتجرَين يُقرَأُ من ملفّاتِ السير', () {
      // قسمُ CI/CD قال حتى 2026-12-31 إنّ كلَّ دفعٍ إلى main يَبني للمتجرَين
      // عبر Codemagic — وCodemagic لم يَبنِ شيئاً منذ 2026-10-31. فقيلَ
      // للمالكِ مرّتَين إنّ الدمجَ يُشغّلُ البناء، ولم يُشغِّل شيئاً. المسارُ
      // الحيُّ يدويّ: لا `ios_release.yml` ولا `android_release.yml` يَبدأُ
      // بدفعٍ إلى فرع. فما دامَ كذلك يَفتتحُ القسمُ بقولِه ويُسمّي المسارَين.
      // وإن صارَ أحدُهما يَبدأُ بالدمجِ يوماً سقطَ الفحصُ حتى تُراجَعَ
      // الدعوى — فهو يَعضُّ في الاتّجاهَين. (ما لا يُقرَأُ من المستودع —
      // هل يَبني Codemagic فعلاً — تَقولُه الوثيقةُ ولا يَدّعيه هذا الفحص.)

      // القارئُ نفسُه يُمتحَنُ أوّلاً، وإلّا كان «لا يَبني» صمتاً لا حُكماً.
      expect(
          _startsOnBranchPush('on:\n  push:\n    branches: [main]\n'), isTrue);
      expect(
          _startsOnBranchPush('on:\n  push:\n  workflow_dispatch:\n'), isTrue);
      expect(
          _startsOnBranchPush('on:\n  push:\n    paths: ["lib/**"]\n'), isTrue);
      expect(_startsOnBranchPush('on: [push, workflow_dispatch]\n'), isTrue);
      expect(_startsOnBranchPush('on: push\n'), isTrue);
      expect(
          _startsOnBranchPush(
              "on:\n  push:\n    tags:\n      - 'v*'\n    branches: [main]\n"),
          isTrue);
      expect(
          _startsOnBranchPush(
              "on:\n  push:\n    tags:\n      - 'v*'\n  workflow_dispatch:\n"),
          isFalse);
      expect(_startsOnBranchPush('on:\n  workflow_dispatch:\n'), isFalse);
      expect(
          _startsOnBranchPush('on:\n  workflow_dispatch:\n    inputs:\n'
              "      note:\n        description: 'push to the store'\n"),
          isFalse,
          reason: 'كلمةُ push في وصفِ مُدخَلٍ ليست مُشغِّلاً');

      const releaseWorkflows = ['ios_release.yml', 'android_release.yml'];
      final onMerge = <String>[];
      for (final f in releaseWorkflows) {
        final yaml = _read('.github/workflows/$f');
        expect(RegExp(r'^on:', multiLine: true).hasMatch(yaml), isTrue,
            reason: 'تعذّرت قراءةُ مُشغِّلاتِ $f');
        expect(yaml, contains('workflow_dispatch'),
            reason: '$f لم يَعُدْ يُشغَّلُ يدويّاً — راجِع قسمَ CI/CD');
        if (_startsOnBranchPush(yaml)) onMerge.add(f);
      }

      final doc = _read(_doc);
      final start = doc.indexOf('\n## CI/CD\n');
      final end = doc.indexOf('\n## Environment & Config\n');
      expect(start >= 0 && end > start, isTrue,
          reason: 'تعذّر عزلُ قسمِ CI/CD');
      final opening = doc
          .substring(start, end)
          .split('\n')
          .firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('## '));

      const claim = 'A merge to `main` builds nothing for the stores';
      if (onMerge.isNotEmpty) {
        expect(opening, isNot(contains(claim)),
            reason: '$onMerge صارَ يَبدأُ بدفعٍ إلى فرع — فدعوى «الدمجُ لا '
                'يَبني» في الوثيقةِ لم تَعُدْ صحيحة');
      } else {
        expect(opening, contains(claim),
            reason: 'مسارا الإصدارِ يدويّان، وقسمُ CI/CD لا يَفتتحُ بذلك — '
                'فيَعودُ القارئُ إلى ظنِّ أنّ الدمجَ يَبني للمتجرَين');
        for (final f in releaseWorkflows) {
          expect(opening, contains(f),
              reason: 'الفقرةُ الافتتاحيّةُ لا تُسمّي المسارَ اليدويَّ $f');
        }
      }
    });

    test('لا تُدرَج خدمة السعة الميتة كخدمة عاملة', () {
      final doc = _read(_doc);

      // الملف ما زال في الشجرة (حذفه بند منفصل)، فالحارس يفحص **كيف** تذكره
      // الوثيقة: لا كصفٍّ في جدول الخدمات، بل موصوفةً بأنها ميتة.
      expect(
        doc.contains('| `zyiarah_capacity_service.dart` |'),
        isFalse,
        reason: 'لا يستوردها أي ملف — إدراجها في جدول الخدمات يوحي بأنها '
            'المسار الحيّ للسعة، وهو day_capacity.dart وcapacity.js.',
      );
      expect(doc, contains('day_capacity.dart'));
      expect(doc, contains('capacity.js'));
    });
  });
}
