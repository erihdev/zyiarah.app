import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zyiarah/utils/fleet_ride.dart';
import 'package:zyiarah/utils/ksa_instant.dart';
import 'package:zyiarah/utils/net_timeout.dart';
import 'package:zyiarah/utils/time_format.dart';
import 'package:zyiarah/utils/user_facing_error.dart';

/// رحلاتُ نقلِ العاملاتِ لسائقِ المؤسّسة (طلبُ المالك 2026-12-25: سائقو
/// المؤسّسةِ يَستقبلونَ الرحلاتِ مع بقاءِ «مواصلات»).
///
/// قسمان فوقَ بقيّةِ اللوحة: «رحلاتي» (ما قبلَه هذا السائقُ ولم يَنتهِ) ثمّ
/// «رحلات متاحة» (معروضةٌ على كلِّ سائقٍ نشط، أوّلُ مَن يَقبلُ يأخذُها).
/// كلُّ زرٍّ نداءٌ واحدٌ لـ`updateFleetRide`، والبثُّ هو الحقيقة: الزرُّ لا
/// يُغيّرُ شيئاً محليّاً، فما يُعرَضُ هو ما كتبَه الخادم.
///
/// الموقعُ الحيُّ ليس هنا: اللوحةُ تَملكُ بثَّ الموقعِ الوحيدَ، وهذه الوحدةُ
/// تُخبرُها أيُّ رحلةٍ تُتتبَّعُ الآن عبرَ [onTrackedRide].
class DriverTransportRides extends StatefulWidget {
  final String driverId;

  /// معرّفُ رحلةِ الذهابِ الجاريةِ (يُرفَعُ موقعُها)، أو `null`.
  final ValueChanged<String?> onTrackedRide;

  /// قابلانِ للحقنِ في الاختبار — بلا Firebase.
  final Stream<List<FleetRideView>>? mine;
  final Stream<List<FleetRideView>>? offered;
  final Future<void> Function(String rideId, String action)? act;

  const DriverTransportRides({
    super.key,
    required this.driverId,
    required this.onTrackedRide,
    this.mine,
    this.offered,
    this.act,
  });

  @override
  State<DriverTransportRides> createState() => _DriverTransportRidesState();
}

class _DriverTransportRidesState extends State<DriverTransportRides> {
  static const _brand = Color(0xFF660033);
  static const _blue = Color(0xFF1D4ED8);

  static List<FleetRideView> _views(QuerySnapshot<Map<String, dynamic>> s) =>
      sortFleetRides([
        for (final d in s.docs)
          if (FleetRideView.fromDoc(d.id, d.data()) case final v?) v,
      ]);

  /// البثّانِ يُبنَيانِ مرّةً لا في كلِّ `build`، و«إعادة المحاولة» تُصفِّرُهما.
  Stream<List<FleetRideView>>? _mineCache;
  Stream<List<FleetRideView>> get _mine => _mineCache ??= widget.mine ??
      FirebaseFirestore.instance
          .collection('transport_rides')
          .where('driver_uid', isEqualTo: widget.driverId)
          .where('status', whereIn: kFleetMineStatuses)
          .snapshots()
          .firstEventTimeout()
          .map(_views);

  Stream<List<FleetRideView>>? _offeredCache;
  Stream<List<FleetRideView>> get _offered =>
      _offeredCache ??= widget.offered ??
          FirebaseFirestore.instance
              .collection('transport_rides')
              .where('status', isEqualTo: 'offered')
              .snapshots()
              .firstEventTimeout()
              .map(_views);

  final Set<String> _busy = {};
  String? _tracked;

  void _reportTracked(List<FleetRideView> mine) {
    String? id;
    for (final r in mine) {
      if (r.tracksLocation) {
        id = r.id;
        break;
      }
    }
    if (id == _tracked) return;
    _tracked = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onTrackedRide(_tracked);
    });
  }

  void _say(String text, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text, style: GoogleFonts.tajawal()),
      backgroundColor: error ? Colors.red.shade700 : Colors.green,
    ));
  }

  Future<bool> _confirm(String title, String body, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(title,
              style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
          content: Text(body, style: GoogleFonts.tajawal()),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('رجوع')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: _brand, foregroundColor: Colors.white),
              child: Text(yes),
            ),
          ],
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _run(FleetRideView ride, String action, String done) async {
    setState(() => _busy.add(ride.id));
    try {
      final act = widget.act;
      if (act != null) {
        await act(ride.id, action);
      } else {
        await FirebaseFunctions.instance
            .httpsCallable('updateFleetRide')
            .call({'rideId': ride.id, 'action': action}).timeout(
                kNetCallTimeout);
      }
      _say(done);
    } on FirebaseFunctionsException catch (e) {
      // نصُّ الرفضِ عربيٌّ من الخادم («سبقك سائق آخر…»)، وما ليس عربيّاً
      // (رسائلُ المنصّةِ نفسِها) يَقعُ على الاحتياطيّ.
      _say(userFacingError(e, fallback: 'تعذّر تحديث الرحلة، أعد المحاولة'),
          error: true);
    } catch (_) {
      // انقضاءُ المهلةِ ليس «لم يحدث»: البطاقةُ نفسُها تَعرضُ ما كتبَه الخادم.
      _say('لم يصل ردّ — انظر حالة الرحلة على البطاقة ثم أعد المحاولة إن لم تتغيّر',
          error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(ride.id));
    }
  }

  Future<void> _primary(FleetRideView ride) async {
    final next = ride.nextAction;
    if (next == null) return;
    if (next.action == 'completed') {
      final ok = await _confirm(
          'تأكيد',
          ride.isOutbound
              ? 'هل نزلت العاملات عند العميلة؟'
              : 'هل وصلت العاملات إلى المقرّ؟',
          'نعم');
      if (!ok) return;
    }
    await _run(
        ride,
        next.action,
        switch (next.action) {
          'accept' => 'الرحلة صارت لك ✅',
          'completed' => 'اكتملت الرحلة ✅',
          _ => 'تم التحديث ✅',
        });
  }

  Future<void> _release(FleetRideView ride) async {
    final ok = await _confirm('اعتذار عن الرحلة',
        'ستُعرض الرحلة على غيرك وتُبلَّغ الإدارة. هل تعتذر؟', 'أعتذر');
    if (ok) await _run(ride, 'release', 'سُجّل اعتذارك');
  }

  Future<void> _open(Uri uri) async {
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) _say('تعذّر الفتح', error: true);
    } catch (_) {
      _say('تعذّر الفتح', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _section(
          stream: _mine,
          title: 'رحلاتي',
          failed: 'تعذّر تحميل رحلاتك',
          retry: () => setState(() => _mineCache = null),
          onData: _reportTracked,
        ),
        _section(
          stream: _offered,
          title: 'رحلات متاحة',
          failed: 'تعذّر تحميل الرحلات المتاحة',
          retry: () => setState(() => _offeredCache = null),
        ),
      ],
    );
  }

  Widget _section({
    required Stream<List<FleetRideView>> stream,
    required String title,
    required String failed,
    required VoidCallback retry,
    void Function(List<FleetRideView>)? onData,
  }) {
    return StreamBuilder<List<FleetRideView>>(
      stream: stream,
      builder: (context, snap) {
        // الفشلُ لا يُقرأُ «لا رحلات»: سطرٌ بسببِه وإعادة.
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                const Icon(Icons.error_outline,
                    size: 18, color: Color(0xFFB45309)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(failed,
                      style: GoogleFonts.tajawal(
                          fontSize: 12, color: const Color(0xFF92400E))),
                ),
                TextButton(
                    onPressed: retry, child: const Text('إعادة المحاولة')),
              ],
            ),
          );
        }
        final rides = snap.data ?? const <FleetRideView>[];
        if (snap.hasData) onData?.call(rides);
        if (rides.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('$title (${rides.length})',
                  style: GoogleFonts.tajawal(
                      fontWeight: FontWeight.w900, fontSize: 17)),
              const SizedBox(height: 10),
              for (final r in rides) _card(r),
            ],
          ),
        );
      },
    );
  }

  Widget _card(FleetRideView r) {
    final busy = _busy.contains(r.id);
    final at = r.pickupAt;
    final when = at == null
        ? 'الموعد غير محدّد'
        : '${ksaDateText(at)} ${formatTime12(ksaWallOf(at))}';
    final next = r.nextAction;
    final target = r.currentTarget;
    final phone = r.clientPhone;
    final mineNow = r.status != 'offered';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: (mineNow ? _brand : _blue).withValues(alpha: 0.3),
            width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.airport_shuttle_rounded,
                  color: mineNow ? _brand : _blue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'رحلة ${r.legLabel}'
                    '${r.orderCode.isEmpty ? '' : ' — طلب #${r.orderCode}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.tajawal(
                        fontWeight: FontWeight.bold, fontSize: 15)),
              ),
              if (mineNow)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: _brand.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(r.statusLabel,
                      style: GoogleFonts.tajawal(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _brand)),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text('الانطلاق: $when',
              style: GoogleFonts.tajawal(
                  fontSize: 13, fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(
              '${r.routeLabel}'
              '${r.zoneName.isEmpty ? '' : ' · ${r.zoneName}'}'
              ' · ${r.passengersLabel}',
              style: GoogleFonts.tajawal(
                  fontSize: 12, color: const Color(0xFF475569))),
          if (mineNow && r.clientName != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('العميلة: ${r.clientName}',
                  style: GoogleFonts.tajawal(fontSize: 13)),
            ),
          if (r.tracksLocation)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  'موقعك يظهر للعميلة الآن — أبقِ التطبيق مفتوحاً حتى تصل.',
                  style: GoogleFonts.tajawal(
                      fontSize: 11, color: const Color(0xFF92400E))),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (mineNow && phone != null)
                TextButton.icon(
                  onPressed: () => _open(Uri.parse('tel:$phone')),
                  icon: const Icon(Icons.call_outlined, size: 18),
                  label: const Text('اتصال'),
                ),
              if (mineNow && target != null)
                TextButton.icon(
                  onPressed: () => _open(Uri.parse(
                      'https://maps.google.com/?q=${target.lat},${target.lng}')),
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: Text(target.label.isEmpty ? 'الموقع' : target.label),
                ),
              if (r.canRelease)
                TextButton(
                  onPressed: busy ? null : () => _release(r),
                  child: const Text('اعتذار',
                      style: TextStyle(color: Color(0xFFB91C1C))),
                ),
              if (next != null)
                ElevatedButton.icon(
                  onPressed: busy ? null : () => _primary(r),
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.check_circle_outline, size: 18),
                  label: Text(next.label),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: mineNow ? _brand : _blue,
                      foregroundColor: Colors.white),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
