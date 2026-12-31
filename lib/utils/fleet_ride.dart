/// رحلاتُ سائقي المؤسّسةِ — قراءةُ مستندِ `transport_rides/{id}` الذي يَكتبُه
/// الخادمُ وحدَه (`functions/fleet.js`).
///
/// السائقُ يَرى الرحلةَ المعروضةَ (منطقةٌ وموعدٌ وعددٌ فقط)، يَقبلُها فتَصيرُ
/// له ومعها بياناتُ العميلة، ثمّ يُحدِّثُ حالتَها بزرٍّ واحدٍ في كلِّ مرحلة.
/// كلُّ كتابةٍ تَمُرُّ بالدالّةِ السحابيّةِ `updateFleetRide` — القواعدُ تَمنعُ
/// الكتابةَ المباشرة.
///
/// هذه الوحدةُ **قراءةٌ صِرفة** بلا Firebase في منطقِها (سوى نوعَي الطابعِ
/// والنقطةِ ونوعِ خطأِ القواعد)، فتُختبَرُ مباشرةً وتُقابَلُ بجدولِ الانتقالاتِ
/// في الخادم. ومعها قراراتُ بثِّ الموقعِ التي لا تُختبَرُ في اللوحةِ نفسِها
/// (اللوحةُ لا تُبنى بلا Firebase): متى يُرفَعُ موقعُ رحلة، وأيُّ الرحلاتِ
/// تُتتبَّع، وما يُفعَلُ ببثِّ الموقعِ حين تَتغيّرُ تلك المجموعة، ومتى يُعَدُّ
/// البثُّ ميّتاً بعدَ خطأٍ فيه (من `geolocator` أنواعُ الخطأِ والإذنِ وحدَها؛
/// سؤالُ الجهازِ مُعامَلٌ يُحقَن، فلا قناةَ منصّةٍ هنا).
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart'
    show
        LocationPermission,
        LocationServiceDisabledException,
        PermissionDeniedException;

/// حالاتُ الرحلةِ التي هي بيدِ سائقِها — مرآةُ ما يَقبلُه `FROM` في الخادم.
const List<String> kFleetMineStatuses = ['accepted', 'driving', 'arrived'];

/// الفعلُ التالي على رحلة: اسمُه عندَ الخادمِ ونصُّ زرِّه.
class FleetRideAction {
  const FleetRideAction(this.action, this.label);
  final String action;
  final String label;
}

/// نقطةٌ على الطريق (المقرّ أو بيتُ العميلة).
class FleetRidePoint {
  const FleetRidePoint(this.lat, this.lng, this.label);
  final double lat;
  final double lng;
  final String label;

  static FleetRidePoint? from(Object? raw) {
    if (raw is GeoPoint) return FleetRidePoint(raw.latitude, raw.longitude, '');
    if (raw is! Map) return null;
    final lat = raw['lat'] ?? raw['latitude'];
    final lng = raw['lng'] ?? raw['longitude'];
    if (lat is! num || lng is! num) return null;
    return FleetRidePoint(
        lat.toDouble(), lng.toDouble(), (raw['label'] ?? '').toString());
  }
}

class FleetRideView {
  const FleetRideView({
    required this.id,
    required this.leg,
    required this.status,
    required this.orderCode,
    required this.zoneName,
    required this.passengerCount,
    this.pickupAt,
    this.clientName,
    this.clientPhone,
    this.pickup,
    this.dropoff,
  });

  final String id;

  /// `outbound` (من المقرِّ إلى العميلة) أو `return`.
  final String leg;
  final String status;
  final String orderCode;
  final String zoneName;
  final int passengerCount;
  final DateTime? pickupAt;
  final String? clientName;
  final String? clientPhone;
  final FleetRidePoint? pickup;
  final FleetRidePoint? dropoff;

  /// `null` لمستندٍ بلا ساقٍ أو حالةٍ معروفتَين — لا يُعرَضُ ما لا يُفهَم.
  static FleetRideView? fromDoc(String id, Map<String, dynamic> d) {
    final leg = d['leg'];
    final status = d['status'];
    if (leg != 'outbound' && leg != 'return') return null;
    if (status is! String || status.isEmpty) return null;
    final at = d['pickup_at'];
    final count = d['passenger_count'];
    String? text(Object? v) {
      final s = (v ?? '').toString().trim();
      return s.isEmpty ? null : s;
    }

    return FleetRideView(
      id: id,
      leg: leg as String,
      status: status,
      orderCode: (d['order_code'] ?? '').toString(),
      zoneName: (d['zone_name'] ?? '').toString(),
      passengerCount: count is num && count > 0 ? count.toInt() : 1,
      pickupAt: at is Timestamp ? at.toDate() : (at is DateTime ? at : null),
      clientName: text(d['client_name']),
      clientPhone: text(d['client_phone']),
      pickup: FleetRidePoint.from(d['pickup']),
      dropoff: FleetRidePoint.from(d['dropoff']),
    );
  }

  bool get isOutbound => leg == 'outbound';
  String get legLabel => isOutbound ? 'ذهاب' : 'عودة';

  /// من أين وإلى أين، بلا عنوانٍ — يَصلحُ للرحلةِ المعروضةِ قبلَ قبولِها.
  String get routeLabel =>
      isOutbound ? 'من المقرّ إلى بيت العميلة' : 'من بيت العميلة إلى المقرّ';

  String get passengersLabel =>
      passengerCount == 1 ? 'عاملة واحدة' : '$passengerCount عاملات';

  String get statusLabel => switch (status) {
        'offered' => 'متاحة',
        'accepted' => 'قبلتها',
        'driving' => 'في الطريق',
        'arrived' => 'عند العميلة',
        'completed' => 'اكتملت',
        'cancelled' => 'أُلغيت',
        _ => 'غير معروفة',
      };

  /// الزرُّ الأساسيُّ في هذه المرحلة، أو `null` حين لا فعلَ للسائق.
  ///
  /// الذهاب: قبول ← انطلقت ← أنزلتُ العاملات (تَكتمل).
  /// العودة: قبول ← انطلقت ← وصلتُ بيتَ العميلة ← وصلنا المقرّ (تَكتمل).
  FleetRideAction? get nextAction => switch (status) {
        'offered' => const FleetRideAction('accept', 'قبول الرحلة'),
        'accepted' => const FleetRideAction('driving', 'انطلقت'),
        'driving' => isOutbound
            ? const FleetRideAction('completed', 'أنزلت العاملات عند العميلة')
            : const FleetRideAction('arrived', 'وصلت بيت العميلة'),
        'arrived' => isOutbound
            ? null
            : const FleetRideAction('completed', 'وصلنا المقرّ'),
        _ => null,
      };

  /// الاعتذارُ قبلَ الانطلاقِ وحدَه — بعدَه العاملاتُ في السيارة.
  bool get canRelease => status == 'accepted';

  /// هل يُبَثُّ موقعُ السائقِ الآن؟ في طريقِ الذهابِ وحدَه: هو ما تَنتظرُه
  /// العميلةُ على خريطتِها، والخادمُ يَرفضُ الموقعَ في غيرِه.
  bool get tracksLocation => isOutbound && status == 'driving';

  /// الوجهةُ التي يَقودُ إليها الآن (لزرِّ الخريطة).
  FleetRidePoint? get currentTarget {
    if (status == 'accepted') return pickup;
    if (status == 'driving') return isOutbound ? dropoff : pickup;
    if (status == 'arrived') return dropoff;
    return null;
  }
}

/// الأقربُ موعداً أوّلاً؛ وما لا موعدَ له في الآخر.
List<FleetRideView> sortFleetRides(Iterable<FleetRideView> rides) {
  final list = rides.toList();
  list.sort((a, b) {
    final x = a.pickupAt, y = b.pickupAt;
    if (x == null && y == null) return a.id.compareTo(b.id);
    if (x == null) return 1;
    if (y == null) return -1;
    return x.compareTo(y);
  });
  return list;
}

/// معرّفاتُ الرحلاتِ التي يُرفَعُ موقعُها الآن — **كلُّها** لا أوّلُها: قد
/// تَكونُ للسائقِ أكثرُ من رحلةِ ذهابٍ «في الطريق» معاً، وكانت اللوحةُ تُبلَّغُ
/// بأُولاها وحدَها فلا يُرفَعُ موقعٌ على البقيّة.
Set<String> fleetTrackedRideIds(Iterable<FleetRideView> mine) => {
      for (final r in mine)
        if (r.tracksLocation) r.id,
    };

/// أقلُّ فاصلٍ بينَ رفعَين لموقعِ الرحلةِ الواحدة. الخادمُ قد يَتجاهلُ (ويُجيبُ
/// بالنجاح) ما يَصلُه أسرعَ من نحوِ عشرِ ثوانٍ عن الرحلةِ نفسِها، فما دونَ
/// ذلك نداءٌ ضائع — ولا يَنزلُ هذا الثابتُ عن تلك النافذة.
const Duration kFleetLocationMinInterval = Duration(seconds: 15);

/// هل حانَ رفعُ موقعِ رحلةٍ رُفِعَ آخرَ مرّةٍ في [lastSent]؟ الساعةُ مُعامَلٌ
/// لا `DateTime.now()` في الداخل، فتُختبَرُ الحدودُ بلا انتظار.
bool fleetLocationDue(DateTime? lastSent, DateTime now) {
  if (lastSent == null) return true;
  final gap = now.difference(lastSent);
  // ساعةُ الجهازِ رجعت إلى الوراء (مزامنةٌ أو ضبطٌ يدويّ): لا يُحبَسُ الرفعُ
  // حتى تَلحقَ الساعةُ بطابعٍ صارَ في المستقبل.
  return gap.isNegative || gap >= kFleetLocationMinInterval;
}

/// ساعةٌ **لكلِّ رحلة**: ساعةٌ واحدةٌ مشتركةٌ تَجعلُ رحلةً تَحبسُ رفعَ الأخرى.
class FleetLocationThrottle {
  final Map<String, DateTime> _sentAt = {};

  /// ما حانَ رفعُه من [rideIds] عندَ [now] — ويُسجَّلُ مرفوعاً في اللحظةِ
  /// نفسِها، فنداءٌ تالٍ قبلَ انقضاءِ الفاصلِ لا يُعيدُه.
  List<String> takeDue(Iterable<String> rideIds, DateTime now) {
    final due = [
      for (final id in rideIds)
        if (fleetLocationDue(_sentAt[id], now)) id,
    ];
    for (final id in due) {
      _sentAt[id] = now;
    }
    return due;
  }

  /// يَنسى ما خرجَ من التتبّع، فرحلةٌ تَعودُ إليه تُرفَعُ بلا انتظار.
  void retainOnly(Set<String> rideIds) =>
      _sentAt.removeWhere((id, _) => !rideIds.contains(id));
}

/// هل رفضت القواعدُ قراءةَ الرحلات؟ يُفصَلُ عن بقيّةِ أعطالِ البثّ (مهلةٌ،
/// انقطاع) لأنّ علاجَه عندَ الإدارةِ لا في «إعادة المحاولة»: الحسابُ ليس
/// سائقَ نقلٍ نشطاً في نظرِ الخادم.
bool fleetRideAccessDenied(Object? error) =>
    error is FirebaseException && error.code == 'permission-denied';

/// ما تَفعلُه اللوحةُ ببثِّ الموقعِ حين تَتغيّرُ مجموعةُ الرحلاتِ المُتتبَّعة.
enum FleetTrackingStep {
  /// لا شيء يَتغيّر.
  none,

  /// رحلةٌ تُتتبَّعُ والبثُّ حيّ: يُبدَّلُ إلى وضعِ التتبّع.
  track,

  /// لا رحلةَ ولا مهمّة والبثُّ حيّ: يَعودُ إلى الوضعِ الخفيف.
  light,

  /// رحلةٌ تُتتبَّعُ ولا بثَّ حيّ: مسارُ الإذنِ، لا بدءٌ أعمى.
  askPermission,
}

/// بدءُ البثِّ بلا إذنٍ يُنتِجُ اشتراكاً ميّتاً لا يَصلُ منه موقع، فالرحلةُ التي
/// تَحتاجُ الموقعَ ولا بثَّ حيٌّ لها تَمُرُّ بمسارِ الإذنِ دائماً — وهو يَبدأُ
/// البثَّ بنفسِه إن كان الإذنُ ممنوحاً سلفاً، ويَسألُ إن لم يكن.
FleetTrackingStep fleetTrackingStep({
  required bool ridesTracked,
  required bool streamAlive,
  required bool orderActive,
}) {
  if (ridesTracked) {
    return streamAlive
        ? FleetTrackingStep.track
        : FleetTrackingStep.askPermission;
  }
  return streamAlive && !orderActive
      ? FleetTrackingStep.light
      : FleetTrackingStep.none;
}

/// لماذا ماتَ بثُّ الموقع — ومعه ما يُقالُ للسائقِ عنه.
enum FleetLocationFault {
  /// إذنُ الموقعِ غيرُ ممنوحٍ للتطبيق.
  permission('⚠️ تعطّل التتبّع — إذن الموقع غير ممنوح.'),

  /// خدمةُ الموقعِ في الجهازِ نفسِه مُطفأة.
  serviceOff('⚠️ تعطّل التتبّع — خدمة الموقع في الجهاز مغلقة.'),

  /// تعذّرَ سؤالُ الجهاز: السببُ لا يُعرَف، فلا يُدَّعى سبب.
  unknown('⚠️ تعطّل التتبّع — تعذّر التحقّق من حالة الموقع.');

  const FleetLocationFault(this.notice);

  /// الجملةُ التي تُعرَضُ للسائقِ حين يَموتُ البثُّ بهذا السبب.
  final String notice;
}

/// هل ماتَ بثُّ الموقعِ بهذا الخطأ؟ `null` = عثرةٌ عابرةٌ والبثُّ قائم.
///
/// **الموتُ لا يَصلُ دائماً باسمِه.** على أندرويد يَصلُ رفضُ الإذنِ
/// `PermissionDeniedException` وإطفاءُ خدمةِ الموقعِ
/// `LocationServiceDisabledException`، فهذان يُجابانِ بلا سؤال. أمّا على iOS
/// فسحبُ الإذنِ وإطفاءُ الخدمةِ يَصلانِ **خطأَ تحديثٍ عامّاً**
/// (`PositionUpdateException`) لا يَفترقُ بنوعِه عن عثرةٍ عابرة — فكان
/// يُكتَبُ في السجلِّ وحدَه والبثُّ ميّت، وبطاقةُ الرحلةِ تَقولُ إنّ العميلةَ
/// تَرى السائق. فما لا يَقولُه نوعُ الخطأِ يُسأَلُ عنه الجهاز: [serviceEnabled]
/// ثمّ [permission] — **سؤالٌ بلا نافذة** (`isLocationServiceEnabled` و
/// `checkPermission`)، فمُعالِجُ خطأٍ لا يَفتحُ طلبَ إذنٍ على السائق.
///
/// الخدمةُ تُسأَلُ قبلَ الإذن: إطفاؤها على iOS يُقرأُ في الإذنِ «مرفوضاً»
/// كذلك، والجملةُ الأدقُّ هي جملةُ الخدمة.
///
/// **الموتُ يُحكَمُ به على جوابٍ لا على ظنّ**: خدمةٌ مُطفأة، أو إذنٌ مرفوض.
/// و`unableToDetermine` جوابُ المتصفّحِ وحدَه حين لا يَعرفُ واجهةَ الأذونات،
/// والرفضُ هناك يَصلُ على البثِّ باسمِه — فلا يُوقَفُ به بثٌّ قائم.
///
/// **وتعذّرُ السؤالِ نفسِه لا يُقرأُ «البثُّ قائم»**: الخطأُ وقعَ وقناةُ الجهازِ
/// لا تُجيب. بثٌّ يُظَنُّ حيّاً وهو ميّتٌ عطبٌ صامتٌ لا مَخرجَ منه (البطاقةُ
/// تَدّعي وزرُّ التفعيلِ غائب)، وبثٌّ يُوقَفُ وهو حيٌّ تُعيدُه ضغطةٌ واحدة —
/// فيُجابُ [FleetLocationFault.unknown]: يُخبَرُ السائقُ ويُعطى الزرَّ، بلا
/// سببٍ يُدَّعى.
Future<FleetLocationFault?> fleetLocationFault(
  Object error, {
  required Future<bool> Function() serviceEnabled,
  required Future<LocationPermission> Function() permission,
}) async {
  if (error is PermissionDeniedException) return FleetLocationFault.permission;
  if (error is LocationServiceDisabledException) {
    return FleetLocationFault.serviceOff;
  }
  try {
    if (!await serviceEnabled()) return FleetLocationFault.serviceOff;
    return switch (await permission()) {
      LocationPermission.denied ||
      LocationPermission.deniedForever =>
        FleetLocationFault.permission,
      LocationPermission.always ||
      LocationPermission.whileInUse ||
      LocationPermission.unableToDetermine =>
        null,
    };
  } catch (_) {
    return FleetLocationFault.unknown;
  }
}
