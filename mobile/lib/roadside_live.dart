part of 'main.dart';

/// Canlı operatör konumu: sunucudan gelen tek bir paylaşım kaydı.
typedef LiveOperator = ({
  String listingId,
  String title,
  String city,
  String district,
  String category,
  double? distanceKm,
  int updatedAt,
  int expiresAt,
});

LiveOperator? parseLiveOperator(Map<String, dynamic> value) {
  final id = (value['listing_id'] ?? '').toString();
  final title = (value['title'] ?? '').toString();
  if (id.isEmpty || title.isEmpty) return null;
  final distance = value['distance_km'];
  final updated = int.tryParse((value['updated_at'] ?? '').toString());
  final expires = int.tryParse((value['expires_at'] ?? '').toString());
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  if (updated == null || expires == null || expires <= now || updated <= now - 180 || updated > now + 30) return null;
  return (
    listingId: id,
    title: title,
    city: (value['city'] ?? '').toString(),
    district: (value['district'] ?? '').toString(),
    category: (value['category'] ?? 'tow').toString(),
    distanceKm: distance is num ? distance.toDouble() : null,
    updatedAt: updated,
    expiresAt: expires,
  );
}

/// Yol yardım canlı konum hizmeti (web sitesi ve uygulama ortak API'si).
/// Hizmet henüz dağıtılmamışsa sessizce boş döner; ekran bozulmaz.
class RoadsideLive {
  RoadsideLive(this.client);
  final http.Client client;

  Future<List<LiveOperator>> operators(GeoPoint point, int radiusKm) async {
    final uri = Uri.parse('$baseUrl/api/roadside/position').replace(queryParameters: {
      'latitude': point.latitude.toString(),
      'longitude': point.longitude.toString(),
      'radius_km': radiusKm.toString(),
    });
    try {
      final response = await client.get(uri, headers: const {
        'Accept': 'application/json',
        'Origin': baseUrl,
      }).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return const [];
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map || body['items'] is! List) return const [];
      return [
        for (final row in (body['items'] as List).whereType<Map>())
          ?parseLiveOperator(Map<String, dynamic>.from(row)),
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// Operatörün kendi konumunu paylaşması. Uygulama açıkken her dakika yeniler;
/// sunucu kaydı en fazla 3 dakika sonra kendiliğinden sona erer.
class RoadsideSharing {
  RoadsideSharing(this.api, {required this.readPoint, this.onChanged});
  final YukApi api;
  final Future<GeoPoint?> Function() readPoint;
  final void Function()? onChanged;

  Timer? _timer;
  StreamSubscription<Position>? _foreground;
  Future<void>? _refresh;
  static RoadsideSharing? current;
  static Future<void> stopCurrent() async { await current?.stop(); }
  bool _stopping = false;
  DateTime? lastSharedAt;
  DateTime? expiresAt;
  String? error;
  bool busy = false;

  bool get active => _timer != null || _foreground != null;

  Future<bool> _send({GeoPoint? point, required bool share}) async {
    final body = <String, dynamic>{'share': share};
    if (share && point != null) {
      body['latitude'] = point.latitude;
      body['longitude'] = point.longitude;
    }
    final response = await api.client.post(
      Uri.parse('$baseUrl/api/roadside/position'),
      headers: api.memberHeaders(jsonBody: true),
      body: jsonEncode(body),
    ).timeout(const Duration(seconds: 12));
    final parsed = api.memberBody(response);
    final expires = int.tryParse((parsed['expires_at'] ?? '').toString());
    expiresAt = expires == null || expires <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(expires * 1000);
    return true;
  }

  Future<bool> start() async {
    if (active || busy) return active;
    busy = true;
    _stopping = false;
    current = this;
    try {
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        final allowed = await const MethodChannel("tr.com.yukvinc/roadside").invokeMethod<bool>("notifications");
        if (allowed != true) {
          error = "Canlı paylaşımın görünür olması için bildirim izni gerekiyor.";
          return false;
        }
      }
      final point = await readPoint();
      if (_stopping) return false;
      if (point == null) {
        error = 'Konum alınamadı. Konum iznini kontrol edip tekrar dene.';
        return false;
      }
      final initial = _send(point: point, share: true).then<void>((_) {});
      _refresh = initial;
      try { await initial; } finally { _refresh = null; }
      if (_stopping) return false;
      lastSharedAt = DateTime.now();
      error = null;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        _foreground = Geolocator.getPositionStream(locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.medium,
          intervalDuration: const Duration(seconds: 60),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: "YükVinç Yol Yardım",
            notificationIcon: AndroidResource(name: 'yv_roadside', defType: 'drawable'),
            notificationText: "Yaklaşık konumun paylaşılıyor. Durdurmak için uygulamayı aç.",
            enableWakeLock: true, setOngoing: true,
          ),
        )).listen((position) {
          if (_stopping || _refresh != null) return;
          _refresh = _sendRefresh((latitude: position.latitude, longitude: position.longitude))
              .whenComplete(() => _refresh = null);
        }, onError: (Object error) { unawaited(stop()); });
      } else {
      _timer = Timer.periodic(const Duration(seconds: 60), (_) {
        if (_stopping || _refresh != null) return;
        _refresh = (() async {
          final point = await readPoint();
          if (point != null) await _sendRefresh(point);
        })().whenComplete(() => _refresh = null);
      });
      }
      return true;
    } on StateError catch (e) {
      error = e.message;
      return false;
    } on TimeoutException {
      error = 'Sunucu zamanında yanıt vermedi. Tekrar dene.';
      return false;
    } catch (_) {
      error = 'Konum paylaşılamadı. Tekrar dene.';
      return false;
    } finally {
      busy = false;
      if (!active && identical(current, this)) current = null;
      onChanged?.call();
    }
  }

  Future<void> _sendRefresh(GeoPoint point) async {
    try {
      if (_stopping) return;
      await _send(point: point, share: true);
      lastSharedAt = DateTime.now();
      error = null;
    } catch (_) { error = "Konum yenilenemedi."; }
    onChanged?.call();
  }

  Future<void> stop() async {
    _stopping = true;
    final timer = _timer;
    _timer = null;
    timer?.cancel();
    await _foreground?.cancel();
    _foreground = null;
    try { await _refresh; } catch (_) {}
    if (identical(current, this)) current = null;
    try {
      await _send(share: false);
    } catch (_) {
      error = "Sunucuya ulaşılamadı; konum en çok 3 dakika içinde gizlenir.";
    }
    onChanged?.call();
  }

  void dispose() {
    if (active || busy) unawaited(stop());
  }
}

/// Giriş yapmış üyenin yayında olan çekici / mobil lastikçi ilanı var mı?
Future<bool> canShareOperatorPosition(YukApi source) async {
  try {
    final items = await source.myListings();
    return items.any((item) =>
        (item['status'] ?? '').toString() == 'approved' &&
        (item['category'] == 'tow' || item['category'] == 'mobile_tire'));
  } catch (_) {
    return false;
  }
}

String liveUpdatedText(int updatedAt) {
  if (updatedAt <= 0) return '';
  final age = DateTime.now().millisecondsSinceEpoch / 1000 - updatedAt;
  if (age < 90) return 'az önce güncellendi';
  if (age < 5400) return '${(age / 60).round()} dakika önce güncellendi';
  return 'bu saat içinde güncellendi';
}
