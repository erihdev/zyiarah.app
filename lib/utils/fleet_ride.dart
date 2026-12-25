/// رحلاتُ سائقي المؤسّسةِ — قراءةُ مستندِ `transport_rides/{id}` الذي يَكتبُه
/// الخادمُ وحدَه (`functions/fleet.js`).
///
/// السائقُ يَرى الرحلةَ المعروضةَ (منطقةٌ وموعدٌ وعددٌ فقط)، يَقبلُها فتَصيرُ
/// له ومعها بياناتُ العميلة، ثمّ يُحدِّثُ حالتَها بزرٍّ واحدٍ في كلِّ مرحلة.
/// كلُّ كتابةٍ تَمُرُّ بالدالّةِ السحابيّةِ `updateFleetRide` — القواعدُ تَمنعُ
/// الكتابةَ المباشرة.
///
/// هذه الوحدةُ **قراءةٌ صِرفة** بلا Firebase في منطقِها (سوى نوعَي الطابعِ
/// والنقطة)، فتُختبَرُ مباشرةً وتُقابَلُ بجدولِ الانتقالاتِ في الخادم.
library;

import 'package:cloud_firestore/cloud_firestore.dart';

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
