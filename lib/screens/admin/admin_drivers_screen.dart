import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shimmer/shimmer.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:typed_data';
import 'package:zyiarah/services/firebase_service.dart';
import 'package:zyiarah/services/audit_service.dart';
import 'package:zyiarah/utils/net_timeout.dart';
import 'package:zyiarah/utils/driver_activation.dart';
import 'package:zyiarah/utils/driver_rating.dart';
import 'package:zyiarah/utils/catalog_number.dart';
import 'package:zyiarah/utils/transport_ride.dart';

class AdminDriversScreen extends StatefulWidget {
  const AdminDriversScreen({super.key});

  @override
  State<AdminDriversScreen> createState() => _AdminDriversScreenState();
}

class _AdminDriversScreenState extends State<AdminDriversScreen> {
  final ZyiarahFirebaseService _firebaseService = ZyiarahFirebaseService();
  final ZyiarahAuditService _audit = ZyiarahAuditService();

  final TextEditingController _searchCtrl = TextEditingController();
  String _search = '';

  // دور الأدمن الحالي: الشاشة متاحة لـ orders_manager أيضاً، لكن قواعد Firestore
  // تسمح له بإنشاء حسابات بدور 'driver' فقط — تسجيل 'worker' مرفوض خادمياً،
  // فنحجبه في الواجهة برسالة واضحة بدل خطأ permission-denied غامض.
  String _role = 'none';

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
  Stream<QuerySnapshot<Map<String, dynamic>>>? _staff;
  Stream<QuerySnapshot<Map<String, dynamic>>> get _staffStream =>
      _staff ??= FirebaseFirestore.instance
          .collection('drivers')
          .limit(100)
          .snapshots()
          .firstEventTimeout();

  void _reopenStaff() => setState(() => _staff = null);

  @override
  void initState() {
    super.initState();
    _fetchAdminRole();
  }

  Future<void> _fetchAdminRole() async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final role = await _firebaseService.getUserRole(user.uid) ?? 'none';
      if (mounted) {
        // توحيد admin القديم إلى super_admin (نفس نمط admin_dashboard_screen)
        setState(() => _role = role == 'admin' ? 'super_admin' : role);
      }
    } catch (_) {
      // فشل جلب الدور لا يعطّل الشاشة — الحارس أدناه يتساهل والقواعد هي الفيصل.
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showDriverDialog({String? docId, Map<String, dynamic>? currentData}) {
    final TextEditingController nameCtrl = TextEditingController(text: currentData?['name'] ?? '');
    final TextEditingController phoneCtrl = TextEditingController(text: currentData?['phone'] ?? '');
    final TextEditingController emailCtrl = TextEditingController(text: currentData?['email'] ?? '');
    final TextEditingController licenseCtrl = TextEditingController(text: currentData?['license_info'] ?? '');
    final TextEditingController nationalityCtrl = TextEditingController(text: currentData?['nationality'] ?? '');
    final TextEditingController idNumberCtrl = TextEditingController(text: currentData?['id_number'] ?? '');
    final TextEditingController idExpiryCtrl = TextEditingController(text: currentData?['id_expiry'] ?? '');
    final TextEditingController salaryCtrl = TextEditingController(text: (currentData?['monthly_salary'] ?? '').toString());
    // (Direct Dispatch) منطقة عمل السائق — تُستخدم في التعيين الجغرافي للطلبات

    // سائقو المؤسسة عادوا (2026-12-25) سائقي نقلٍ للعاملاتِ بجانبِ مواصلات:
    // 'driver' تُعرَضُ عليه رحلاتُ النقلِ، و'worker' كادرُ تنظيفٍ تُسنَدُ إليه الطلبات.
    //
    // **والتصنيفُ يُحدَّدُ عندَ إنشاءِ الحسابِ وحدَه.** `createAccountViaAdmin`
    // يَكتبُه ثلاثةَ حقولٍ معاً عندَ الإنشاء (`users.role` و`drivers.role`
    // و`drivers.type`)، والخادمُ والقواعدُ يَقرآنِ الدورَ والنوعَ معاً. وهذا
    // المحرِّرُ كان يُعيدُ كتابةَ الأخيرِ وحدَه عندَ كلِّ حفظ: الشارةُ والعدّادُ
    // يَقولانِ «سائق نقل» والخادمُ لا يَرى سائقاً. فـ`type` قيمةُ قائمةِ الإنشاءِ
    // لا غير، و`storedType` المخزَّنُ عندَ التعديل — يُعرَضُ ولا يُكتَب، ويُقرأُ
    // قراءةً صارمة: الغائبُ «غير مصنَّف» لا سائقٌ مُفترَض.
    String type = 'worker';
    final StaffTypeView storedType = StaffTypeView.of(currentData?['type']);
    String? photoUrl = currentData?['photo_url'];
    Uint8List? selectedImageBytes;
    bool isSaving = false;
    
    final ImagePicker picker = ImagePicker();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return Container(
            height: MediaQuery.of(context).size.height * 0.9,
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.only(topLeft: Radius.circular(35), topRight: Radius.circular(35)),
            ),
            padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                children: [
                  // Premium Handle
                  Container(
                    margin: const EdgeInsets.symmetric(vertical: 12),
                    width: 50, height: 5,
                    decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(10)),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(docId == null ? "تسجيل كادر جديد" : "تعديل بيانات الكادر", 
                                    style: GoogleFonts.tajawal(fontSize: 24, fontWeight: FontWeight.bold, color: const Color(0xFF1E293B))),
                                  Text("يرجى ملء كافة البيانات الرسمية بدقة", style: GoogleFonts.tajawal(fontSize: 12, color: Colors.grey)),
                                ],
                              ),
                              if (docId != null)
                                Container(
                                  decoration: BoxDecoration(color: Colors.red[50], borderRadius: BorderRadius.circular(15)),
                                  child: IconButton(
                                    onPressed: isSaving ? null : () async {
                                      final confirm = await showDialog<bool>(
                                        context: context,
                                        builder: (ctx) => Directionality(
                                          textDirection: TextDirection.rtl,
                                          child: AlertDialog(
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                            title: const Text("حذف نهائي"),
                                            content: const Text("سيُحذف هذا الكادر وحساب دخوله نهائياً ولن يظهر في القائمة. لا يمكن التراجع.\n\nللإيقاف المؤقّت القابل للتراجع استخدم مفتاح التفعيل في القائمة."),
                                            actions: [
                                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("إلغاء")),
                                              ElevatedButton(
                                                onPressed: () => Navigator.pop(ctx, true),
                                                style: ElevatedButton.styleFrom(backgroundColor: Colors.red, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                                                child: const Text("تأكيد الحذف", style: TextStyle(color: Colors.white)),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );

                                      if (confirm == true) {
                                        setDialogState(() => isSaving = true);
                                        try {
                                          // حذف نهائي عبر الدالة الخادمية — لا حذف مستند من العميل:
                                          // حذف drivers وحده يترك حساب Auth حيّاً، وحذف Auth حكرٌ على
                                          // Admin SDK. الدالة تحذف Auth + users + drivers + رموز
                                          // الإشعارات معاً وترفض الحذف إن كان للسائق طلبات نشطة.
                                          // (كان هذا الزر يُعطّل فقط — ومفتاح التفعيل في القائمة
                                          //  يغطي التعطيل أصلاً، فكان زراً مكرَّراً بمسمّى مضلّل.)
                                          await FirebaseFunctions.instance
                                              .httpsCallable('deleteDriverAccount')
                                              .call({'driverId': docId});
                                          // لا تسجيل هنا: الدالة نفسها تكتب سجل
                                          // التدقيق بمخطط الشاشة (timestamp + اسم
                                          // كبير)، فتسجيلٌ ثانٍ = قيدان لعملية واحدة.
                                          if (context.mounted) {
                                            Navigator.pop(ctx);
                                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("تم حذف الكادر نهائياً")));
                                          }
                                        } on FirebaseFunctionsException catch (e) {
                                          // رسالة الدالة (طلبات نشطة/صلاحيات) أوضح بكثير من نص عام.
                                          setDialogState(() => isSaving = false);
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                              content: Text(e.message ?? "تعذّر حذف الكادر"),
                                              backgroundColor: Colors.red,
                                            ));
                                          }
                                        } catch (e) {
                                          setDialogState(() => isSaving = false);
                                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("فشل الحذف: $e")));
                                        }
                                      }
                                    },
                                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                                  ),
                                )
                            ],
                          ),
                          const SizedBox(height: 30),
                          
                          // Premium Image Picker
                          Center(
                            child: GestureDetector(
                              onTap: () async {
                                final XFile? image = await showModalBottomSheet<XFile?>(
                                  context: context,
                                  backgroundColor: Colors.white,
                                  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(25))),
                                  builder: (context) => Container(
                                    padding: const EdgeInsets.symmetric(vertical: 25),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text("اختيار صورة الكادر", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold, fontSize: 16)),
                                        const SizedBox(height: 20),
                                        ListTile(
                                          leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF1E293B)),
                                          title: const Text("التقاط صورة فورية"),
                                          onTap: () async {
                                            final img = await picker.pickImage(source: ImageSource.camera, imageQuality: 50);
                                            if (context.mounted) Navigator.pop(context, img);
                                          },
                                        ),
                                        ListTile(
                                          leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF1E293B)),
                                          title: const Text("اختيار من الاستوديو"),
                                          onTap: () async {
                                            final img = await picker.pickImage(source: ImageSource.gallery, imageQuality: 50);
                                            if (context.mounted) Navigator.pop(context, img);
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                                
                                if (image != null) {
                                  final bytes = await image.readAsBytes();
                                  setDialogState(() => selectedImageBytes = bytes);
                                }
                              },
                              child: Stack(
                                alignment: Alignment.bottomRight,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: const LinearGradient(colors: [Color(0xFF1E293B), Colors.blueAccent]),
                                      boxShadow: [BoxShadow(color: Colors.blueAccent.withValues(alpha: 0.3), blurRadius: 15, offset: const Offset(0, 5))],
                                    ),
                                    child: CircleAvatar(
                                      radius: 60,
                                      backgroundColor: Colors.white,
                                      backgroundImage: selectedImageBytes != null
                                        ? MemoryImage(selectedImageBytes!)
                                        : ((photoUrl != null && photoUrl!.isNotEmpty) ? NetworkImage(photoUrl!) : null) as ImageProvider?,
                                      child: (selectedImageBytes == null && (photoUrl == null || photoUrl!.isEmpty))
                                        ? const Icon(Icons.person_add_rounded, size: 50, color: Colors.grey)
                                        : null,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF1E293B), 
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 3),
                                    ),
                                    child: const Icon(Icons.camera_alt, color: Colors.white, size: 20),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 40),

                          _buildLuxuryField(controller: nameCtrl, label: "الاسم الكامل (كما في الهوية)", icon: Icons.badge_outlined, enabled: !isSaving),
                          const SizedBox(height: 20),
                          _buildLuxuryField(controller: phoneCtrl, label: "رقم الجوال النشط", icon: Icons.phone_android_rounded, keyboardType: TextInputType.phone, enabled: !isSaving),
                          const SizedBox(height: 20),
                          _buildLuxuryField(controller: emailCtrl, label: "البريد الإلكتروني", icon: Icons.alternate_email_rounded, keyboardType: TextInputType.emailAddress, enabled: docId == null && !isSaving),
                          
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 30),
                            child: Row(
                              children: [
                                Expanded(child: Divider()),
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 16),
                                  child: Text("البيانات المهنية والرسمية", style: TextStyle(color: Colors.grey, fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                                Expanded(child: Divider()),
                              ],
                            ),
                          ),
                          
                          // القائمةُ للإنشاءِ وحدَه، والتعديلُ يَعرضُ المخزَّنَ للقراءة.
                          if (docId == null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.grey.shade200)),
                              child: DropdownButtonFormField<String>(
                                // ignore: deprecated_member_use
                                value: type,
                                items: const [
                                  DropdownMenuItem(value: 'driver', child: Text("سائق نقل (ينقل العاملات)")),
                                  DropdownMenuItem(value: 'worker', child: Text("كادر تنظيف (Cleaning)")),
                                ],
                                onChanged: isSaving ? null : (val) {
                                  if (val != null) setDialogState(() => type = val);
                                },
                                decoration: const InputDecoration(border: InputBorder.none, labelText: "تصنيف الموظف"),
                              ),
                            )
                          else
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(20), border: Border.all(color: Colors.grey.shade200)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text("تصنيف الموظف", style: GoogleFonts.tajawal(color: Colors.grey[600], fontSize: 12)),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Icon(storedType.icon, size: 18, color: storedType.ink),
                                      const SizedBox(width: 8),
                                      Text(storedType.label, style: GoogleFonts.tajawal(color: storedType.ink, fontSize: 15, fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text("يُحدَّد التصنيف عند إنشاء الحساب، وتصنيف مختلف يلزمه حساب جديد.", style: GoogleFonts.tajawal(color: Colors.grey[600], fontSize: 11)),
                                ],
                              ),
                            ),
                          const SizedBox(height: 20),
                          
                          Row(
                            children: [
                              Expanded(child: _buildLuxuryField(controller: nationalityCtrl, label: "الجنسية", icon: Icons.public_rounded, enabled: !isSaving)),
                              const SizedBox(width: 15),
                              Expanded(child: _buildLuxuryField(controller: idNumberCtrl, label: "رقم الهوية / الإقامة", icon: Icons.perm_identity_rounded, enabled: !isSaving)),
                            ],
                          ),
                          const SizedBox(height: 20),
                          _buildLuxuryField(controller: idExpiryCtrl, label: "تاريخ انتهاء الوثيقة (YYYY-MM-DD)", icon: Icons.event_busy_rounded, enabled: !isSaving),
                          const SizedBox(height: 20),
                          
                          // (قرار المالك، 2026-09-16) لا حقل مركبة: المركبات مركبات
                          // المؤسسة لا السائق — بقيت رخصة القيادة لأنها صفة الشخص.
                          if (docId == null ? type == 'driver' : !storedType.isWorker) ...[
                            _buildLuxuryField(controller: licenseCtrl, label: "رقم رخصة القيادة", icon: Icons.checklist_rtl_rounded, enabled: !isSaving),
                          ],
                          const SizedBox(height: 20),
                          _buildLuxuryField(controller: salaryCtrl, label: "الراتب الشهري (ر.س)", icon: Icons.payments_rounded, keyboardType: TextInputType.number, enabled: !isSaving),

                          const SizedBox(height: 40),
                          
                          // Save Button
                          SizedBox(
                            width: double.infinity,
                            height: 60,
                            child: isSaving 
                            ? const Center(child: CircularProgressIndicator(color: Color(0xFF1E293B)))
                            : ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF660033),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                  elevation: 5,
                                  shadowColor: const Color(0xFF1E293B).withValues(alpha: 0.4),
                                ),
                                onPressed: () async {
                                  final email = emailCtrl.text.trim().toLowerCase();
                                  final name = nameCtrl.text.trim();
                                  
                                  // الراتبُ كان `double.tryParse(...) ?? 0`
                                  // بلا تحقّق، والحقلُ بلا `inputFormatters`
                                  // — فـ«٣٠٠٠» بأرقامٍ عربيّةٍ تُخزَّنُ صفراً:
                                  // صفحةُ الرواتبِ تَعُدُّه بلا راتبٍ وزرُّ
                                  // «صرف» يَصرفُ له صفراً، و«صافي الأرباح» في
                                  // شاشةِ المحاسبِ يَرتفعُ بمقدارِ راتبِه.
                                  // الفراغُ قرارٌ (لا راتبَ مُسجَّل) والخطأُ يُرفَض.
                                  final double? salaryVal =
                                      optionalNum(salaryCtrl.text, whenEmpty: 0);
                                  if (salaryVal == null) {
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                      content: Text('الراتب الشهري: رقمٌ غيرُ سالب، أو اتركيه فارغاً'),
                                      backgroundColor: Colors.red,
                                    ));
                                    return;
                                  }
                                  if (name.isEmpty || email.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الاسم والبريد الإلكتروني متطلبات أساسية')));
                                    return;
                                  }

                                  // قواعد Firestore تسمح لمدير العمليات بإنشاء users بدور
                                  // 'driver' فقط؛ تسجيل 'worker' يُرفض خادمياً بعد إنشاء
                                  // حساب Auth — نمنعه هنا قبل أي إنشاء برسالة مفهومة.
                                  if (docId == null && type == 'worker' && _role == 'orders_manager') {
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                      content: Text('تسجيل كوادر التنظيف يتطلب صلاحية الإدارة العليا'),
                                      backgroundColor: Colors.red,
                                    ));
                                    return;
                                  }

                                  setDialogState(() => isSaving = true);

                                  try {
                                    if (selectedImageBytes != null) {
                                      final String fileName = "profile_${DateTime.now().millisecondsSinceEpoch}.jpg";
                                      photoUrl = await _firebaseService.uploadWorkerPhoto(selectedImageBytes!, fileName);
                                    }

                                    if (docId != null) {
                                      // لا تصنيفَ في هذا الفرع: يُحدَّدُ عندَ الإنشاءِ
                                      // وحدَه (انظر أعلى الحوار)، فلا يُكتَبُ هنا ولا
                                      // في سجلِّ التدقيق.
                                      final data = {
                                        'name': name,
                                        'phone': phoneCtrl.text.trim(),
                                        'license_info': licenseCtrl.text.trim(),
                                        'nationality': nationalityCtrl.text.trim(),
                                        'id_number': idNumberCtrl.text.trim(),
                                        'id_expiry': idExpiryCtrl.text.trim(),
                                        'photo_url': photoUrl,
                                        'monthly_salary': salaryVal,
                                        'updated_at': FieldValue.serverTimestamp(),
                                      };
                                      await FirebaseFirestore.instance.collection('drivers').doc(docId).update(data);
                                      await FirebaseFirestore.instance.collection('users').doc(docId).update({
                                        'name': name,
                                        'photo_url': photoUrl,
                                      });

                                      await _audit.logAction(
                                        action: ZyiarahAuditService.actionUpdateDriver,
                                        details: {'name': name},
                                        targetId: docId,
                                      );
                                    } else {
                                      final String newId = await _firebaseService.createDriverAccountViaAdmin(
                                        name: name,
                                        phone: phoneCtrl.text.trim(),
                                        email: email,
                                        licenseInfo: licenseCtrl.text.trim(),
                                        role: type,
                                        isActive: true,
                                        nationality: nationalityCtrl.text.trim(),
                                        idNumber: idNumberCtrl.text.trim(),
                                        idExpiry: idExpiryCtrl.text.trim(),
                                        photoUrl: photoUrl,
                                        monthlySalary: salaryVal,
                                      );

                                      await _audit.logAction(
                                        action: ZyiarahAuditService.actionRegisterDriver,
                                        details: {'name': name, 'email': email, 'type': type},
                                        targetId: newId,
                                      );
                                    }
                                    if (context.mounted) Navigator.pop(ctx);
                                  } catch (e) {
                                    setDialogState(() => isSaving = false);
                                    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("حدث خطأ أثناء الحفظ الجذري: $e")));
                                  }
                                },
                                child: Text(docId == null ? "تأكيد التسجيل النهائي" : "تحديث البيانات الرسمية", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold, fontSize: 16)),
                              ),
                          ),
                          const SizedBox(height: 30),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
      ),
    ).whenComplete(() {
      // تخلّص من كل وحدات التحكّم عند إغلاق الـ sheet (كانت تُنشأ 11 وحدة في كل فتح بلا تحرير).
      nameCtrl.dispose();
      phoneCtrl.dispose();
      emailCtrl.dispose();
      licenseCtrl.dispose();
      nationalityCtrl.dispose();
      idNumberCtrl.dispose();
      idExpiryCtrl.dispose();
      salaryCtrl.dispose();
    });
  }



  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: Text("إدارة الكوادر والتوصيل", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold, fontSize: 18)),
          backgroundColor: const Color(0xFF660033),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _showDriverDialog(),
          backgroundColor: const Color(0xFF660033),
          foregroundColor: Colors.white,
          icon: const Icon(Icons.add_task_rounded),
          label: Text("تسجيل كادر جديد", style: GoogleFonts.tajawal(fontWeight: FontWeight.bold)),
        ),
        body: StreamBuilder<QuerySnapshot>(
          stream: _staffStream,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) return _buildShimmerLoading();
            if (snapshot.hasError) {
              // **زرُّ الإعادةِ لازمٌ**: كان القسمُ يَتعافى بالأثرِ الجانبيِّ
              // لكلِّ حرفٍ في حقلِ البحث، وبعدَ تثبيتِ البثِّ يَلتصقُ الخطأُ
              // بلا مَخرج.
              return Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text("تعذّر تحميل الكوادر، تحقّق من الاتصال"),
                TextButton(
                    onPressed: _reopenStaff,
                    child: const Text('إعادة المحاولة')),
              ]));
            }
            if (!snapshot.hasData || snapshot.data!.docs.isEmpty) return const Center(child: Text("لا توجد سجلات"));

            final docs = snapshot.data!.docs;
            final stats = _calculateQuickStats(docs);

            final String q = _search.trim().toLowerCase();
            final filteredDocs = q.isEmpty
                ? docs
                : docs.where((doc) {
                    final driver = doc.data() as Map<String, dynamic>;
                    final name = (driver['name'] ?? '').toString().toLowerCase();
                    final phone = (driver['phone'] ?? '').toString().toLowerCase();
                    final idNumber = (driver['id_number'] ?? '').toString().toLowerCase();
                    return name.contains(q) || phone.contains(q) || idNumber.contains(q);
                  }).toList();

            return Column(
              children: [
                _buildStatsHeader(stats),
                _buildSearchField(),
                Expanded(
                  child: filteredDocs.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.search_off_rounded, size: 48, color: Colors.grey[400]),
                                const SizedBox(height: 12),
                                Text(
                                  "لا نتائج للبحث «${_search.trim()}»",
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.tajawal(color: Colors.grey[600], fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          itemCount: filteredDocs.length,
                          itemBuilder: (context, index) {
                            final doc = filteredDocs[index];
                            final driver = doc.data() as Map<String, dynamic>;
                            return _buildPremiumDriverCard(doc.id, driver);
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (val) => setState(() => _search = val),
        textDirection: TextDirection.rtl,
        style: GoogleFonts.tajawal(fontSize: 14, color: const Color(0xFF1E293B)),
        decoration: InputDecoration(
          hintText: "بحث بالاسم أو الجوال أو رقم الهوية",
          hintStyle: GoogleFonts.tajawal(color: Colors.grey[500], fontSize: 13),
          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF660033), size: 22),
          suffixIcon: _search.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.grey, size: 20),
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _search = '');
                  },
                )
              : null,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Color(0xFF660033), width: 1.5)),
        ),
      ),
    );
  }

  Map<String, int> _calculateQuickStats(List<DocumentSnapshot> docs) {
    int total = docs.length;
    // القارئُ نفسُه الذي يُسمّي الشارة — فلا يَعُدُّ الرأسُ ما لا تَقولُه البطاقات.
    int drivers = docs.where((d) => StaffTypeView.of((d.data() as Map)['type']).isDriver).length;
    int workers = docs.where((d) => StaffTypeView.of((d.data() as Map)['type']).isWorker).length;
    int active = docs.where((d) => (d.data() as Map)['is_active'] ?? true).length;
    
    return {'total': total, 'drivers': drivers, 'workers': workers, 'active': active};
  }

  Widget _buildStatsHeader(Map<String, int> stats) {
    return Container(
      height: 120,
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF1E293B),
        borderRadius: BorderRadius.only(bottomLeft: Radius.circular(30), bottomRight: Radius.circular(30)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _buildMinimalStatCard("الإجمالي", stats['total'].toString(), Colors.blueAccent),
          _buildMinimalStatCard("سائقو النقل", stats['drivers'].toString(), Colors.orangeAccent),
          _buildMinimalStatCard("كوادر تنظيف", stats['workers'].toString(), Colors.pinkAccent),
          _buildMinimalStatCard("نشط حالياً", stats['active'].toString(), Colors.greenAccent),
        ],
      ),
    );
  }

  Widget _buildMinimalStatCard(String label, String value, Color color) {
    return Container(
      width: 110,
      margin: const EdgeInsets.only(left: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(label, style: GoogleFonts.tajawal(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text(value, style: GoogleFonts.tajawal(color: color, fontSize: 22, fontWeight: FontWeight.w900)),
        ],
      ),
    );
  }

  Widget _buildPremiumDriverCard(String docId, Map<String, dynamic> driver) {
    // قراءةٌ صارمةٌ للمخزَّن: مستندٌ بلا تصنيفٍ «غير مصنَّف» بلونٍ محايد، لا
    // «سائق نقل» مُفترَض.
    final StaffTypeView staff = StaffTypeView.of(driver['type']);
    final bool isActive = driver['is_active'] ?? true;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          onTap: () => _showDriverDialog(docId: docId, currentData: driver),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: staff.accent.withValues(alpha: 0.2), width: 2),
                      ),
                      child: CircleAvatar(
                        radius: 28,
                        backgroundColor: Colors.grey[50],
                        // نتحقّق من عدم الفراغ أيضاً: NetworkImage('') يرمي خطأ تحميل (أفاتار مكسور).
                        backgroundImage: (driver['photo_url'] as String?)?.isNotEmpty == true ? NetworkImage(driver['photo_url']) : null,
                        child: (driver['photo_url'] as String?)?.isNotEmpty == true
                          ? null
                          : Icon(staff.icon, color: Colors.grey[400]),
                      ),
                    ),
                    Container(
                      width: 14, height: 14,
                      decoration: BoxDecoration(
                        color: isActive ? Colors.green : Colors.grey,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(driver['name'] ?? 'بدون اسم', style: GoogleFonts.tajawal(fontWeight: FontWeight.bold, fontSize: 15)),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(Icons.phone_android, size: 12, color: Colors.grey[400]),
                          const SizedBox(width: 4),
                          Text(driver['phone'] ?? 'لا يوجد رقم', style: GoogleFonts.tajawal(color: Colors.grey[500], fontSize: 12)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: staff.accent.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          staff.label,
                          style: GoogleFonts.tajawal(color: staff.ink, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 6),
                      // Performance Badge
                      // القاعدةُ في `driver_rating.dart`: العدّادُ هو الفاصل.
                      if ((driverRatingOf(driver['rating_avg'],
                              driver['rating_count']) ??
                          0) >=
                          4.7)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: Colors.amber.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.amber.withValues(alpha: 0.3))),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, color: Colors.amber, size: 10),
                              const SizedBox(width: 4),
                              Text("نخبة المتميزين", style: GoogleFonts.tajawal(color: Colors.amber[900], fontSize: 8, fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                Column(
                  children: [
                    // **«★ ٥٫٠» فوقَ «(٠ تقييم)» سطرانِ يُكذّبانِ أحدَهما
                    // الآخر.** البذرُ `rating: 5.0` يُكتب بلا عدّاد، والخادمُ
                    // يَستثنيه من المتوسّطِ صراحةً — فالعدّادُ هو الفاصل،
                    // والنجمةُ لا تُرسَمُ لمن لم يُقيّمه أحد.
                    Builder(builder: (_) {
                      final bool rated = driverIsRated(
                          driver['rating_avg'], driver['rating_count']);
                      return Row(
                        children: [
                          Icon(Icons.star,
                              color: rated ? Colors.amber : Colors.grey.shade300,
                              size: 14),
                          const SizedBox(width: 4),
                          Text(
                            driverRatingLabel(
                                driver['rating_avg'], driver['rating_count']),
                            style: GoogleFonts.tajawal(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: rated
                                    ? const Color(0xFF1E293B)
                                    : Colors.grey),
                          ),
                        ],
                      );
                    }),
                    Text("(${driver['rating_count'] ?? 0} تقييم)", style: TextStyle(fontSize: 8, color: Colors.grey[400])),
                    const SizedBox(height: 10),
                    Switch(
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      value: isActive, 
                      activeThumbColor: const Color(0xFF1E293B),
                      onChanged: (val) async {
                        try {
                          // الحقولُ الثلاثةُ معاً — `driver_activation.dart`.
                          // كان `{'is_active': val}` وحدَه، فيُظهرُ المعطَّلَ
                          // «متاحاً» في لوحةِ الويبِ ويَعدُّه عدّادُها.
                          await FirebaseFirestore.instance
                              .collection('drivers')
                              .doc(docId)
                              .update(driverActivationFields(active: val));
                          await _audit.logAction(
                            action: ZyiarahAuditService.actionToggleDriver,
                            details: {'name': driver['name'], 'status': val ? 'نشط' : 'معطل'},
                            targetId: docId,
                          );
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text(val ? "تم تفعيل الحساب بنجاح ✅" : "تم تعطيل الحساب"),
                              backgroundColor: val ? Colors.green : Colors.orange,
                              duration: const Duration(seconds: 1),
                            ));
                          }
                        } catch (e) {
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("فشل التحديث: $e")));
                        }
                      }
                    ),
                    Text(isActive ? "متصل" : "معطل", style: GoogleFonts.tajawal(fontSize: 9, color: isActive ? Colors.green : Colors.grey, fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShimmerLoading() {
    return Shimmer.fromColors(
      baseColor: Colors.grey[300]!,
      highlightColor: Colors.grey[100]!,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: 8,
        itemBuilder: (context, index) {
          return Container(
            height: 70,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          );
        },
      ),
    );
  }

  Widget _buildLuxuryField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType keyboardType = TextInputType.text,
    bool enabled = true,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: keyboardType,
        style: GoogleFonts.tajawal(fontSize: 14, color: const Color(0xFF1E293B)),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: GoogleFonts.tajawal(color: Colors.grey[600], fontSize: 13),
          prefixIcon: Icon(icon, color: const Color(0xFF1E293B).withValues(alpha: 0.7), size: 20),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide(color: Colors.grey.shade100)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide(color: Colors.grey.shade100)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: const BorderSide(color: Color(0xFF1E293B), width: 1.5)),
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        ),
      ),
    );
  }
}
