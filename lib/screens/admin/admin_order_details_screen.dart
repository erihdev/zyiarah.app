import 'package:flutter/material.dart';
import 'package:zyiarah/utils/ksa_instant.dart';
import 'package:zyiarah/utils/booking_fields.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:zyiarah/services/firebase_service.dart';
import 'package:zyiarah/utils/terrain_surcharge.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:zyiarah/widgets/service_meta_view.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:url_launcher/url_launcher.dart';
import 'package:zyiarah/services/audit_service.dart';
import 'package:zyiarah/services/order_service.dart';
import 'package:zyiarah/services/zyiarah_core_services.dart';
import 'package:zyiarah/utils/status_util.dart';
import '../../utils/order_lifecycle.dart';
import '../../utils/refund_notice.dart';
import 'package:zyiarah/screens/map_screen.dart';
import 'package:zyiarah/utils/net_timeout.dart';
import 'package:zyiarah/utils/phone_format.dart';
import 'package:zyiarah/utils/price_review.dart';
import 'package:zyiarah/utils/cancel_refund_notice.dart';
import 'package:zyiarah/utils/home_packages.dart';
import 'package:zyiarah/utils/transport_ride.dart';
import 'package:zyiarah/utils/time_format.dart';

class AdminOrderDetailsScreen extends StatefulWidget {
  final String orderId;

  const AdminOrderDetailsScreen({super.key, required this.orderId});

  @override
  State<AdminOrderDetailsScreen> createState() => _AdminOrderDetailsScreenState();
}

class _AdminOrderDetailsScreenState extends State<AdminOrderDetailsScreen> {
  final FirebaseFirestore _db = FirebaseFirestore.instance;
  final ZyiarahOrderService _orderService = ZyiarahOrderService();
  bool _isLoading = true;
  bool _fetchError = false; // تمييز فشل التحميل عن الطلب غير الموجود
  Map<String, dynamic>? _orderData;

  String _currentStatus = 'pending';
  String? _selectedDriverId;
  String? _selectedDriverName;
  // موعد الزيارة القابل للتعديل من قِبل الأدمن — مبدئياً من service_date للطلب.
  DateTime? _editedSchedule;
  List<Map<String, dynamic>> _drivers = [];
  bool _isLoadingDrivers = true;

  // Canonical set of statuses the admin may set manually. The order's *actual*
  // current status (e.g. scheduled / on_the_way / pending_admin_approval / accepted
  // from the Direct Dispatch flow) is always merged in below so the dropdown never
  // throws an assertion when the value isn't in this base list.
  // 'assigned' حُذفت من الخيارات اليدوية عمداً: قواعد Firestore لا تسمح للسائق
  // بتقديمها (scheduled→on_the_way فقط) فاختيارها يجمّد الطلب على السائق بلا
  // مخرج إلا عودة الأدمن. طلبٌ حالته 'assigned' أصلاً يُدمج في القائمة أدناه
  // للعرض، وإسنادُ سائقٍ له يقدّمه إلى scheduled في مسار الحفظ.
  final List<String> _baseStatuses = [
    'pending', 'under_review', 'scheduled', 'accepted',
    'on_the_way', 'in_progress', 'completed', 'cancelled',
  ];

  /// المجموعة التي جاء منها المستند (orders أو maintenance_requests) — كل
  /// الكتابات المباشرة تستهدفها، والنداءات الخادمية للطلبات فقط.
  String _srcCollection = 'orders';

  /// أرشيف الصيانة مجمّد بالقواعد (allow update: if false — أرشيف للقراءة فقط)،
  /// فأي حفظ عليه محكوم بالرفض مهما فعل العميل — نعرضه للقراءة فقط بدل زرّ
  /// حفظ يفشل دوماً برسالة تلوم الاتصال.
  bool get _isMaintenanceArchive => _srcCollection == 'maintenance_requests';

  /// قراءة الطلبات متاحة لكل الأدوار الإدارية بينما تعديلها حكر على مديري
  /// الطلبات (firestore.rules) — المحاسب/التسويق يصلون هنا عبر البحث والروابط
  /// العميقة فكانت اللوحة تَعِدهم بحفظٍ مصيره الرفض. الافتراض «عرض فقط» حتى
  /// يثبت الدور (كما تجلبه AdminDashboardScreen).
  bool _canEditOrders = false;

  /// قيد اعتماد مبلغٍ موسوم — يمنع نقرتين متتاليتين.
  bool _approvingPrice = false;

  Future<void> _fetchAdminRole() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final role = await ZyiarahFirebaseService().getUserRole(user.uid);
      if (mounted) {
        setState(() => _canEditOrders =
            ['admin', 'super_admin', 'orders_manager'].contains(role));
      }
    } catch (_) {
      // تعذّر جلب الدور ⇒ نُبقي «عرض فقط» — أسلم من إظهار زرٍّ سيُرفض حفظه.
    }
  }

  List<String> get _statuses => [
        ..._baseStatuses,
        if (!_baseStatuses.contains(_currentStatus)) _currentStatus,
      ];
  
  String _getStatusText(String status) {
    return ZyiarahStatus.getOrderStatus(status)['text'];
  }

  @override
  void initState() {
    super.initState();
    _fetchAdminRole();
    _fetchOrder();
  }

  Future<void> _fetchOrder() async {
    if (mounted) setState(() { _isLoading = true; _fetchError = false; });
    try {
      final doc = await _db.collection('orders').doc(widget.orderId).get().timeout(kNetCallTimeout);

      // Try maintenance collection if not in orders
      DocumentSnapshot? finalDoc = doc;
      if (!finalDoc.exists) {
        finalDoc = await _db.collection('maintenance_requests').doc(widget.orderId).get().timeout(kNetCallTimeout);
        // كل الكتابات أدناه كانت تستهدف orders دائماً — حفظ تعديلٍ على طلب صيانة
        // كان يرمي not-found بصمت. نتتبع المجموعة المصدر ونكتب عليها هي.
        if (finalDoc.exists) _srcCollection = 'maintenance_requests';
      }

      if (finalDoc.exists && mounted) {
        final data = finalDoc.data() as Map<String, dynamic>;
        
        // Unified field extraction with fallbacks
        String? phone = data['user_phone'] ?? data['userPhone'] ?? data['client_phone'];
        String? name = data['client_name'] ?? data['userName'];
        
        // If phone/name is missing in order doc, fetch from user profile
        final userId = data['client_id'] ?? data['userId'];
        if (userId != null && (phone == null || name == null)) {
          try {
            final userDoc = await _db.collection('users').doc(userId).get().timeout(kNetCallTimeout);
            if (userDoc.exists) {
              final userData = userDoc.data() as Map<String, dynamic>;
              phone ??= userData['phone'];
              name ??= userData['name'];
            }
          } catch (e) {
             debugPrint("Error fetching fallback user data: $e");
          }
        }

        if (!mounted) return;
        setState(() {
          _orderData = {
            ...data,
            'user_phone': phone,
            'client_name': name,
          };
          _currentStatus = _orderData?['status'] ?? 'pending';
          _selectedDriverId = _orderData?['driver_id'];
          _selectedDriverName = _orderData?['assigned_driver'];
          final sd0 = _orderData?['service_date'];
          _editedSchedule = sd0 is Timestamp ? sd0.toDate() : null;
          _isLoading = false;
        });
        _fetchDrivers();
      } else if (mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      if (mounted) setState(() { _isLoading = false; _fetchError = true; });
    }
  }

  Future<void> _fetchDrivers() async {
    try {
      // **كل السائقين النشطين** — كان الفلتر يُخفي أي سائق له طلب نشط بأي تاريخ،
      // فمع حجوزات الباقات المسبقة (أيام مقدماً) تُفرَّغ القائمة كلها ويستحيل
      // الإسناد. فحص التعارض الحقيقي **زمنيّ النطاق وذرّي** في الخادم
      // (approveAndAssignOrder/rescheduleAssignedOrder) ويرفض برسالة واضحة —
      // القائمة للعرض، والخادم هو الحارس.
      final snapshot = await _db
          .collection('drivers')
          .where('is_active', isEqualTo: true)
          .get().timeout(kNetCallTimeout);

      if (mounted) {
        setState(() {
          _drivers = snapshot.docs
              .map((doc) => {
                    'id': doc.id,
                    'name': doc.data()['name'] ?? 'بدون اسم',
                    // زر «اتصال بالسائق» عند العميل يقرأ driver_phone من الطلب —
                    // بدونه يظهر «رقم اتصال السائق غير متوفر» في المسار المباشر.
                    'phone': doc.data()['phone'] ?? '',
                  })
              .toList();
          _isLoadingDrivers = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingDrivers = false);
    }
  }

  Future<void> _updateOrder() async {
    // حارس دفاعي: زرّ الحفظ مخفيّ أصلاً في الحالتين، لكن أي مسار استدعاء آخر
    // يجب ألا يصل لكتابةٍ محكومةٍ بالرفض في القواعد.
    if (_isMaintenanceArchive) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('أرشيف صيانة — للقراءة فقط، لا يمكن التعديل'),
          backgroundColor: Colors.red));
      return;
    }
    if (!_canEditOrders) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('ليست لديك صلاحية تعديل الطلبات — هذه العملية لمديري الطلبات فقط'),
          backgroundColor: Colors.red));
      return;
    }
    // حفظُ «ملغي» على طلبٍ مدفوعٍ يُودِعُ المبلغَ في محفظةِ العميلةِ تلقائياً
    // (`creditCancelledRefund`) ولا يَستردُّ إلى البطاقة — وكان ذلك يَجري من
    // قائمةٍ منسدلةٍ وزرِّ حفظٍ بلا كلمة. القاعدةُ واحدةٌ مع حوارِ العميلة:
    // `cancel_refund_notice.dart`.
    if (_currentStatus == 'cancelled' &&
        (_orderData?['status'] ?? 'pending') != 'cancelled') {
      final notice = cancelRefundNotice(
        isPaid: _orderData?['is_paid'] == true,
        paymentMethod: _orderData?['payment_method'] as String?,
        amount: (_orderData?['amount'] as num?)?.toDouble(),
      );
      final line = cancelRefundAdminText(notice);
      if (line.isNotEmpty) {
        final go = await showDialog<bool>(
          context: context,
          builder: (ctx) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('تأكيد إلغاء الطلب'),
              content: Text(line),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('تراجع')),
                ElevatedButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white),
                    child: const Text('إلغاء الطلب')),
              ],
            ),
          ),
        );
        if (go != true || !mounted) return;
      }
    }
    setState(() => _isLoading = true);
    try {
      // **لا كتابةَ فوقَ حالةٍ لم يَرَها المدير** (تجربة 2026-10-24): الشاشةُ
      // تَقرأُ الطلبَ مرّةً عند فتحِها، والسائقُ يُكمِلُ والصفحةُ مفتوحة —
      // فكانت «مجدول» على الشاشةِ والطلبُ «مكتمل» فعلاً، و«حفظ التعديلات»
      // يَكتبُ `{'status': 'scheduled'}` فيُعيدُ مكتملاً إلى مهامِّ السائق
      // (وملغىً أو مُسترَدّاً إلى النشاط). فقبلَ أيِّ كتابة: قراءةٌ طازجة،
      // وإن تغيّرت الحالةُ أو السائقُ من جهةٍ أخرى نُعيدُ التحميلَ ولا نَكتب.
      final fresh = await _db
          .collection(_srcCollection)
          .doc(widget.orderId)
          .get()
          .timeout(kNetCallTimeout);
      final Map<String, dynamic>? freshData = fresh.data();
      if (freshData != null &&
          (freshData['status'] != _orderData?['status'] ||
              freshData['driver_id'] != _orderData?['driver_id'])) {
        if (mounted) setState(() => _isLoading = false);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('تغيّر الطلب من جهةٍ أخرى — صار «'
                  '${_getStatusText((freshData['status'] ?? '').toString())}». '
                  'أُعيد تحميله؛ راجِع ثم احفظ.'),
              backgroundColor: Colors.orange.shade800));
        }
        await _fetchOrder();
        return;
      }
      // ما بعدَ القراءةِ الطازجةِ يَستعملُ `context` (رسائلُ المنعِ أدناه).
      if (!mounted) return;
      final bool isNewAssignment = _selectedDriverId != null &&
          _selectedDriverId != _orderData?['driver_id'];
      final String oldStatus = _orderData?['status'] ?? 'pending';

      if (_currentStatus == 'cancelled' && oldStatus != 'cancelled') {
        // Route through the unified cancel so the refund flag (needs_refund),
        // driver release (freeDriverOnOrderCancel) and notifications all fire.
        // A direct status write would skip every side-effect (silent no-refund).
        await _orderService.cancelOrder(widget.orderId, cancelledBy: 'admin');
      } else if (_currentStatus == 'completed' && oldStatus != 'completed') {
        // Unified completion: server rewards + driver release + end_time. Reads the
        // OLD status (we don't pre-write) so updateOrderStatus doesn't early-return.
        await _orderService.updateOrderStatus(
          widget.orderId,
          'completed',
          driverId: _selectedDriverId,
          adminOverride: true, // إكمال يدوي إداري — يتجاوز فرض التسلسل
        );
      } else {
        final sd = _orderData?['service_date'];
        final DateTime? originalSchedule = sd is Timestamp ? sd.toDate() : null;
        final bool scheduleChanged =
            _editedSchedule != null && _editedSchedule != originalSchedule;
        final DateTime? effectiveSchedule = _editedSchedule ?? originalSchedule;

        // **لا موعدَ في الماضي** — موضعٌ واحدٌ قبلَ الفرعَين (النداءُ الخادميُّ
        // والكتابةُ المباشرة)، فكلاهما يَقرأُ `_editedSchedule` من هنا. ومُنتقي
        // التاريخِ محدودٌ أعلاه كذلك؛ هذا الفحصُ هو ما يَحمي من حالةٍ قديمةٍ
        // بقيت في `_editedSchedule` عبرَ منتصفِ الليل، والخادمُ يَرفضُ بالنصِّ
        // نفسِه على أيِّ حال.
        if (scheduleChanged && !serviceDateAllowed(_editedSchedule!)) {
          if (mounted) setState(() => _isLoading = false);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(kPastServiceDateRefusal),
              backgroundColor: Colors.red));
          return;
        }

        final bool isOrdersDoc = _srcCollection == 'orders';

        // هل هذا إسنادٌ ابتدائيّ؟ القسمة على **وجود سائق** لا على الحالة وحدها:
        // طلبٌ بلا driver_id في حالةِ ما قبل الإسناد = ابتدائيّ (approveAndAssign)،
        // وطلبٌ يحمل سائقاً وهو نشط = إعادة إسناد/جدولة (reschedule).
        final bool hasDriverNow =
            (_orderData?['driver_id'] ?? '').toString().isNotEmpty;
        final bool isInitialAssign = isOrdersDoc &&
            _selectedDriverId != null &&
            !hasDriverNow &&
            kPreDispatchStatuses.contains(_currentStatus);

        // (#9) إسناد سائق **بلا موعد**: كان يمرّ من المسار المباشر متجاوزاً فحص
        // التعارض الذرّي بأكمله — نوقفه ونطلب الموعد أولاً. وكان الشرط مقصوراً
        // على pending، فطلبٌ under_review/awaiting_payment يُسنَد بلا موعدٍ أصلاً.
        if (isInitialAssign && effectiveSchedule == null) {
          if (mounted) setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('حدد موعد الزيارة أولاً قبل إسناد الكادر'),
              backgroundColor: Colors.red));
          return;
        }

        // **ولا سائقَ لطلبٍ غيرِ مدفوع** — الخادمُ هو الحارس
        // (`approveAndAssignOrder` يَرفضُ بالنصِّ نفسِه)، وهذا الفحصُ يُخبرُ
        // الأدمنَ قبلَ دورةِ الشبكةِ لا بدلاً منه. وسببُ وجودِه أنّ
        // `pending` بلا دفعٍ هي الحالةُ الطبيعيّةُ **قبلَ** الدفع، فالطلبُ
        // يَظهرُ في الرادارِ ثوانيَ بعدَ نقرِ الدفعِ وقبلَ وصولِه (وتمارا
        // ساعات) — وإسنادُه يُخرجُه من مكنسةِ الإلغاءِ إلى الأبد ويَشغلُ
        // سائقاً بلا أن يَستهلكَ سعة. التفصيلُ في `order_lifecycle.dart`.
        if (isInitialAssign && !orderPaidForDispatch(_orderData?['is_paid'])) {
          if (mounted) setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(kUnpaidDispatchRefusal),
              backgroundColor: Colors.red));
          return;
        }

        // (#22) الإسناد الابتدائي (طلب pending + سائق + موعد) يمرّ عبر approveAndAssignOrder
        // الذي يعيد فحص التعارض **داخل معاملة** فيمنع الحجز المزدوج عند إسناد مديرَين نفس
        // السائق لفترتين متداخلتين معاً — بدل كتابة driver_id مباشرةً بلا فحص ذرّي. الدالة
        // تكتب status/driver/service_date/scheduled_at/booking من scheduledIso (أكمل من المباشر).
        if (isInitialAssign && effectiveSchedule != null) {
          await FirebaseFunctions.instance
              .httpsCallable('approveAndAssignOrder')
              .call({
            'orderId': widget.orderId,
            'driverId': _selectedDriverId,
            'scheduledIso': effectiveSchedule.toIso8601String(),
          });
          if (mounted) setState(() => _currentStatus = 'scheduled');
        } else if (isOrdersDoc &&
            hasDriverNow &&
            // 'assigned' كانت خارج القائمة فتُعدَّل زيارتها بالكتابة المباشرة
            // متجاوزةً فحص التعارض — وهي حالة نشطة يحملها السائق في كل الشاشات.
            kActiveAssignedStatuses.contains(_orderData?['status']) &&
            (scheduleChanged || isNewAssignment)) {
          // (#23/D) طلب مُسنَد نشط: إعادة جدولة و/أو إعادة إسناد لسائق آخر — كلاهما عبر
          // rescheduleAssignedOrder الذرّي (يعيد فحص تعارض السائق **المستهدَف** داخل معاملة،
          // مستثنياً هذا الطلب) بدل كتابة service_date/driver_id مباشرةً بلا فحص فيُحجَز
          // السائق لمهمتين متداخلتين. السائق القديم عند التبديل يحرّره freeOldDriverOnReassign.
          await FirebaseFunctions.instance
              .httpsCallable('rescheduleAssignedOrder')
              .call({
            'orderId': widget.orderId,
            if (scheduleChanged) 'scheduledIso': _editedSchedule!.toIso8601String(),
            if (isNewAssignment) 'newDriverId': _selectedDriverId,
          });
          // تغيّر الحالة (إن وُجد) يُكتب مباشرةً — لا يمسّ الموعد/السائق.
          if (_currentStatus != (_orderData?['status'] ?? '')) {
            await _db
                .collection('orders')
                .doc(widget.orderId)
                .update({'status': _currentStatus});
          }
        } else {
          // المسار المباشر: تغيير حالة، أو تعديل موعد بلا سائق، أو مستند صيانة.
          // تعديل الموعد يُطبَّق بصرف النظر عن السائق (كان محبوساً بشرطه).
          // الحالةُ تُكتَبُ حين غيّرها المدير وحدَه — لا إعادةُ كتابةٍ لما قرأه.
          final Map<String, dynamic> updatePayload = {
            if (_currentStatus != oldStatus) 'status': _currentStatus,
          };
          if (scheduleChanged) {
            // ساعةُ الحائطِ التي اختارَها الأدمنُ تُقرأُ **رياضاً**، كما
            // يَقرأُ `parseKsaIso` الـ`scheduledIso` في الفرعِ الخادميِّ
            // أعلاه — فالفرعانِ لم يَعودا يَفترقانِ على جهازٍ خارجَ +03.
            final ts = Timestamp.fromDate(ksaInstantOf(_editedSchedule!));
            updatePayload['service_date'] = ts;
            updatePayload['scheduled_at'] = ts;
            // (#7/#22) حقول الحجز المشتقة يقرؤها عدّ السعة والتذكيرات — تركُها
            // على اليوم القديم كان يستهلك سعة يومٍ لم يعد للطلب، ويُذكّر بموعدٍ
            // مضى. القاعدة في `utils/booking_fields.dart` (كانت إنلاين هنا
            // وحدها، ولوحة الويب لا تكتبها إطلاقاً) — ساعة الحائط التي اختارها
            // الأدمن، وهي ما يفهمه `parseKsaIso` خادمياً من `scheduledIso`.
            updatePayload.addAll(rescheduleDerivedFields(_editedSchedule!));
          }
          // **لا يُكتب سائقٌ من هنا أبداً.** كان هذا الفرع يكتب
          // driver_id/driver_name/driver_phone/assigned_at مباشرةً لكلّ حالةٍ لا
          // يقبلها الخادم، والقواعد تمنح isOrdersManager() تحديثاً كاملاً فتمرّ
          // الكتابة — فيتجاوز الإسنادُ فحصَ الأهليّة بأكمله
          // (isAssignableDriver) وفحصَ التعارض الذرّي معاً. ومستندُ سائقٍ بلا
          // حساب دخول يُخفي الطلب المدفوع عن الجميع: القواعد وتطبيق السائق
          // يربطان الرؤية بـauth.uid == driver_id، فيُبلَّغ العميل أنّ سائقاً
          // أُسنِد ولا يراه أحد. والقائمة تعرض كلّ سائق نشط **بقصد** («القائمة
          // للعرض، والخادم هو الحارس») — فنقضُ الشقّ الثاني يُسقط القاعدة كلها.
          //
          // المسارانِ الخادميّان يقسمان الفضاء كاملاً: ما قبل الإسناد بلا سائق
          // → approveAndAssignOrder، ونشطٌ يحمل سائقاً → rescheduleAssignedOrder.
          // فإن بقي اختيارُ سائقٍ لا يقبله أيٌّ منهما (حالةٌ جديدة مثلاً) نُخبر
          // المدير صراحةً بدل تجاهلٍ صامت أو كتابةٍ غير محروسة.
          if (isNewAssignment && isOrdersDoc) {
            if (mounted) setState(() => _isLoading = false);
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(
                    'لا يمكن إسناد كادر لطلب بحالة «$_currentStatus» من هنا — '
                    'اعتمد الطلب أولاً أو استعمل إعادة الجدولة'),
                backgroundColor: Colors.red));
            return;
          }
          // (#10) الكتابة على المجموعة المصدر — مستند صيانة كان يُكتب على orders
          // فيرمي not-found بصمت ويظن الأدمن أن التعديل حُفظ. (لاحقاً جمّدت
          // القواعد maintenance_requests نهائياً، فصارت الشاشة تعرض الأرشيف
          // للقراءة فقط ولا يصل هذا المسار إلا لمستندات orders.)
          if (updatePayload.isNotEmpty) {
            await _db
                .collection(_srcCollection)
                .doc(widget.orderId)
                .update(updatePayload);
          }
        }
      }

      // 3. Audit: dedicated assignment entry when driver changes
      if (isNewAssignment) {
        await ZyiarahAuditService().logAction(
          action: ZyiarahAuditService.actionAssignDriver,
          targetId: widget.orderId,
          details: {
            'order_code': _orderData?['code'] ?? widget.orderId.substring(0, 8),
            'driver_id': _selectedDriverId!,
            'driver_name': _selectedDriverName ?? '',
          },
        );
        // ملاحظة: لا نُرسل إشعار تعيين يدوياً — كتابة driver_id أعلاه تُطلق المُشغّل
        // الخادمي notifyDriverOnAssignment الذي يُشعِر السائق (push + سجل). كان
        // الاستدعاء الصريح هنا يُنتج إشعاراً ثانياً مكرّراً بنص مختلف.
      }

      // 5. Always log the status update
      await ZyiarahAuditService().logAction(
        action: ZyiarahAuditService.actionUpdateOrderStatus,
        targetId: widget.orderId,
        details: {
          'order_code': _orderData?['code'] ?? widget.orderId.substring(0, 8),
          'new_status': _currentStatus,
          'old_status': _orderData?['status'] ?? 'pending',
          'assigned_driver': _selectedDriverName ?? 'None',
        },
      );

      // نُحدّث _orderData من الخادم بعد الحفظ. بدونه يبقى driver_id/status قديماً في
      // الذاكرة، فحفظٌ ثانٍ يحسب isNewAssignment=true مجدداً فيُعيد كتابة driver_id
      // (يُطلق إشعار تعيين مكرّراً) ويُضيف سجلّ تدقيق مكرّراً في كل ضغطة.
      await _fetchOrder();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            isNewAssignment
                ? 'تم تعيين ${_selectedDriverName ?? "الكادر"} وإرسال إشعار فوري ✅'
                : 'تم حفظ تعديلات الطلب بنجاح ✅',
          ),
          backgroundColor: Colors.green,
        ));
      }
    } catch (e) {
      if (mounted) {
        // رسالة الخادم عند رفض الإسناد الذرّي (السائق مشغول/اعتُمد من مدير آخر) بدل رسالة عامة.
        // رفض القواعد (permission-denied) كان يسقط في «تحقق من اتصالك» فيلوم
        // الشبكة ويدفع الأدمن لإعادة محاولةٍ عبثية — نُسمّيه باسمه، ونُظهر نصّ
        // الخطأ الفعلي لبقية الحالات (مثل «الطلب غير موجود») بدل إخفائه.
        final String msg;
        if (e is FirebaseFunctionsException && (e.message ?? '').trim().isNotEmpty) {
          msg = e.message!.trim();
        } else if (e is FirebaseException && e.code == 'permission-denied') {
          msg = 'ليست لديك صلاحية تعديل الطلبات — هذه العملية لمديري الطلبات فقط';
        } else {
          msg = 'فشل تحديث الطلب: ${e.toString().replaceFirst('Exception: ', '')}';
        }
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(msg),
          backgroundColor: Colors.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// يفتح منتقي التاريخ ثم الوقت (بثيم العلامة #660033) لتعديل موعد الزيارة.
  Future<void> _pickSchedule() async {
    final DateTime base = _editedSchedule ?? DateTime.now();
    const brand = Color(0xFF660033);

    final DateTime? pickedDate = await showDatePicker(
      context: context,
      initialDate: base,
      // **بدايةُ يومِ الرياضِ** لا «أمس». كان الحدُّ
      // `DateTime.now().subtract(const Duration(days: 1))` — يُجيزُ أمسَ
      // صريحاً، وموعدٌ ماضٍ يَخرُجُ من مكنسةِ الإسنادِ (‎−١٣س) ومن الاستردادِ
      // الآليِّ (‎−٢٤س..−١س) ومن التذكير. ويومُ الرياضِ لا يومُ الجهاز، لأنّ
      // `parseKsaIso` تَقرأُ ما يُرسَلُ رياضاً. التفصيلُ في
      // `utils/order_lifecycle.dart`.
      firstDate: ksaTodayWall(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: Theme.of(ctx).colorScheme.copyWith(primary: brand),
        ),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
    );
    if (pickedDate == null || !mounted) return;

    final TimeOfDay? pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: Theme.of(ctx).colorScheme.copyWith(primary: brand),
        ),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
    );
    if (pickedTime == null || !mounted) return;

    setState(() {
      _editedSchedule = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
    });
  }

  /// Calls a Moyasar admin Cloud Function (refund / void / capture).
  Future<void> _moyasarOperation({
    required String functionName,
    required String label,
    required String paymentId,
    int? amountHalalas,
    RefundOp? moneyBackOp,
  }) async {
    // **ما يَحدثُ للخدمةِ يُقال.** الحوارُ كان سطراً واحداً («لا يمكن
    // التراجع») — ولا البوّابةُ تُلغي الطلبَ ولا الحوارُ يَقولُ ذلك: الطلبُ
    // المفتوحُ يَبقى بسائقِه فيَذهبُ الفريقُ. التفصيلُ في `refund_notice.dart`.
    // و`capture` بلا جملةٍ (تَأخذُ المالَ لا تُعيدُه) فتُمرَّرُ `null`.
    final String notice = moneyBackOp == null
        ? ''
        : refundNoticeText(
            op: moneyBackOp,
            impact: refundServiceImpact(
              status: _orderData?['status'] as String?,
              hasDriver:
                  '${_orderData?['driver_id'] ?? ''}'.trim().isNotEmpty,
            ),
            partial: amountHalalas != null,
          );
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(label, style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
        content: Text(
          (amountHalalas != null
                  ? 'هل تريد تنفيذ "$label" بمبلغ ${(amountHalalas / 100).toStringAsFixed(2)} ر.س؟'
                  : 'هل أنت متأكد من تنفيذ "$label"؟ لا يمكن التراجع.') +
              (notice.isEmpty ? '' : '\n\n$notice'),
          style: GoogleFonts.tajawal(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('إلغاء', style: GoogleFonts.tajawal())),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(context, true),
            child: Text('تأكيد', style: GoogleFonts.tajawal(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;
    setState(() => _isLoading = true);

    try {
      final callable = FirebaseFunctions.instance.httpsCallable(functionName);
      await callable.call({
        'paymentId': paymentId,
        'orderId': widget.orderId,
        if (amountHalalas != null) 'amountHalalas': amountHalalas,
      });

      // Refresh order data
      await _fetchOrder();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تم تنفيذ "$label" بنجاح ✅', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.green,
        ));
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message ?? 'فشل تنفيذ العملية', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('خطأ غير متوقع: $e', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    }
  }

  /// Calls a BNPL (Tamara / Tabby) refund Cloud Function.
  Future<void> _bnplRefundOperation({
    required String functionName,
    required String label,
  }) async {
    // نفسُ الجملةِ حرفاً بحرف — القرارُ واحدٌ والجمهورُ واحد. والتقسيطُ
    // استردادٌ كاملٌ دائماً (`_fullRefundAmount` خادميّاً) فلا جزئيّةَ هنا.
    final String notice = refundNoticeText(
      op: RefundOp.refund,
      impact: refundServiceImpact(
        status: _orderData?['status'] as String?,
        hasDriver: '${_orderData?['driver_id'] ?? ''}'.trim().isNotEmpty,
      ),
      partial: false,
    );
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(label, style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
        content: Text(
          'هل أنت متأكد من تنفيذ "$label"؟ لا يمكن التراجع.'
          '${notice.isEmpty ? '' : '\n\n$notice'}',
          style: GoogleFonts.tajawal(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text('إلغاء', style: GoogleFonts.tajawal())),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(context, true),
            child: Text('تأكيد', style: GoogleFonts.tajawal(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;
    setState(() => _isLoading = true);

    try {
      final callable = FirebaseFunctions.instance.httpsCallable(functionName);
      // عقد دالتي التقسيط snake_case (order_id) بخلاف دوال ميسر (orderId) —
      // الاسترداد كامل المبلغ عبر بوابة المزوّد، وعند النجاح يكتب الخادم
      // is_paid:false و refunded:true.
      await callable.call({'order_id': widget.orderId});

      // Refresh order data — refunded:true يُخفي البطاقة كمسار ميسر تماماً.
      await _fetchOrder();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تم تنفيذ "$label" بنجاح ✅', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.green,
        ));
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message ?? 'فشل تنفيذ العملية', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('خطأ غير متوقع: $e', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    }
  }

  Future<void> _openWhatsApp(String phone) async {
    // **رقمُ العميلةِ محلّيٌّ، وwa.me لا يَقبل إلّا الدولية.** حقلُ التسجيلِ
    // تلميحُه «5XXXXXXXX»، فكان الرابطُ `wa.me/5XXXXXXXX` — ميتاً في كلِّ
    // طلبٍ تقريباً. و`whatsappNumber` مكتوبةٌ لهذا بعينه، ويُناديها الاتجاهُ
    // المقابلُ (العميلةُ ← السائق) في `order_tracking_screen` منذ البداية:
    // فاتجاهٌ يَعمل والآخرُ لا.
    final number = whatsappNumber(phone);
    if (number.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('لا رقمَ على هذا الطلب', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.orange.shade800,
        ));
      }
      return;
    }
    try {
      final url = Uri.parse("https://wa.me/$number");
      if (await canLaunchUrl(url)) {
        await launchUrl(url, mode: LaunchMode.externalApplication);
      } else if (mounted) {
        // كان الفشلُ صامتاً: لا شيءَ يحدثُ ولا رسالة، فيظنُّ الأدمنُ الزرَّ
        // معطّلاً — نفسُ عطلِ «زرٍّ يُضغط فلا يحدث شيء».
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذّر فتح واتساب — تأكد من تثبيته',
              style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذّر فتح واتساب: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  /// **بطاقةُ مراجعةِ السعر — القارئُ الذي لم يكن موجوداً.**
  ///
  /// تحقّقُ السعرِ الخادميُّ سياستُه «وسمٌ وتنبيهٌ لا رفض»، فمُخرَجُه أعلامٌ
  /// على المستندِ ودفعةٌ إداريّةٌ نصُّها «راجع المبالغ واسترد الفارق أو
  /// اعتمده» — ولم يكن لأيٍّ من تلك الأعلامِ قارئٌ في أيِّ واجهة، فالإدارةُ
  /// تَفتحُ الطلبَ المُبلَّغَ عنه فتَراه طلباً عاديّاً تماماً. وشرحُ القرارِ
  /// كاملاً في `lib/utils/price_review.dart`.
  Widget _buildPriceReviewCard(Map<String, dynamic> data) {
    final PriceReview r = priceReviewOf(data);
    final bool pending = r.actionable;
    final Color accent = pending
        ? (r.kind == PriceReviewKind.underpaid
            ? const Color(0xFFB91C1C)
            : const Color(0xFFB45309))
        : const Color(0xFF15803D);

    String headline;
    String explain;
    if (r.kind == PriceReviewKind.underpaid) {
      headline = 'مراجعة سعر — المبلغ أدنى من المتوقَّع';
      // خصمٌ بلغَ السعرَ كاملاً: لا نسبةَ له (قسمةٌ على صفر) والمتوقَّعُ صفرٌ —
      // فالصياغةُ تقول ما جرى بدل «دُفع 120 مقابل 0».
      explain = r.suspiciousZero
          ? 'الخصم المحتسب بلغ السعر كاملاً ومع ذلك دُفع مبلغ — راجعي الكوبون المستخدَم.'
          : 'الطلب خُدم ولم يُرفض الدفع (سياسة مقصودة)، فالقرار قرارك: '
              'استردي الفارق من عمليات الدفع أدناه، أو اعتمدي المبلغ.';
    } else if (r.kind == PriceReviewKind.unverifiable) {
      headline = 'تعذّر التحقّق من السعر';
      explain = 'نوع الطلب قابل للتسعير لكن تعذّر حساب سعره خادميّاً '
          '(منطقة غير محلولة، أو سلّة فيها منتج محذوف). هذا ليس نقصاً في '
          'الدفع — هو أنّنا لم نتمكّن من المقارنة.';
    } else {
      headline = 'سعر هذا الطلب تُوثِّقه مراجعة سابقة';
      explain = 'لا وسم قائم على المستند الآن.';
    }

    final String? reviewedBy = data['price_reviewed_by'] as String?;
    final String? reason = r.couponRejectedReason;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      color: pending ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDF4),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(pending ? Icons.price_check_rounded : Icons.verified_rounded,
                    color: accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(headline,
                      style: GoogleFonts.tajawal(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: accent)),
                ),
              ],
            ),
            const Divider(),
            // الأرقامُ كما سجّلَها الخادمُ لحظةَ الفحص — لا حسابَ عكسيّاً من
            // النسبة، ولا `price_expected` قبلَ الخصمِ (يُضخّمُ الفارق).
            if (r.paid != null || r.expected != null)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (r.paid != null)
                    _priceChip('المدفوع', '${r.paid!.toStringAsFixed(2)} ر.س'),
                  if (r.expected != null)
                    _priceChip('المتوقَّع', '${r.expected!.toStringAsFixed(2)} ر.س'),
                  if (r.ratio != null)
                    _priceChip('النسبة', '${(r.ratio! * 100).toStringAsFixed(1)}%'),
                  if (r.shortfall != null)
                    _priceChip('الفارق', '${r.shortfall!.toStringAsFixed(2)} ر.س'),
                ],
              ),
            if (reason != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.local_offer_outlined,
                      size: 16, color: Colors.grey),
                  const SizedBox(width: 6),
                  // الكوبونُ المرفوضُ خادميّاً لا يُرفَضُ له الطلب، فالخصمُ
                  // مُنح والمبلغُ نقص — والمحاسبةُ لم يكن لها سبيلٌ إلى معرفةِ
                  // السببِ أصلاً.
                  Expanded(
                    child: Text(
                      'كوبون مرفوض خادميّاً: '
                      '${kCouponRejectReasons[reason] ?? reason}',
                      style: GoogleFonts.tajawal(
                          fontSize: 12, color: Colors.grey.shade800),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Text(explain, style: GoogleFonts.tajawal(fontSize: 12, height: 1.5)),
            if (!pending && reviewedBy != null) ...[
              const SizedBox(height: 8),
              Text('اعتُمد بواسطة $reviewedBy',
                  style: GoogleFonts.tajawal(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: accent)),
            ],
            if (pending && _canEditOrders) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  icon: _approvingPrice
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.check_rounded, size: 18),
                  label: Text(
                      _approvingPrice ? 'جارٍ الاعتماد…' : 'اعتمدتُ المبلغ'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: accent, foregroundColor: Colors.white),
                  onPressed: _approvingPrice ? null : _approveOrderPrice,
                ),
              ),
            ],
            if (pending && !_canEditOrders) ...[
              const SizedBox(height: 10),
              Text('اعتماد المبلغ متاح لمديري الطلبات — هذه البطاقة للعرض لديك.',
                  style: GoogleFonts.tajawal(
                      fontSize: 12, color: Colors.grey.shade700)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _priceChip(String label, String value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Text('$label: $value',
            style:
                GoogleFonts.tajawal(fontSize: 12, fontWeight: FontWeight.w700)),
      );

  /// يُبطِلُ علمَي الاستعلامِ ويُوقّعُ القرار. حقولُ الشاهدِ تَبقى.
  Future<void> _approveOrderPrice() async {
    if (_approvingPrice) return;
    setState(() => _approvingPrice = true);
    try {
      final String by =
          FirebaseAuth.instance.currentUser?.email ?? 'Unknown Admin';
      await _db.collection(_srcCollection).doc(widget.orderId).update({
        ...priceReviewApprovalPayload(by),
        'price_reviewed_at': FieldValue.serverTimestamp(),
      }).timeout(kNetCallTimeout);
      await ZyiarahAuditService().logAction(
        action: ZyiarahAuditService.actionReviewOrderPrice,
        targetId: widget.orderId,
        details: {
          'order_code': _orderData?['code'] ?? widget.orderId,
          'decision': 'approved',
          'paid': '${_orderData?['price_paid'] ?? ''}',
          'expected':
              '${_orderData?['price_expected_net'] ?? _orderData?['price_expected'] ?? ''}',
        },
      );
      await _fetchOrder();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تم اعتماد المبلغ ✅'), backgroundColor: Colors.green));
      }
    } catch (e) {
      // نصُّ الاستثناءِ الخامُّ مقصودٌ في شاشاتِ الإدارة (تشخيصٌ للمالك).
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('تعذّر اعتماد المبلغ: $e'),
            backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _approvingPrice = false);
    }
  }

  Widget _buildMoyasarOperationsCard(Map<String, dynamic> data) {
    final String paymentId = data['moyasar_payment_id'] as String? ?? '';
    final String moyasarStatus = data['moyasar_status'] as String? ?? data['payment_status'] as String? ?? '';
    final double amount = double.tryParse('${data['final_amount'] ?? data['amount'] ?? 0}') ?? 0.0;

    // Determine available operations per Moyasar docs
    // refund_credited: المبلغ رُدّ لمحفظة العميل داخل التطبيق (مسار الإلغاء) —
    // الدالة الخادمية ترفض استرداد البوابة بعدها رفضاً حتمياً، فكانت الأزرار
    // تبقى ظاهرة وتفشل دائماً برسالة مبهمة. نخفيها ونعرض السبب بدلاً منها.
    final bool walletRefunded = data['refund_credited'] == true;
    final bool canVoid = !walletRefunded &&
        (moyasarStatus == 'authorized' ||
            moyasarStatus == 'paid' ||
            moyasarStatus == 'captured');
    final bool canRefund = !walletRefunded &&
        (moyasarStatus == 'paid' || moyasarStatus == 'captured');
    final bool canCapture = moyasarStatus == 'authorized';
    final bool alreadyFinal = moyasarStatus == 'refunded' ||
        moyasarStatus == 'voided' ||
        walletRefunded;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      color: const Color(0xFFF0FDF4),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.payment_rounded, color: Color(0xFF16A34A), size: 20),
                const SizedBox(width: 8),
                Text(
                  'عمليات الدفع — Moyasar',
                  style: GoogleFonts.tajawal(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: const Color(0xFF15803D),
                  ),
                ),
              ],
            ),
            const Divider(),
            // Payment ID chip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Row(
                children: [
                  const Icon(Icons.tag, size: 14, color: Colors.grey),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      paymentId,
                      style: GoogleFonts.tajawal(fontSize: 11, color: Colors.grey.shade700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // Status badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: _moyasarStatusColor(moyasarStatus).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _moyasarStatusLabel(moyasarStatus),
                      style: GoogleFonts.tajawal(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _moyasarStatusColor(moyasarStatus),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (alreadyFinal)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  walletRefunded && moyasarStatus != 'refunded'
                      ? 'المبلغ رُدّ لمحفظة العميل داخل التطبيق عند الإلغاء — استرداد البوابة لم يعد ممكناً (يُرفض خادمياً منعاً للردّ المزدوج)'
                      : 'تمت المعالجة النهائية لهذه العملية (${_moyasarStatusLabel(moyasarStatus)})',
                  style: GoogleFonts.tajawal(color: Colors.grey.shade600, fontSize: 13),
                ),
              )
            // لا عمليةَ متاحةً ولا حالةَ نهائيّة: كان يُرسم `Wrap` **فارغ** —
            // بطاقةٌ بلا زرٍّ وبلا سبب. وهذا يقع بالضبط حين يحتاجها الأدمنُ
            // أكثر: استردادٌ آليٌّ فشل وصُعِّد إليه، فحالةُ الدفع ليست من
            // مفردات ميسر (payment_review مثلاً) فتسقط كلُّ الشروط.
            else if (!canCapture && !canVoid && !canRefund)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  paymentId.isEmpty
                      ? 'لا عملية دفع بوابة على هذا الطلب (محفظة أو تمارا أو دفع يدوي) — '
                          'عمليات ميسر غير متاحة.'
                      : 'لا عملية متاحة على حالة «${_moyasarStatusLabel(moyasarStatus)}». '
                          'راجِع الدفعة في لوحة ميسر ثم حدّث الطلب يدوياً.',
                  style: GoogleFonts.tajawal(color: Colors.grey.shade600, fontSize: 13),
                ),
              )
            else
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  // Capture button (for authorized/manual payments)
                  if (canCapture)
                    _operationButton(
                      label: 'تحصيل المبلغ',
                      icon: Icons.check_circle_outline,
                      color: const Color(0xFF2563EB),
                      onTap: () => _moyasarOperation(
                        functionName: 'moyasarCapturePayment',
                        label: 'تحصيل المبلغ',
                        paymentId: paymentId,
                      ),
                    ),

                  // Void button
                  if (canVoid)
                    _operationButton(
                      label: 'إلغاء العملية',
                      icon: Icons.cancel_outlined,
                      color: const Color(0xFFD97706),
                      onTap: () => _moyasarOperation(
                        functionName: 'moyasarVoidPayment',
                        label: 'إلغاء العملية',
                        paymentId: paymentId,
                        moneyBackOp: RefundOp.voidAuth,
                      ),
                    ),

                  // Full Refund button
                  if (canRefund)
                    _operationButton(
                      label: 'استرداد كامل',
                      icon: Icons.undo_rounded,
                      color: const Color(0xFFDC2626),
                      onTap: () => _moyasarOperation(
                        functionName: 'moyasarRefundPayment',
                        label: 'استرداد كامل',
                        paymentId: paymentId,
                        moneyBackOp: RefundOp.refund,
                      ),
                    ),

                  // Partial Refund (50%)
                  if (canRefund && amount > 0)
                    _operationButton(
                      label: 'استرداد جزئي (50%)',
                      icon: Icons.remove_circle_outline,
                      color: const Color(0xFF7C3AED),
                      onTap: () => _moyasarOperation(
                        functionName: 'moyasarRefundPayment',
                        label: 'استرداد جزئي (50%)',
                        paymentId: paymentId,
                        amountHalalas: (amount * 0.5 * 100).round(),
                        moneyBackOp: RefundOp.refund,
                      ),
                    ),
                ],
              ),

            // Tip from Moyasar docs
            if (canVoid && !alreadyFinal)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '💡 يُفضّل الإلغاء على الاسترداد متى أمكن — الإلغاء أسرع ولا يتضمن رسوماً',
                  style: GoogleFonts.tajawal(fontSize: 11, color: Colors.grey.shade600),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// بطاقة استرداد مدفوعات التقسيط (تمارا / تابي). الاسترداد خادميّ بالكامل عبر
  /// tamaraRefundPayment / tabbyRefundPayment، وعند النجاح يكتب الخادم
  /// is_paid:false و refunded:true فتختفي البطاقة بعد التحديث — كإخفاء أزرار
  /// ميسر بعد المعالجة النهائية.
  Widget _buildBnplRefundCard(Map<String, dynamic> data) {
    final bool isTamara = data['payment_method'] == 'tamara';
    final String provider = isTamara ? 'تمارا' : 'تابي';
    final String label = 'استرداد المبلغ ($provider)';
    final double amount =
        double.tryParse('${data['final_amount'] ?? data['amount'] ?? 0}') ?? 0.0;

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      color: const Color(0xFFF5F3FF),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.payment_rounded, color: Color(0xFF7C3AED), size: 20),
                const SizedBox(width: 8),
                Text(
                  'عمليات الدفع — $provider',
                  style: GoogleFonts.tajawal(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: const Color(0xFF6D28D9),
                  ),
                ),
              ],
            ),
            const Divider(),
            if (amount > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'المبلغ المدفوع: ${amount.toStringAsFixed(2)} ر.س',
                  style: GoogleFonts.tajawal(fontSize: 13, color: Colors.grey.shade700),
                ),
              ),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _operationButton(
                  label: label,
                  icon: Icons.undo_rounded,
                  color: const Color(0xFFDC2626),
                  onTap: () => _bnplRefundOperation(
                    functionName:
                        isTamara ? 'tamaraRefundPayment' : 'tabbyRefundPayment',
                    label: label,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '💡 الاسترداد كامل المبلغ ويُنفَّذ خادمياً عبر بوابة $provider',
                style: GoogleFonts.tajawal(fontSize: 11, color: Colors.grey.shade600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// بطاقةُ رحلتَي النقل: الذهابُ والعودةُ كما كتبهما الخادم.
  Widget _buildTransportCard(Map<String, dynamic> data) {
    final legs = <TransportLegView>[
      for (final l in const ['outbound', 'return'])
        if (TransportLegView.fromOrder(data, l) case final v?) v,
    ];
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      color: const Color(0xFFEFF6FF),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.airport_shuttle_rounded,
                    color: Color(0xFF1D4ED8), size: 20),
                const SizedBox(width: 8),
                Text(
                  'نقل العاملة',
                  style: GoogleFonts.tajawal(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: const Color(0xFF1E40AF),
                  ),
                ),
              ],
            ),
            const Divider(),
            for (final leg in legs) _buildTransportLegRow(leg),
            if (legs.isEmpty)
              Text('لم تُطلب رحلة بعد.',
                  style: GoogleFonts.tajawal(fontSize: 13, color: Colors.grey.shade700)),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportLegRow(TransportLegView leg) {
    final pickup = leg.pickupAt;
    final pickupText = pickup == null
        ? null
        : '${ksaDateText(pickup)} ${formatTime12(ksaWallOf(pickup))}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('رحلة ${leg.legLabel}: ',
                  style: GoogleFonts.tajawal(fontSize: 13, fontWeight: FontWeight.w700)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: leg.stateColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(leg.stateLabel,
                    style: GoogleFonts.tajawal(
                        fontSize: 12, color: leg.stateColor, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          if (leg.providerLabel != null)
            Text('الناقل: ${leg.providerLabel}',
                style: GoogleFonts.tajawal(fontSize: 12, color: Colors.grey.shade700)),
          if (pickupText != null)
            Text('الانطلاق: $pickupText',
                style: GoogleFonts.tajawal(fontSize: 12, color: Colors.grey.shade700)),
          if (leg.driverLine != null)
            Text('السائق: ${leg.driverLine}',
                style: GoogleFonts.tajawal(fontSize: 12, color: Colors.grey.shade700)),
          if (leg.driverPhone != null)
            Text('جوال السائق: ${leg.driverPhone}',
                style: GoogleFonts.tajawal(fontSize: 12, color: Colors.grey.shade700)),
          if (leg.etaMinutes != null && leg.isLive)
            Text('الوصول خلال ${leg.etaMinutes} دقيقة تقريباً',
                style: GoogleFonts.tajawal(fontSize: 12, color: Colors.grey.shade700)),
          if (leg.error != null)
            Text('السبب: ${leg.error}',
                style: GoogleFonts.tajawal(fontSize: 12, color: const Color(0xFFDC2626))),
          if (leg.canRetry && _canEditOrders)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _operationButton(
                label: 'إعادة طلب رحلة ${leg.legLabel}',
                icon: Icons.refresh_rounded,
                color: const Color(0xFF1D4ED8),
                onTap: () => _retryTransportRide(leg),
              ),
            ),
          // التحويلُ بين سائقي المؤسّسةِ ومواصلات — قبلَ أن تَتحرّكَ السيارة.
          if (leg.canTransfer && leg.provider != null && _canEditOrders)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _operationButton(
                label: leg.isOwnFleet ? 'حوّلها إلى مواصلات' : 'حوّلها إلى سائقي المؤسسة',
                icon: Icons.swap_horiz_rounded,
                color: const Color(0xFF7C3AED),
                onTap: () => _retryTransportRide(leg,
                    via: leg.isOwnFleet ? 'partner' : 'fleet'),
              ),
            ),
        ],
      ),
    );
  }

  /// إعادةُ طلبِ رحلةٍ بيدِ الإدارة — نداءٌ مُغيِّرٌ للحالة (قد يَكونُ الخادمُ
  /// أرسلَ الطلبَ ثمّ انقطع)، فهو في `_statefulCallFiles` كسائرِ هذه الشاشة.
  ///
  /// `via` (`fleet` | `partner`) يُحوِّلُها إلى ناقلٍ بعينِه بدلَ سياسةِ الإعدادات.
  ///
  /// **تحويلُ ساقٍ حيّةٍ يُؤكَّدُ أوّلاً** (`transportTransferPrompt`): الزرُّ كان
  /// ضغطةً واحدةً على رحلةٍ قد يَكونُ لها سائقٌ مؤكَّد. والحوارُ **قبلَ** حالةِ
  /// التحميلِ وقبلَ النداء، فالتراجعُ لا يُنادي شيئاً ولا يَترُكُ الشاشةَ
  /// مُعلَّقة. وساقٌ فشلت أو أُلغيت لا حوارَ لها: لا شيءَ حيّاً يُفقَد.
  ///
  /// **والأخضرُ لـ`ok == true` وحدَه** (`transportRetryNotice`): النداءُ يَعودُ
  /// بلا رميٍ حين تَنتهي الساقُ `failed` أو يَتغيّرُ الطلبُ والنداءُ في الطريق،
  /// وكان العائدُ يُهمَلُ فتُقالُ «حُوِّلت الرحلة ✅» فوقَ بطاقةٍ تَقولُ «تعذّر
  /// الطلب». والرفضُ المرميُّ (`failed-precondition`) يَبقى برسالةِ الخادمِ
  /// حمراءَ كما كان.
  Future<void> _retryTransportRide(TransportLegView leg, {String? via}) async {
    final prompt = transportTransferPrompt(leg, via);
    if (prompt != null) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(prompt.title,
                style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
            content: Text(prompt.body, style: GoogleFonts.tajawal()),
            actions: [
              // «تراجع» لا «إلغاء»: الحوارُ عن إلغاءِ رحلة، فزرٌّ اسمُه
              // «إلغاء» يُقرأُ أمراً بإلغائها.
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text('تراجع', style: GoogleFonts.tajawal())),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C3AED)),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('تحويل',
                    style: GoogleFonts.tajawal(color: Colors.white)),
              ),
            ],
          ),
        ),
      );
      if (confirm != true || !mounted) return;
    }
    setState(() => _isLoading = true);
    try {
      final result = await FirebaseFunctions.instance
          .httpsCallable('retryTransportRide')
          .call({'orderId': widget.orderId, 'leg': leg.leg, if (via != null) 'via': via});
      await _fetchOrder();
      if (mounted) {
        final notice = transportRetryNotice(result.data, via: via);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(notice.text, style: GoogleFonts.tajawal()),
          backgroundColor: notice.ok ? Colors.green : Colors.red.shade700,
        ));
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message ?? 'تعذّر إعادة طلب الرحلة',
              style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('خطأ غير متوقع: $e', style: GoogleFonts.tajawal()),
          backgroundColor: Colors.red.shade700,
        ));
      }
    }
  }

  Widget _operationButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16, color: color),
      label: Text(label, style: GoogleFonts.tajawal(fontSize: 13, color: color, fontWeight: FontWeight.w700)),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: color.withValues(alpha: 0.5)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
    );
  }

  Color _moyasarStatusColor(String status) {
    return switch (status) {
      'paid' || 'captured' => const Color(0xFF16A34A),
      'authorized' => const Color(0xFF2563EB),
      'refunded' => const Color(0xFF7C3AED),
      'voided' => const Color(0xFF6B7280),
      'failed' || 'abandoned' => const Color(0xFFDC2626),
      _ => const Color(0xFF6B7280),
    };
  }

  String _moyasarStatusLabel(String status) {
    return switch (status) {
      'paid' => 'مدفوع',
      'captured' => 'محصّل',
      'authorized' => 'محجوز',
      'refunded' => 'مُسترجع',
      'voided' => 'ملغي',
      'failed' => 'فاشل',
      'abandoned' => 'متروك',
      'initiated' => 'قيد الإجراء',
      // حالاتٌ ليست من مفردات ميسر لكنّها تصل هنا عبر الارتداد إلى
      // `payment_status`: الطلبُ المدفوع بالمحفظة أو بتمارا لا يحمل
      // `moyasar_status` أصلاً. كانت تُعرض بحروفٍ لاتينيّة خامّة داخل واجهةٍ
      // عربيّة — نفسُ ما حدث مع نصّ الاستثناء في شاشات الحجز.
      'refunding' => 'جارٍ الاسترداد',
      'payment_review' => 'يحتاج مراجعة',
      'awaiting_payment' => 'بانتظار الدفع',
      'awaiting_confirmation' => 'بانتظار التأكيد',
      '' => 'غير معروفة',
      _ => status,
    };
  }

  /// شارة «للقراءة فقط» بديلاً عن لوحة الإدارة حين تكون الكتابة ممنوعة سلفاً.
  Widget _buildReadOnlyBanner(String text) {
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      color: const Color(0xFFFFF7ED),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            const Icon(Icons.lock_outline, color: Color(0xFFD97706)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: GoogleFonts.tajawal(
                    fontWeight: FontWeight.bold, color: const Color(0xFF92400E)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    
    if (_fetchError) {
      return Scaffold(
        appBar: AppBar(title: const Text('تفاصيل الطلب')),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 56, color: Colors.orange),
              const SizedBox(height: 12),
              const Text('تعذّر تحميل الطلب، تحقّق من الاتصال'),
              const SizedBox(height: 12),
              ElevatedButton(onPressed: _fetchOrder, child: const Text('إعادة المحاولة')),
            ],
          ),
        ),
      );
    }
    if (_orderData == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('تفاصيل الطلب')),
        body: const Center(child: Text("الطلب غير موجود")),
      );
    }

    final data = _orderData!;
    final userPhone = data['user_phone'] ?? '';
    final code = data['code'] ?? widget.orderId.substring(0, 8).toUpperCase();
    
    DateTime date = DateTime.now();
    if (data['created_at'] is Timestamp) {
      date = (data['created_at'] as Timestamp).toDate();
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text("طلب #$code", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
          backgroundColor: const Color(0xFF660033),
          foregroundColor: Colors.white,
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // تفصيل الخدمة (قطع الكنب بمقاساتها / المكيفات بأنواعها) — كان الطلب يصل
            // بمبلغ مجرّد فلا تملك الإدارة ما تدقّق به المبلغ إن اعترضت العميلة.
            ZyiarahServiceMetaView(meta: data['service_meta']),
            // **رمزٌ خارجَ السلسلة.** حين تَفشلُ معامَلةُ عدّادِ الطلباتِ
            // (تَقرأُ عدّاداً مشترَكاً، فتَفشلُ بالتنازُعِ عند الذروة) يَأخذُ
            // الطلبُ رمزاً زمنيّاً `ZY-<millis>` ويُوسَمُ `counter_fallback`
            // — والوَسمُ كان **مكتوباً في موضعٍ ومقروءاً في صفر**، فالأدمنُ
            // يَرى رمزاً لا يُشبهُ أخواتَه ولا يَعرفُ لِمَ. (ومعه الآن
            // `order_code_counter_failed` في Crashlytics.)
            if (data['counter_fallback'] == true)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.amber.shade200),
                  ),
                  child: Row(children: [
                    Icon(Icons.tag, size: 18, color: Colors.amber.shade800),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          "رقم احتياطي: تعذّر عدّاد الطلبات لحظة الإنشاء فأُخذ "
                          "رمز زمني — الطلب سليم، والرمز خارج التسلسل.",
                          style: GoogleFonts.tajawal(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber.shade900)),
                    ),
                  ]),
                ),
              ),
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("معلومات الخدمة", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF2563EB))),
                    const Divider(),
                    ListTile(
                      title: const Text("الخدمة"), 
                      subtitle: Text(data['service_name'] ?? data['serviceType'] ?? data['service_type'] ?? '-'),
                    ),
                    ListTile(
                      title: const Text("المبلغ الإجمالي"), 
                      subtitle: Text("${formatSarAny(data['final_amount'] ?? data['amount'] ?? data['totalAmountPaid'] ?? data['quotePrice'])} ر.س"),
                    ),
                    // (تسعير القرى والوعورة) سطر الوعورة إن وُجد — كتبته شاشة الدفع
                    // للعرض الإداري؛ الخادم يعيد حسابه من مستند المنطقة عند التحقق.
                    if (((data['terrain_surcharge_amount'] as num?)?.toDouble() ?? 0) > 0)
                      ListTile(
                        title: const Text("منها رسوم الوعورة (قبل الضريبة)"),
                        subtitle: Text(
                            "${(data['terrain_surcharge_amount'] as num).toDouble().toStringAsFixed(2)} ر.س "
                            "(+${fmtPercent(terrainPercentFrom(data['terrain_surcharge_percent']))}%)"),
                      ),
                    ListTile(title: const Text("تاريخ إنشاء الطلب"), subtitle: Text(DateFormat('yyyy-MM-dd HH:mm').format(date))),
                    // (#43) مدّة الخدمة من مرساتَي start_time/end_time الخادميّتين: حيّة أثناء
                    // التنفيذ، ونهائية عند الإكمال. «—» إن غابت مرساة أو انعكس ترتيبها (طلب قديم).
                    Builder(builder: (context) {
                      final st = data['start_time'];
                      final et = data['end_time'];
                      final orderStatus = (data['status'] ?? '').toString();
                      if (orderStatus == 'in_progress' && st is Timestamp) {
                        return ListTile(
                          title: const Text("مدة الخدمة المنقضية"),
                          subtitle: StreamBuilder<Duration>(
                            stream: ZyiarahCoreService()
                                .elapsedSinceStream(st.toDate()),
                            builder: (context, snap) => Text(
                                ZyiarahCoreService.formatElapsed(
                                    snap.data ?? Duration.zero)),
                          ),
                        );
                      }
                      if (st is Timestamp &&
                          et is Timestamp &&
                          !et.toDate().isBefore(st.toDate())) {
                        return ListTile(
                          title: const Text("مدة الخدمة"),
                          subtitle: Text(ZyiarahCoreService.formatElapsed(
                              et.toDate().difference(st.toDate()))),
                        );
                      }
                      return const SizedBox.shrink();
                    }),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 15),
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("معلومات العميل", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF2563EB))),
                    const Divider(),
                    ListTile(
                      title: const Text("رقم الجوال"), 
                      subtitle: Text(userPhone),
                      trailing: userPhone.isNotEmpty ? IconButton(
                        icon: const Icon(Icons.forum, color: Colors.green),
                        onPressed: () => _openWhatsApp(userPhone),
                      ) : null,
                    ),
                    if (data['location'] != null)
                      ListTile(
                        title: Text("الموقع الجغرافي",
                            style: GoogleFonts.tajawal(fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          data['driver_location'] != null
                              ? "اضغط لتتبع الفريق مباشرة على الخريطة"
                              : "اضغط لعرض موقع العميل",
                          style: GoogleFonts.tajawal(fontSize: 12),
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF660033).withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            data['driver_location'] != null
                                ? Icons.gps_fixed
                                : Icons.map_outlined,
                            color: const Color(0xFF660033),
                            size: 20,
                          ),
                        ),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ZyiarahMapTracking(orderId: widget.orderId),
                            ),
                          );
                        },
                      ),
                    // مسافة السائق عن موقع الطلب لحظة الإكمال — يسجّلها
                    // driver_dashboard دائماً (completed_distance_m) ولم يكن
                    // يقرؤها أحد. حمراء فوق 1كم (خارج نطاق بوّابة الإكمال).
                    if (data['completed_distance_m'] is num)
                      Builder(builder: (context) {
                        final num distM = data['completed_distance_m'] as num;
                        final bool far = distM > 1000;
                        return ListTile(
                          title: Text("مسافة الكادر عند الإتمام",
                              style: GoogleFonts.tajawal(fontWeight: FontWeight.w700)),
                          subtitle: Text(
                            '${distM.round()} م',
                            style: GoogleFonts.tajawal(
                              color: far ? Colors.red.shade700 : null,
                              fontWeight: far ? FontWeight.bold : null,
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
            // ── مراجعة السعر (Tier A) ───────────────────────────────────────────
            // تظهر لكل الأدوار الإدارية: المحاسب في جمهور التنبيه، والزرّ وحده
            // محكوم بـ_canEditOrders كبقيّة الكتابات في هذه الشاشة.
            if (priceReviewOf(data).needsCard) ...[
              const SizedBox(height: 15),
              _buildPriceReviewCard(data),
            ],
            // ── Moyasar Payment Operations ──────────────────────────────────────
            // دوال ميسر (استرداد/إلغاء/تحصيل) تتحقق خادمياً من _assertAdmin الذي
            // يقصرها على admin/super_admin/orders_manager — عرض البطاقة للمحاسب/
            // التسويق كان يَعِد بعملياتٍ مصيرها الرفض الحتمي، فنقيسها على نفس
            // بوّابة لوحة التعديل (_canEditOrders).
            if (data['moyasar_payment_id'] != null && _canEditOrders) ...[
              const SizedBox(height: 15),
              _buildMoyasarOperationsCard(data),
            ],
            // ── BNPL (Tamara / Tabby) Refund ────────────────────────────────────
            // استرداد التقسيط خادميّ بالكامل — البطاقة تظهر لطلبٍ مدفوعٍ لم يُسترد
            // بعد (لا refunded من البوابة ولا refund_credited للمحفظة — الثانية
            // تعني أن استرداد البوابة سيُرفض خادمياً منعاً للردّ المزدوج)، وبنفس
            // بوّابة عمليات ميسر (_canEditOrders).
            if (const ['tamara', 'tabby'].contains(data['payment_method']) &&
                data['is_paid'] == true &&
                data['refunded'] != true &&
                data['refund_credited'] != true &&
                _canEditOrders) ...[
              const SizedBox(height: 15),
              _buildBnplRefundCard(data),
            ],
            // ── نقلُ العاملاتِ (مواصلات) ────────────────────────────────────────
            // يَكتبُها الخادمُ وحدَه؛ تُعرَضُ لكلِّ الأدوارِ الإداريّةِ لأنّها
            // قراءةٌ، وزرُّ الإعادةِ وحدَه بوّابتُه _canEditOrders كبقيّةِ الكتابات.
            if (data['transport'] is Map) ...[
              const SizedBox(height: 15),
              _buildTransportCard(data),
            ],
            const SizedBox(height: 15),
            // لوحة الإدارة تُستبدل بشارة «للقراءة فقط» حين تكون الكتابة محكومة
            // بالرفض سلفاً (أرشيف الصيانة مجمّد بالقواعد، وتعديل الطلبات حكر على
            // مديري الطلبات) — عرض محرّرات وزرّ حفظ سيفشل حتماً كان يوهم الأدمن
            // بعطلٍ في الاتصال.
            if (_isMaintenanceArchive)
              _buildReadOnlyBanner('أرشيف صيانة — للقراءة فقط، لا يمكن تعديل هذا الطلب')
            else if (!_canEditOrders)
              _buildReadOnlyBanner('عرض فقط — تعديل الطلبات متاح لمديري الطلبات دون بقية الأدوار')
            else
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("إدارة الطلب", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Color(0xFF2563EB))),
                    const Divider(),
                    const SizedBox(height: 10),
                    const Text("حالة الطلب"),
                    DropdownButtonFormField<String>(
                      initialValue: _currentStatus,
                      items: _statuses.map((s) => DropdownMenuItem(value: s, child: Text(_getStatusText(s)))).toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _currentStatus = val);
                      },
                      decoration: const InputDecoration(border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 20),
                    const Text("تعيين الكادر المسؤول"),
                    _isLoadingDrivers 
                      ? const Center(child: Padding(padding: EdgeInsets.all(8.0), child: CircularProgressIndicator(strokeWidth: 2)))
                      : DropdownButtonFormField<String>(
                        // احرس القيمة: سائق الطلب الحالي قد يكون مشغولاً/غير نشط ومستبعَداً
                        // من القائمة → لو لم يكن ضمن العناصر اعرض التلميح بدل الانهيار.
                        initialValue: _drivers.any((d) => d['id'] == _selectedDriverId)
                            ? _selectedDriverId
                            : null,
                        hint: const Text("اختر من قائمة الكوادر النشطة..."),
                        items: _drivers.map((d) => DropdownMenuItem(value: d['id'] as String, child: Text(d['name'] as String))).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedDriverId = val;
                              _selectedDriverName = _drivers.firstWhere((d) => d['id'] == val, orElse: () => {'name': ''})['name'];
                            });
                          }
                        },
                        decoration: const InputDecoration(border: OutlineInputBorder()),
                      ),
                    const SizedBox(height: 20),
                    const Text("موعد الزيارة"),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: _pickSchedule,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade500),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.event, color: Color(0xFF660033), size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _editedSchedule != null
                                    ? DateFormat('yyyy-MM-dd  •  HH:mm').format(_editedSchedule!)
                                    : 'لم يُحدَّد موعد — اضغط للتعيين',
                                style: GoogleFonts.tajawal(fontSize: 14),
                              ),
                            ),
                            const Icon(Icons.edit_calendar, color: Color(0xFF660033), size: 20),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF660033)),
                        onPressed: _updateOrder,
                        child: const Text("حفظ التعديلات", style: TextStyle(fontSize: 16, color: Colors.white)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
