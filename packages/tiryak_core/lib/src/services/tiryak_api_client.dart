import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io_client;

class TiryakApiException implements Exception {
  final int statusCode;
  final String message;
  TiryakApiException(this.statusCode, this.message);
  @override
  String toString() => message;
}

class TiryakApiClient extends ChangeNotifier {
  static const _kTokenKey = 'tiryak_jwt_token';
  static const _kUserKey = 'tiryak_user_json';
  static const _kCustomUrlKey = 'tiryak_custom_api_url';

  String? _token;
  Map<String, dynamic>? _currentUser;
  String _baseUrl = '';
  io_client.Socket? _socket;
  bool _isOnline = true;

  final List<Map<String, dynamic>> liveAlerts = [];

  String? get token => _token;
  Map<String, dynamic>? get currentUser => _currentUser;
  bool get isAuthenticated => _token != null && _currentUser != null;
  String get role => (_currentUser?['role'] ?? 'GUEST').toString();
  String get baseUrl => _baseUrl;
  bool get isOnline => _isOnline;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_kTokenKey);
    final rawUser = prefs.getString(_kUserKey);
    if (rawUser != null) {
      try {
        _currentUser = Map<String, dynamic>.from(jsonDecode(rawUser));
      } catch (_) {}
    }

    final savedUrl = prefs.getString(_kCustomUrlKey);
    if (savedUrl != null && savedUrl.trim().isNotEmpty) {
      _baseUrl = savedUrl.trim();
    } else {
      const envUrl = String.fromEnvironment('API_BASE_URL');
      if (envUrl.isNotEmpty) {
        _baseUrl = envUrl;
      } else if (kIsWeb) {
        final host = Uri.base.host;
        final isLocalHost = host.isEmpty || host == 'localhost' || host == '127.0.0.1';
        _baseUrl = isLocalHost ? 'http://localhost:5050/api' : '${Uri.base.origin}/api';
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        _baseUrl = await _discoverAndroidApiUrl();
      } else {
        _baseUrl = 'http://localhost:5050/api';
      }
    }

    _connectSocket();
    notifyListeners();
  }

  Future<String> _discoverAndroidApiUrl() async {
    const candidates = [
      'http://127.0.0.1:5050/api', // USB adb reverse
      'http://10.0.3.221:5050/api', // Local Wi-Fi LAN
      'http://10.0.2.2:5050/api',  // Android Emulator
    ];
    for (final url in candidates) {
      try {
        final r = await http.get(Uri.parse('$url/health')).timeout(const Duration(milliseconds: 900));
        if (r.statusCode == 200) {
          _isOnline = true;
          return url;
        }
      } catch (_) {}
    }
    return candidates.first;
  }

  Future<bool> checkConnectivity() async {
    try {
      final r = await http.get(Uri.parse('$_baseUrl/health')).timeout(const Duration(seconds: 15));
      final onlineNow = r.statusCode == 200;
      if (onlineNow != _isOnline) {
        _isOnline = onlineNow;
        notifyListeners();
      }
      return onlineNow;
    } catch (_) {
      if (_isOnline) {
        _isOnline = false;
        notifyListeners();
      }
      return false;
    }
  }

  Future<void> setCustomServerUrl(String url) async {
    final normalized = url.trim().replaceAll(RegExp(r'/+$'), '');
    final apiUrl = normalized.endsWith('/api') ? normalized : '$normalized/api';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCustomUrlKey, apiUrl);
    _baseUrl = apiUrl;
    _connectSocket();
    notifyListeners();
  }

  void _connectSocket() {
    try {
      _socket?.dispose();
      final rootUrl = _baseUrl.replaceFirst(RegExp(r'/api$'), '');
      final builder = io_client.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .disableAutoConnect();
      if (_token != null && _token!.isNotEmpty) {
        builder.setAuth({'token': _token});
      }
      _socket = io_client.io(rootUrl, builder.build());
      _socket!.on('sos:broadcast', (data) => _pushAlert('SOS طوارئ دواء نادر', data));
      _socket!.on('sos:claimed', (data) => _pushAlert('تمت الاستجابة لنداء الطوارئ', data));
      _socket!.on('cold_chain:alert', (data) => _pushAlert('إنذار سلسلة التبريد', data));
      _socket!.on('order:new', (data) => _pushAlert('طلب دواء جديد', data));
      _socket!.on('order:status', (data) => _pushAlert('تحديث حالة طلب', data));
      _socket!.on('rx:issued', (data) => _pushAlert('وصفة طبية رقمية جديدة', data));
      _socket!.on('consultation:new', (data) => _pushAlert('طلب استشارة طبية جديد', data));
      _socket!.on('consultation:update', (data) => _pushAlert('تحديث ورد من الطبيب على الاستشارة', data));
      _socket!.on('consultation:payment_pending', (data) => _pushAlert('سند دفع استشارة بانتظار المراجعة', data));
      _socket!.on('wallet:topup_new', (data) => _pushAlert('طلب شحن محفظة بسند جديد', data));
      _socket!.on('wallet:updated', (data) => _pushAlert('تحديث رصيد المحفظة', data));
      _socket!.on('inquiry:new', (data) => _pushAlert('استفسار جديد عن توفر دواء', data));
      _socket!.on('inquiry:reply', (data) => _pushAlert('رد الصيدلية على استفسار التوفر', data));
      _socket!.connect();
    } catch (_) {}
  }

  void _pushAlert(String title, dynamic data) {
    liveAlerts.insert(0, {
      'title': title,
      'data': data is Map ? Map<String, dynamic>.from(data) : {'raw': data.toString()},
      'at': DateTime.now().toIso8601String(),
    });
    if (liveAlerts.length > 25) liveAlerts.removeLast();
    notifyListeners();
  }

  void clearAlerts() {
    liveAlerts.clear();
    notifyListeners();
  }

  Future<void> saveSession(String token, Map<String, dynamic> user) async {
    _token = token;
    _currentUser = user;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTokenKey, token);
    await prefs.setString(_kUserKey, jsonEncode(user));
    _connectSocket();
    notifyListeners();
  }

  Future<void> logout() async {
    try {
      if (_token != null) {
        await post('/auth/logout', {});
      }
    } catch (_) {}
    _token = null;
    _currentUser = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kTokenKey);
    await prefs.remove(_kUserKey);
    _connectSocket();
    notifyListeners();
  }

  Map<String, String> _headers() => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<dynamic> get(String path) async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl$path'), headers: _headers())
          .timeout(const Duration(seconds: 55));
      _setOnline(true);
      return _decode(res);
    } catch (e) {
      if (e is! TiryakApiException) _setOnline(false);
      rethrow;
    }
  }

  Future<dynamic> post(String path, Map<String, dynamic> body) async {
    try {
      final res = await http
          .post(Uri.parse('$_baseUrl$path'), headers: _headers(), body: jsonEncode(body))
          .timeout(const Duration(seconds: 55));
      _setOnline(true);
      return _decode(res);
    } catch (e) {
      if (e is! TiryakApiException) _setOnline(false);
      rethrow;
    }
  }

  Future<dynamic> put(String path, Map<String, dynamic> body) async {
    try {
      final res = await http
          .put(Uri.parse('$_baseUrl$path'), headers: _headers(), body: jsonEncode(body))
          .timeout(const Duration(seconds: 55));
      _setOnline(true);
      return _decode(res);
    } catch (e) {
      if (e is! TiryakApiException) _setOnline(false);
      rethrow;
    }
  }

  Future<dynamic> patch(String path, Map<String, dynamic> body) async {
    try {
      final res = await http
          .patch(Uri.parse('$_baseUrl$path'), headers: _headers(), body: jsonEncode(body))
          .timeout(const Duration(seconds: 55));
      _setOnline(true);
      return _decode(res);
    } catch (e) {
      if (e is! TiryakApiException) _setOnline(false);
      rethrow;
    }
  }

  Future<dynamic> delete(String path) async {
    try {
      final res = await http
          .delete(Uri.parse('$_baseUrl$path'), headers: _headers())
          .timeout(const Duration(seconds: 55));
      _setOnline(true);
      return _decode(res);
    } catch (e) {
      if (e is! TiryakApiException) _setOnline(false);
      rethrow;
    }
  }

  void _setOnline(bool value) {
    if (_isOnline != value) {
      _isOnline = value;
      notifyListeners();
    }
  }

  dynamic _decode(http.Response res) {
    final decoded = res.body.isNotEmpty ? jsonDecode(res.body) : {};
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    final msg = decoded is Map ? (decoded['error'] ?? decoded['message'] ?? 'خطأ غير متوقع') : 'خطأ في الاتصال';
    throw TiryakApiException(res.statusCode, msg.toString());
  }
}
