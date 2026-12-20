import 'package:flutter/material.dart';
import 'package:tiryak_core/tiryak_core.dart';

class CartLineItem {
  final Map<String, dynamic> offer;
  int quantity;

  CartLineItem({required this.offer, this.quantity = 1});

  String get key => '${offer['pharmacyId']}::${offer['medicineId']}';
  double get unitPrice => (offer['unitPrice'] as num?)?.toDouble() ?? (offer['finalPrice'] as num?)?.toDouble() ?? 0;
  double get finalPrice => (offer['finalPrice'] as num?)?.toDouble() ?? unitPrice;
  double get lineTotal => finalPrice * quantity;
  double get lineSavings => ((unitPrice - finalPrice) * quantity).clamp(0, 99999999);
}

class PatientState extends ChangeNotifier {
  final TiryakApiClient api;
  final TiryakOfflineService offline = TiryakOfflineService();

  bool loading = false;
  bool isOfflineMode = false;
  String? error;

  List<Map<String, dynamic>> medicines = [];
  List<Map<String, dynamic>> pharmacies = [];
  List<Map<String, dynamic>> inventoryOffers = [];
  List<Map<String, dynamic>> directMatches = [];
  List<Map<String, dynamic>> similarAlternatives = [];
  List<Map<String, dynamic>> doctors = [];
  List<Map<String, dynamic>> orders = [];
  List<Map<String, dynamic>> prescriptions = [];
  List<Map<String, dynamic>> consultations = [];
  List<Map<String, dynamic>> sosRequests = [];
  List<Map<String, dynamic>> inquiries = [];
  List<Map<String, dynamic>> notifications = [];
  List<Map<String, dynamic>> reminders = [];
  Map<String, dynamic>? medicalProfile;
  Map<String, dynamic>? wallet;
  Map<String, dynamic>? platformAccounts;
  List<Map<String, dynamic>> topupRequests = [];

  // Chefaa-style Shopping Cart
  final Map<String, CartLineItem> _cart = {};

  String selectedGov = 'الكل';
  String selectedCategory = 'الكل';
  String searchQuery = '';
  bool onlySelectedGov = false;
  int pendingSyncCount = 0;

  static const List<String> allCities = TiryakConstants.yemenGovernorates;

  static const List<String> categories = [
    'الكل',
    'أدوية نادرة',
    'أمراض مزمنة',
    'مضادات حيوية',
    'مسكنات وخافض حرارة',
    'الجهاز الهضمي',
    'فيتامينات ومكملات',
  ];

  PatientState(this.api);

  List<CartLineItem> get cartItems => _cart.values.toList();
  int get cartCount => _cart.values.fold(0, (s, item) => s + item.quantity);
  double get cartSubtotal => _cart.values.fold(0, (s, item) => s + item.lineTotal);
  double get cartSavings => _cart.values.fold(0, (s, item) => s + item.lineSavings);

  int qtyInCart(dynamic pharmacyId, dynamic medicineId) {
    return _cart['$pharmacyId::$medicineId']?.quantity ?? 0;
  }

  void addToCart(Map<String, dynamic> offer) {
    final key = '${offer['pharmacyId']}::${offer['medicineId']}';
    final maxStock = ((offer['stockQuantity'] ?? 1) as num).toInt().clamp(1, 999);
    if (_cart.containsKey(key)) {
      if (_cart[key]!.quantity < maxStock) {
        _cart[key]!.quantity++;
      }
    } else {
      _cart[key] = CartLineItem(offer: Map<String, dynamic>.from(offer), quantity: 1);
    }
    notifyListeners();
  }

  void decrementCartItem(String key) {
    if (!_cart.containsKey(key)) return;
    if (_cart[key]!.quantity > 1) {
      _cart[key]!.quantity--;
    } else {
      _cart.remove(key);
    }
    notifyListeners();
  }

  void removeCartItem(String key) {
    _cart.remove(key);
    notifyListeners();
  }

  void clearCart() {
    _cart.clear();
    notifyListeners();
  }

  Future<bool> checkoutCart({
    required String serviceType,
    required String deliveryAddress,
    required String paymentMethod,
    String paymentReference = '',
    String paymentReceiptImageUrl = '',
    String notes = '',
    bool confirmCriticalOverride = false,
  }) async {
    if (_cart.isEmpty) return true;
    // Group items per pharmacy cleanly (same structure as POST /orders)
    final Map<String, List<CartLineItem>> byPharmacy = {};
    for (final line in _cart.values) {
      final pid = line.offer['pharmacyId'].toString();
      byPharmacy.putIfAbsent(pid, () => []).add(line);
    }

    bool allOnline = true;
    try {
      for (final entry in byPharmacy.entries) {
        final firstOffer = entry.value.first.offer;
        final city = selectedGov == 'الكل' ? (firstOffer['governorate'] ?? 'صنعاء') : selectedGov;
        final body = {
          'pharmacyId': entry.key,
          'items': entry.value
              .map((l) => {'medicineId': l.offer['medicineId'], 'quantity': l.quantity})
              .toList(),
          'deliveryAddress': notes.trim().isNotEmpty ? '$deliveryAddress ($notes)' : deliveryAddress,
          'governorate': city,
          'serviceType': serviceType,
          'paymentMethod': paymentMethod,
          'paymentReference': paymentReference,
          'paymentReceiptImageUrl': paymentReceiptImageUrl,
          'confirmCriticalOverride': confirmCriticalOverride,
        };
        final sentOnline = await submitOrderOrQueue(body);
        if (!sentOnline) allOnline = false;
        // Remove only the successfully submitted/queued pharmacy items
        for (final line in entry.value) {
          _cart.remove(line.key);
        }
      }
    } finally {
      notifyListeners();
    }
    return allOnline;
  }

  List<Map<String, dynamic>> get featuredOffers {
    final available = inventoryOffers.where((o) => o['isAvailable'] == true).toList();
    if (available.isNotEmpty) return available.take(8).toList();
    return inventoryOffers.take(8).toList();
  }

  Future<void> _refreshQueueCount() async {
    final q = await offline.getOfflineQueue();
    pendingSyncCount = q.length;
  }

  Future<void> loadPublicCatalog() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      await offline.syncPendingQueue(api);
      await _refreshQueueCount();
      await offline.loadPublicKey();
      try {
        final pk = await api.get('/prescriptions/public-key');
        if (pk is Map && pk['modulusHex'] != null && pk['exponentHex'] != null) {
          await offline.savePublicKey(pk['modulusHex'].toString(), pk['exponentHex'].toString());
        }
      } catch (_) {}

      final meds = await api.get('/medicines');
      final pharms = await api.get('/pharmacies');
      final docs = await api.get('/doctors');

      medicines = List<Map<String, dynamic>>.from(meds);
      pharmacies = List<Map<String, dynamic>>.from(pharms);
      doctors = List<Map<String, dynamic>>.from(docs);

      await offline.saveMedicines(medicines);
      await offline.savePharmacies(pharmacies);

      await refreshOffers(notify: false);
      isOfflineMode = false;
    } catch (_) {
      isOfflineMode = true;
      medicines = await offline.getCachedMedicines();
      pharmacies = await offline.getCachedPharmacies();
      final cachedOffers = await offline.getCachedOffers();
      inventoryOffers = _filterOffersLocally(cachedOffers);
      await _refreshQueueCount();
      error = 'أنت تعمل الآن في وضع عدم الاتصال (البيانات محفوظة محلياً)';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  List<Map<String, dynamic>> _filterOffersLocally(List<Map<String, dynamic>> source) {
    final q = searchQuery.trim().toLowerCase();
    final cat = selectedCategory == 'الكل' ? '' : selectedCategory.toLowerCase();
    return source.where((o) {
      if (onlySelectedGov && selectedGov != 'الكل') {
        if (!(o['governorate'] ?? '').toString().contains(selectedGov)) return false;
      }
      if (cat.isNotEmpty) {
        final oCat = (o['category'] ?? '').toString().toLowerCase();
        if (!oCat.contains(cat) && !(cat.contains('نادر') && o['isRareMedicine'] == true)) {
          return false;
        }
      }
      if (q.isNotEmpty) {
        final hay = '${o['nameAr']} ${o['nameEn']} ${o['scientificName']} ${o['pharmacyName']}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> refreshOffers({
    String? gov,
    String? search,
    String? category,
    bool? onlyCity,
    String sortBy = 'smart',
    bool notify = true,
  }) async {
    if (gov != null) selectedGov = gov;
    if (search != null) searchQuery = search;
    if (category != null) selectedCategory = category;
    if (onlyCity != null) onlySelectedGov = onlyCity;

    try {
      final apiGov = (onlySelectedGov && selectedGov != 'الكل') ? selectedGov : 'الكل';
      if (searchQuery.trim().isNotEmpty || selectedCategory != 'الكل') {
        final catParam = selectedCategory == 'الكل' ? '' : selectedCategory;
        final smart = await api.get(
          '/medicines/search-smart?q=${Uri.encodeComponent(searchQuery)}&governorate=${Uri.encodeComponent(apiGov)}&category=${Uri.encodeComponent(catParam)}',
        );
        directMatches = List<Map<String, dynamic>>.from(smart['directMatches'] ?? []);
        similarAlternatives = List<Map<String, dynamic>>.from(smart['similarAlternatives'] ?? []);
        var offers = List<Map<String, dynamic>>.from(smart['offers'] ?? []);
        if (selectedGov != 'الكل' && !onlySelectedGov) {
          offers.sort((a, b) {
            final aSame = (a['governorate'] ?? '').toString().contains(selectedGov) ? 0 : 1;
            final bSame = (b['governorate'] ?? '').toString().contains(selectedGov) ? 0 : 1;
            return aSame.compareTo(bSame);
          });
        }
        inventoryOffers = offers;
      } else {
        directMatches = [];
        similarAlternatives = [];
        final inv = await api.get(
          '/inventory?governorate=${Uri.encodeComponent(apiGov)}&search=${Uri.encodeComponent(searchQuery)}&sortBy=$sortBy',
        );
        var offers = List<Map<String, dynamic>>.from(inv);
        if (selectedGov != 'الكل' && !onlySelectedGov) {
          offers.sort((a, b) {
            final aSame = (a['governorate'] ?? '').toString().contains(selectedGov) ? 0 : 1;
            final bSame = (b['governorate'] ?? '').toString().contains(selectedGov) ? 0 : 1;
            return aSame.compareTo(bSame);
          });
        }
        inventoryOffers = offers;
        await offline.saveOffers(offers);
      }
      isOfflineMode = false;
    } catch (_) {
      isOfflineMode = true;
      final cached = await offline.getCachedOffers();
      inventoryOffers = _filterOffersLocally(cached);
    }
    if (notify) notifyListeners();
  }

  Future<void> loadPrivateData() async {
    await _refreshQueueCount();
    if (!api.isAuthenticated) {
      medicalProfile = await offline.getCachedMedicalProfile();
      prescriptions = await offline.getCachedPrescriptions();
      reminders = await offline.getCachedReminders();
      notifyListeners();
      return;
    }
    try {
      await offline.syncPendingQueue(api);
      await _refreshQueueCount();
      await offline.loadPublicKey();
      try {
        final pk = await api.get('/prescriptions/public-key');
        if (pk is Map && pk['modulusHex'] != null && pk['exponentHex'] != null) {
          await offline.savePublicKey(pk['modulusHex'].toString(), pk['exponentHex'].toString());
        }
      } catch (_) {}

      final profRes = await api.get('/patients/me/profile');
      medicalProfile = Map<String, dynamic>.from(profRes['profile']);
      await offline.saveMedicalProfile(medicalProfile!);

      final ordRes = await api.get('/orders');
      orders = List<Map<String, dynamic>>.from(ordRes);

      final rxRes = await api.get('/prescriptions');
      prescriptions = List<Map<String, dynamic>>.from(rxRes);
      await offline.savePrescriptions(prescriptions);

      final consRes = await api.get('/consultations');
      consultations = List<Map<String, dynamic>>.from(consRes);

      final sosRes = await api.get('/sos');
      sosRequests = List<Map<String, dynamic>>.from(sosRes);

      try {
        final inqRes = await api.get('/inquiries');
        inquiries = List<Map<String, dynamic>>.from(inqRes);
      } catch (_) {}

      try {
        final notifRes = await api.get('/notifications');
        notifications = List<Map<String, dynamic>>.from(notifRes);
      } catch (_) {}

      final remRes = await api.get('/patients/reminders');
      reminders = List<Map<String, dynamic>>.from(remRes);
      await offline.saveReminders(reminders);

      try {
        final wRes = await api.get('/auth/wallet');
        if (wRes is Map) {
          if (wRes['wallet'] is Map) wallet = Map<String, dynamic>.from(wRes['wallet']);
          if (wRes['platformAccounts'] is Map) {
            platformAccounts = Map<String, dynamic>.from(wRes['platformAccounts']);
          }
          if (wRes['topupRequests'] is List) {
            topupRequests = List<Map<String, dynamic>>.from(wRes['topupRequests']);
          }
        }
      } catch (_) {}
      isOfflineMode = false;
    } catch (_) {
      isOfflineMode = true;
      medicalProfile ??= await offline.getCachedMedicalProfile();
      if (prescriptions.isEmpty) {
        prescriptions = await offline.getCachedPrescriptions();
      }
      if (reminders.isEmpty) {
        reminders = await offline.getCachedReminders();
      }
    }
    notifyListeners();
  }

  Future<bool> submitOrderOrQueue(Map<String, dynamic> body) async {
    try {
      await api.post('/orders', body);
      await loadAll();
      return true;
    } catch (e) {
      if (e is TiryakApiException) rethrow;
      await offline.enqueueOfflineAction({'method': 'POST', 'path': '/orders', 'body': body});
      await _refreshQueueCount();
      isOfflineMode = true;
      notifyListeners();
      return false;
    }
  }

  Future<bool> addReminderOrQueue(Map<String, dynamic> body) async {
    try {
      await api.post('/patients/reminders', body);
      await loadPrivateData();
      return true;
    } catch (e) {
      if (e is TiryakApiException) rethrow;
      await offline.enqueueOfflineAction({'method': 'POST', 'path': '/patients/reminders', 'body': body});
      reminders = [...reminders, {...body, 'id': 'local-${DateTime.now().millisecondsSinceEpoch}', 'taken_dates': []}];
      await offline.saveReminders(reminders);
      await _refreshQueueCount();
      isOfflineMode = true;
      notifyListeners();
      return false;
    }
  }

  Future<void> submitAvailabilityInquiry({
    required String pharmacyId,
    String? medicineId,
    required String medicineName,
    required String governorate,
    int quantity = 1,
    String notes = '',
  }) async {
    await api.post('/inquiries', {
      'pharmacyId': pharmacyId,
      'medicineId': medicineId,
      'medicineName': medicineName,
      'governorate': governorate,
      'quantity': quantity,
      'notes': notes,
    });
    await loadPrivateData();
  }

  Future<void> loadAll() async {
    await loadPublicCatalog();
    await loadPrivateData();
  }
}
