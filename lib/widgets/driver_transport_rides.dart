import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show ValueListenable, setEquals;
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
/// تُخبرُها أيُّ الرحلاتِ تُتتبَّعُ الآن عبرَ [onTrackedRides]، وتَقرأُ منها هل
/// البثُّ حيٌّ ([locationLive]) كي لا تَدّعي البطاقةُ ما لا يَجري.
class DriverTransportRides extends StatefulWidget {
  final String driverId;

  /// معرّفاتُ رحلاتِ الذهابِ الجاريةِ — يُرفَعُ موقعُ **كلٍّ** منها. تُبلَّغُ عندَ
  /// كلِّ تغيّر، وفارغةً حين يَفشلُ بثُّ «رحلاتي» أو تُزالُ هذه الوحدةُ من
  /// الشجرة: ما لا يَراه السائقُ لا يُرفَعُ موقعُه عليه.
  ///
  /// قد يُنادى أثناءَ إزالةِ الوحدة (`dispose`)، فلا يَجوزُ لمُستقبِلِه أن
  /// يُنادي `setState`.
  final ValueChanged<Set<String>> onTrackedRides;

  /// هل بثُّ الموقعِ في اللوحةِ حيٌّ الآن؟
  final ValueListenable<bool> locationLive;

  /// يُشغّلُ مسارَ إذنِ الموقعِ في اللوحة (سائقُ النقلِ لا بطاقةَ طلبٍ عندَه
  /// تَحملُ ذلك الزرّ).
  final VoidCallback onEnableLocation;

  /// قابلانِ للحقنِ في الاختبار — بلا Firebase.
  final Stream<List<FleetRideView>>? mine;
  final Stream<List<FleetRideView>>? offered;
  final Future<void> Function(String rideId, String action)? act;

  const DriverTransportRides({
    super.key,
    required this.driverId,
    required this.onTrackedRides,
    required this.locationLive,
    required this.onEnableLocation,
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

  /// ما تَقولُه «رحلاتي» الآن، وما بُلِّغت به اللوحةُ آخرَ مرّة.
  Set<String> _tracked = const <String>{};
  Set<String> _reported = const <String>{};

  /// يُنادى من البناء، فالتبليغُ بعدَ الإطار: مُستقبِلُه قد يَفتحُ حوارَ الإذن.
  void _reportTracked(Set<String> ids) {
    if (setEquals(ids, _tracked)) return;
    _tracked = ids;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || setEquals(_tracked, _reported)) return;
      _reported = _tracked;
      widget.onTrackedRides(_reported);
    });
  }

  @override
  void dispose() {
    // اللوحةُ تَبقى بعدَ هذه الوحدة (تَغيّرَ نوعُ الحسابِ، أو سقطَ بثُّ مستندِه)،
    // فلو لم تُبلَّغْ لَبقيت تَرفعُ موقعَ السائقِ على رحلةٍ لم يَعُد يَراها.
    if (_reported.isNotEmpty) widget.onTrackedRides(const <String>{});
    super.dispose();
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
    // يُنادى بعدَ حوارٍ مُنتظَر، والحوارُ ابنُ المُلاحِ لا ابنُ هذه الوحدة: قد
    // تُزالُ وهو مفتوح، وتأكيدُه بعدَها لا يَجدُ حالةً يُحدِّثُها ولا شريطاً
    // يُخبِرُ فيه — فلا يُرسَلُ شيء، والبطاقةُ حين تَعودُ تَعرضُ ما عندَ الخادم.
    if (!mounted) return;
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
    if (next.action == 'driving') {
      // «انطلقت» لا رجعةَ فيها: الخادمُ لا يَقبلُ الاعتذارَ بعدَها، وفي الذهابِ
      // تُبلَّغُ العميلةُ ويَبدأُ رفعُ الموقع — فضغطةٌ بالخطأ كانت تُعلِنُ لعميلةٍ
      // فريقاً لم يَتحرّك وتَحبسُ الرحلةَ على سائقِها. («وصلت» تَبقى ضغطةً واحدة.)
      final ok = await _confirm(
          'تأكيد الانطلاق',
          ride.isOutbound
              ? 'بعد الانطلاق لا يمكنك الاعتذار عن الرحلة (يختفي زر «اعتذار»)، '
                  'وتُبلَّغ العميلة أن الفريق في الطريق ويبدأ إرسال موقعك لها. '
                  'هل انطلقت؟'
              : 'بعد الانطلاق لا يمكنك الاعتذار عن الرحلة (يختفي زر «اعتذار»). '
                  'هل انطلقت؟',
          'نعم، انطلقت');
      if (!ok) return;
    }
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
    // البثّانِ يُقرآنِ في موضعٍ واحد: رفضُ القواعدِ يُقالُ مرّةً ولو رُفِضَ الاثنان.
    return StreamBuilder<List<FleetRideView>>(
      stream: _mine,
      builder: (context, mine) => StreamBuilder<List<FleetRideView>>(
        stream: _offered,
        builder: (context, offered) {
          final mineDenied =
              mine.hasError && fleetRideAccessDenied(mine.error);
          final offeredDenied =
              offered.hasError && fleetRideAccessDenied(offered.error);
          // ما لا يُعرَضُ لا يُتتبَّع: فشلُ بثِّ «رحلاتي» يُفرِغُ المجموعة، وقبلَ
          // أوّلِ حدثٍ لا يُبلَّغُ شيء.
          if (mine.hasError) {
            _reportTracked(const <String>{});
          } else if (mine.hasData) {
            _reportTracked(fleetTrackedRideIds(mine.data!));
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (mineDenied || offeredDenied) _deniedNotice(),
              if (!mineDenied)
                _section(
                  snap: mine,
                  title: 'رحلاتي',
                  failed: 'تعذّر تحميل رحلاتك',
                  retry: () => setState(() => _mineCache = null),
                ),
              if (!offeredDenied)
                _section(
                  snap: offered,
                  title: 'رحلات متاحة',
                  failed: 'تعذّر تحميل الرحلات المتاحة',
                  retry: () => setState(() => _offeredCache = null),
                ),
            ],
          );
        },
      ),
    );
  }

  /// رفضُ القواعدِ ليس عطلاً عابراً: الحسابُ ليس سائقَ نقلٍ نشطاً في نظرِ
  /// الخادم، و«إعادة المحاولة» لا تُصلِحُ ذلك — فلا تُعرَض، ويُقالُ ما يَنفع.
  Widget _deniedNotice() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.block_outlined, size: 18, color: Color(0xFFB91C1C)),
          const SizedBox(width: 6),
          Expanded(
            child: Text('حسابك غير مفعَّل كسائق نقل — راجع الإدارة',
                style: GoogleFonts.tajawal(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFFB91C1C))),
          ),
        ],
      ),
    );
  }

  Widget _section({
    required AsyncSnapshot<List<FleetRideView>> snap,
    required String title,
    required String failed,
    required VoidCallback retry,
  }) {
    // الفشلُ لا يُقرأُ «لا رحلات»: سطرٌ بسببِه وإعادة.
    if (snap.hasError) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            const Icon(Icons.error_outline, size: 18, color: Color(0xFFB45309)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(failed,
                  style: GoogleFonts.tajawal(
                      fontSize: 12, color: const Color(0xFF92400E))),
            ),
            TextButton(onPressed: retry, child: const Text('إعادة المحاولة')),
          ],
        ),
      );
    }
    final rides = snap.data ?? const <FleetRideView>[];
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
            ValueListenableBuilder<bool>(
              valueListenable: widget.locationLive,
              builder: (context, live, _) =>
                  live ? _locationShared() : _locationNotShared(),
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

  Widget _locationShared() {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text('موقعك يظهر للعميلة الآن — أبقِ التطبيق مفتوحاً حتى تصل.',
          style: GoogleFonts.tajawal(
              fontSize: 11, color: const Color(0xFF92400E))),
    );
  }

  /// الرحلةُ «في الطريق» والبثُّ ليس حيّاً (إذنٌ لم يُمنَح أو سُحِب): الجملةُ
  /// أعلاه كانت تُقالُ على كلِّ حال، فيَطمئنُّ السائقُ ولا موقعَ يُرسَل. الآن
  /// يُقالُ ما يَجري، ومعه الزرُّ الذي يُصلِحُه. والنصُّ لا يَقولُ إنّ العميلةَ
  /// «لا تَراه»: خريطتُها قد تَعرضُ آخرَ موقعٍ وصلَ قبلَ الانقطاع، والصادقُ
  /// في كلِّ حالٍ أنّها لا تَعرضُ مكانَه الحاليّ.
  Widget _locationNotShared() {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('موقعك لا يُرسَل الآن، فخريطة العميلة لا تُظهر مكانك الحالي.',
              style: GoogleFonts.tajawal(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: const Color(0xFFB91C1C))),
          TextButton.icon(
            onPressed: widget.onEnableLocation,
            icon: const Icon(Icons.my_location, size: 18),
            label: const Text('تفعيل الموقع'),
          ),
        ],
      ),
    );
  }
}
