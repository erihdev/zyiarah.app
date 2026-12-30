/// إعداداتُ نقلِ العاملاتِ (مواصلات) — `system_configs/transport`.
///
/// الخادمُ يَقرأُ هذا المستندَ (`transport.normalizeConfig` في
/// `functions/transport.js`): `enabled`, `provider` (`mowasalat` |
/// `simulator`), `hq_location` (GeoPoint المقرّ)، `hq_label`,
/// `lead_minutes` (قبلَ الموعدِ بكم دقيقةً تَنطلقُ السيارة)،
/// `api_base_url`, `dispatch_policy` (مَن يَنقل: مواصلات، سائقو المؤسّسةِ
/// أوّلاً ثمّ مواصلات، أو سائقو المؤسّسةِ وحدَهم)، `own_accept_minutes` (كم
/// دقيقةً تُنتظَرُ موافقةُ سائقٍ من المؤسّسةِ قبلَ التحويلِ). المفتاحُ السرّيُّ وتوقيعُ الويب هوك **ليسا هنا** — في
/// Secret Manager — لأنّ المستندَ مقروءٌ لكلِّ مسجَّل.
///
/// هذه الوحدةُ هي **البوّابةُ الوحيدةُ** التي تَبني المستندَ من نصوصِ
/// المحرِّر: الفراغُ قرارٌ (مهلةٌ افتراضيّة، عنوانٌ يُترَكُ للمحاكي) وخطأُ
/// الكتابةِ ليس قراراً (إحداثيٌّ لا يَنحلُّ إلى رقمٍ يُرفَضُ باسمِه لا يُبتلَع)
/// — قاعدةُ `catalog_number.dart` على محرِّراتِ الإدارة.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:zyiarah/utils/catalog_number.dart';

/// مهلةُ الانطلاقِ الافتراضيّةُ — مرآةُ `DEFAULT_LEAD_MINUTES` في الخادم.
const int kTransportDefaultLeadMinutes = 45;

/// مزوّدا النقلِ اللذانِ يَعرفُهما الخادم.
const List<String> kTransportProviders = ['mowasalat', 'simulator'];

/// سياساتُ الإسنادِ — مرآةُ `DISPATCH_POLICIES` في الخادم.
const List<String> kTransportDispatchPolicies = [
  'partner_only',
  'own_first',
  'own_only',
];

/// مهلةُ قبولِ سائقِ المؤسّسةِ الافتراضيّةُ — مرآةُ `DEFAULT_OWN_ACCEPT_MINUTES`.
const int kTransportDefaultOwnAcceptMinutes = 10;

/// تسميةُ السياسةِ كما تَراها الإدارة.
String transportPolicyLabel(String policy) => switch (policy) {
      'own_first' => 'سائقو المؤسسة أولاً ثم مواصلات',
      'own_only' => 'سائقو المؤسسة فقط',
      _ => 'مواصلات فقط',
    };

/// ناتجُ البناء: مستندٌ صالحٌ، أو خطأٌ باسمِ الحقل.
class TransportSettingsResult {
  const TransportSettingsResult._({this.payload, this.error});
  final Map<String, dynamic>? payload;
  final String? error;
  bool get ok => payload != null;
}

/// يَبني مستندَ الإعداداتِ من حقولِ المحرِّر.
///
/// - `lat`/`lng`: يُقبَلانِ عربيَّ الأرقام، وفارغانِ معاً يَعنيانِ «لا مقرَّ
///   بعد» (مقبولٌ ما دام النقلُ مُطفأً؛ وعندَ التفعيلِ مرفوض، لأنّ الخادمَ
///   سيَكتبُ `failed` على كلِّ طلبٍ بسببِ «لا موقعَ مقرٍّ»).
/// - `leadMinutes`: فارغٌ ⇒ الافتراضيّ؛ غيرُ رقمٍ أو صفرٌ ⇒ مرفوض.
/// - `baseUrl`: مع مواصلات وعندَ التفعيلِ **كلُّ عنوانٍ مكتوبٍ يَبدأُ
///   بـ`https://` تحتَ كلِّ سياسة** — فالعنوانُ يُخزَّنُ كما كُتِبَ ويَقرؤه
///   الخادمُ عندَ أوّلِ تحويلٍ إلى مواصلات، ولو كانت السياسةُ «سائقو
///   المؤسّسةِ فقط» (زرُّ «حوّلها إلى مواصلات» في تفاصيلِ الطلبِ قائمٌ تحتَها
///   أيضاً). والفراغُ قرارٌ حيثُ الشريكُ اختياريّ («سائقو المؤسّسةِ أوّلاً»
///   و«سائقو المؤسّسةِ فقط»: لا تحويلَ إلى مواصلات حتى يُكتَب)، وخطأٌ متى
///   كانت مواصلات هي الناقلَ الوحيد.
/// - `ownAcceptMinutes`: يُفحَصُ **حيثُ يُستعمَلُ وحدَه** — أي تحتَ كلِّ سياسةٍ
///   غيرِ «مواصلات فقط»: فارغٌ ⇒ الافتراضيّ، وغيرُ رقمٍ أو خارجَ 1..1440 ⇒
///   مرفوضٌ باسمِه. أمّا تحتَ «مواصلات فقط» فالحقلُ **مخفيٌّ في المحرِّر**
///   ولا يَقرؤه شيء، فقيمةٌ قديمةٌ لا تَصلُحُ فيه كانت تَحجبُ حفظَ الإعداداتِ
///   كلِّها برسالةٍ عن حقلٍ لا يُرى؛ فتَعودُ إلى الافتراضيِّ هناك، والصالحةُ
///   تُحفَظُ كما هي كي لا تَضيعَ عندَ العودةِ إلى سياسةٍ تَستعملُها.
TransportSettingsResult transportSettingsPayload({
  required bool enabled,
  required String provider,
  required String lat,
  required String lng,
  required String label,
  required String leadMinutes,
  required String baseUrl,
  String dispatchPolicy = 'partner_only',
  String ownAcceptMinutes = '',
}) {
  if (!kTransportProviders.contains(provider)) {
    return const TransportSettingsResult._(error: 'مزوّد النقل غير معروف');
  }
  if (!kTransportDispatchPolicies.contains(dispatchPolicy)) {
    return const TransportSettingsResult._(error: 'سياسة الإسناد غير معروفة');
  }
  final ownTyped = optionalInt(ownAcceptMinutes,
      whenEmpty: kTransportDefaultOwnAcceptMinutes);
  final ownTypedValid =
      ownTyped != null && ownTyped >= 1 && ownTyped <= 1440;
  final int ownMinutes;
  if (ownTypedValid) {
    ownMinutes = ownTyped;
  } else if (dispatchPolicy == 'partner_only') {
    // الحقلُ مخفيٌّ تحتَ هذه السياسةِ ولا يَقرؤه شيء: لا يُحاسَبُ المحرِّرُ
    // على ما لا يَراه.
    ownMinutes = kTransportDefaultOwnAcceptMinutes;
  } else {
    return const TransportSettingsResult._(
        error: 'مهلة قبول سائق المؤسسة يجب أن تكون بين دقيقة و1440 دقيقة');
  }
  final latT = normalizeDigits(lat);
  final lngT = normalizeDigits(lng);
  GeoPoint? hq;
  if (latT.isNotEmpty || lngT.isNotEmpty) {
    final la = double.tryParse(latT);
    final ln = double.tryParse(lngT);
    if (la == null || !la.isFinite || la < -90 || la > 90) {
      return const TransportSettingsResult._(error: 'خط عرض المقرّ غير صالح');
    }
    if (ln == null || !ln.isFinite || ln < -180 || ln > 180) {
      return const TransportSettingsResult._(error: 'خط طول المقرّ غير صالح');
    }
    hq = GeoPoint(la, ln);
  }
  if (enabled && hq == null) {
    return const TransportSettingsResult._(
        error: 'موقع المقرّ مطلوب قبل تفعيل النقل');
  }
  final lead =
      optionalInt(leadMinutes, whenEmpty: kTransportDefaultLeadMinutes);
  if (lead == null || lead <= 0) {
    return const TransportSettingsResult._(
        error: 'مهلة الانطلاق يجب أن تكون عدد دقائق أكبر من صفر');
  }
  final url = baseUrl.trim();
  if (enabled && provider == 'mowasalat') {
    final partnerIsOptional = dispatchPolicy != 'partner_only';
    if (url.isEmpty) {
      if (!partnerIsOptional) {
        return const TransportSettingsResult._(
            error: 'عنوان واجهة مواصلات مطلوب ويبدأ بـ https://');
      }
    } else if (!url.startsWith('https://')) {
      return TransportSettingsResult._(
          error: partnerIsOptional
              ? 'عنوان واجهة مواصلات يبدأ بـ https:// أو يُترك فارغاً'
              : 'عنوان واجهة مواصلات مطلوب ويبدأ بـ https://');
    }
  }
  return TransportSettingsResult._(payload: {
    'enabled': enabled,
    'provider': provider,
    'hq_location': hq,
    'hq_label': label.trim().isEmpty ? 'مقر المؤسسة' : label.trim(),
    'lead_minutes': lead,
    'api_base_url': url,
    'dispatch_policy': dispatchPolicy,
    'own_accept_minutes': ownMinutes,
  });
}
