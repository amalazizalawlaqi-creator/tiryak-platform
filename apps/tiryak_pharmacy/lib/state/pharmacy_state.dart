import 'package:flutter/material.dart';
import 'package:tiryak_core/tiryak_core.dart';

class PharmacyState extends ChangeNotifier {
  final TiryakApiClient api;
  final TiryakOfflineService offline = TiryakOfflineService();

  bool loading = true;
  bool offlineMode = false;
  String? error;

  List<Map<String, dynamic>> inventory = [];
  List<Map<String, dynamic>> globalMedicines = [];
  List<Map<String, dynamic>> orders = [];
  List<Map<String, dynamic>> sosRequests = [];
  List<Map<String, dynamic>> inquiries = [];
  List<Map<String, dynamic>> rxRequests = [];
  List<Map<String, dynamic>> batches = [];
  List<Map<String, dynamic>> coldLogs = [];
  List<Map<String, dynamic>> shipments = [];
  List<Map<String, dynamic>> allPharmacies = [];
  List<Map<String, dynamic>> paymentBreakdown = [];
  Map<String, dynamic>? pharmacyInfo;
  Map<String, dynamic>? coldChainHealth;
  Map<String, dynamic>? accountingSummary;
  List<Map<String, dynamic>> recentSales = [];
  List<Map<String, dynamic>> recentExpenses = [];

  // POS Cart: medicineId -> { item, qty }
  final Map<String, Map<String, dynamic>> posCart = {};

  PharmacyState(this.api);

  int get pendingOrdersCount =>
      orders.where((o) => o['status'] == 'PENDING' || o['status'] == 'CONFIRMED').length;

  int get openSosCount => sosRequests.where((s) => s['status'] == 'BROADCASTING').length;

  int get pendingInquiriesCount => inquiries.where((i) => i['status'] == 'PENDING').length;

  int get pendingRxCount =>
      rxRequests.where((c) => c['status'] == 'PENDING' && (c['quote_status'] ?? 'NONE') == 'NONE').length;

  int get alertsCount => pendingOrdersCount + openSosCount + pendingRxCount + pendingInquiriesCount;

  double get posSubtotal {
    double sum = 0;
    for (final entry in posCart.values) {
      final it = entry['item'] as Map<String, dynamic>;
      final unit = (it['unit_price'] as num?)?.toDouble() ?? 0;
      final disc = (it['discount_percent'] as num?)?.toDouble() ?? 0;
      final finalPrice = (unit * (1 - disc / 100)).roundToDouble();
      sum += finalPrice * (entry['qty'] as int);
    }
    return sum;
  }

  int get posTotalUnits => posCart.values.fold(0, (s, e) => s + (e['qty'] as int));

  String addToPosCart(Map<String, dynamic> item) {
    final medId = item['medicine_id'].toString();
    final stock = (item['stock_quantity'] as num?)?.toInt() ?? 0;
    if (stock <= 0) {
      return 'OUT_OF_STOCK';
    }
    final thermal = (item['batch_thermal_status'] ?? 'SAFE').toString();
    if (item['requires_cold_chain'] == true && thermal == 'COMPROMISED') {
      return 'COMPROMISED';
    }
    if (posCart.containsKey(medId)) {
      final cur = posCart[medId]!['qty'] as int;
      if (cur >= stock) return 'MAX_STOCK';
      posCart[medId]!['qty'] = cur + 1;
    } else {
      posCart[medId] = {'item': item, 'qty': 1};
    }
    notifyListeners();
    return 'OK';
  }

  void setPosItemQty(String medId, int qty) {
    if (!posCart.containsKey(medId)) return;
    if (qty <= 0) {
      posCart.remove(medId);
    } else {
      final stock = (posCart[medId]!['item']['stock_quantity'] as num?)?.toInt() ?? 999;
      posCart[medId]!['qty'] = qty.clamp(1, stock);
    }
    notifyListeners();
  }

  void clearPosCart() {
    posCart.clear();
    notifyListeners();
  }

  Future<void> loadAll() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      await offline.syncPendingQueue(api);
      await offline.loadPublicKey();
      try {
        final pk = await api.get('/prescriptions/public-key');
        if (pk is Map && pk['modulusHex'] != null && pk['exponentHex'] != null) {
          await offline.savePublicKey(pk['modulusHex'].toString(), pk['exponentHex'].toString());
        }
      } catch (_) {}

      final inv = await api.get('/pharmacist/inventory');
      final acc = await api.get('/pharmacist/accounting/summary');
      final ord = await api.get('/orders');
      final sos = await api.get('/sos');
      final cons = await api.get('/consultations');
      final cc = await api.get('/cold-chain/status');
      final shps = await api.get('/shipments');
      final pharms = await api.get('/pharmacies');
      final meds = await api.get('/medicines');

      inventory = List<Map<String, dynamic>>.from(inv);
      globalMedicines = List<Map<String, dynamic>>.from(meds);
      orders = List<Map<String, dynamic>>.from(ord);
      sosRequests = List<Map<String, dynamic>>.from(sos);
      rxRequests = List<Map<String, dynamic>>.from(cons);
      try {
        final inq = await api.get('/inquiries');
        inquiries = List<Map<String, dynamic>>.from(inq);
      } catch (_) {}
      shipments = List<Map<String, dynamic>>.from(shps);
      allPharmacies = List<Map<String, dynamic>>.from(pharms);

      if (cc is Map) {
        pharmacyInfo = cc['pharmacy'] is Map ? Map<String, dynamic>.from(cc['pharmacy']) : null;
        coldChainHealth = cc['health'] is Map ? Map<String, dynamic>.from(cc['health']) : null;
        coldLogs = List<Map<String, dynamic>>.from(cc['logs'] ?? []);
        batches = List<Map<String, dynamic>>.from(cc['batches'] ?? []);
      }
      if (acc is Map) {
        accountingSummary = acc['summary'] is Map ? Map<String, dynamic>.from(acc['summary']) : {};
        paymentBreakdown = List<Map<String, dynamic>>.from(acc['paymentBreakdown'] ?? []);
        recentSales = List<Map<String, dynamic>>.from(acc['recentSales'] ?? []);
        recentExpenses = List<Map<String, dynamic>>.from(acc['recentExpenses'] ?? []);
      }

      offlineMode = false;
      await offline.saveMedicines(inventory);
    } catch (e) {
      final cachedInv = await offline.getCachedMedicines();
      if (inventory.isEmpty) inventory = cachedInv;
      offlineMode = true;
      error = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> completePosSale({
    required String customerName,
    required String paymentMethod,
    required double discountAmount,
    String notes = '',
  }) async {
    final body = {
      'items': posCart.entries.map((e) => {'medicineId': e.key, 'quantity': e.value['qty']}).toList(),
      'customerName': customerName.trim().isEmpty ? 'عميل نقدي' : customerName.trim(),
      'paymentMethod': paymentMethod,
      'discountAmount': discountAmount,
      'notes': notes,
    };

    try {
      final res = await api.post('/pharmacist/pos/sale', body);
      final sale = res is Map && res['sale'] is Map
          ? Map<String, dynamic>.from(res['sale'])
          : Map<String, dynamic>.from(res as Map);
      posCart.clear();
      await loadAll();
      return {'online': true, 'sale': sale};
    } catch (e) {
      if (e is TiryakApiException) rethrow;
      await offline.enqueueOfflineAction({'method': 'POST', 'path': '/pharmacist/pos/sale', 'body': body});
      posCart.clear();
      notifyListeners();
      return {'online': false};
    }
  }
}
