import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yukvinc_mobile/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('renders and saves reviewable mobile screen screenshots', (tester) async {
    await tester.binding.setSurfaceSize(const Size(432, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final client = YukApi(client: MockClient((request) async {
      if (request.url.path == '/api/jobs') {
        return http.Response(jsonResponse({'items': [
          {'id': 'job-sample', 'title': 'Konya şantiyesi vinç talebi', 'city': 'Konya',
            'district': 'Selçuklu', 'organization': 'Örnek iş talebi',
            'public_summary': 'Kaldırma ve yerleştirme işi', 'published_at': '2026-11-28T10:00:00Z'},
        ]}), 200);
      }
      if (request.url.path == '/api/v12/tenders') {
        return http.Response(jsonResponse({'member': false, 'machines': [], 'limited': false,
          'opportunities': [
            {'id': 'tender-sample', 'title': '35 ton mobil vinç kiralama',
              'organization': 'Örnek kurum', 'city': 'Konya', 'district': 'Meram',
              'summary': 'Teknik şartnameyi resmî kaynaktan incele.',
              'requirements': {'category': 'crane', 'capacity': {'minimum': 30}},
              'officialUrl': 'https://example.org/ihale', 'actionAt': '2026-12-10T09:00:00Z',
              'actionLabel': 'Son teklif tarihi', 'actionTimeVerified': true},
          ]}), 200);
      }
      if (request.url.path == '/api/listings' && request.url.queryParameters['category'] == 'tow') {
        return http.Response(jsonResponse({'items': [
          {'id': 'roadside-sample', 'title': 'Konya Meram çekici ilanı', 'category': 'tow',
            'city': 'Konya', 'district': 'Meram', 'description': 'Örnek yol yardım ilanı'},
        ]}), 200);
      }
      if (request.method == 'POST') return http.Response('{"items":[]}', 200);
      return http.Response(jsonResponse({'items': [
        {'id': 'listing-sample', 'title': '35 ton mobil vinç', 'category': 'crane',
          'city': 'Konya', 'district': 'Selçuklu', 'description': 'Örnek ekran görüntüsü için test ilanı',
          'price_amount': 55000, 'price_unit': 'günlük'},
      ]}), 200);
    }));

    final directory = Directory('build/screenshots')..createSync(recursive: true);
    final theme = ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF0D6D5C));
    final captureKey = GlobalKey();
    Future<void> saveCurrent(String filename) async {
      await tester.runAsync(() async {
        final boundary = tester.renderObject(find.byKey(captureKey)) as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          expect(bytes, isNotNull);
          await File('${directory.path}/$filename').writeAsBytes(
            bytes!.buffer.asUint8List().toList(growable: false));
        } finally {
          image.dispose();
        }
      });
    }
    Future<void> waitFor(Finder finder) async {
      for (var frame = 0; frame < 200 && finder.evaluate().isEmpty; frame++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(finder, findsOneWidget);
    }
    Future<void> capture(String filename, Widget screen, {String title = '', Finder? readyWhen}) async {
      await tester.pumpWidget(RepaintBoundary(key: captureKey, child: MaterialApp(
        debugShowCheckedModeBanner: false, theme: theme,
        home: Scaffold(appBar: title.isEmpty ? null : AppBar(title: Text(title)), body: screen),
      )));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      if (readyWhen != null) await waitFor(readyWhen);
      await saveCurrent(filename);
    }

    await capture('01-isi-tarif-et.png', Opportunities(
      client: client, onExplore: () {}, onNearby: () {}, onRoadHelp: () {}, onOpportunities: () {}));
    final searchField = find.byType(TextField).first;
    await tester.ensureVisible(searchField);
    await tester.enterText(searchField, 'Kahramankazan’da 35 tonluk vinç');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await waitFor(find.text('Aradığın işi doğrula'));
    await saveCurrent('02-isi-tarif-onay.png');

    await capture('03-is-talepleri.png', OpportunityHub(client: client), title: 'İş talepleri');
    await capture('04-yol-yardim-konya.png', Nearby(
      roadside: true, initialCity: 'Konya', client: client,
      locate: () async => throw StateError('Konum izni verilmedi'),
    ), title: 'Konya yol yardım', readyWhen: find.text('Konya · 1 ilan'));
    await capture('05-hesabim.png', const Account(), title: 'Hesabım');
    await capture('06-ilanlarim.png', ListingsScreen(client: client), title: 'İlanları keşfet');

    expect(directory.listSync().whereType<File>().length, greaterThanOrEqualTo(6));
  });
}

String jsonResponse(Object value) =>
    jsonEncode(value);
