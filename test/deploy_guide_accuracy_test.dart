import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'helpers/strip_comments.dart';

/// **دليلُ الإصدارِ وثيقةٌ يُتَّبَعُ لا تُقرَأ — فأرقامُه ودعاواهُ تُشَدُّ.**
///
/// `claude_md_accuracy_test` يَشدُّ دقّةَ `CLAUDE.md` وحدَه، والقاعدةُ عامّةٌ:
/// **وثيقةٌ تَذكرُ رقماً من الشفرةِ تَبيتُ**. و`production_deployment_guide.md`
/// هو ما يَفتحُه المالكُ لحظةَ الإصدار، فبياتُه أغلى: وُجدت فيه ثلاثُ دعاوى
/// خاطئةٍ في 2026-10-06، أخطرُها **تُعطّلُ مراجعةَ أبل**:
///
///   • «الرقمُ الاختباريُّ … يتخطّى الـOTP — يلزم مراجعي أبل للدخول» — ولا
///     OTP في التطبيقِ إطلاقاً: مسارُ الجوّالِ حُذِفَ من الجذرِ في 2026-10-04
///     وحقلُ الدخولِ **بريدٌ إلكترونيٌّ** وكلمةُ مرور. فمراجعٌ يَتبعُ السطرَ
///     لا يَدخلُ، والنتيجةُ رفضٌ بسببِ وثيقةٍ لا بسببِ تطبيق.
///   • «٤٣٢ فحصاً» و«٦٤ فحص وحدة + ٤٢ فحص محاكي» — الأعدادُ الحقيقيّةُ أضعافُ
///     ذلك (١٣٦٩ و٣٢٩ و١٣٠).
///   • «عشرُ تغييراتٍ أمنيّةٍ تنتظر» — نسخةٌ ثانيةٌ من عددٍ يَسكنُ `CLAUDE.md`،
///     انحرفت عنه.
///
/// والعلاجُ قاعدتانِ: **ما يُمكِنُ اشتقاقُه يُشتَقُّ** (عددُ ملفّاتِ الفحص)،
/// و**ما لا يُعرَفُ إلّا بالتشغيلِ لا يُدوَّنُ** (عددُ الفحوصِ نفسُه — كثيرٌ
/// منها يُسجَّلُ في حلقات، فأيُّ رقمٍ يَبيتُ بالبناء)، و**العددُ لا يُنسَخُ**
/// بين وثيقتَين.
void main() {
  final guide = File('production_deployment_guide.md').readAsStringSync();

  group('دقّةُ دليلِ الإصدار', () {
    test('(أ) عددُ ملفّاتِ فحصِ دارت مُشتَقٌّ ومطابق', () {
      final n = Directory('test')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('_test.dart'))
          .length;
      expect(n, greaterThanOrEqualTo(100),
          reason: 'عددُ ملفّاتِ الفحصِ انهارَ — اشتقاقٌ فاشلٌ لا مستودعٌ أصغر');
      expect(_countIn(guide, _dartFilesPhrase, 'ملفّاتُ فحصِ دارت'), n,
          reason: 'الدليلُ يَذكرُ عدداً غيرَ $n لملفّاتِ فحصِ دارت');
    });

    test('(ب) ملفّاتُ فحصِ الدوالّ: العددانِ مُشتَقّانِ، وكلُّ ملفٍّ في مسارٍ واحد',
        () {
      final pkg = jsonDecode(
          File('functions/package.json').readAsStringSync()) as Map;
      final scripts = pkg['scripts'] as Map;
      List<String> files(String key) => RegExp(r'node test/([\w.]+\.js)')
          .allMatches('${scripts[key]}')
          .map((m) => m.group(1)!)
          .toList();
      final unit = files('test');
      final emu = files('test:emulator');
      expect(unit.length, greaterThanOrEqualTo(20));
      expect(emu.length, greaterThanOrEqualTo(4));
      expect(_countIn(guide, _unitFilesPhrase, 'ملفّاتُ فحصِ الوحدة'),
          unit.length,
          reason: 'الدليلُ يَذكرُ عدداً غيرَ ${unit.length} لملفّاتِ فحصِ الوحدة');
      expect(_countIn(guide, _emuFilesPhrase, 'ملفّاتُ المُحاكي'), emu.length,
          reason: 'الدليلُ يَذكرُ عدداً غيرَ ${emu.length} لملفّاتِ المُحاكي');
      // والقوسانِ بعدَ عددِ المُحاكي يُسمّيانِ ما يَفحصُه كلُّ ملفّ: اسمٌ لكلِّ
      // ملفّ. قائمةٌ من خمسةٍ بجوارِ «ستّة» هي البياتُ نفسُه بصيغةٍ أخرى.
      final named = _emuFilesPhrase
          .firstMatch(guide)!
          .group(2)!
          .split('،')
          .where((s) => s.trim().isNotEmpty);
      expect(named, hasLength(emu.length),
          reason: 'القائمةُ بعدَ عددِ ملفّاتِ المُحاكي تُسمّي ${named.length} '
              'والملفّاتُ ${emu.length}');
      // وما على القرصِ هو ما في المسارَين، كلٌّ مرّةً واحدة: ملفٌّ لم يُربَطْ لا
      // يُشغِّلُه CI ولا يَعُدُّه هذا الفحص — فيَبقى الدليلُ «دقيقاً» وفحصٌ نائم.
      final onDisk = Directory('functions/test')
          .listSync()
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((name) => name.endsWith('.test.js'))
          .toList()
        ..sort();
      expect([...unit, ...emu]..sort(), onDisk,
          reason: 'ملفّاتُ `functions/test/*.test.js` ليست هي ما يُشغِّلُه '
              '`test` و`test:emulator` مرّةً واحدةً لكلٍّ');
    });

    test('(ج) لا عددَ فحوصٍ مدوَّنٌ في جدولِ CI — يَبيتُ بالبناء', () {
      final i = guide.indexOf('## 2. حرّاس ما قبل الدمج');
      final j = guide.indexOf('## 3.', i);
      expect(i, greaterThan(0));
      expect(j, greaterThan(i));
      final table = guide.substring(i, j);
      // «فحصاً/فحص وحدة/فحص محاكي» مسبوقاً برقمٍ عربيٍّ-هنديٍّ = عدُّ فحوصٍ
      // لا عدُّ ملفّات.
      final bad = RegExp(r'[٠-٩]+\s*فحص(اً| وحدة| محاكي)?(?!\s*ملفّ)')
          .allMatches(table)
          .map((m) => m.group(0))
          .where((t) => !t!.contains('ملفّ'))
          .toList();
      expect(bad, isEmpty,
          reason: 'عددُ فحوصٍ مدوَّنٌ في الجدول: $bad — يُعرَفُ بالتشغيلِ '
              'وحدَه فيَبيتُ. اكتُب عددَ الملفّاتِ (مُشتَقّاً) أو لا شيء');
    });

    test('(د) دعوى الـOTP زالت، والحقيقةُ مكتوبة', () {
      // النصُّ القديمُ يَبقى في **شرحِ** الإزالةِ لا في التوجيه، فالفحصُ على
      // التوجيهِ نفسِه: لا سطرَ يَأمرُ المراجعَ بتخطّي OTP.
      final smoke = guide.substring(guide.indexOf('## 3.'),
          guide.indexOf('## 4.'));
      expect(RegExp(r'^- \*\*الرقم الاختباري\*\*', multiLine: true)
          .hasMatch(smoke), isFalse,
          reason: 'عادَ توجيهُ «الرقمُ الاختباريُّ يتخطّى الـOTP» — ومراجعُ '
              'أبل يَتبعُه فلا يَدخل');
      expect(smoke, contains('الدخولُ بالبريدِ الإلكترونيِّ'),
          reason: 'الحقيقةُ غيرُ مكتوبةٍ — فالمراجعُ بلا توجيهٍ صحيح');
      // والشاهدُ من الشفرةِ: حقلُ الدخولِ بريدٌ، ولا نداءَ OTP للمصادقة.
      final login = stripComments(
          File('lib/screens/login_screen.dart').readAsStringSync());
      expect(login, contains('TextInputType.emailAddress'),
          reason: 'شاشةُ الدخولِ لم تَعُد بالبريد — يُراجَعُ نصُّ الدليل');
      final auth = stripComments(
          File('lib/services/firebase_service.dart').readAsStringSync());
      for (final gone in ['verifyOTP', 'verifyPhoneNumber', '_phoneToEmail']) {
        expect(auth.contains(gone), isFalse,
            reason: 'عادَ $gone — فدعوى «لا OTP» في الدليلِ تُراجَع');
      }
      // ومضادّةٌ: الاسمُ ما زال في النصِّ الخامِّ (تعليقُ القرار)، فتجريدٌ
      // مُفرِطٌ لا يُجوِّفُ الفحصَ.
      expect(File('lib/services/firebase_service.dart').readAsStringSync(),
          contains('OTP'),
          reason: 'تعليقُ القرارِ زالَ من الملفّ — فالفحصُ بلا ما يُميّزُه');
    });

    test('(و) لا تاريخَ «آخر تحديث» مكتوبٌ — git يَقولُه بلا أن يَبيت', () {
      // **شكلُ الدعوى لا ذِكرُها**: الفحصُ سقطَ على شرحي الذي يَقتبسُ
      // التاريخَ القديمَ — سابعَ عشَرَ مرّةٍ في هذا المستودع. والدعوى
      // **مُغلَّظةٌ** (`**آخر تحديث: …**`) والاقتباسُ عارٍ بين «…».
      expect(RegExp(r'\*\*آخر تحديث:\s*[٠-٩0-9]{4}-').hasMatch(guide), isFalse,
          reason: 'تاريخٌ مكتوبٌ بيدٍ في وثيقةٍ تُعدَّلُ كثيراً: كان يقولُ '
              '2026-09-21 بعد عشراتِ التعديلات. `git log` هو المصدر');
      // مضادّةٌ: العبارةُ ما زالت في النصِّ (شرحُ الإزالة)، فتضييقُ النمطِ
      // لم يَجعلْه بلا موضوع.
      expect(guide, contains('آخر تحديث'),
          reason: 'شرحُ القرارِ زالَ — فالفحصُ بلا ما يُميّزُه');
      expect(guide, contains('git log -1 -- production_deployment_guide.md'),
          reason: 'لا إحالةَ إلى المصدرِ الذي لا يَبيت');
    });

    test('(ز) README ليس قالبَ Flutter، ودعاواهُ مُشتَقّة', () {
      final readme = File('README.md').readAsStringSync();
      // كان القالبَ العاريَ («A new Flutter project») لتطبيقٍ تجاريٍّ بثلاثةِ
      // أسطحٍ وأربعةِ أهدافِ نشر — أكثرُ ملفٍّ يُقرأُ ولا يَقولُ شيئاً صحيحاً.
      for (final boilerplate in [
        'A new Flutter project',
        'This project is a starting point for a Flutter application',
      ]) {
        expect(readme.contains(boilerplate), isFalse,
            reason: 'README عادَ إلى قالبِ Flutter: «$boilerplate»');
      }
      // الأسطحُ الأربعةُ التي يَسمّيها موجودةٌ فعلاً
      for (final dir in ['lib', 'admin_panel', 'functions', 'landing_page']) {
        expect(readme, contains('`$dir/`'),
            reason: 'README لا يُسمّي $dir/');
        expect(Directory(dir).existsSync(), isTrue,
            reason: '$dir/ غيرُ موجودٍ — فالجدولُ يَكذِب');
      }
      // عددُ أهدافِ النشرِ **مُشتَقٌّ** لا مكتوب
      final targets = Directory('.github/workflows')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('_deploy.yml'))
          .length;
      expect(targets, greaterThanOrEqualTo(3));
      expect(readme, contains(_arWord(targets)),
          reason: 'README يَذكرُ عدداً غيرَ $targets لأهدافِ النشر');
      // **كلُّ مسارٍ يُسمّيه README موجودٌ فعلاً** — والفحصُ يَستخرجُ المساراتِ
      // من النصِّ لا يُثبّتُها بيدِه: قضمةٌ غيّرت اسمَ المُولِّدِ في README
      // ومرَّت أخضرَ لأنّ الفحصَ كان يَسألُ عن ملفٍّ **كتبتُه أنا** لا عن
      // المسارِ المُدَّعى. «الدعوى تُتحقَّق» لا «ملفٌّ ما موجود».
      final claimed = RegExp(r'`([A-Za-z0-9_./-]+\.(?:mjs|yml|ts|dart|md))`')
          .allMatches(readme)
          .map((m) => m.group(1)!)
          .where((p) => p.contains('/') || p.endsWith('.md'))
          .toSet();
      expect(claimed.length, greaterThanOrEqualTo(4),
          reason: 'استخراجُ المساراتِ من README انهارَ — فحصٌ أجوف');
      // **ومسارٌ يُعلِنُ README أنّه مُستثنى من git لا يُطالَبُ بوجوده**: هو
      // موجودٌ على جهازِ المطوّرِ وغائبٌ في CI بالبناء. فشلَ هذا الفحصُ في CI
      // وحدَه لذلك (`admin_panel/src/services/firebase.ts`) — ومرَّ محلّيّاً،
      // وهو الفرقُ الذي يَجعلُ «نجحَ عندي» دعوى لا برهاناً. فالمُستثنى
      // تُفحَصُ **دعواهُ** (أنّه في `.gitignore` فعلاً) لا وجودُه.
      final ignored = File('.gitignore').readAsStringSync();
      var checkedExisting = 0;
      var checkedIgnored = 0;
      for (final path in claimed) {
        if (ignored.contains(path)) {
          checkedIgnored++;
          continue;
        }
        expect(File(path).existsSync(), isTrue,
            reason: 'README يُحيلُ إلى مسارٍ لا وجودَ له: $path');
        checkedExisting++;
      }
      expect(checkedExisting, greaterThanOrEqualTo(3),
          reason: 'لم يُفحَصْ وجودُ أيِّ مسار — فحصٌ أجوف');
      expect(checkedIgnored, 1,
          reason: 'عددُ المساراتِ المُستثناةِ من git التي يُسمّيها README تغيّرَ '
              '($checkedIgnored) — يُراجَعُ بدلَ أن يَمرّ');
      expect(ignored, contains('admin_panel/src/services/firebase.ts'),
          reason: 'README يَقولُ إنّه مُستثنى من git وهو ليس كذلك');
    });

    test('(ح) لا وثيقةَ تَعرِضُ ميزةً أُزيلت من الجذرِ كأنّها قائمة', () {
      // أربعةُ قراراتٍ أُزيلت من الجذرِ ويَحرُسُها فحصٌ في الشفرة — والوثائقُ
      // كانت تَقولُ عكسَها: `ZIYARAH_BLUEPRINT.md` يَرسمُ **COD** طريقةَ دفعٍ
      // و**EDFAPAY** بوّابةً و«قبولَ السائقِ للطلب» خطوةً في دورةِ الحياة،
      // و`store_listing.md` يُعطي مراجعَ أبل **رمزَ تحقّقٍ ثابتاً** لمسارِ
      // دخولٍ لا وجودَ له. والوثيقةُ التي يُبنى عليها أخطرُ من شفرةٍ خاطئة:
      // لا فحصَ يَكشفُها، ومَن يَقرؤها يَبني أو يُراجِعُ على غيرِ الواقع.
      //
      // فالقاعدةُ: المصطلحُ يُذكَرُ **في سياقِ الإزالةِ** لا في سياقِ الوصف —
      // ويُميَّزُ بوجودِ كلمةٍ من «أُزيل/حُذِف/لا … في التطبيق/تصحيح» في
      // السطرِ نفسِه أو في السطرَين قبلَه.
      const removed = {
        'COD': 'الدفعُ عند التسليمِ — test/no_cod_test.dart',
        'EDFAPAY': 'بوّابةٌ لا وجودَ لها — البوّابةُ ميسر',
        'يقبل الطلب': 'لا قبول/رفضَ من السائق — قرارُ مالك',
        'رمز التحقق الثابت': 'لا OTP في التطبيق',
      };
      const removalWords = [
        'أُزيل', 'أُزيلت', 'حُذِف', 'حُذِفَ', 'تصحيح', 'كان يَرسمُ',
        'كان هذا السطرُ', 'لا وجودَ له', 'لا OTP', 'أُغلِق', 'بتاريخِه',
      ];
      final docs = Directory('.')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.md'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      expect(docs.length, greaterThanOrEqualTo(5),
          reason: 'مسحُ الوثائقِ انهارَ — نطاقٌ أجوف');
      // **وثيقةٌ تُعلِنُ نفسَها تاريخيّةً لا تَدّعي الحاضر** — فتُستثنى
      // كاملةً، لكنْ بقائمةٍ مُسمّاةٍ ولكلٍّ سببُه، **ويُتحقَّقُ أنّ الإعلانَ
      // في رأسِها فعلاً** (وإلّا كان الاستثناءُ بابَ إسكات).
      const declaredHistorical = {
        './CLAUDE.md': 'سجلُّ القراراتِ نفسُه — يَذكرُ المُزالَ ليَشرحَ إزالتَه',
        './ZIYARAH_QA_AUDIT.md': 'تقريرُ تدقيقٍ بتاريخِه — ١٣٠٠ سطرٍ من مقتطفاتِ '
            'شفرةٍ قديمة، وتعليقُ كلِّ سطرٍ خطأٌ لا تصحيح',
        './ZIYARAH_BLUEPRINT.md': 'مخطّطٌ قديمٌ صُحِّحَ ما فيه عن الدفعِ '
            'والسائقِ، وبقيّتُه غيرُ مُراجَعةٍ سطراً سطراً — ورأسُه يَقولُ ذلك',
      };
      for (final entry in declaredHistorical.keys) {
        final f = File(entry);
        expect(f.existsSync(), isTrue, reason: 'مُستثنًى لا وجودَ له: $entry');
        if (entry == './CLAUDE.md') continue; // لا رأسَ إعلانٍ له، وهو الأصل
        final head = f.readAsLinesSync().take(20).join(' ');
        expect(
            removalWords.any(head.contains) ||
                head.contains('بتاريخِه') ||
                head.contains('تصحيح'),
            isTrue,
            reason: '$entry مُستثنًى بلا إعلانٍ في رأسِه — بابُ إسكات');
      }
      final offenders = <String>[];
      for (final f in docs) {
        if (declaredHistorical.containsKey(f.path)) continue;
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          for (final term in removed.keys) {
            if (!lines[i].contains(term)) continue;
            final window = lines
                .sublist((i - 2).clamp(0, lines.length), i + 1)
                .join(' ');
            if (removalWords.any(window.contains)) continue;
            offenders.add('${f.path}:${i + 1} «$term» — ${removed[term]}');
          }
        }
      }
      expect(offenders, isEmpty,
          reason: 'وثيقةٌ تَعرِضُ ميزةً مُزالةً كأنّها قائمة:\n'
              '${offenders.join('\n')}');

      // **ونافذةُ «كلمةِ الإزالةِ» لا تَكفي لرمزٍ له قيمة**: قضمةٌ أعادت
      // التوجيهَ وأبقت شرحي في السطرِ نفسِه فمرَّت أخضرَ. فالقيمةُ نفسُها
      // مُحرَّمةٌ بصيغتِها — رمزُ تحقّقٍ مقرونٌ بأرقام — أيّاً كان ما حولَه،
      // لأنّ **شكلَها هو التوجيه**: مَن يَقرؤها يُدخِلُها. «القدرةُ لا الاسم».
      for (final f in docs) {
        final text = f.readAsStringSync();
        // `\s*` وحدَها لا تَكفي: علامةُ التغليظِ `**` تَقعُ بين النقطتَين
        // والأرقامِ (`:** 123456`) — فأيُّ ستّةِ محارفَ غيرِ رقميّةٍ تَمُرّ.
        final m = RegExp(r'رمز التحقق[^\n]{0,40}[:：][^0-9٠-٩]{0,6}[0-9٠-٩]{4,}')
            .firstMatch(text);
        expect(m, isNull,
            reason: '${f.path}: رمزُ تحقّقٍ بقيمةٍ مكتوبةٍ «${m?.group(0)}» — '
                'ولا OTP في التطبيقِ أصلاً، فمَن يُدخِلُه لا يَدخُل');
      }
    });

    test('(هـ) لا عددَ محجوزاتِ STAGE-C مكتوبٌ في الدليل — نسخةٌ تَنحرِف', () {
      final i = guide.indexOf('## 1-و.');
      final j = guide.indexOf('## 2.', i);
      final sect = guide.substring(i, j);
      expect(RegExp(r'\*\*(عشر|إحدى عشرة|اثنتا عشرة|تسع)[^*]*تغييرات')
          .hasMatch(sect), isFalse,
          reason: 'عددُ المحجوزاتِ عادَ إلى الدليل — وهو يَسكنُ CLAUDE.md، '
              'ونسختانِ تَنحرِفان (وقد انحرفَتا)');
      expect(sect, contains('CLAUDE.md'),
          reason: 'الدليلُ لا يُحيلُ إلى سجلِّ المحجوزات');
      // والحجزُ نفسُه ما زال في القواعدِ — وإلّا فالقسمُ كلُّه بلا موضوع.
      expect(File('firestore.rules').readAsStringSync(), contains('STAGE-C'),
          reason: 'علاماتُ STAGE-C زالت من القواعد — يُراجَعُ القسم');
    });

    test('(ط) حذفُ الفهارسِ الزائدةِ: عددٌ مُشتَقٌّ وأمرٌ كاملٌ وخطرٌ مذكور',
        () {
      final i = guide.indexOf('## 1-و.');
      final j = guide.indexOf('## 2.', i);
      final sect = guide.substring(i, j);

      // **العددُ يُشتَقُّ من قائمةِ التعليلِ نفسِها.** الدليلُ يَقولُ للمالكِ
      // «كم فهرساً زائداً»، وهو عددٌ يَتغيّرُ مع كلِّ شريحةٍ — فنسخةٌ ثانيةٌ
      // تَنحرِفُ، كما انحرفَ عددُ محجوزاتِ STAGE-C أعلاه.
      final gsrc =
          File('test/firestore_indexes_guard_test.dart').readAsStringSync();
      final orphans = RegExp("بلا استعلام',").allMatches(gsrc).length;
      expect(orphans, greaterThanOrEqualTo(4),
          reason: 'اشتقاقُ عددِ الفهارسِ الزائدةِ انهار — لا قائمةٌ أصغر');
      expect(sect, contains('${_ar(orphans)} فهارسَ'),
          reason: 'الدليلُ يَذكرُ عدداً غيرَ $orphans للفهارسِ الزائدة');

      // والأمرُ اليدويُّ كاملٌ: بلا `--project` يَنشرُ إلى ما تَختارُه
      // البيئةُ، وبلا `--force` لا يَحذفُ شيئاً فيُقرأُ المسارُ عاجزاً.
      expect(sect, contains('--force'));
      expect(sect, contains('--project zyiarah-app'));
      expect(sect, contains('--only firestore:indexes'));

      // والخطرُ الحقيقيُّ مذكورٌ: `--force` يَمحو تجاوزاتِ الحقولِ كذلك.
      expect(sect, contains('fieldOverrides'),
          reason: 'الدليلُ يَأمرُ بـ`--force` ولا يَذكرُ أنّه يَمحو تجاوزاتِ '
              'الحقولِ الغائبةَ عن الملفّ');
      final fo = (jsonDecode(File('firestore.indexes.json').readAsStringSync())
          as Map<String, dynamic>)['fieldOverrides'];
      expect(fo, isA<List<dynamic>>());
      expect(fo as List<dynamic>, isEmpty,
          reason: 'صارَ للملفِّ تجاوزُ حقلٍ — يُراجَعُ تحذيرُ `--force` هنا');
    });

    test('(ي) نقلُ العاملات: فترةُ المكنسةِ والدوالُّ الرابطةُ للسرَّين من index.js',
        () {
      final index = File('functions/index.js').readAsStringSync();
      final sec = _section(guide, '### نقلُ العاملاتِ عبر مواصلات');
      // الفترةُ تُقرأُ من تعريفِ المكنسةِ نفسِه (بينَه وبينَ خياراتِها تعليق).
      final at = index.indexOf('exports.sweepTransportRides = onSchedule(');
      expect(at, greaterThan(-1), reason: 'تعريفُ المكنسةِ اختفى');
      final every = RegExp(r'schedule: "every (\d+) minutes"')
          .firstMatch(index.substring(at, at + 600));
      expect(every, isNotNull, reason: 'فترةُ `sweepTransportRides` لا تُقرأ');
      final n = int.parse(every!.group(1)!);
      // «دقائق» جمعُ ثلاثةٍ إلى عشرة — غيرُها يُعيدُ صياغةَ الجملةِ والفحصَ معاً.
      expect(n, inInclusiveRange(3, 10));
      expect(sec, contains('مكنسةُ `sweepTransportRides` (كلَّ ${_ar(n)} دقائق)'),
          reason: 'الدليلُ يَذكرُ فترةً غيرَ $n دقائق للمكنسة');
      // وكلُّ دالّةٍ تَربطُ سرّاً من سرَّي مواصلات مُسمّاةٌ في القسم: النشرُ
      // كلُّه يُرفَضُ لسرٍّ غائب، فدالّةٌ رابطةٌ غائبةٌ عن الدليلِ مفاجأةٌ عندَ الدمج.
      final binders = <String>{};
      for (final m
          in RegExp(r'secrets: \[[^\]]*"MOWASALAT_[A-Z_]+"').allMatches(index)) {
        final owner = RegExp(r'exports\.(\w+) =')
            .allMatches(index.substring(0, m.start))
            .last
            .group(1)!;
        binders.add(owner);
      }
      expect(binders.length, greaterThanOrEqualTo(3),
          reason: 'اشتقاقُ الدوالِّ الرابطةِ فشل');
      for (final f in binders) {
        expect(sec, contains('`$f`'),
            reason: '`$f` تَربطُ سرَّ مواصلات وليست في قسمِ السرَّين');
      }
    });

    test('(ك) سائقو المؤسّسة: السياساتُ والافتراضُ مُشتَقّة، والقواعدُ قبلَ السياسة',
        () {
      final sec = _section(guide, '### سائقو المؤسّسةِ مع مواصلات');
      final transport = File('functions/transport.js').readAsStringSync();
      final list = RegExp(
              r'const DISPATCH_POLICIES = Object\.freeze\(\[([^\]]*)\]\)')
          .firstMatch(transport);
      expect(list, isNotNull, reason: 'DISPATCH_POLICIES غيرُ موجود');
      final policies = RegExp(r'"(\w+)"')
          .allMatches(list!.group(1)!)
          .map((m) => m.group(1)!)
          .toList();
      expect(policies.length, greaterThanOrEqualTo(3));
      for (final p in policies) {
        expect(sec, contains('`$p`'),
            reason: 'السياسةُ `$p` في الخادمِ وليست في الدليل');
      }
      // «الدمجُ لا يُغيّرُ شيئاً» دعوى عن الافتراض: تَصدُقُ ما دامَ الخادمُ
      // يُطبِّعُ الغائبَ إلى السياسةِ التي يُسمّيها الدليلُ افتراضاً.
      final dflt = RegExp(r'DISPATCH_POLICIES\.includes\(d\.dispatch_policy\) '
              r'\? d\.dispatch_policy : "(\w+)"')
          .firstMatch(transport);
      expect(dflt, isNotNull, reason: 'افتراضُ السياسةِ في الخادمِ لا يُقرأ');
      expect(sec, contains('وافتراضُها `${dflt!.group(1)}`'),
          reason: 'افتراضُ السياسةِ في الدليلِ غيرُ ما في الخادم');
      expect(sec, contains('فالدمجُ **لا يُغيّرُ شيئاً** حتى تُغيَّر'));
      // والترتيبُ هو التوجيه: الدمجُ، فالقواعدُ، فمراجعةُ الكادر، فالسياسة.
      var last = -1;
      for (final step in const [
        '1. **الدمج.**',
        '2. **نشرُ `firestore.rules` بيدك**',
        '3. **مراجعةُ قائمةِ الكادر**',
        '4. **تغييرُ السياسة**',
      ]) {
        final i = sec.indexOf(step);
        expect(i, greaterThan(last), reason: 'الخطوةُ «$step» غائبةٌ أو تَقدّمت');
        last = i;
      }
      // والخطوةُ الثانيةُ قائمةٌ على حالٍ في المستودع: المجموعةُ تُقرأُ بقاعدةٍ في
      // الملفّ، والأتمتةُ لا تَنشرُ القواعد — فزوالُ أيٍّ منهما يُراجِعُ الخطوة.
      expect(File('firestore.rules').readAsStringSync(),
          contains('match /transport_rides/{rideId}'));
      expect(File('.github/workflows/rules_publish_once.yml').existsSync(), isTrue);
      // وما يَقتبسُه الدليلُ من الواجهةِ هو نصُّها: توجيهٌ يُسمّي زرّاً لا يَجدُه
      // المالكُ توجيهٌ لا يُتَّبَع.
      final quoted = {
        'حسابك غير مفعَّل كسائق نقل — راجع الإدارة':
            'lib/widgets/driver_transport_rides.dart',
        'من ينقل العاملات؟': 'lib/screens/admin/admin_settings_screen.dart',
        'سائقو المؤسسة أولاً ثم مواصلات': 'lib/utils/transport_settings.dart',
        'سائقو المؤسسة فقط': 'lib/utils/transport_settings.dart',
      };
      quoted.forEach((text, file) {
        expect(sec, contains('«$text»'), reason: 'الدليلُ لا يَقتبسُ «$text»');
        expect(stripComments(File(file).readAsStringSync()), contains(text),
            reason: '«$text» لم يَعُد نصَّ الواجهةِ في $file');
      });
      // و«لا محرِّرَ لها في لوحةِ الويب»: تَصدُقُ ما دامت اللوحةُ لا تَذكرُ الحقل.
      expect(sec, contains('ولا محرِّرَ لها في لوحةِ الويب'));
      final panel = Directory('admin_panel/src')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.ts') || f.path.endsWith('.tsx'))
          .toList();
      expect(panel.length, greaterThan(20), reason: 'مسحُ اللوحةِ لم يَقرأ شيئاً');
      for (final f in panel) {
        expect(f.readAsStringSync().contains('dispatch_policy'), isFalse,
            reason: '${f.path} يَذكرُ `dispatch_policy` — صارَ للسياسةِ محرِّرٌ '
                'في اللوحة، فتُراجَعُ الجملةُ في الدليل');
      }
    });
  });
}

/// عباراتُ الأعدادِ الثلاثِ كما يَكتبُها جدولُ CI في الدليل، والعددُ مجموعتُها
/// الأولى. وعبارةُ المُحاكي تَحملُ القوسَين بعدَها (مجموعتُها الثانية).
final _dartFilesPhrase = RegExp(r'\*\*([٠-٩]+) ملفَّ فحص\*\*');
final _unitFilesPhrase = RegExp(r'\*\*([٠-٩]+) ملفَّ فحصِ وحدة\*\*');
final _emuFilesPhrase = RegExp(r'\*\*([٠-٩]+) ملفّاتِ محاكٍ\*\* \(([^)]*)\)');

/// **العددُ كما كتبَه الدليلُ داخلَ عبارتِه — لا أيُّ ورودٍ لأرقامِه.**
///
/// الصياغةُ الأولى كانت `contains(_ar(n))`، والرقمُ العاري يُرضيه أيُّ نصّ:
/// «٣١» في «٣١ أغسطس» و«٢٣١»، و«٦» في «٢٠٦». فأُضيفَ ملفُّ وحدةٍ وملفُّ محاكٍ
/// (٣٠←٣١ و٥←٦) والدليلُ على قديمِه والفحصُ أخضر — حارسُ بياتٍ لم يَرَ البيات.
int _countIn(String guide, RegExp phrase, String what) {
  final all = phrase.allMatches(guide).toList();
  expect(all, hasLength(1),
      reason: 'عبارةُ عددِ «$what» في الدليل: ${all.length} موضعاً لا واحد — '
          'الفحصُ يَقرأُ العددَ منها، فغيابُها أو تكرارُها يُعميه');
  return int.parse(all.single
      .group(1)!
      .split('')
      .map((d) => d.codeUnitAt(0) - 0x0660)
      .join());
}

/// قسمٌ من الدليل: من عنوانِه إلى العنوانِ التالي (`##` أو `###`).
String _section(String guide, String heading) {
  final i = guide.indexOf(heading);
  expect(i, greaterThan(-1), reason: 'القسمُ «$heading» غائبٌ عن الدليل');
  expect(guide.indexOf(heading, i + 1), -1, reason: '«$heading» ليس فريداً');
  final next = RegExp(r'^#{2,3} ', multiLine: true)
      .firstMatch(guide.substring(i + heading.length));
  return next == null
      ? guide.substring(i)
      : guide.substring(i, i + heading.length + next.start);
}

/// العددُ بالكلماتِ العربيّةِ كما يُكتَبُ في النصِّ الجاري (لا بالأرقام).
String _arWord(int n) => const {
      3: 'ثلاثةُ',
      4: 'أربعةُ',
      5: 'خمسةُ',
      6: 'ستّةُ',
    }[n] ??
    (throw StateError('لا كلمةَ لعددِ $n — أضِفها'));

/// الرقمُ بالأرقامِ العربيّةِ-الهنديّةِ كما تُكتَبُ في الوثيقة.
String _ar(int n) => n
    .toString()
    .split('')
    .map((d) => String.fromCharCode(0x0660 + int.parse(d)))
    .join();
