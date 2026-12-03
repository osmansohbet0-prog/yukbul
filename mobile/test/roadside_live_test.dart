import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yukvinc_mobile/main.dart' as app;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    app.MemberAuth.debugSetCookie('test-session');
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    app.MemberAuth.debugSetCookie(null);
  });

  test('canlı operatör yanıtı doğru ayrıştırılır', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final body = jsonEncode({
      'items': [
        {
          'listing_id': 'abc12345',
          'title': 'Konya Yol Yardım',
          'city': 'Konya',
          'district': 'Selçuklu',
          'category': 'tow',
          'distance_km': 4.2,
          'updated_at': now - 20,
          'expires_at': now + 180,
        },
        {'listing_id': '', 'title': 'eksik kayıt yok sayılır'},
      ],
    });
    final client = MockClient((request) async =>
        http.Response(body, 200, headers: {'content-type': 'application/json'}));
    final operators = await app.RoadsideLive(client)
        .operators((latitude: 37.87, longitude: 32.49), 25);
    expect(operators, hasLength(1));
    expect(operators.single.listingId, 'abc12345');
    expect(operators.single.title, 'Konya Yol Yardım');
    expect(operators.single.category, 'tow');
    expect(operators.single.distanceKm, 4.2);
    expect(operators.single.updatedAt, now - 20);
    expect(operators.single.expiresAt, now + 180);
  });

  test('canlı konum sorgusu ortak API sözleşmesini kullanır', () async {
    Uri? seen;
    final client = MockClient((request) async {
      seen = request.url;
      return http.Response(jsonEncode({'items': []}), 200);
    });
    await app.RoadsideLive(client).operators((latitude: 39.9, longitude: 32.85), 50);
    expect(seen!.path, '/api/roadside/position');
    expect(seen!.queryParameters['latitude'], '39.9');
    expect(seen!.queryParameters['longitude'], '32.85');
    expect(seen!.queryParameters['radius_km'], '50');
  });

  test('canlı konum hizmeti dağıtılmamışsa sessizce boş döner', () async {
    for (final status in [404, 501, 503, 500]) {
      final client = MockClient((request) async => http.Response('yok', status));
      final operators = await app.RoadsideLive(client)
          .operators((latitude: 39.9, longitude: 32.85), 50);
      expect(operators, isEmpty, reason: 'HTTP $status boş liste döndürmeli');
    }
  });

  test('geçersiz yanıt ve ağ hatası ekranı bozmaz', () async {
    final broken = MockClient((request) async => http.Response('html değil', 200));
    expect(await app.RoadsideLive(broken).operators(
        (latitude: 39.9, longitude: 32.85), 10), isEmpty);

    final throwing = MockClient((request) async => throw Exception('ağ hatası'));
    expect(await app.RoadsideLive(throwing).operators(
        (latitude: 39.9, longitude: 32.85), 10), isEmpty);
  });

  test('operatör uygunluğu yalnızca yayındaki çekici/lastikçi ilanında doğrudur', () async {
    Map<String, dynamic> listing(String status, String category) =>
        {'id': 'l1', 'category': category, 'title': 'İlan', 'status': status};
    http.Client respond(List<Map<String, dynamic>> items) => MockClient(
        (request) async => http.Response(jsonEncode({'items': items}), 200, headers: {'content-type': 'application/json; charset=utf-8'}));

    expect(await app.canShareOperatorPosition(
        app.YukApi(client: respond([listing('approved', 'tow')]))), isTrue);
    expect(await app.canShareOperatorPosition(
        app.YukApi(client: respond([listing('approved', 'mobile_tire')]))), isTrue);
    expect(await app.canShareOperatorPosition(
        app.YukApi(client: respond([listing('pending', 'tow')]))), isFalse);
    expect(await app.canShareOperatorPosition(
        app.YukApi(client: respond([listing('approved', 'crane')]))), isFalse);
    expect(await app.canShareOperatorPosition(app.YukApi(
        client: MockClient((request) async => http.Response('{}', 500)))), isFalse);
  });

  test('konum paylaşımı başlar ve durdurma isteği konum göndermez', () async {
    final requests = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      expect(request.url.path, '/api/roadside/position');
      expect(request.headers['Cookie'], contains('__Host-yv_member='));
      requests.add(jsonDecode(request.body) as Map<String, dynamic>);
      return http.Response(jsonEncode({'ok': true, 'expires_at': 1760007200}), 200);
    });
    final sharing = app.RoadsideSharing(app.YukApi(client: client),
        readPoint: () async => (latitude: 39.9, longitude: 32.85));
    expect(await sharing.start(), isTrue);
    expect(sharing.active, isTrue);
    expect(sharing.lastSharedAt, isNotNull);
    expect(sharing.expiresAt, isNotNull);
    expect(sharing.error, isNull);
    expect(requests.single['share'], true);
    expect(requests.single['latitude'], 39.9);
    expect(requests.single['longitude'], 32.85);

    await sharing.stop();
    expect(sharing.active, isFalse);
    expect(requests.last['share'], false);
    expect(requests.last.containsKey('latitude'), isFalse,
        reason: 'durdurma isteği konum göndermemeli');
    sharing.dispose();
  });

  test('sunucu reddi kullanıcıya Türkçe iletilir', () async {
    final client = MockClient((request) async =>
        http.Response(jsonEncode(
            {'error': 'Çekici veya mobil lastikçi ilanın yayında değil.'}), 400, headers: {'content-type': 'application/json; charset=utf-8'}));
    final sharing = app.RoadsideSharing(app.YukApi(client: client),
        readPoint: () async => (latitude: 39.9, longitude: 32.85));
    expect(await sharing.start(), isFalse);
    expect(sharing.active, isFalse);
    expect(sharing.error, contains('yayında değil'));
    sharing.dispose();
  });

  test('konum alınamazsa paylaşım başlamaz', () async {
    final client = MockClient((request) async =>
        http.Response(jsonEncode({'ok': true}), 200));
    final sharing = app.RoadsideSharing(app.YukApi(client: client),
        readPoint: () async => null);
    expect(await sharing.start(), isFalse);
    expect(sharing.active, isFalse);
    expect(sharing.error, contains('Konum alınamadı'));
    sharing.dispose();
  });

  test('Android bildirim izni olmadan paylaşım başlamaz', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('tr.com.yukvinc/roadside');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    try {
      final sharing = app.RoadsideSharing(app.YukApi(client: MockClient((_) async => throw StateError('Ağ isteği yapılmamalı'))),
          readPoint: () async => throw StateError('İzin verilmeden konum alınmamalı'));
      expect(await sharing.start(), isFalse);
      expect(sharing.error, contains('bildirim izni'));
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  test('güncelleme metni makul Türkçe ifadeler üretir', () async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    expect(app.liveUpdatedText(0), '');
    expect(app.liveUpdatedText(now - 30), 'az önce güncellendi');
    expect(app.liveUpdatedText(now - 300), contains('dakika önce güncellendi'));
  });
}
