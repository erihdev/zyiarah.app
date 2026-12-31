import 'package:zyiarah/utils/transport_ride.dart';
import 'package:flutter/material.dart';
import 'package:zyiarah/utils/map_tiles.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:zyiarah/services/zyiarah_core_services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:zyiarah/services/order_service.dart';
import 'package:zyiarah/widgets/rating_dialog.dart';
import 'package:zyiarah/models/tracking_steps.dart';
import 'package:zyiarah/utils/phone_format.dart';
import 'package:zyiarah/utils/net_timeout.dart';
import 'package:zyiarah/utils/order_amount_label.dart';


class OrderTrackingScreen extends StatefulWidget {
  final String orderId;

  const OrderTrackingScreen({super.key, required this.orderId});

  @override
  State<OrderTrackingScreen> createState() => _OrderTrackingScreenState();
}

class _OrderTrackingScreenState extends State<OrderTrackingScreen> {
  // **البثُّ يُبنى مرّةً واحدةً، لا في كلِّ `build`.** كان يُنشأُ داخلَ دالّةِ
  // البناءِ، فكلُّ `setState` — حرفٌ في حقلِ البحثِ، تبديلُ مُرشِّح، فتحُ
  // حوار — يُلغي مستمِعَ Firestore ويُنشئُ غيرَه. والبياناتُ لا تَختفي
  // (`StreamBuilder` يَحفظُ آخرَ لقطةٍ عبرَ إعادةِ الاشتراك) فلا يُرى شيء،
  // والكلفةُ حقيقيّة — **والأثرُ الأخطرُ أنّ `firstEventTimeout` تُستأنف**:
  // على وصلةٍ تَبدو قائمةً ولا تَنفُذ (بوّابةُ فندقٍ، وكيلٌ شفّاف) تُعادُ
  // مهلةُ العشرينَ ثانيةً مع كلِّ حرفٍ يُكتَب، فلا يُبلَغُ فرعُ الخطأِ ولا
  // زرُّ إعادتِه أبداً — وهو العطلُ بعينِه الذي وُجدت المهلةُ لأجلِه.
  // والقاعدةُ مقرَّرةٌ في `driver_tasks_screen` ومُنفَّذةٌ فيه وحدَه.
  //
  // وإعادةُ المحاولةِ كانت تَعتمدُ على ذلك الأثرِ الجانبيِّ عينِه، فصارت
  // صريحةً: تَصفيرُ الحقلِ يَجعلُ البناءَ التاليَ يَفتحُ بثّاً جديداً.
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _order;
  Stream<DocumentSnapshot<Map<String, dynamic>>> get _orderStream =>
      _order ??= FirebaseFirestore.instance
          .collection('orders')
          .doc(widget.orderId)
          .snapshots()
          .firstEventTimeout();

  void _reopenOrder() => setState(() => _order = null);

  final ZyiarahOrderService _orderService = ZyiarahOrderService();
  final ZyiarahCoreService _coreService = ZyiarahCoreService();
  final MapController _mapController = MapController();
  bool _ratingPromptShown = false;

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: Text("تتبع طلبك", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
          backgroundColor: const Color(0xFF660033),
          foregroundColor: Colors.white,
          elevation: 0,
          systemOverlayStyle: SystemUiOverlayStyle.light,
        ),
        body: StreamBuilder<DocumentSnapshot>(
          stream: _orderStream,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              // **ولا مَخرجَ كان من هذا الفرع**: شاشةُ تتبّعِ الطلبِ تُفتَحُ
              // وهي تَنتظرُ السائق، وكان الخطأُ نصّاً رمادِيّاً بلا زرّ —
              // يَتعافى بالمصادفةِ وحدَها حين يُعيدُ بناءً شيءٌ آخر.
              return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text("تعذّر تحميل بيانات الطلب",
                    style: TextStyle(color: Colors.grey)),
                TextButton(
                    onPressed: _reopenOrder,
                    child: const Text("إعادة المحاولة")),
              ]));
            }
            if (!snapshot.hasData || !snapshot.data!.exists) {
              return const Center(child: Text("الطلب غير موجود"));
            }

            final data = snapshot.data!.data() as Map<String, dynamic>;
            final status = data['status'] ?? 'pending';
            final clientLoc = data['location'] as GeoPoint?;
            final driverLoc = data['driver_location'] as GeoPoint?;

            // Trigger Rating Prompt if completed and not yet rated
            if (status == 'completed' && data['rating'] == null && !_ratingPromptShown && mounted) {
              _ratingPromptShown = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (ctx) => ZyiarahRatingDialog(
                    onSubmitted: (rating, comment, {reason, evidence}) async {
                      // الحوار يُغلق فوراً بعد الإرسال، فكان فشل الكتابة (انقطاع
                      // شبكة — الـ Transaction لا تعمل offline) يضيع صامتاً والعميل
                      // يظن تقييمه وصل. ننتظر النتيجة ونُظهر الخطأ ونعيد فتح
                      // فرصة التقييم بدل قفلها لبقية الجلسة.
                      // الرسول يُلتقط قبل الفجوة غير المتزامنة (قاعدة اللنت).
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await _orderService.submitOrderRating(
                          widget.orderId,
                          rating,
                          comment,
                          reason: reason,
                          evidence: evidence,
                        );
                      } catch (e) {
                        if (!mounted) return;
                        _ratingPromptShown = false;
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text('تعذّر إرسال التقييم — تحقّقي من اتصالكِ وأعيدي المحاولة'),
                            backgroundColor: Colors.red,
                          ),
                        );
                      }
                    },
                  ),
                );
              });
            }

            return Column(
              children: [
                Expanded(
                  flex: 3,
                  child: _buildLiveMap(clientLoc, driverLoc),
                ),
                Expanded(
                  flex: 4,
                  child: _buildDetailsPanel(data, status, driverLoc, clientLoc),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
  }

  Widget _buildLiveMap(GeoPoint? clientLoc, GeoPoint? driverLoc) {
    if (clientLoc == null) return const Center(child: Text("موقع الخدمة غير متوفر على الخريطة"));

    final clientLatLng = LatLng(clientLoc.latitude, clientLoc.longitude);
    final driverLatLng = driverLoc != null ? LatLng(driverLoc.latitude, driverLoc.longitude) : null;

    return FlutterMap(
      mapController: _mapController,
      options: MapOptions(
        initialCenter: driverLatLng ?? clientLatLng,
        initialZoom: 14.0,
      ),
      children: [
        zyiarahTileLayer(),
        // (تصميم Stitch) خط المسار بين السائق والعميل — كان في خريطة الإدارة
        // (map_screen.dart) وحدها؛ شاشة العميل كانت علامتين بلا خط بينهما.
        if (driverLatLng != null)
          PolylineLayer(
            polylines: [
              Polyline(
                points: [driverLatLng, clientLatLng],
                color: const Color(0xFF660033),
                strokeWidth: 3.0,
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            Marker(
              point: clientLatLng,
              width: 40,
              height: 40,
              child: const Icon(Icons.home, color: Color(0xFF1E293B), size: 35),
            ),
            if (driverLatLng != null)
              Marker(
                point: driverLatLng,
                width: 50,
                height: 50,
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(color: Color(0xFF660033), shape: BoxShape.circle, boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 4)]),
                      child: const Icon(Icons.directions_car, color: Colors.white, size: 20),
                    ),
                    const Icon(Icons.arrow_drop_down, color: Color(0xFF660033), size: 15),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildDetailsPanel(Map<String, dynamic> data, String status, GeoPoint? driverLoc, GeoPoint? clientLoc) {
    // «جاري حساب المسافة...» كانت تُعرض لكلِّ طلبٍ بلا موقعِ سائق — ومنه
    // طلبٌ لم يُسنَد بعد، فتنتظر العميلةُ حساباً لن يأتي. النصُّ يقول الآن
    // لماذا لا مسافة.
    //
    // والاسمُ المعروضُ ومَن يَبلُغُه الزرّانِ قرارٌ واحدٌ يُقرأُ مرّةً هنا
    // (`TrackingTeamView`) — فلا يَفترقُ الاسمُ في البطاقةِ عن الرقمِ في الزرّ.
    final team = TrackingTeamView.fromOrder(data);
    String distanceInfo;
    if (driverLoc != null && clientLoc != null) {
      double dist = _coreService.getDistanceInMeters(driverLoc.latitude, driverLoc.longitude, clientLoc.latitude, clientLoc.longitude);
      distanceInfo = "يبعد الفريق عنكِ: ${_coreService.getFormattedDistance(dist)}";
    } else if (team.name == null) {
      distanceInfo = "بانتظار تعيين الفريق";
    } else if (status == 'completed') {
      distanceInfo = "اكتملت الخدمة";
    } else {
      distanceInfo = "موقع الفريق يظهر عند انطلاقه إليكِ";
    }

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.only(topLeft: Radius.circular(30), topRight: Radius.circular(30)),
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 15, offset: Offset(0, -5))],
      ),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Expanded + ellipsis: كان العمودُ بلا قيدٍ بجوارِ المؤقّتِ
                  // وزرَّي التواصل، فنصُّ مسافةٍ طويلٌ يَفيضُ على شاشةٍ ضيّقة.
                  Expanded(
                    child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("حالة الطلب",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.tajawal(fontWeight: FontWeight.bold, fontSize: 18, color: const Color(0xFF1E293B))),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(
                            child: Text(distanceInfo,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Color(0xFF660033), fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                          _buildStaleStatus(data),
                        ],
                      ),
                    ],
                  ),
                  ),
                  if (status == 'in_progress')
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      // (#43) المدّة المنقضية الحيّة من مرساة البدء الخادميّة start_time.
                      if (data['start_time'] is Timestamp)
                        StreamBuilder<Duration>(
                          stream: ZyiarahCoreService().elapsedSinceStream(
                              (data['start_time'] as Timestamp).toDate()),
                          builder: (context, snap) => Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: Text(
                              ZyiarahCoreService.formatElapsed(
                                  snap.data ?? Duration.zero),
                              style: GoogleFonts.tajawal(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: const Color(0xFF660033)),
                            ),
                          ),
                        ),
                      const SizedBox(
                        width: 28, height: 28,
                        child: CircularProgressIndicator(
                            strokeWidth: 3, color: Color(0xFF660033)),
                      ),
                    ]),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    // (تصميم Stitch) محادثة واتساب بجانب الاتصال.
                    IconButton(
                      tooltip: 'محادثة واتساب',
                      onPressed: () {
                        // رقمٌ يُطلَبُ فعلاً أو لا رقم: النائبُ `000000000`
                        // لا يَبلغُ الرابط (القاعدةُ في `TrackingTeamView`).
                        final contact = team.contact;
                        if (contact != null) {
                          _whatsappDriver(contact.phone, contact.who);
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('عذراً، رقم الفريق غير متوفر حالياً')),
                          );
                        }
                      },
                      icon: const CircleAvatar(backgroundColor: Color(0xFF25D366), child: Icon(Icons.chat_rounded, color: Colors.white, size: 20)),
                    ),
                    IconButton(
                      tooltip: 'اتصال مباشر',
                      onPressed: () {
                        final contact = team.contact;
                        if (contact != null) {
                          _callDriver(contact.phone, contact.who);
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('عذراً، رقم اتصال الفريق غير متوفر حالياً')),
                          );
                        }
                      },
                      icon: const CircleAvatar(backgroundColor: Colors.green, child: Icon(Icons.phone, color: Colors.white, size: 20)),
                    ),
                  ]),
                ],
          ),
          const SizedBox(height: 25),
          _buildStepper(status, data),
          const Divider(height: 40),
          _buildDriverInfo(data, team),
          const SizedBox(height: 20),
          _buildServiceSummary(data),
        ],
      ),
    );
  }

  Widget _buildStepper(String currentStatus, Map<String, dynamic> data) {
    const steps = TrackingSteps.steps;
    final uiIndex = TrackingSteps.indexFor(currentStatus);

    return Column(
      children: List.generate(steps.length, (index) {
        final step = steps[index];
        final isActive = index <= uiIndex;
        final isCurrent = index == uiIndex && currentStatus != 'completed';
        final isLast = index == steps.length - 1;
        final at = TrackingSteps.timeFor(index, data);

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                Container(
                  width: 25,
                  height: 25,
                  decoration: BoxDecoration(color: isActive ? Colors.green : Colors.grey.shade300, shape: BoxShape.circle),
                  child: Icon(isActive ? Icons.check : step.icon, color: Colors.white, size: 14),
                ),
                if (!isLast) Container(width: 2, height: 35, color: index < uiIndex ? Colors.green : Colors.grey.shade200),
              ],
            ),
            const SizedBox(width: 15),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                        child: Text(
                          step.label,
                          style: GoogleFonts.tajawal(
                            fontSize: 14,
                            fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                            color: isActive ? const Color(0xFF1E293B) : Colors.grey,
                          ),
                        ),
                      ),
                      if (isCurrent)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF660033).withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text('نشط الآن',
                              style: GoogleFonts.tajawal(
                                  fontSize: 10, fontWeight: FontWeight.bold, color: const Color(0xFF660033))),
                        ),
                    ]),
                    // (تصميم Stitch) طابع كل مرحلة من حقول الطلب الخادميّة.
                    if (isActive && at != null)
                      Text(TrackingSteps.timeLabel(at),
                          style: GoogleFonts.tajawal(fontSize: 11, color: Colors.grey)),
                  ],
                ),
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _buildDriverInfo(Map<String, dynamic> data, TrackingTeamView team) {
    final contactNote = team.contactNote;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.grey.shade100)),
      child: Row(
        children: [
          const CircleAvatar(radius: 25, backgroundColor: Colors.amber, child: Icon(Icons.person, color: Colors.white, size: 30)),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(team.title, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                Text(team.name ?? "لم يُعيَّن فريق بعد",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                // الزرّانِ أعلاه قد يَبلُغانِ سائقَ الرحلةِ لا الفريقَ المكتوبَ
                // هنا (العاملاتُ بلا جوّالات) — فيُقالُ مَن يَرِنُّ هاتفُه.
                if (contactNote != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.phone_in_talk_rounded, size: 12, color: Color(0xFF660033)),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(contactNote,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF660033))),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          // **لا نجمةَ بلا تقييم.** كان الاحتياطُ `?? 5.0` يعرض «★ 5.0» لكلِّ
          // سائق — ولا شيءَ في المستودع كان يكتب `driver_rating_avg` أصلاً،
          // فالرقمُ مختلَقٌ دائماً لا أحياناً. (نفسُ عائلة «تقييمك 4.9».)
          // الخادمُ يختمه الآن عند الإسناد من مستند السائق متى وُجد فعلاً.
          if (_ratingOf(data) != null)
            Column(
              children: [
                const Icon(Icons.star, color: Colors.amber, size: 18),
                Text(
                  _ratingOf(data)!.toStringAsFixed(1),
                  style: GoogleFonts.tajawal(
                      fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ],
            ),
        ],
      ),
    );
  }


  /// تقييمُ السائق على الطلب، أو `null` إن لم يُختم. صفرٌ أو قيمةٌ تالفة =
  /// لا تقييم، لا «0.0 ★».
  static double? _ratingOf(Map<String, dynamic> data) {
    final v = data['driver_rating_avg'];
    final d = v is num ? v.toDouble() : double.tryParse('$v');
    if (d == null || !d.isFinite || d <= 0) return null;
    return d;
  }

  Widget _buildServiceSummary(Map<String, dynamic> data) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("ملخص الخدمة", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold, fontSize: 16)),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text("نوع الخدمة", style: TextStyle(color: Colors.grey)),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                  (data['service_name'] ?? data['service_type'] ?? "-")
                      .toString(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text("المبلغ", style: TextStyle(color: Colors.grey)),
            Text(clientOrderAmountLabel(data), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
          ],
        ),
      ],
    );
  }

  /// شارةُ «اتصال ضعيف» — **حيث يُنتظَرُ موقعٌ وحدَه**. كانت تُرسَمُ لكلِّ
  /// حالةٍ متى قَدُمَ آخرُ موقع، فتَبقى طوالَ الخدمةِ بعدَ أن أنزلَت سيّارةُ
  /// النقلِ العاملةَ وسَكتَت بالتصميم. القاعدةُ في `trackingWeakSignal`.
  Widget _buildStaleStatus(Map<String, dynamic> data) {
    if (trackingWeakSignal(data, now: DateTime.now())) {
      return Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.orange.shade200)),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off, size: 10, color: Colors.orange),
            SizedBox(width: 4),
            Text("اتصال ضعيف", style: TextStyle(fontSize: 10, color: Colors.orange, fontWeight: FontWeight.bold)),
          ],
        ),
      );
    }
    return const SizedBox();
  }

  /// **فتحُ تطبيقٍ خارجيٍّ — ورسالةُ الفشلِ لم تَكُن تَظهرُ أبداً.**
  ///
  /// الزرّانِ هنا (واتساب السائقِ والاتصالُ به) كانا يَنادِيانِ `launchUrl`
  /// **بلا `try`**، والنداءُ مُسقَطٌ من `onPressed`: فـ`launchUrl` تَرمي
  /// `PlatformException` حين يَتعذّرُ الفتحُ — و`canLaunchUrl` الصادقةُ لا
  /// تَضمنُ نجاحَها — فيَخرُجُ الرميُ إلى لا أحد، **ولا يُنفَّذُ سطرُ الرسالةِ
  /// المكتوبُ تحتَه**: تَضغطُ فلا يَحدثُ شيءٌ ولا تُقالُ كلمة، على الشاشةِ
  /// التي تَفتحُها لتَصِلَ إلى سائقِها. و`_callDriver` كانت `void … async`،
  /// أي **لا يُمكِنُ انتظارُها بالبناء** فالرميُ غيرُ مُعالَجٍ حتماً.
  ///
  /// والقاعدةُ قائمةٌ في سطحَين: `_openExternalUrl` في `driver_dashboard`
  /// و`profile_screen` كلتاهما `try { ok = await launchUrl(…) } catch { ok =
  /// false }` ثمّ تُخبِرُ. فهذه نسختُها الثالثةُ لا صياغةٌ جديدة.
  Future<void> _openExternal(Uri uri, String failMessage) async {
    bool ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[tracking] launch failed: $e');
      ok = false;
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(failMessage)));
    }
  }

  /// `who` صاحبُ الرقمِ («الفريق» أو «سائق الرحلة») — فرسالةُ التعذّرِ تُسمّي
  /// رقمَ مَن هو، ولا تَقولُ «رقم الفريق» عن رقمِ السائق.
  Future<void> _whatsappDriver(String phone, String who) async {
    final number = whatsappNumber(phone);
    if (number.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذّر فتح واتساب — رقم $who: $phone')));
      }
      return;
    }
    await _openExternal(Uri.parse('https://wa.me/$number'),
        'تعذّر فتح واتساب — رقم $who: $phone');
  }

  Future<void> _callDriver(String phone, String who) async {
    await _openExternal(
        Uri.parse('tel:$phone'), 'تعذّر فتح الاتصال — رقم $who: $phone');
  }
}
