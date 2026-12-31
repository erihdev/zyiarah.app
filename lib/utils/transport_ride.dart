/// رحلاتُ نقلِ العاملاتِ عبر «مواصلات» — قراءةُ ما يَكتبُه الخادمُ على الطلب.
///
/// الخادمُ (`functions/transport.js`) يَكتبُ على مستندِ الطلبِ خريطةً
/// `transport` فيها ساقانِ: `outbound` (من المقرِّ إلى العميلة) و`return`
/// (العودة). كلُّ ساقٍ: `state`, `gen`, `provider`, `provider_ride_id`,
/// `pickup_at`, `driver{name,phone,plate}`, `eta_minutes`, `error`.
///
/// هذه الوحدةُ **قراءةٌ صِرفة** لتلك الخريطةِ بمفرداتٍ عربيّةٍ وألوانٍ، تَشترك
/// فيها شاشةُ الإدارةِ وشاشةُ العاملة، وتُختبَرُ بلا Firebase. لا كتابةَ هنا:
/// قواعدُ Firestore تَحصرُ ما تَكتبُه العاملةُ على طلبِها في حقولِ التنفيذ
/// (`hasOnly`)، فحقولُ الرحلةِ خادميّةٌ وحدَها.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:zyiarah/utils/catalog_number.dart' show normalizeDigits;
import 'package:zyiarah/utils/phone_format.dart';

/// الحالاتُ الحيّةُ — مرآةُ `LIVE_STATES` في `functions/transport.js`.
const Set<String> kTransportLiveStates = {
  'requesting',
  'requested',
  'accepted',
  'driving',
  'arrived',
};

/// الحالاتُ النهائيّةُ — مرآةُ `FINAL_STATES` هناك.
const Set<String> kTransportFinalStates = {'completed', 'cancelled', 'failed'};

/// ساقٌ واحدةٌ من رحلةِ النقلِ كما يَعرضُها التطبيق.
class TransportLegView {
  const TransportLegView({
    required this.leg,
    required this.state,
    this.driverName,
    this.driverPhone,
    this.driverPlate,
    this.pickupAt,
    this.etaMinutes,
    this.error,
    this.provider,
  });

  /// `outbound` أو `return`.
  final String leg;
  final String state;
  final String? driverName;
  final String? driverPhone;
  final String? driverPlate;
  final DateTime? pickupAt;
  final int? etaMinutes;
  final String? error;

  /// مَن يَنقلُ هذه الساق: `fleet` (سائقو المؤسّسة)، `mowasalat`، `simulator`.
  final String? provider;

  /// يَقرأُ ساقاً من خريطةِ الطلب؛ `null` إن لم تُطلَب بعد.
  static TransportLegView? fromOrder(Map<String, dynamic> order, String leg) {
    final t = order['transport'];
    if (t is! Map) return null;
    final raw = t[leg];
    if (raw is! Map) return null;
    final state = raw['state'];
    if (state is! String || state.isEmpty) return null;
    final d = raw['driver'];
    final pickup = raw['pickup_at'];
    final eta = raw['eta_minutes'];
    return TransportLegView(
      leg: leg,
      state: state,
      driverName: d is Map ? _nonEmpty(d['name']) : null,
      driverPhone: d is Map ? _nonEmpty(d['phone']) : null,
      driverPlate: d is Map ? _nonEmpty(d['plate']) : null,
      pickupAt: pickup is Timestamp ? pickup.toDate() : null,
      etaMinutes: eta is num ? eta.toInt() : null,
      error: _nonEmpty(raw['error']),
      provider: _nonEmpty(raw['provider']),
    );
  }

  static String? _nonEmpty(Object? v) {
    if (v is! String) return null;
    final s = v.trim();
    return s.isEmpty ? null : s;
  }

  bool get isLive => kTransportLiveStates.contains(state);
  bool get isFinal => kTransportFinalStates.contains(state);

  /// هل يُعرَضُ زرُّ «إعادة الطلب» للإدارة؟ فشلٌ أو إلغاءٌ فقط — لا على
  /// رحلةٍ حيّةٍ (فالإعادةُ تُلغيها) ولا على مكتملة.
  bool get canRetry => state == 'failed' || state == 'cancelled';

  String get legLabel => leg == 'outbound' ? 'الذهاب' : 'العودة';

  /// اسمُ الناقلِ بالعربيّة، أو `null` إن لم يُكتَب بعد.
  String? get providerLabel =>
      provider == null ? null : transportProviderLabel(provider!);

  bool get isOwnFleet => provider == 'fleet';

  /// هل يَجوزُ تحويلُ الساقِ إلى ناقلٍ آخر؟ قبلَ أن تَتحرّكَ السيارةُ وحدَه —
  /// مرآةُ `UNDERWAY_STATES` في الخادم (الذي يَرفضُ ما عداه).
  bool get canTransfer => !const {'driving', 'arrived', 'completed'}.contains(state);

  /// النصُّ العربيُّ للحالة — لا حرفَ لاتينيّاً خامّاً في واجهةٍ عربيّة.
  String get stateLabel => transportStateLabel(state);

  Color get stateColor => transportStateColor(state);

  /// سطرُ السائقِ كما يُعرَض: «سالم — أ ب ج 123»، أو null إن لم يُعيَّن بعد.
  String? get driverLine {
    if (driverName == null && driverPlate == null) return null;
    return [driverName, driverPlate].whereType<String>().join(' — ');
  }
}

/// تسميةُ الناقل.
String transportProviderLabel(String provider) => switch (provider) {
      'fleet' => 'سائقو المؤسسة',
      'mowasalat' => 'مواصلات',
      'simulator' => 'محاكي',
      _ => 'غير معروف',
    };

/// تسميةُ الحالة.
String transportStateLabel(String state) {
  return switch (state) {
    'requesting' => 'جارٍ الطلب',
    'requested' => 'بانتظار سائق',
    'accepted' => 'سائق مؤكّد',
    'driving' => 'السائق في الطريق',
    'arrived' => 'السائق وصل',
    'completed' => 'اكتملت',
    'cancelled' => 'أُلغيت',
    'failed' => 'تعذّر الطلب',
    _ => 'غير معروفة',
  };
}

/// لونُ الحالة.
Color transportStateColor(String state) {
  return switch (state) {
    'requesting' || 'requested' => const Color(0xFFD97706),
    'accepted' || 'driving' || 'arrived' => const Color(0xFF2563EB),
    'completed' => const Color(0xFF16A34A),
    'cancelled' => const Color(0xFF6B7280),
    'failed' => const Color(0xFFDC2626),
    _ => const Color(0xFF6B7280),
  };
}

/// رحلةُ النقلِ الجاريةُ الآن على الطلب: الذهابُ حتى يَكتملَ الطلبُ ثمّ
/// العودة — ولا تُعَدُّ إلّا **حيّةً**، فساقٌ فشلت أو أُلغيت أو اكتملت ليست
/// «رحلةً جارية».
TransportLegView? liveRideLeg(Map<String, dynamic> order) {
  final leg = order['status'] == 'completed' ? 'return' : 'outbound';
  final v = TransportLegView.fromOrder(order, leg);
  return v != null && v.isLive ? v : null;
}

/// **مَن يَبلُغُه زرّا الاتصالِ والواتساب في شاشةِ تتبّعِ العميلة.**
class TrackingContact {
  const TrackingContact({
    required this.phone,
    required this.isRideDriver,
    this.name,
  });

  /// رقمٌ يُطلَبُ فعلاً — لا نائبَ ولا أصفار.
  final String phone;

  /// الرقمُ رقمُ سائقِ الرحلةِ الجاريةِ، لا رقمُ الفريق.
  final bool isRideDriver;

  /// اسمُ صاحبِ الرقمِ إن عُرف.
  final String? name;

  /// صاحبُ الرقمِ كما يُسمّى للعميلة — في رسالةِ تعذّرِ الفتحِ وفي سطرِ
  /// البطاقة.
  String get who => isRideDriver ? 'سائق الرحلة' : 'الفريق';
}

/// **بطاقةُ الفريقِ في شاشةِ التتبّع: الاسمُ المعروضُ، ومَن يَبلُغُه الزرّان.**
///
/// الخادمُ يَكتبُ عندَ الإسنادِ `driver_phone: d.phone || "000000000"`
/// و`assigned_driver: d.name || "سائق"`، والعاملاتُ في الإنتاجِ **عددٌ بلا
/// جوّالات** (`drivers/pool_worker_N`) — فالحقلُ غيرُ فارغٍ دائماً وهو نائب.
/// والقراءةُ السابقةُ («رقمُ الفريقِ إن لم يَكُن فارغاً، وإلّا سائقُ الرحلة»)
/// لم تَبلُغ فرعَها الثانيَ قطّ: الزرّانِ يَطلُبانِ `tel:000000000` ورقمُ
/// السائقِ الحقيقيُّ على المستندِ نفسِه.
///
/// فالقاعدة:
///
/// * رقمُ الفريقِ يُعَدُّ **غائباً** ما لم يَنحلَّ إلى جوّالٍ سعوديّ
///   (`saudiMobile`) — والنائبُ `000000000` لا يَنحلّ؛
/// * ثمّ رقمُ سائقِ الرحلةِ الجارية (`liveRideLeg`)؛
/// * وإن لم يَكُن هذا ولا ذاك فـ`contact == null`، فيَظهرُ «رقم الفريق غير
///   متوفر» بدلَ طلبِ أصفار.
///
/// **والاسمُ لا يُكذِّبُ الرقم:** بطاقةُ «الفريق المعيَّن: عاملة 1» فوقَ زرٍّ
/// يَرِنُّ عندَ السائقِ تَقولُ للعميلةِ إنّها تُكلِّمُ العاملة. فمتى اختلفَ صاحبُ
/// الاسمِ المعروضِ عن صاحبِ الرقمِ قالَ `contactNote` مَن يَبلُغُه الزرّان.
class TrackingTeamView {
  const TrackingTeamView({
    this.name,
    required this.nameIsRideDriver,
    this.contact,
  });

  /// الاسمُ المعروض: اسمُ الفريقِ إن وُجد، وإلّا اسمُ سائقِ الرحلةِ الجارية،
  /// وإلّا `null` («لم يُعيَّن فريق بعد»).
  final String? name;

  /// الاسمُ المعروضُ اسمُ سائقِ الرحلةِ لا اسمُ الفريق.
  final bool nameIsRideDriver;

  /// مَن يَبلُغُه الزرّان، أو `null` إن لم يَكُن رقمٌ يُطلَب.
  final TrackingContact? contact;

  /// عنوانُ البطاقةِ فوقَ الاسم — لا يُسمّى سائقُ الرحلةِ «الفريق المعيَّن».
  String get title => nameIsRideDriver ? 'سائق الرحلة' : 'الفريق المعيَّن';

  /// سطرٌ يُعرَضُ **حين يَختلفُ** صاحبُ الاسمِ المعروضِ عن صاحبِ الرقم،
  /// و`null` حين يَتّفقان (فلا حاجةَ إلى قولِ ما هو ظاهر).
  String? get contactNote {
    final c = contact;
    if (c == null || c.isRideDriver == nameIsRideDriver) return null;
    final to = 'الاتصال والواتساب يصلان إلى ${c.who}';
    return c.name == null ? to : '$to: ${c.name}';
  }

  static TrackingTeamView fromOrder(Map<String, dynamic> order) {
    final ride = liveRideLeg(order);
    final team = _teamName(order);
    final teamPhone = saudiMobile(order['driver_phone']?.toString());
    final ridePhone = _rideDriverDialable(ride?.driverPhone);

    final TrackingContact? contact;
    if (teamPhone != null) {
      contact =
          TrackingContact(phone: teamPhone, isRideDriver: false, name: team);
    } else if (ridePhone != null) {
      contact = TrackingContact(
          phone: ridePhone, isRideDriver: true, name: ride?.driverName);
    } else {
      contact = null;
    }
    return TrackingTeamView(
      name: team ?? ride?.driverName,
      nameIsRideDriver: team == null && ride?.driverName != null,
      contact: contact,
    );
  }

  /// اسمُ الفريقِ المعيَّن، أو `null`. شاشةُ تفاصيلِ الطلبِ الإداريّةُ تَكتبُ
  /// `'None'` حرفيّاً حين يُزالُ السائق — فكانت العميلةُ تَقرأُ «None» اسماً
  /// لفريقِها.
  static String? _teamName(Map<String, dynamic> order) {
    final n = (order['assigned_driver'] ?? '').toString().trim();
    return n.isEmpty || n == 'None' ? null : n;
  }

  /// رقمُ سائقِ الرحلةِ قابلاً للطلب، أو `null`.
  ///
  /// **والقاعدةُ هنا أرخى من قاعدةِ رقمِ الفريقِ بقصد.** رقمُ الفريقِ من
  /// مستنداتِنا وله نائبٌ خادميٌّ معروف، فيُشترَطُ فيه الجوّالُ السعوديّ.
  /// أمّا رقمُ السائقِ فيَكتبُه الأدمنُ حرّاً لسائقِ المؤسّسة، ويُرسِلُه الشريكُ
  /// بصيغتِه لسائقِه — وقد يَكونُ رقماً موحَّداً أو تحويلةً لا جوّالاً. فما
  /// انحلَّ إلى جوّالٍ سعوديٍّ يُطلَبُ بصيغتِه القانونيّة، وما لم يَنحلَّ يُطلَبُ
  /// كما كُتب **ما دام فيه رقمٌ غيرُ الصفر**: الأصفارُ والنصُّ الخالي من
  /// الأرقامِ ليسا رقماً يُطلَب. و«كما كُتب» بأرقامٍ لاتينيّة: العربيّةُ-الهنديّةُ
  /// تُطبَّعُ أوّلاً، فـ`whatsappNumber` تُصفّي ما ليس `0-9`.
  static String? _rideDriverDialable(String? raw) {
    if (raw == null) return null;
    final canonical = saudiMobile(raw);
    if (canonical != null) return canonical;
    final typed = normalizeDigits(raw);
    return RegExp(r'[1-9]').hasMatch(typed) ? typed : null;
  }
}

/// كم دقيقةً يُعَدُّ بعدَها آخرُ موقعٍ قديماً.
const int kTrackingStaleMinutes = 5;

/// **هل تُعرَضُ شارةُ «اتصال ضعيف» في شاشةِ التتبّع؟**
///
/// كانت تُرسَمُ لكلِّ حالةٍ متى قَدُمَ `last_location_update` خمسَ دقائق. ورحلةُ
/// النقلِ تَختمُ ذلك الحقلَ مع كلِّ موقعٍ ثمّ **تَسكُتُ بالتصميم** حين تَصِلُ
/// السيّارة: فمن خمسِ دقائقَ بعدَ الإنزالِ تَقرأُ العميلةُ «اتصال ضعيف» طوالَ
/// الخدمةِ وبعدَها — تحذيرٌ كاذب، فلا شيءَ يُنتظَرُ تتبُّعُه.
///
/// فالشارةُ **حيث يُنتظَرُ موقعٌ وحدَه**: آخرُ موقعٍ قديمٌ **و**(الطلبُ
/// `on_the_way` **أو** لا ساقَ ذهابٍ على الطلبِ أصلاً — عاملةٌ تُبلِّغُ من
/// تطبيقِها هي، وسلوكُها اليومَ باقٍ كما هو).
bool trackingWeakSignal(Map<String, dynamic> order, {required DateTime now}) {
  final at = order['last_location_update'];
  if (at is! Timestamp) return false;
  if (now.difference(at.toDate()).inMinutes < kTrackingStaleMinutes) {
    return false;
  }
  if (order['status'] == 'on_the_way') return true;
  return TransportLegView.fromOrder(order, 'outbound') == null;
}

/// نصُّ حوارِ تأكيدِ تحويلِ ساقٍ **حيّة** إلى ناقلٍ آخر.
class TransportTransferPrompt {
  const TransportTransferPrompt({required this.title, required this.body});

  final String title;
  final String body;
}

/// **تحويلُ رحلةٍ حيّةٍ يُؤكَّدُ قبلَ النداء — وما سواه لا.**
///
/// زرُّ «حوّلها إلى…» كان ضغطةً واحدةً بلا حوارٍ على ساقٍ قد يَكونُ لها سائقٌ
/// مؤكَّد. فمتى كانت الساقُ حيّةً (`isLive`) والطلبُ تحويلٌ (`via` غيرُ
/// `null`) عادَ نصُّ الحوار؛ وإعادةُ الطلبِ العاديّةُ، والتحويلُ على ساقٍ فشلت
/// أو أُلغيت، يَعودانِ بـ`null`: لا شيءَ حيّاً يُفقَد.
///
/// والنصُّ يَقولُ ما يَفعلُه الخادم: الرحلةُ الحاليّةُ لا تُلغى إلّا بعدَ حجزِ
/// الجديدة، وتعذُّرُ الحجزِ يُبقي كلَّ شيءٍ كما هو.
///
/// **إلّا ساقاً ما زالت `requesting`.** الخادمُ يَحتفظُ بالرحلةِ السابقةِ متى كان
/// لها معرّفُ رحلةٍ عندَ الناقل، وهذه حُجِزَ مكانُها ولم يُجِبِ الناقلُ بعد
/// (`claimLeg` يَكتبُها بلا `provider_ride_id`): فلا شيءَ يُحتفَظُ به، يَحلُّ
/// الطلبُ الجديدُ محلَّها، وتعذُّرُه يُنهي الساقَ `failed` بسببِه على البطاقة.
/// فالوعدُ هناك بـ«بقيت كما هي ولم يتغير شيء» لا يَفي به الخادم، وجملتُها
/// تَقولُ ما يَقع: تَبقى الرحلةُ بلا حجزٍ مؤكَّد.
TransportTransferPrompt? transportTransferPrompt(
    TransportLegView leg, String? via) {
  if (via == null || !leg.isLive) return null;
  final target = switch (via) {
    'fleet' => 'سائقي المؤسسة',
    'partner' => 'مواصلات',
    _ => 'ناقل آخر',
  };
  final current = leg.providerLabel == null ? '' : ' (${leg.providerLabel})';
  final lines = <String>[
    'تُطلب رحلة جديدة من $target بدل الرحلة الحالية$current.',
    if (leg.state == 'requesting')
      'الرحلة الحالية ما زالت قيد الطلب ولم يُؤكَّد حجزها بعد، فيحلّ الطلب '
          'الجديد محلّها؛ وإن تعذّر الحجز لدى $target بقيت رحلة '
          '${leg.legLabel} بلا حجز مؤكّد.'
    else
      'لا تُلغى الرحلة الحالية إلا بعد حجز الرحلة الجديدة، وإن تعذّر الحجز '
          'لدى $target بقيت الرحلة الحالية كما هي ولم يتغير شيء.',
    // سائقٌ مؤكَّدٌ يُستبدَلُ به طلبٌ جديد — يُقالُ قبلَ الضغطِ لا بعدَه.
    if (leg.state == 'accepted')
      'للرحلة الحالية سائق مؤكّد، والرحلة الجديدة طلب جديد قد ينتظر قبول سائق.',
  ];
  return TransportTransferPrompt(
    title: 'تحويل رحلة ${leg.legLabel} إلى $target',
    body: lines.join('\n\n'),
  );
}

/// ما يُقالُ للأدمنِ بعدَ عودةِ `retryTransportRide`.
class TransportRetryNotice {
  const TransportRetryNotice({required this.ok, required this.text});

  /// نجاحٌ يُعرَضُ بالأخضر؛ وما عداه بالأحمر.
  final bool ok;
  final String text;
}

/// **«حُوِّلت الرحلة ✅» لا تُقالُ إلّا إن حُوِّلت.**
///
/// النداءُ يَعودُ بلا رميٍ في ثلاثِ نتائج: `{ok, outcome: requested | failed
/// | superseded}`. وكانت الشاشةُ تُهمِلُ العائدَ فتَعرضُ النجاحَ الأخضرَ
/// للثلاث — ومنها ساقٌ انتهت `failed` وسببُها مكتوبٌ على البطاقةِ تحتَ
/// الرسالةِ نفسِها.
///
/// فالنجاحُ `ok == true` **وحدَه**؛ وأيُّ عائدٍ آخرَ — ومنه عائدٌ ليس خريطةً —
/// رسالةٌ حمراءُ تَقولُ إنّ الطلبَ (أو التحويلَ) لم يَكتمل وأين يُقرأُ السبب.
/// و`superseded` لا سببَ له على البطاقة (الطلبُ تَغيّرَ والنداءُ في الطريق)،
/// فجملتُه تَقولُ ذلك بدلَ أن تُحيلَ إلى سببٍ غيرِ مكتوب.
TransportRetryNotice transportRetryNotice(Object? data, {String? via}) {
  final result = data is Map ? data : const <Object?, Object?>{};
  if (result['ok'] == true) {
    return TransportRetryNotice(
      ok: true,
      text: via == null ? 'أُعيد طلب الرحلة ✅' : 'حُوِّلت الرحلة ✅',
    );
  }
  final what = via == null ? 'لم يكتمل طلب الرحلة' : 'لم يكتمل التحويل';
  final where = result['outcome'] == 'superseded'
      ? 'تغيّر الطلب أثناء التنفيذ، والبطاقة تعرض حالته الآن'
      : 'السبب على البطاقة';
  return TransportRetryNotice(ok: false, text: '$what — $where');
}

/// **تصنيفُ الموظَّفِ كما هو مخزَّنٌ في `drivers/{id}.type` — قراءةٌ صارمة.**
///
/// كانت الشاشةُ تَقرأُ `type ?? 'driver'`: مستندٌ بلا تصنيفٍ يُعرَضُ «سائق نقل»
/// ويُحفَظُ كذلك عندَ أوّلِ تعديل. والتصنيفُ عندَ الخادمِ ثلاثةُ حقولٍ تُكتَبُ
/// معاً عندَ إنشاءِ الحساب (`users.role` و`drivers.role` و`drivers.type`)،
/// فتسميةٌ تَفترضُ ما لم يُكتَب تَعِدُ بسائقٍ لا يَراه الخادم.
///
/// `worker` ⇒ «كادر تنظيف»، `driver` ⇒ «سائق نقل»، وكلُّ ما عداهما — ومنه
/// الغائبُ — «غير مصنَّف» بلونٍ محايد.
class StaffTypeView {
  const StaffTypeView._({
    required this.type,
    required this.label,
    required this.accent,
    required this.ink,
    required this.icon,
  });

  /// `worker` أو `driver`، أو `null` لغيرِ المصنَّف.
  final String? type;
  final String label;

  /// لونُ الإطارِ وخلفيّةِ الشارة.
  final Color accent;

  /// لونُ نصِّ الشارة.
  final Color ink;
  final IconData icon;

  bool get isWorker => type == 'worker';
  bool get isDriver => type == 'driver';

  static StaffTypeView of(Object? raw) => switch (raw) {
        'worker' => const StaffTypeView._(
            type: 'worker',
            label: 'كادر تنظيف',
            accent: Colors.pinkAccent,
            ink: Colors.pink,
            icon: Icons.cleaning_services_rounded,
          ),
        'driver' => const StaffTypeView._(
            type: 'driver',
            label: 'سائق نقل',
            accent: Colors.orangeAccent,
            // `Colors.orange[800]` — مكتوبٌ بقيمتِه ليَبقى الباني ثابتاً.
            ink: Color(0xFFEF6C00),
            icon: Icons.local_shipping_rounded,
          ),
        _ => const StaffTypeView._(
            type: null,
            label: 'غير مصنَّف',
            accent: Colors.blueGrey,
            ink: Colors.blueGrey,
            icon: Icons.help_outline_rounded,
          ),
      };
}
