import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:yukvinc_mobile/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() => MemberAuth.user.value = null);

  test('Listing model parses approved listing', () {
    final listing = YukListing.fromJson({
      'id': 'listing_123',
      'title': 'Konya Kiralık Vinç',
      'category': 'crane',
      'city': 'Konya',
      'district': 'Meram',
      'description': 'Vinç hizmeti',
      'photo_url': '/api/listing-photo/abc',
      'distance_km': 4.5,
    });
    expect(listing.id, 'listing_123');
    expect(listing.title, 'Konya Kiralık Vinç');
    expect(listing.distanceKm, 4.5);
  });

  test('Listing API searches using existing public contract', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.path, '/api/listings');
      expect(request.url.queryParameters['category'], 'tow');
      expect(request.url.queryParameters['q'], 'İstanbul');
      return http.Response.bytes(utf8.encode(jsonEncode({'items': [
        {'id': 'abc', 'title': 'İstanbul Yol Yardım', 'city': 'İstanbul',
          'district': 'Pendik', 'category': 'tow', 'description': 'Oto kurtarıcı'}
      ]})), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });
    final values = await YukApi(client: client)
        .listings(category: 'tow', query: 'İstanbul');
    expect(values.length, 1);
    expect(values.single.title, 'İstanbul Yol Yardım');
  });

  test('Nearby API sends location and selected category on explicit action', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/ai/nearby');
      expect(request.headers['Origin'], baseUrl);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['latitude'], 41.0);
      expect(body['longitude'], 29.0);
      expect(body['radius_km'], 25);
      expect(body['category'], 'tow');
      return http.Response('{"items":[]}', 200);
    });
    expect(await YukApi(client: client).nearby(
      41.0, 29.0, radiusKm: 25, category: 'tow',
    ), isEmpty);
  });

  test('Manual search sends the city and district query on the public API', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['city'], 'Konya');
      expect(request.url.queryParameters['q'], 'Meram');
      expect(request.url.queryParameters['category'], 'tow');
      return http.Response('{"items":[]}', 200);
    });
    expect(await YukApi(client: client).listings(
      city: 'Konya', query: 'Meram', category: 'tow',
    ), isEmpty);
  });

  test('API rejects error responses', () async {
    final client = MockClient((_) async => http.Response('{"error":"fail"}', 503));
    await expectLater(YukApi(client: client).listings(), throwsException);
  });

  test('public jobs and tenders use their live response shapes', () async {
    final calls=<String>[];
    final client=MockClient((request) async {
      calls.add(request.url.path);
      if(request.url.path=='/api/jobs')return http.Response.bytes(
        utf8.encode('{"items":[{"id":"job-1","title":"Konya işi"}]}'),200);
      if(request.url.path=='/api/v12/tenders')return http.Response.bytes(
        utf8.encode('{"member":false,"machines":[],"opportunities":[{"id":"tender-1"}],"limited":true}'),200);
      return http.Response('{}',404);
    });
    final api=YukApi(client:client);
    expect((await api.mobileFeed('jobs')).items.single['id'],'job-1');
    final tenders=await api.mobileFeed('tenders');
    expect(tenders.items.single['id'],'tender-1');
    expect(tenders.member,isFalse);
    expect(tenders.machines,isEmpty);
    expect(tenders.limited,isTrue);
    expect(calls,['/api/jobs','/api/v12/tenders']);
  });

  test('opportunity feeds handle empty arrays and reject incompatible payloads', () async {
    final empty=YukApi(client:MockClient((_) async => http.Response(
      '{"items":[],"opportunities":[],"machines":[]}',200)));
    expect((await empty.mobileFeed('jobs')).items,isEmpty);
    expect((await empty.mobileFeed('tenders')).items,isEmpty);
    final wrong=YukApi(client:MockClient((_) async => http.Response('{"results":[]}',200)));
    await expectLater(wrong.mobileFeed('jobs'),throwsFormatException);
    final down=YukApi(client:MockClient((_) async => http.Response('{}',503)));
    await expectLater(down.mobileFeed('tenders'),throwsStateError);
  });

  test('listing price units are kept on edit and mapped consistently for new listings', () {
    expect(listingPriceText(55000,'saatlik'),'₺55.000 / Saatlik');
    expect(listingPriceText(null,'arayiniz'),'Fiyat için arayınız');
    expect(listingPriceFields(category:'crane',amount:'125000',unit:'günlük'),
      {'price_amount':125000,'price_unit':'günlük'});
    expect(listingPriceFields(category:'crane',amount:'125000',unit:'teklif',
      editing:true,keepExistingUnit:true,existingUnit:'aylık'),
      {'price_amount':125000,'price_unit':'aylık'});
    expect(listingPriceFields(category:'operator',amount:'',unit:'teklif'),
      {'price_amount':null,'price_unit':null});
  });

  testWidgets('new listing text draft restores for the same signed-in member', (tester) async {
    MemberAuth.user.value=const MemberIdentity(id:'draft-member-a',email:'draft@example.test');
    await tester.pumpWidget(const MaterialApp(home:ListingEditorScreen()));
    await tester.pumpAndSettle();
    final title=find.byKey(const ValueKey('listing-title'));
    final description=find.byKey(const ValueKey('listing-description'));
    await tester.enterText(title,'35 ton vinç taslağı');
    await tester.enterText(description,'Bu açıklama cihazda hesaba özel taslak olarak saklanır.');
    await tester.pump(const Duration(milliseconds:600));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home:ListingEditorScreen()));
    await tester.pumpAndSettle();
    expect((tester.widget<TextFormField>(title).controller?.text),'35 ton vinç taslağı');
    expect((tester.widget<TextFormField>(description).controller?.text),
      'Bu açıklama cihazda hesaba özel taslak olarak saklanır.');
    MemberAuth.user.value=const MemberIdentity(id:'draft-member-b',email:'other@example.test');
    await tester.pumpWidget(const MaterialApp(home:ListingEditorScreen(key:ValueKey('member-b'))));
    await tester.pumpAndSettle();
    expect((tester.widget<TextFormField>(title).controller?.text),isEmpty);
    MemberAuth.user.value=null;
  });

  test('Home and listings tabs share the initial request', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('{"items":[]}', 200);
    });
    final api = YukApi(client: client);
    await Future.wait([api.initialListings(), api.initialListings()]);
    expect(calls, 1);
    await api.listings(query: 'Konya');
    expect(calls, 2);
  });

  testWidgets('Legacy account path opens the native account screen',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: Center(child: TextButton(
          onPressed: () { unawaited(openSite(context, '/hesabim/')); },
          child: const Text('Hesabım'),
        )),
      )),
    ));
    await tester.tap(find.text('Hesabım'));
    await tester.pumpAndSettle();
    expect(find.text('Hesabını ve ilanlarını uygulama içinden yönet.'), findsOneWidget);
  });

  testWidgets('Account exposes native listing entry points and work requests',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Account()),
    ));
    expect(find.text('Google ile devam et'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('İlanlarım'), 150);
    expect(find.text('İlanlarım'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('İlan ver'), 150);
    expect(find.text('İlan ver'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('İş talepleri'), 150);
    expect(find.text('İş talepleri'), findsOneWidget);
  });
}
