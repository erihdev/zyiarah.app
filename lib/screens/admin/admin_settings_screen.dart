import 'package:flutter/material.dart';
import 'package:zyiarah/services/audit_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:ui';
import 'package:zyiarah/utils/build_gate.dart';
import 'package:zyiarah/utils/net_timeout.dart';
import 'package:zyiarah/utils/catalog_number.dart';
import 'package:zyiarah/utils/transport_settings.dart';

class AdminSettingsScreen extends StatefulWidget {
  const AdminSettingsScreen({super.key});

  @override
  State<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends State<AdminSettingsScreen> with SingleTickerProviderStateMixin {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  
  bool _isLoading = true;
  bool _isSaving = false;
  // فشل تحميل الإعدادات = حقول فارغة، والحفظ حينها يكتب فوق إعدادات الإنتاج الحيّة
  // (اسم المنشأة/الرقم الضريبي/بنود العقد/سياسة الخصوصية) بنصوص فارغة — نعطّل زر
  // الحفظ حتى تنجح إعادة التحميل.
  bool _loadFailed = false;
  late AnimationController _fadeController;

  final TextEditingController _maxOrdersPerDayCtrl = TextEditingController();
  // عددُ العاملات (قرار المالك 2026-10-31): رقمٌ تضبطه الإدارة لا أسماء —
  // الخادمُ يجسّده عاملاتٍ (`syncWorkerPool`) ومنه السعة.
  final TextEditingController _workersCountCtrl = TextEditingController();
  final TextEditingController _merchantNameCtrl = TextEditingController();
  final TextEditingController _vatNumberCtrl = TextEditingController();
  // **السجلُّ التجاريُّ كان مطبوعاً على الفاتورةِ بلا محرّرٍ إطلاقاً** —
  // ثابتٌ في `ZatcaService` تَعرضُه بطاقةُ الفاتورةِ كـ«السجل التجاري (CR)».
  final TextEditingController _crNumberCtrl = TextEditingController();
  final TextEditingController _whatsappSupportCtrl = TextEditingController();
  final TextEditingController _phoneSupportCtrl = TextEditingController();
  final TextEditingController _adminEmailCtrl = TextEditingController();
  // نسبة سعر الذروة يدوياً — 0 = بلا ذروة. تحلّ محلّ الحساب الآلي من حالة السائقين.
  final TextEditingController _surgePercentCtrl = TextEditingController();
  final TextEditingController _contractTermsCtrl = TextEditingController();
  // (دمج من لوحة الويب) سياسة الخصوصية + التحكم بالتحديث الإجباري (يقرؤه app_update_service).
  final TextEditingController _privacyPolicyCtrl = TextEditingController();
  // عدّادا البناء مستقلّان بين المنصّتين — حقلٌ موحّد واحد هو ما أطلق مطالبةَ
  // التحديث الإجباريّ الزائفة على كلّ مختبري أندرويد (2026-08-31).
  final TextEditingController _latestBuildIosCtrl = TextEditingController();
  final TextEditingController _latestBuildAndroidCtrl = TextEditingController();
  final TextEditingController _updateMsgCtrl = TextEditingController();
  // نقلُ العاملاتِ عبر مواصلات — `system_configs/transport` (يقرؤه الخادم).
  final TextEditingController _transportLatCtrl = TextEditingController();
  final TextEditingController _transportLngCtrl = TextEditingController();
  final TextEditingController _transportLabelCtrl = TextEditingController();
  final TextEditingController _transportLeadCtrl = TextEditingController();
  final TextEditingController _transportUrlCtrl = TextEditingController();
  bool _transportEnabled = false;
  String _transportProvider = 'mowasalat';
  String _transportPolicy = 'partner_only';
  final TextEditingController _transportOwnMinutesCtrl = TextEditingController();
  bool _updateEnabled = false;
  bool _updateForce = false;
  bool _maintenanceMode = false;
  // مفتاحُ طريقةِ دفعٍ كاملة: `payment_summary_screen` و`store_payment_screen`
  // يُخفِيانِ خيارَ التقسيطِ على `tamara_enabled` **وافتراضُهما `false`**،
  // وكان الكاتبُ الوحيدُ لوحةَ الويب — فمالكٌ يَعملُ من التطبيقِ لا يَستطيعُ
  // تشغيلَ تمارا إطلاقاً، وقسمُ «إعدادات الدفع» هنا لا يَذكرُ أنّ المفتاحَ موجود.
  bool _tamaraEnabled = false;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
    _fetchPricing();
  }

  Future<void> _fetchPricing() async {
    try {
      if (_loadFailed && mounted) setState(() => _loadFailed = false);
      final doc = await _db.collection('system_configs').doc('main_settings').get().timeout(kNetCallTimeout);
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        if (mounted) {
          setState(() {
            _merchantNameCtrl.text = data['merchant_name'] ?? "مؤسسة معاذ يحي محمد المالكي";
            _vatNumberCtrl.text = data['vat_number'] ?? "310885360200003";
            _crNumberCtrl.text = data['cr_number'] ?? "7030376342";
            _whatsappSupportCtrl.text = data['support_whatsapp'] ?? "966500000000";
            _phoneSupportCtrl.text = data['support_phone'] ?? "920000000";
            _adminEmailCtrl.text = data['admin_email'] ?? "admin@zyiarah.com";
            _surgePercentCtrl.text = (data['surge_percent'] ?? 0).toString();
            _contractTermsCtrl.text = data['contract_terms'] ??
                "1. يتم تفعيل العقد تلقائياً فور سداد القيمة واعتماد الإدارة.\n"
                "2. يحق للعميل طلب الخدمة عبر التطبيق ضمن نطاق الباقة.\n"
                "3. يتعهد الطرف الأول بتقديم الخدمة بجودة مهنية معتمدة وفقاً للمعايير والأنظمة.\n"
                "4. يلتزم الطرف الثاني بتوفير بيئة عمل مناسبة وآمنة لمقدم الخدمة.";
            _privacyPolicyCtrl.text = data['privacy_policy'] ?? '';
            _maintenanceMode = data['maintenance_mode'] == true;
            _tamaraEnabled = data['tamara_enabled'] == true;
            _isLoading = false;
          });
          
          // (باقات السكن) لم يتبقَّ من hourly_settings إلا **السعة اليومية** —
          // allowed_hours/max_workers كانا يُعرضان ويُحفظان بلا أي قارئ (العميل
          // صار يختار باقةً وكوادرها من تسعير المنطقة، لا ساعات ولا عدد عاملات).
          final hourlyDoc = await _db.collection('system_configs').doc('hourly_settings').get().timeout(kNetCallTimeout);
          if (mounted) {
            setState(() {
              _maxOrdersPerDayCtrl.text =
                  (hourlyDoc.data()?['max_orders_per_day'] ?? 10).toString();
              final wc = hourlyDoc.data()?['workers_count'];
              _workersCountCtrl.text = wc is num ? wc.toInt().toString() : '';
            });
          }

          // (دمج من الويب) إعداد التحديث الإجباري — system_configs/app_update
          // (يقرؤه app_update_service.dart لإجبار المستخدمين على التحديث).
          try {
            final updDoc =
                await _db.collection('system_configs').doc('app_update').get().timeout(kNetCallTimeout);
            if (updDoc.exists && updDoc.data() != null && mounted) {
              final u = updDoc.data()!;
              setState(() {
                _updateEnabled = u['enabled'] == true;
                _updateForce = u['force'] == true;
                // فارغٌ عند الغياب لا `0`: الصفرُ قيمةٌ **تُطفئُ** البوّابةَ
                // لتلك المنصّةِ عند الحفظ (يُفضَّلُ على الاحتياطيِّ الموحّد)،
                // فعرضُه يَدعو إلى حفظِه. والفارغُ يُظهرُ النصَّ الإرشاديَّ
                // ويَمنعُ الحفظَ برسالةٍ أدناه.
                _latestBuildIosCtrl.text =
                    (publishedBuild(u['latest_build_ios'] ?? u['latest_build'])
                            ?? '')
                        .toString();
                _latestBuildAndroidCtrl.text = (publishedBuild(
                            u['latest_build_android'] ?? u['latest_build']) ??
                        '')
                    .toString();
                _updateMsgCtrl.text = u['message'] ?? '';
              });
            }
          } catch (_) {}

          // نقلُ العاملاتِ — غيابُ المستندِ يَعني مُطفأً (كما يَقرؤه الخادم).
          try {
            final tDoc = await _db
                .collection('system_configs')
                .doc('transport')
                .get()
                .timeout(kNetCallTimeout);
            if (tDoc.exists && tDoc.data() != null && mounted) {
              final t = tDoc.data()!;
              final loc = t['hq_location'];
              setState(() {
                _transportEnabled = t['enabled'] == true;
                _transportProvider = kTransportProviders.contains(t['provider'])
                    ? t['provider'] as String
                    : 'mowasalat';
                _transportLatCtrl.text =
                    loc is GeoPoint ? loc.latitude.toString() : '';
                _transportLngCtrl.text =
                    loc is GeoPoint ? loc.longitude.toString() : '';
                _transportLabelCtrl.text = (t['hq_label'] ?? '').toString();
                _transportLeadCtrl.text =
                    (t['lead_minutes'] ?? kTransportDefaultLeadMinutes).toString();
                _transportUrlCtrl.text = (t['api_base_url'] ?? '').toString();
                _transportPolicy =
                    kTransportDispatchPolicies.contains(t['dispatch_policy'])
                        ? t['dispatch_policy'] as String
                        : 'partner_only';
                _transportOwnMinutesCtrl.text = (t['own_accept_minutes'] ??
                        kTransportDefaultOwnAcceptMinutes)
                    .toString();
              });
            }
          } catch (_) {}
          _fadeController.forward();
        }
      } else {
        if (mounted) {
          setState(() => _isLoading = false);
          _fadeController.forward();
        }
      }
    } catch (e) {
      // كان الفشل صامتاً: نموذج فارغ + زر حفظ مفعّل = ضغطة واحدة تمسح الإعدادات
      // الحيّة بنصوص فارغة مع رسالة نجاح خضراء. نعلن الفشل ونقفل الحفظ مع زر إعادة.
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
        _fadeController.forward();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('فشل تحميل الإعدادات: $e'),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'إعادة المحاولة',
            textColor: Colors.white,
            onPressed: _fetchPricing,
          ),
        ));
      }
    }
  }

  Future<void> _savePricing() async {
    // ⚠️ **التحقّقُ كلُّه قبلَ أوّلِ كتابة، والكتاباتُ دفعةٌ ذرّيّة
    //    (2026-10-05).** كان الترتيبُ: `main_settings` ← كتابة، ثمّ فحصُ
    //    السعةِ و`return`، ثمّ `hourly_settings` و`public_content/privacy` ←
    //    كتابة، ثمّ فحصُ رقمِ البناءِ و`return`، ثمّ `app_update` ← كتابة.
    //    فخطأٌ في صندوقٍ واحدٍ يَترُكُ ما سبقَه **مكتوباً** والأدمنُ يَقرأُ
    //    رسالةً حمراءَ فيَفهمُ أنّ الحفظَ لم يَجرِ — دعوى تُخالِفُ الحالةَ.
    //
    //    وأثقلُها أنّ `maintenance_mode` في الكتابةِ الأولى: تفعيلُ وضعِ
    //    الصيانةِ مع صندوقِ سعةٍ غيرِ صالحٍ **يُقفِلُ التطبيقَ على كلِّ
    //    عميلةٍ** (`_maintenanceGate` في `main.dart`) ثمّ يُقالُ للأدمنِ «الحدّ
    //    اليومي يجب أن يكون رقماً أكبر من صفر»، فلا يَعلمُ أنّ القفلَ جرى.
    //    وسياسةُ الخصوصيّةِ تُكتَبُ في `main_settings` قبلَ الفحصِ وفي
    //    `public_content/privacy` بعدَه، فتَفترِقُ النسختانِ وتَخدمُ الصفحةُ
    //    العامّةُ القديمةَ — وهي `zyiarah.com/privacy`، رابطُ سياسةِ
    //    الخصوصيّةِ في App Store Connect.
    //
    //    ومحرِّرُ اللوحةِ كان يَفعلُ الصوابَ (`handleSave`: يَتحقّقُ ثمّ
    //    يَكتب) — «قاعدةٌ عامّةٌ مُنفَّذةٌ في سطحٍ واحد» من جهةِ التطبيق.
    //    والدفعةُ الذرّيّةُ تَسدُّ النصفَ الآخر: الأربعةُ كلُّها
    //    `isSuperAdmin()` فلا تَتبدّلُ الصلاحيّاتُ بالجمع، وانقطاعُ الشبكةِ
    //    في المنتصفِ كان يُنتجُ الحالةَ الجزئيّةَ نفسَها بلا صندوقٍ خاطئ.
    //
    // السعة اليومية: كان `int.tryParse(...) ?? 10` بلا حدّ أدنى — فيُكتب 0 أو
    // رقم سالب حرفياً، وحدٌّ صفر **يُغلق الحجز في كل المناطق** بلا رسالة خطأ.
    // نرفض غير الصالح بدل ابتلاعه (لوحة الويب ترفضه أصلاً — هذا تكافؤ معها).
    final workersText = _workersCountCtrl.text.trim();
    final int? workersCount =
        workersText.isEmpty ? null : int.tryParse(workersText);
    if (workersText.isNotEmpty &&
        (workersCount == null || workersCount < 0 || workersCount > 200)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('عدد العاملات رقمٌ صحيح من 0 إلى 200'),
          backgroundColor: Colors.red,
        ));
      }
      return;
    }
    final capacity = int.tryParse(_maxOrdersPerDayCtrl.text.trim());
    if (capacity == null || capacity < 1) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('الحد اليومي للطلبات يجب أن يكون رقماً أكبر من صفر'),
          backgroundColor: Colors.red,
        ));
      }
      return;
    }

    // رقمُ البناءِ المنشورُ: نرفضُ غيرَ الصالحِ بدلَ ابتلاعِه — نفسُ شكلِ
    // حدِّ الطلباتِ أعلاه، ولسببٍ أقوى. `int.tryParse('') ?? 0` كان يَكتبُ
    // **صفراً**، والقارئُ يُفضّلُ حقلَ المنصّةِ على الاحتياطيِّ الموحّد
    // و`currentBuild >= 0` صحيحٌ أبداً — فصندوقٌ فارغٌ واحدٌ يُطفئُ مطالبةَ
    // التحديثِ لتلك المنصّةِ **بصمت**، والمفتاحُ والمفتاحُ الإجباريُّ
    // يَبدوانِ عاملَين. وهي بوّابةُ نشرِ قواعدِ الأمانِ المحجوزة.
    // نسبةُ الذروة: كانت `(double.tryParse(...) ?? 0).clamp(0, 100)` — فقيمةٌ
    // لا تَنحلُّ إلى رقمٍ («١٠» على لوحةٍ عربيّة) تَصيرُ **صفراً** أي «لا
    // ذروة»، و«150» تُقَصُّ إلى 100 بصمت. وهو نفسُ ما رُفِضَ في حدِّ الطلباتِ
    // أعلاه وفي رسومِ الوعورةِ في محرِّرِ المناطق («لا قصّ صامت لخطأ كتابة»).
    final double? surgeVal = optionalNum(_surgePercentCtrl.text, whenEmpty: 0);
    if (surgeVal == null || surgeVal > 100) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('نسبة سعر الذروة يجب أن تكون بين 0 و100% '
              '(اتركيها فارغة = بلا ذروة)'),
          backgroundColor: Colors.red,
        ));
      }
      return;
    }

    final int? iosBuild = publishedBuild(_latestBuildIosCtrl.text);
    final int? androidBuild = publishedBuild(_latestBuildAndroidCtrl.text);
    if (iosBuild == null || androidBuild == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('أدخِلي رقمَ البناءِ المنشورِ للمنصّتَين (رقمٌ أكبرُ '
              'من صفر) — تركُه فارغاً يُطفئُ مطالبةَ التحديث'),
          backgroundColor: Colors.red,
        ));
      }
      return;
    }

    final transportCfg = transportSettingsPayload(
      enabled: _transportEnabled,
      provider: _transportProvider,
      lat: _transportLatCtrl.text,
      lng: _transportLngCtrl.text,
      label: _transportLabelCtrl.text,
      leadMinutes: _transportLeadCtrl.text,
      baseUrl: _transportUrlCtrl.text,
      dispatchPolicy: _transportPolicy,
      ownAcceptMinutes: _transportOwnMinutesCtrl.text,
    );
    if (!transportCfg.ok) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('نقل العاملات: ${transportCfg.error}'),
          backgroundColor: Colors.red,
        ));
      }
      return;
    }

    setState(() => _isSaving = true);
    try {
      final batch = _db.batch();
      batch.set(_db.collection('system_configs').doc('main_settings'), {
        'merchant_name': _merchantNameCtrl.text.trim(),
        'vat_number': _vatNumberCtrl.text.trim(),
        'cr_number': _crNumberCtrl.text.trim(),
        'support_whatsapp': _whatsappSupportCtrl.text.trim(),
        'support_phone': _phoneSupportCtrl.text.trim(),
        'admin_email': _adminEmailCtrl.text.trim(),
        'surge_percent': surgeVal,
        'contract_terms': _contractTermsCtrl.text.trim(),
        'privacy_policy': _privacyPolicyCtrl.text.trim(),
        'maintenance_mode': _maintenanceMode,
        'tamara_enabled': _tamaraEnabled,
      }, SetOptions(merge: true));

      // (باقات السكن) لم يتبقَّ من hourly_settings إلا **السعة اليومية**.
      // ومحرِّرُ اللوحةِ يَحفظُها بزرٍّ مستقلٍّ (`handleSaveCapacity`) فلا
      // تَدخلُ دفعتَه — فرقُ تقسيمٍ في الواجهةِ لا فرقُ قرار.
      batch.set(_db.collection('system_configs').doc('hourly_settings'), {
        'max_orders_per_day': capacity,
        // فارغٌ = لا يُمَسّ (لا نكتب صفراً لم تكتبه الإدارة فتتوقّف السعة).
        if (workersCount != null) 'workers_count': workersCount,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      // (دمج من الويب) نشر سياسة الخصوصية لمستند عام تقرأه zyiarah.com/privacy بلا دخول.
      batch.set(_db.collection('public_content').doc('privacy'), {
        'content': _privacyPolicyCtrl.text.trim(),
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      // (دمج من الويب) إعداد التحديث الإجباري — يقرؤه app_update_service.dart.
      batch.set(_db.collection('system_configs').doc('app_update'), {
        'enabled': _updateEnabled,
        // المفاتيحُ التي يقرؤها app_update_service فعلاً — لكلّ منصّةٍ عدّادُها.
        // لا نكتب latest_build الموحّد: الخدمة لا تقرؤه إلا عند غياب حقل المنصّة،
        // وكتابتُه هي بعينها ما سبّب الإنذارَ الزائف.
        'latest_build_ios': iosBuild,
        'latest_build_android': androidBuild,
        'force': _updateForce,
        'message': _updateMsgCtrl.text.trim(),
      }, SetOptions(merge: true));

      // نقلُ العاملاتِ عبر مواصلات — يقرؤه `functions/transport.js`. المفتاحُ
      // السرّيُّ ليس هنا (المستندُ مقروءٌ لكلِّ مسجَّل) بل في Secret Manager.
      batch.set(_db.collection('system_configs').doc('transport'),
          transportCfg.payload!, SetOptions(merge: true));

      await batch.commit();

      // **بعد** الالتزامِ لا قبلَه: قيدٌ يَقولُ «تمَّ» عن دفعةٍ فشلت كذبٌ.
      // لوحةُ الويبِ أعلنَت AUDIT.UPDATE_SETTINGS لهذه الكتابةِ بعينِها
      // **ولم تُنادِها**، والتطبيقُ لم يُقيّدْها إطلاقاً — فوضعُ الصيانةِ
      // (يُقفِلُ التطبيقَ على كلِّ عميلة) وبوّابةُ الإصدارِ وسياسةُ
      // الخصوصيّةِ المنشورةُ كانت تُحفَظُ بلا أثرٍ باسمِ من حفظَها.
      await ZyiarahAuditService().logAction(
        action: ZyiarahAuditService.actionUpdateSettings,
        details: {
          'maintenance_mode': _maintenanceMode,
          'tamara_enabled': _tamaraEnabled,
          'daily_cap': capacity,
          'latest_build_ios': iosBuild,
          'latest_build_android': androidBuild,
          'force_update': _updateForce,
        },
        targetId: 'main_settings',
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle, color: Colors.white),
              SizedBox(width: 10),
              Text("تم حفظ التسعيرة بنجاح!", style: TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          backgroundColor: Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text("حدث خطأ أثناء الحفظ"),
          backgroundColor: Colors.red.shade600,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _maxOrdersPerDayCtrl.dispose();
    _workersCountCtrl.dispose();
    _merchantNameCtrl.dispose();
    _vatNumberCtrl.dispose();
    _crNumberCtrl.dispose();
    _whatsappSupportCtrl.dispose();
    _phoneSupportCtrl.dispose();
    _adminEmailCtrl.dispose();
    _surgePercentCtrl.dispose();
    _contractTermsCtrl.dispose();
    _privacyPolicyCtrl.dispose();
    _latestBuildIosCtrl.dispose();
    _latestBuildAndroidCtrl.dispose();
    _updateMsgCtrl.dispose();
    _transportLatCtrl.dispose();
    _transportLngCtrl.dispose();
    _transportLabelCtrl.dispose();
    _transportLeadCtrl.dispose();
    _transportOwnMinutesCtrl.dispose();
    _transportUrlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        body: _isLoading 
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF6366F1)))
          : Stack(
              children: [
                // Top decorative background
                Positioned(
                  top: -100,
                  right: -50,
                  child: Container(
                    width: 300,
                    height: 300,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [
                          const Color(0xFF6366F1).withValues(alpha: 0.15),
                          const Color(0xFF8B5CF6).withValues(alpha: 0.0),
                        ],
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                      ),
                    ),
                  ),
                ),
                
                FadeTransition(
                  opacity: _fadeController,
                  child: ListView(
                    padding: const EdgeInsets.only(top: 40, left: 24, right: 24, bottom: 40),
                    children: [
                      // Header
                      Row(
                        children: [
                          // زر رجوع — الشاشة مدفوعة بلا AppBar.
                          IconButton(
                            icon: const Icon(Icons.arrow_back_ios_new, color: Color(0xFF6366F1)),
                            onPressed: () => Navigator.of(context).maybePop(),
                            tooltip: 'رجوع',
                          ),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF6366F1).withValues(alpha: 0.1),
                                  blurRadius: 20,
                                  offset: const Offset(0, 10),
                                )
                              ],
                            ),
                            child: const Icon(Icons.settings_suggest_rounded, color: Color(0xFF6366F1), size: 32),
                          ),
                          const SizedBox(width: 16),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "إعدادات التسعير المرنة",
                                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Color(0xFF1E293B), letterSpacing: -0.5),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  "تحكم بأسعار التنظيف وعربون الحجز الداخلي والخارجي.",
                                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      
                      const SizedBox(height: 32),

                      

                      
                      // Payment Settings Card
                      _buildSectionCard(
                        title: "إعدادات الدفع",
                        icon: Icons.payments_rounded,
                        color: const Color(0xFF8B5CF6),
                        children: [
                          _buildPremiumField("نسبة سعر الذروة (%)", "0", _surgePercentCtrl, Icons.trending_up_rounded),
                          const Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 4),
                            child: Text(
                              "تُضاف على أسعار الطلبات عند الطلب (التنظيف المنزلي والكنب والمكيفات) وتظهر للعميل في الفاتورة.\n"
                              "0 = بلا ذروة (السعر كما هو). مثال: 15 = زيادة 15%. الحد الأقصى 100.",
                              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
                            ),
                          ),
                          const Divider(),
                          _buildPremiumField("اسم المنشأة الضريبي (ZATCA)", "الاسم", _merchantNameCtrl, Icons.business_rounded, keyboardType: TextInputType.text),
                          const SizedBox(height: 16),
                          _buildPremiumField("الرقم الضريبي (VAT)", "رقم", _vatNumberCtrl, Icons.account_balance_wallet_rounded),
                          _buildPremiumField("السجل التجاري (CR)", "رقم", _crNumberCtrl, Icons.badge_rounded),
                          const Divider(),
                          // المفتاحُ كان في لوحةِ الويبِ وحدَها وافتراضُه مُطفأ،
                          // فالتقسيطُ مخفيٌّ عن العميلةِ ما لم يُفتَحْ من المتصفّح.
                          _buildToggle(
                            "تمارا (التقسيط)",
                            "عند التفعيل يظهر خيار «قسّم فاتورتك على 4 دفعات» للعميلة في شاشة الدفع. "
                            "عند الإطفاء لا يُعرض الخيار إطلاقاً.",
                            _tamaraEnabled,
                            (v) => setState(() => _tamaraEnabled = v),
                            const Color(0xFF8B5CF6),
                          ),
                        ],
                      ),

                       const SizedBox(height: 24),

                      // Support Contacts Card
                      _buildSectionCard(
                        title: "إعدادات العناية بالعملاء",
                        icon: Icons.support_agent_rounded,
                        color: const Color(0xFF10B981),
                        children: [
                           _buildPremiumField("رقم الواتساب (للدعم المباشر)", "WhatsApp", _whatsappSupportCtrl, Icons.chat_bubble_outline_rounded),
                           const SizedBox(height: 16),
                           _buildPremiumField("رقم الاتصال الموحد", "Call", _phoneSupportCtrl, Icons.phone_forwarded_rounded),
                           const SizedBox(height: 16),
                           _buildPremiumField("البريد الإلكتروني لاستلام التنبيهات", "Admin Email", _adminEmailCtrl, Icons.alternate_email_rounded, keyboardType: TextInputType.emailAddress),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // Contract Terms Card
                      _buildSectionCard(
                        title: "شروط وأحكام العقد الإلكتروني الموحد",
                        icon: Icons.gavel_rounded,
                        color: Colors.amber.shade800,
                        children: [
                          const Text(
                            "اكتب بنود وشروط وأحكام العقد الإلكتروني التي ستظهر للعميل في شاشة التوقيع الإلكتروني مباشرة وتنعكس لحظياً.",
                            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
                          ),
                          const SizedBox(height: 16),
                          _buildPremiumMultilineField("بنود العقد الإلكتروني", "اكتب البنود والشروط...", _contractTermsCtrl, Icons.edit_note_rounded),
                        ],
                      ),
                      
                      const SizedBox(height: 24),
                      
                      // Packages Pricing Card
                      _buildSectionCard(
                        title: "الطاقة الاستيعابية اليومية",
                        icon: Icons.timelapse_rounded,
                        color: const Color(0xFFEC4899),
                        children: [
                          // هذا هو **الضابط الوحيد** لسعة الحجز اليومي في نظام
                          // باقات السكن: العميل يختار اليوم فقط، واليوم يمتلئ
                          // عند بلوغ هذا السقف (مع شرط توفر سائق لمدة الباقة).
                          _buildPremiumField("سقف الطلبات المجدولة في اليوم الواحد", "طلبات/يوم", _maxOrdersPerDayCtrl, Icons.calendar_month_rounded),
                          const SizedBox(height: 12),
                          _buildPremiumField("عدد العاملات المتوفّرات (منه تُحسب السعة)", "عاملة", _workersCountCtrl, Icons.groups_rounded),
                          const SizedBox(height: 16),
                          // السعة المتزامنة = عدد العاملات المضبوط أعلاه (قرار المالك 2026-10-31)
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFF660033).withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFF660033).withValues(alpha: 0.15)),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.info_outline_rounded, color: Color(0xFF660033), size: 20),
                                SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    "العاملات المتوفّرات في الساعة = عدد العاملات أعلاه، والطلب يحجز منهنّ بعدد كوادره. عدّل الرقم لزيادة السعة أو إنقاصها — النقل عبر مواصلات.",
                                    style: TextStyle(fontSize: 12, color: Color(0xFF475569), height: 1.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // (دمج من لوحة الويب) وضع الصيانة — يُقفل التطبيق للعملاء فقط.
                      _buildSectionCard(
                        title: "وضع الصيانة",
                        icon: Icons.engineering_rounded,
                        color: const Color(0xFFDC2626),
                        children: [
                          _buildToggle(
                            "إغلاق التطبيق للعملاء (صيانة)",
                            "عند التفعيل يرى العملاء شاشة صيانة ولا يستطيعون الطلب. الإدارة والكوادر لا يتأثّرون.",
                            _maintenanceMode,
                            (v) => setState(() => _maintenanceMode = v),
                            const Color(0xFFDC2626),
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // (دمج من لوحة الويب) التحكم بالتحديث الإجباري — يقرؤه التطبيق فعلاً.
                      _buildSectionCard(
                        title: "التحديث الإجباري للتطبيق",
                        icon: Icons.system_update_rounded,
                        color: const Color(0xFF660033),
                        children: [
                          _buildPremiumField("أحدث بناء منشور — iOS", "مثال 261", _latestBuildIosCtrl, Icons.phone_iphone_rounded),
                          _buildPremiumField("أحدث بناء منشور — أندرويد", "مثال 208", _latestBuildAndroidCtrl, Icons.android_rounded),
                          const Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 4),
                            child: Text(
                              "يظهر إشعار التحديث لكل مستخدم رقم بنائه أقدم من هذا الرقم فقط.",
                              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
                            ),
                          ),
                          const Divider(),
                          _buildToggle("تفعيل إشعار التحديث", "", _updateEnabled, (v) => setState(() => _updateEnabled = v), const Color(0xFF10B981)),
                          _buildToggle("إجباري (لا يمكن تجاهله)", "يمنع المستخدم من استخدام التطبيق حتى يُحدّث.", _updateForce, (v) => setState(() => _updateForce = v), const Color(0xFF660033)),
                          const SizedBox(height: 12),
                          _buildPremiumField("رسالة التحديث (اختياري)", "نص", _updateMsgCtrl, Icons.message_rounded, keyboardType: TextInputType.text),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // نقلُ العاملاتِ عبر مواصلات — يقرؤه الخادمُ لطلبِ رحلةِ
                      // الذهابِ لحظةَ الإسنادِ والعودةِ لحظةَ الإنجاز.
                      _buildSectionCard(
                        title: "نقل العاملات",
                        icon: Icons.airport_shuttle_rounded,
                        color: const Color(0xFF1D4ED8),
                        children: [
                          const Text(
                            "عند التفعيل تُطلب رحلة ذهاب للعاملة من المقرّ إلى بيت العميلة لحظة إسناد الطلب، "
                            "ورحلة عودة لحظة الإنجاز — من سائقي المؤسسة أو من مواصلات بحسب اختيارك أدناه — "
                            "وتُنبَّه الإدارة إن لم تُقبل الرحلة قبل الموعد بساعة.",
                            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
                          ),
                          const SizedBox(height: 12),
                          _buildToggle(
                            "تفعيل نقل العاملات",
                            "مطفأ = لا تُطلب أي رحلة (الوضع اليدوي الحالي).",
                            _transportEnabled,
                            (v) => setState(() => _transportEnabled = v),
                            const Color(0xFF1D4ED8),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _transportPolicy,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: "من ينقل العاملات؟",
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: [
                              for (final p in kTransportDispatchPolicies)
                                DropdownMenuItem(value: p, child: Text(transportPolicyLabel(p))),
                            ],
                            onChanged: (v) => setState(() => _transportPolicy = v ?? 'partner_only'),
                          ),
                          const Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 4),
                            child: Text(
                              "سائقو المؤسسة يرون الرحلة في تطبيقهم ويقبلها أولهم. مع «أولاً ثم مواصلات» تُحوَّل الرحلة لمواصلات آلياً إن لم يقبلها أحد خلال المهلة أدناه.",
                              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
                            ),
                          ),
                          if (_transportPolicy != 'partner_only')
                            _buildPremiumField("مهلة قبول سائق المؤسسة (دقائق)", "10", _transportOwnMinutesCtrl, Icons.hourglass_bottom_rounded),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _transportProvider,
                            decoration: const InputDecoration(
                              labelText: "الشركة الشريكة",
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                            items: const [
                              DropdownMenuItem(value: 'mowasalat', child: Text("مواصلات (حقيقي)")),
                              DropdownMenuItem(value: 'simulator', child: Text("محاكي (للتجربة — بلا سيارة حقيقية)")),
                            ],
                            onChanged: (v) => setState(() => _transportProvider = v ?? 'mowasalat'),
                          ),
                          const SizedBox(height: 12),
                          _buildPremiumField("خط عرض المقرّ", "مثال 17.1502", _transportLatCtrl, Icons.place_rounded, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
                          _buildPremiumField("خط طول المقرّ", "مثال 42.6210", _transportLngCtrl, Icons.place_outlined, keyboardType: const TextInputType.numberWithOptions(decimal: true)),
                          const Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 4),
                            child: Text(
                              "من خرائط قوقل: اضغطي مطوّلاً على موقع المقرّ وانسخي الرقمين. نقطة انطلاق الذهاب ونهاية العودة.",
                              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
                            ),
                          ),
                          _buildPremiumField("اسم المقرّ (يظهر للسائق)", "مقر المؤسسة", _transportLabelCtrl, Icons.home_work_rounded, keyboardType: TextInputType.text),
                          _buildPremiumField("مهلة الانطلاق قبل الموعد (دقائق)", "45", _transportLeadCtrl, Icons.timer_rounded),
                          _buildPremiumField("عنوان واجهة مواصلات", "https://...", _transportUrlCtrl, Icons.link_rounded, keyboardType: TextInputType.url),
                          const Padding(
                            padding: EdgeInsets.only(top: 6, bottom: 4),
                            child: Text(
                              "مفتاح مواصلات السرّي لا يُكتب هنا — يُضبط في Secret Manager باسم MOWASALAT_API_KEY.",
                              style: TextStyle(fontSize: 11, color: Colors.grey, height: 1.5),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),

                      // (دمج من لوحة الويب) سياسة الخصوصية — تُنشَر لصفحة zyiarah.com/privacy.
                      _buildSectionCard(
                        title: "سياسة الخصوصية",
                        icon: Icons.privacy_tip_rounded,
                        color: const Color(0xFF0EA5E9),
                        children: [
                          const Text(
                            "تُنشَر للعملاء وعلى صفحة zyiarah.com/privacy العامة فور الحفظ. اترك سطراً فارغاً بين الفقرات.",
                            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
                          ),
                          const SizedBox(height: 16),
                          _buildPremiumMultilineField("نص سياسة الخصوصية", "اكتب سياسة الخصوصية هنا...", _privacyPolicyCtrl, Icons.shield_outlined),
                        ],
                      ),

                      const SizedBox(height: 36),

                      // شريط دائم عند فشل التحميل — الـSnackBar يختفي ويبقى زر الحفظ
                      // معطّلاً بلا تفسير، فنعرض السبب وزر إعادة المحاولة هنا.
                      if (_loadFailed) ...[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.error_outline_rounded, color: Colors.red.shade700, size: 22),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  "تعذّر تحميل الإعدادات الحالية — الحفظ معطّل حتى لا تُستبدل البيانات الحيّة بحقول فارغة.",
                                  style: TextStyle(fontSize: 12, color: Colors.red.shade700, height: 1.5),
                                ),
                              ),
                              TextButton(
                                onPressed: _fetchPricing,
                                child: const Text("إعادة المحاولة", style: TextStyle(fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // Save Button
                      Container(
                        height: 60,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF6366F1).withValues(alpha: 0.3),
                              blurRadius: 20,
                              offset: const Offset(0, 10),
                            )
                          ],
                        ),
                        child: ElevatedButton(
                          // _loadFailed: لا حفظ فوق نموذج فارغ بعد فشل التحميل (مسح بيانات).
                          onPressed: (_isSaving || _loadFailed) ? null : _savePricing,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF660033),
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                          ),
                          child: _isSaving
                              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3))
                              : const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.save_rounded, size: 24),
                                    SizedBox(width: 8),
                                    Text("حفظ التحديثات", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                        ),
                      ),
                      
                      // (أُزيلت "أدوات اختبار النظام / محاكاة الانهيار" — لا يجوز وجود
                      // زر يُسقط التطبيق عمداً في بناء إنتاجي.)
                      const SizedBox(height: 32),

                      // About Zyiarah Card
                      _buildAboutCard(),

                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ],
            ),
      ),
    );
  }

  Widget _buildAboutCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A), // Deep Slate
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.2),
            blurRadius: 15,
            offset: const Offset(0, 8),
          )
        ],
      ),
      child: const Column(
        children: [
          Icon(Icons.verified_user_rounded, color: Color(0xFF38BDF8), size: 40),
          SizedBox(height: 16),
          Text(
            "زيارة - Zyiarah",
            style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: 8),
          Text(
            "إصدار النظام: 1.2.0+21 (Production-Ready)",
            style: TextStyle(color: Colors.white60, fontSize: 13),
          ),
          Divider(color: Colors.white10, height: 32),
          Text(
            "مؤسسة معاذ يحي محمد المالكي\nسجل تجاري رقم: 7030376342",
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.5),
          ),
          SizedBox(height: 16),
          Text(
            "تطوير وتشغيل: Erih Dev (إرث)",
            style: TextStyle(color: Color(0xFF38BDF8), fontSize: 11, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required Color color,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF94A3B8).withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 10),
          )
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.04),
                  border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.1))),
                ),
                child: Row(
                  children: [
                    Icon(icon, color: color, size: 22),
                    const SizedBox(width: 10),
                    Text(
                      title,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF1E293B)),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: children,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildToggle(String label, String subtitle, bool value,
      ValueChanged<bool> onChanged, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E293B))),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(subtitle,
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF94A3B8), height: 1.4)),
                ],
              ],
            ),
          ),
          Switch(value: value, activeThumbColor: color, onChanged: onChanged),
        ],
      ),
    );
  }

  Widget _buildPremiumField(String label, String suffix, TextEditingController controller, IconData icon, {TextInputType? keyboardType}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 4, bottom: 8),
          child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF475569))),
        ),
        TextFormField(
          controller: controller,
          // النوع الافتراضي رقمي لكن الحقول النصّية (اسم المنشأة/الويبهوك/البريد) تمرّر
          // نوعها الخاص — كان الرقمي مفروضاً عليها فيتعذّر إدخال الحروف و@ و/ إطلاقاً.
          keyboardType: keyboardType ?? const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFF1E293B)),
          decoration: InputDecoration(
            prefixIcon: Icon(icon, color: const Color(0xFF94A3B8), size: 20),
            suffixText: suffix,
            suffixStyle: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF6366F1)),
            filled: true,
            fillColor: const Color(0xFFF1F5F9).withValues(alpha: 0.7),
            contentPadding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Colors.transparent),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0xFF6366F1), width: 2),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: Colors.red.shade300, width: 2),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPremiumMultilineField(String label, String hint, TextEditingController controller, IconData icon) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 4, bottom: 8),
          child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF475569))),
        ),
        TextFormField(
          controller: controller,
          maxLines: 12,
          minLines: 5,
          keyboardType: TextInputType.multiline,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
          decoration: InputDecoration(
            prefixIcon: Padding(
              padding: const EdgeInsets.only(bottom: 80.0), // align icon to the top
              child: Icon(icon, color: const Color(0xFF94A3B8), size: 20),
            ),
            hintText: hint,
            filled: true,
            fillColor: const Color(0xFFF1F5F9).withValues(alpha: 0.7),
            contentPadding: const EdgeInsets.all(16),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Colors.transparent),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: Color(0xFF6366F1), width: 2),
            ),
          ),
        ),
      ],
    );
  }
}
