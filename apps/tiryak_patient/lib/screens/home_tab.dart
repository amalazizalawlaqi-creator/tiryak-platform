import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tiryak_core/tiryak_core.dart';
import '../state/patient_state.dart';
import 'consult_ai_sheets.dart';
import 'patient_dialogs.dart';

class HomeTab extends StatefulWidget {
  final void Function(int tabIndex) onNavigateTab;
  final VoidCallback onOpenScanner;
  final VoidCallback onOpenSosDialog;
  final VoidCallback onOpenAuthSheet;
  final VoidCallback onOpenSendRxSheet;
  final VoidCallback onOpenCartSheet;
  final VoidCallback onOpenPartnerRegister;
  final VoidCallback onOpenInquirySheet;

  const HomeTab({
    super.key,
    required this.onNavigateTab,
    required this.onOpenScanner,
    required this.onOpenSosDialog,
    required this.onOpenAuthSheet,
    required this.onOpenSendRxSheet,
    required this.onOpenCartSheet,
    required this.onOpenPartnerRegister,
    required this.onOpenInquirySheet,
  });

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<HomeTab> {
  final _searchCtrl = TextEditingController();
  final _promoCtrl = PageController(viewportFraction: 0.94);
  Timer? _promoTimer;
  int _promoIndex = 0;
  bool _showCategories = false;

  @override
  void initState() {
    super.initState();
    _promoTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_promoCtrl.hasClients) return;
      final next = (_promoIndex + 1) % 3;
      _promoCtrl.animateToPage(next, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    });
  }

  @override
  void dispose() {
    _promoTimer?.cancel();
    _promoCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _triggerSearch(String q) {
    context.read<PatientState>().refreshOffers(search: q.trim());
    widget.onNavigateTab(1);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<PatientState>();
    final api = context.watch<TiryakApiClient>();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final userName = api.currentUser?['name']?.toString();
    final featured = state.featuredOffers;

    final promos = [
      (
        'assets/catalog/banner_delivery.png',
        'توصيل فوري وآمن للأدوية المبردة خلال 90 دقيقة',
        'مراقبة حرارة مستمرة من الصيدلية حتى باب منزلك',
        'تصفح المتجر',
        () => widget.onNavigateTab(1),
      ),
      (
        'assets/catalog/banner_rx.png',
        'اطلب أدويتك بصورة الروشتة في ثوانٍ',
        'اختر الصيدلية في مدينتك وأرسل الروشتة لتجهيزها فوراً',
        'إرسال روشتة',
        widget.onOpenSendRxSheet,
      ),
      (
        'assets/catalog/banner_delivery.png',
        'ابحث عن الدواء والبديل المشابه بنفس الفعالية',
        'قارن أسعار الصيدليات القريبة وأضف لسلة المشتريات',
        'فتح السلة',
        widget.onOpenCartSheet,
      ),
    ];

    return RefreshIndicator(
      onRefresh: state.loadAll,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
        children: [
          if (state.isOfflineMode || state.pendingSyncCount > 0)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: TiryakColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: TiryakColors.warning),
              ),
              child: Row(
                children: [
                  const Icon(Icons.offline_pin_outlined, color: TiryakColors.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.isOfflineMode
                          ? 'وضع عدم الاتصال: تصفح الأدوية المحفوظة والوصفات وبطاقة الطوارئ بدون نت.'
                          : 'يوجد ${state.pendingSyncCount} طلبات بانتظار المزامنة التلقائية.',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

          // Chefaa-Style City Delivery Bar + Guide
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                  decoration: BoxDecoration(
                    color: isDark ? TiryakColors.darkSurface : Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.25)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: PatientState.allCities.contains(state.selectedGov) ? state.selectedGov : 'الكل',
                      isExpanded: true,
                      icon: const Icon(Icons.keyboard_arrow_down_rounded, color: TiryakColors.emerald),
                      items: PatientState.allCities
                          .map((city) => DropdownMenuItem(
                                value: city,
                                child: Row(
                                  children: [
                                    const Icon(Icons.location_on_outlined, size: 18, color: TiryakColors.emerald),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        city == 'الكل' ? 'التوصيل إلى: كل المحافظات' : 'التوصيل إلى: $city',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ],
                                ),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v != null) state.refreshOffers(gov: v);
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => showDialog(context: context, builder: (_) => const AppGuideDialog()),
                icon: const Icon(Icons.help_outline_rounded, size: 18),
                label: const Text('دليل التطبيق', style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Search Bar + Camera Scan
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onSubmitted: _triggerSearch,
                  decoration: InputDecoration(
                    hintText: 'ابحث عن دواء، مادة علمية، أو مستلزم طبي...',
                    prefixIcon: const Icon(Icons.search_rounded, color: TiryakColors.emerald),
                    suffixIcon: IconButton(
                      tooltip: 'بحث',
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: () => _triggerSearch(_searchCtrl.text),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'تصوير العلبة أو الروشتة',
                style: IconButton.styleFrom(backgroundColor: TiryakColors.emerald),
                onPressed: widget.onOpenScanner,
                icon: const Icon(Icons.camera_alt_rounded, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Chefaa Dual Hero CTAs: Order with Prescription + Ask a Pharmacist
          Row(
            children: [
              Expanded(
                child: _HeroActionTile(
                  icon: Icons.document_scanner_rounded,
                  color: TiryakColors.emerald,
                  title: 'اطلب بالروشتة',
                  subtitle: 'صوّر الروشتة وأرسلها لصيدلية',
                  onTap: widget.onOpenSendRxSheet,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HeroActionTile(
                  icon: Icons.medical_services_rounded,
                  color: TiryakColors.cyan,
                  title: 'الاستشارات الطبية',
                  subtitle: 'اختر المرض والطبيب وأرسل فحوصاتك',
                  onTap: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => const ConsultationHubSheet(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Auto-Rotating Chefaa Visual Promo Carousel
          SizedBox(
            height: 158,
            child: PageView.builder(
              controller: _promoCtrl,
              itemCount: promos.length,
              onPageChanged: (idx) => setState(() => _promoIndex = idx),
              itemBuilder: (_, i) {
                final p = promos[i];
                return Container(
                  margin: const EdgeInsets.only(left: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: const LinearGradient(
                      colors: [Color(0xFF065F46), Color(0xFF0E7490)],
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Opacity(
                        opacity: 0.34,
                        child: Image.asset(
                          p.$1,
                          package: 'tiryak_core',
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Colors.black.withValues(alpha: 0.58), Colors.black.withValues(alpha: 0.15)],
                            begin: Alignment.centerRight,
                            end: Alignment.centerLeft,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              p.$2,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              p.$3,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                            ),
                            const Spacer(),
                            ElevatedButton(
                              onPressed: p.$5,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: TiryakColors.emerald,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              ),
                              child: Text(p.$4, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(
              promos.length,
              (i) => Container(
                width: _promoIndex == i ? 18 : 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: _promoIndex == i ? TiryakColors.emerald : TiryakColors.emerald.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Collapsible Category Filter Strip (hidden by default; auto-hides after selection)
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _showCategories = !_showCategories),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isDark ? TiryakColors.darkSurface : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: TiryakColors.emerald.withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.category_outlined, size: 18, color: TiryakColors.emerald),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      state.selectedCategory == 'الكل'
                          ? 'تصنيفات وأقسام الأدوية (اضغط للاختيار)'
                          : 'التصنيف المختار: ${state.selectedCategory}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                  ),
                  Icon(_showCategories ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded),
                ],
              ),
            ),
          ),
          if (_showCategories) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: PatientState.categories.map((cat) {
                final selected = state.selectedCategory == cat;
                return ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) {
                    setState(() => _showCategories = false);
                    state.refreshOffers(category: cat);
                    widget.onNavigateTab(1);
                  },
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 14),

          // Featured Medicines Store Shelf (with Images + Add to Cart!)
          Row(
            children: [
              Expanded(
                child: Text(
                  userName != null ? 'مرحباً $userName • أدوية متوفرة الآن' : 'أدوية وعروض متوفرة الآن في ترياق',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton(
                onPressed: () => widget.onNavigateTab(1),
                child: const Text('عرض الكل'),
              ),
            ],
          ),
          if (featured.isNotEmpty)
            SizedBox(
              height: 224,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: featured.length,
                itemBuilder: (_, i) {
                  final o = featured[i];
                  final inCart = state.qtyInCart(o['pharmacyId'], o['medicineId']);
                  final disc = (o['discountPercent'] as num?)?.toInt() ?? 0;
                  return SizedBox(
                    width: 168,
                    child: Card(
                      margin: const EdgeInsets.only(left: 10),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Stack(
                              children: [
                                Center(
                                  child: TiryakMedicineImage(
                                    requiresColdChain: o['requiresColdChain'] == true,
                                    size: 76,
                                  ),
                                ),
                                if (disc > 0)
                                  Positioned(
                                    top: 0,
                                    right: 0,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: TiryakColors.danger,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text('-$disc%',
                                          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${o['nameAr']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                            ),
                            Text(
                              '${o['pharmacyName']} • ${o['governorate']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11, color: TiryakColors.lightMuted),
                            ),
                            const Spacer(),
                            Text(
                              '${o['finalPrice']} ر.ي',
                              style: const TextStyle(fontWeight: FontWeight.bold, color: TiryakColors.emerald, fontSize: 14),
                            ),
                            const SizedBox(height: 6),
                            if (inCart == 0)
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                                  ),
                                  onPressed: () {
                                    state.addToCart(o);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        duration: const Duration(seconds: 2),
                                        content: Text('تمت إضافة ${o['nameAr']} إلى سلة المشتريات'),
                                        action: SnackBarAction(label: 'السلة', onPressed: widget.onOpenCartSheet),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.add_shopping_cart_rounded, size: 15),
                                  label: const Text('أضف للسلة'),
                                ),
                              )
                            else
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.remove_circle_outline, size: 20),
                                    onPressed: () => state.decrementCartItem('${o['pharmacyId']}::${o['medicineId']}'),
                                  ),
                                  Text('$inCart', style: const TextStyle(fontWeight: FontWeight.bold)),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.add_circle_outline, size: 20, color: TiryakColors.emerald),
                                    onPressed: () => state.addToCart(o),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            )
          else if (state.loading)
            const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
          else
            Card(
              child: ListTile(
                leading: const Icon(Icons.medication_rounded, color: TiryakColors.emerald),
                title: const Text('اسحب لتحديث قائمة الأدوية'),
                trailing: !api.isAuthenticated
                    ? ElevatedButton(onPressed: widget.onOpenAuthSheet, child: const Text('دخول'))
                    : null,
              ),
            ),

          const SizedBox(height: 18),
          const Text('ماذا تريد أن تفعل الآن؟', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),

          GridView.count(
            crossAxisCount: MediaQuery.sizeOf(context).width > 720 ? 3 : 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: MediaQuery.sizeOf(context).width > 720 ? 1.35 : 1.08,
            children: [
              _ServiceCard(
                icon: Icons.medication_outlined,
                color: TiryakColors.emerald,
                title: 'بحث وشراء دواء',
                subtitle: 'مع عرض البدائل المشابهة',
                onTap: () => widget.onNavigateTab(1),
              ),
              _ServiceCard(
                icon: Icons.shopping_cart_checkout_rounded,
                color: Colors.teal,
                title: 'سلة المشتريات (${state.cartCount})',
                subtitle: 'تجميع الطلبات والدفع أو الاستلام',
                onTap: widget.onOpenCartSheet,
              ),
              _ServiceCard(
                icon: Icons.medical_services_outlined,
                color: TiryakColors.cyan,
                title: 'الاستشارات الطبية',
                subtitle: 'تشخيص جديد أو متابعة مع طبيبك',
                onTap: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const ConsultationHubSheet(),
                ),
              ),
              _ServiceCard(
                icon: Icons.fact_check_outlined,
                color: Colors.deepPurple,
                title: 'تأكد من توفر دواء',
                subtitle: 'استفسار لصيدلية قبل الشراء',
                onTap: widget.onOpenInquirySheet,
              ),
              _ServiceCard(
                icon: Icons.campaign_rounded,
                color: TiryakColors.danger,
                title: 'طلب دواء مفقود عاجل',
                subtitle: 'إشعار فوري لجميع الصيدليات',
                onTap: widget.onOpenSosDialog,
              ),
              _ServiceCard(
                icon: Icons.alarm_on_rounded,
                color: TiryakColors.gold,
                title: 'رعايتي ومنبهي',
                subtitle: 'جدول الجرعات وبطاقة الطوارئ',
                onTap: () => widget.onNavigateTab(3),
              ),
              _ServiceCard(
                icon: Icons.qr_code_2_rounded,
                color: Colors.indigo,
                title: 'طلباتي وتذاكر QR',
                subtitle: 'تذاكر الاستلام والوصفات',
                onTap: () => widget.onNavigateTab(2),
              ),
            ],
          ),

          const SizedBox(height: 16),
          // Chefaa-style Partner Pharmacy Registration CTA Card
          Card(
            color: TiryakColors.emerald.withValues(alpha: 0.08),
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: TiryakColors.emerald,
                child: Icon(Icons.store_mall_directory_rounded, color: Colors.white),
              ),
              title: const Text('هل تمتلك صيدلية؟ انضم إلى شركاء ترياق', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              subtitle: const Text('سجّل صيدليتك لاستقبال الطلبات والروشتات المصورة وإدارة المبيعات', style: TextStyle(fontSize: 12)),
              trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
              onTap: widget.onOpenPartnerRegister,
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroActionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _HeroActionTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: TiryakColors.lightMuted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ServiceCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(height: 8),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
              const SizedBox(height: 2),
              Text(subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: TiryakColors.lightMuted)),
            ],
          ),
        ),
      ),
    );
  }
}
