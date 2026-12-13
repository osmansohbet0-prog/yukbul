import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'app_update.dart';
import 'tender_match.dart';
import 'work_intent.dart';
import 'verified_android_installer.dart';
import 'favorites.dart';
import 'appearance.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

part 'service_search.dart';
part 'service_screen.dart';
part 'service_contact.dart';
part 'roadside_position.dart';
part 'roadside_live.dart';

const baseUrl = 'https://yukvinc.com.tr';
const navy = Color(0xFF172D35);
const yellow = Color(0xFFFFC466);
const green = Color(0xFF0D6D5C);
const bg = Color(0xFFF3F5F6);

class GoogleSignInSettings {
  static Uri get endpoint => Uri.parse('$baseUrl/api/public-settings');

  static String clientIdFrom(http.Response response) {
    if (response.statusCode != 200) {
      throw StateError('Google giriş ayarı alınamadı (HTTP ${response.statusCode}).');
    }
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Map) throw const FormatException('Google giriş ayarı okunamadı.');
    final clientId = (value['google_client_id'] ?? '').toString().trim();
    if (!RegExp(r'^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$').hasMatch(clientId)) {
      throw StateError('Canlı sitede Google giriş istemcisi yapılandırılmamış.');
    }
    return clientId;
  }
}

class MemberIdentity {
  const MemberIdentity({required this.id, required this.email});
  final String id;
  final String email;
  factory MemberIdentity.fromJson(Map<String, dynamic> value) => MemberIdentity(
    id: (value['id'] ?? '').toString(), email: (value['email'] ?? '').toString());
}

class MemberAuth {
  static const _storage = FlutterSecureStorage();
  static final user = ValueNotifier<MemberIdentity?>(null);
  static final status = ValueNotifier<String>('');
  static final busy = ValueNotifier<bool>(false);
  static final _google = GoogleSignIn.instance;
  static String? _cookie;
  static bool _initialized = false;
  static bool _googleInitialized = false;
  static int _authAttempt = 0;

  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      _cookie = await _storage.read(key: 'yv_member_cookie');
      final email = await _storage.read(key: 'yv_member_email');
      final id = await _storage.read(key: 'yv_member_id');
      if (_cookie != null && email != null && id != null) {
        user.value = MemberIdentity(id: id, email: email);
        unawaited(_refresh());
      }
    } catch (_) {}
  }

  static Future<void> beginGoogleSignIn() async {
    if (busy.value) return;
    final attempt = ++_authAttempt;
    busy.value = true;
    status.value = 'Google ile güvenli giriş başlatılıyor…';
    try {
      final configResponse = await http.get(GoogleSignInSettings.endpoint,
        headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 12));
      if (attempt != _authAttempt) return;
      final clientId = GoogleSignInSettings.clientIdFrom(configResponse);
      if (!_googleInitialized) {
        await _google.initialize(serverClientId: clientId);
        if (attempt != _authAttempt) return;
        _googleInitialized = true;
      }
      if (!_google.supportsAuthenticate()) throw StateError('Bu cihaz Google girişini desteklemiyor.');
      status.value = 'Google hesabını seç…';
      final account = await _google.authenticate();
      if (attempt != _authAttempt) return;
      final credential = account.authentication.idToken;
      if (credential == null || credential.isEmpty) {
        throw StateError('Google doğrulama anahtarı alınamadı. Tekrar dene.');
      }
      status.value = 'Google oturumu doğrulanıyor…';
      final response = await http.post(Uri.parse('$baseUrl/api/auth/google'),
        headers: const {'Content-Type': 'application/json', 'Origin': baseUrl},
        body: jsonEncode({'credential': credential, 'platform': 'android'}),
      ).timeout(const Duration(seconds: 20));
      if (attempt != _authAttempt) return;
      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map) body = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode != 200 || body['user'] is! Map) {
        throw StateError((body['error'] ?? 'Google girişi tamamlanamadı.').toString());
      }
      final pair = (response.headers['set-cookie'] ?? '').split(';').first;
      const prefix = '__Host-yv_member=';
      if (!pair.startsWith(prefix)) throw StateError('Güvenli oturum kaydedilemedi.');
      final cookie = Uri.decodeComponent(pair.substring(prefix.length));
      final identity = MemberIdentity.fromJson(Map<String, dynamic>.from(body['user'] as Map));
      if (cookie.isEmpty || identity.id.isEmpty || identity.email.isEmpty) {
        throw StateError('Google hesabı yanıtı eksik.');
      }
      await _storage.write(key: 'yv_member_cookie', value: cookie);
      await _storage.write(key: 'yv_member_id', value: identity.id);
      await _storage.write(key: 'yv_member_email', value: identity.email);
      _cookie = cookie;
      user.value = identity;
      status.value = 'Google hesabınla giriş yaptın.';
    } on GoogleSignInException catch (error) {
      if (attempt != _authAttempt) return;
      status.value = switch (error.code) {
        GoogleSignInExceptionCode.canceled =>
          'Google girişi iptal edildi. İstersen yeniden deneyebilirsin.',
        GoogleSignInExceptionCode.clientConfigurationError =>
          'Google Android yapılandırması uygulamayla eşleşmiyor. Paket ve imza ayarı kontrol edilmeli.',
        GoogleSignInExceptionCode.providerConfigurationError =>
          'Bu cihazda Google Play hizmetleri kullanılamıyor veya güncel değil.',
        GoogleSignInExceptionCode.uiUnavailable =>
          'Google giriş ekranı açılamadı. Uygulamayı kapatıp yeniden aç.',
        _ => 'Google girişi tamamlanamadı. Tekrar dene.',
      };
    } catch (error) {
      if (attempt != _authAttempt) return;
      status.value = error is StateError ? error.message : error is TimeoutException
          ? 'Google sunucusu zamanında yanıt vermedi. Tekrar dene.'
          : error is http.ClientException
              ? 'Google giriş ayarına veya doğrulama sunucusuna bağlanılamadı.'
              : 'Google girişi tamamlanamadı. Tekrar dene.';
    } finally {
      if (attempt == _authAttempt) busy.value = false;
    }
  }

  static Future<void> _refresh() async {
    final cookie = _cookie;
    if (cookie == null || cookie.isEmpty) return;
    try {
      final response = await http.get(Uri.parse('$baseUrl/api/auth/me'),
        headers: {'Accept': 'application/json', 'Cookie': '__Host-yv_member=$cookie'},
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (data is Map && data['user'] is Map) {
          final identity = MemberIdentity.fromJson(Map<String, dynamic>.from(data['user'] as Map));
          if (identity.id.isNotEmpty && identity.email.isNotEmpty) {
            user.value = identity;
            await _storage.write(key: 'yv_member_id', value: identity.id);
            await _storage.write(key: 'yv_member_email', value: identity.email);
          }
        }
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        await _clear();
      }
    } catch (_) {}
  }

  static Future<void> cancelSignIn() async {
    _authAttempt++;
    try { await _google.signOut(); } catch (_) {}
    busy.value = false;
    status.value = 'Google girişi iptal edildi.';
  }

  static Future<void> logout() async {
    await RoadsideSharing.stopCurrent();
    _authAttempt++;
    final cookie = _cookie;
    try {
      if (cookie != null) {
        await http.post(Uri.parse('$baseUrl/api/auth/logout'),
          headers: {'Origin': baseUrl, 'Cookie': '__Host-yv_member=$cookie'},
        ).timeout(const Duration(seconds: 10));
      }
      await _google.signOut();
    } catch (_) {}
    await _clear();
    status.value = 'Oturum kapatıldı.';
  }

  static Future<void> _clear() async {
    _cookie = null;
    user.value = null;
    for (final key in ['yv_member_cookie','yv_member_id','yv_member_email']) {
      await _storage.delete(key: key);
    }
  }

  @visibleForTesting
  static void debugSetCookie(String? value) => _cookie = value;
}

class YukListing {
  const YukListing({required this.id, required this.title, required this.city,
    required this.district, required this.category, required this.description,
    this.photoUrl, this.priceUnit, this.businessName, this.priceAmount,
    this.distanceKm, this.createdAt = 0, this.viewCount = 0});
  final String id, title, city, district, category, description;
  final String? photoUrl, priceUnit, businessName;
  final num? distanceKm, priceAmount;
  final int createdAt, viewCount;
  factory YukListing.fromJson(Map<String, dynamic> v) {
    String s(String key) => (v[key] ?? '').toString();
    return YukListing(
      id: s('id'), title: s('title'), city: s('city'), district: s('district'),
      category: s('category'), description: s('description'),
      photoUrl: v['photo_url']?.toString(),
      priceUnit: s('price_unit').isEmpty ? null : s('price_unit'),
      businessName: [s('business_name'), s('owner_company_name'), s('owner_display_name')]
          .firstWhere((value) => value.trim().isNotEmpty, orElse: () => ''),
      createdAt: int.tryParse(s('created_at')) ?? 0,
      viewCount: int.tryParse(s('view_count')) ?? 0,
      distanceKm: v['distance_km'] is num ? v['distance_km'] as num : null,
      priceAmount: v['price_amount'] is num ? v['price_amount'] as num : num.tryParse(s('price_amount')),
    );
  }
}

class MobileOpportunityFeed {
  const MobileOpportunityFeed({this.items = const [], this.machines = const [],
    this.member = false, this.limited = false});
  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> machines;
  final bool member;
  final bool limited;
}

class YukApi {
  YukApi({http.Client? client}) : client = client ?? http.Client();
  final http.Client client;
  Future<List<YukListing>>? _firstLoad;

  Future<List<YukListing>> initialListings() => _firstLoad ??= listings().catchError(
    (Object error, StackTrace stack) {
      _firstLoad = null;
      Error.throwWithStackTrace(error, stack);
    },
  );
  Future<List<YukListing>> listings({String category = 'all', String query = '', String city = ''}) async {
    final q = <String, String>{};
    if (category != 'all') q['category'] = category;
    if (city.trim().isNotEmpty) q['city'] = city.trim();
    if (query.trim().isNotEmpty) q['q'] = query.trim();
    final uri = Uri.parse(baseUrl + '/api/listings')
      .replace(queryParameters: q.isEmpty ? null : q);
    return _parse(await client.get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15)));
  }
  Future<({List<YukListing> items,String? nextCursor,bool offline})> listingPage({
    String category='all',String query='',String city='',String? cursor,int limit=20,
  }) async {
    final q=<String,String>{'limit':limit.toString(),'sort':'newest'};
    if(category!='all')q['category']=category;
    if(city.trim().isNotEmpty)q['city']=city.trim();
    if(query.trim().isNotEmpty)q['q']=query.trim();
    if(cursor!=null&&cursor.isNotEmpty)q['cursor']=cursor;
    final uri=Uri.parse(baseUrl+'/api/listings').replace(queryParameters:q);
    final cacheKey='yv_feed_page_'+crypto.sha256.convert(utf8.encode(uri.toString())).toString();
    ({List<YukListing> items,String? nextCursor,bool offline}) parse(String raw,bool offline){
      final body=jsonDecode(raw);
      if(body is! Map||body['items'] is! List)throw const FormatException('Beklenmeyen ilan yanıtı');
      final items=(body['items'] as List).whereType<Map>()
        .map((v)=>YukListing.fromJson(Map<String,dynamic>.from(v)))
        .where((v)=>v.title.isNotEmpty&&v.id.isNotEmpty).toList(growable:false);
      final next=body['next_cursor'];
      return(items:items,nextCursor:next is String&&next.isNotEmpty?next:null,offline:offline);
    }
    try{
      final response=await client.get(uri,headers:const {'Accept':'application/json'})
        .timeout(const Duration(seconds:15));
      if(response.statusCode!=200)throw Exception('Sunucu hatası: '+response.statusCode.toString());
      final raw=utf8.decode(response.bodyBytes);
      final page=parse(raw,false);
      unawaited(SharedPreferences.getInstance().then((prefs)=>prefs.setString(cacheKey,raw)).catchError((_)=>false));
      return page;
    }catch(error){
      try{
        final cached=await SharedPreferences.getInstance().then((prefs)=>prefs.getString(cacheKey));
        if(cached!=null)return parse(cached,true);
      }catch(_){}
      rethrow;
    }
  }

  Future<MobileOpportunityFeed> mobileFeed(String type) async {
    if (type != 'jobs' && type != 'tenders') throw ArgumentError.value(type);
    final uri = type == 'jobs' ? Uri.parse('$baseUrl/api/jobs') : Uri.parse('$baseUrl/api/v12/tenders');
    final headers = <String, String>{'Accept': 'application/json'};
    if (type == 'tenders' && MemberAuth._cookie != null) {
      headers.addAll(memberHeaders());
    }
    final response = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw StateError('Fırsatlar yüklenemedi.');
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is! Map) throw const FormatException('Fırsat yanıtı geçersiz.');
    final rows = type == 'jobs' ? body['items'] : body['opportunities'];
    if (rows is! List) throw const FormatException('Fırsat yanıtı geçersiz.');
    List<Map<String, dynamic>> records(Object? value) => value is List
        ? value.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList(growable: false)
        : const <Map<String, dynamic>>[];
    return MobileOpportunityFeed(
      items: records(rows), machines: records(body['machines']),
      member: body['member'] == true, limited: body['limited'] == true,
    );
  }

  Future<List<YukListing>> nearby(double lat, double lng,
      {int radiusKm = 100, String category = 'all'}) async {
    final body = <String, dynamic>{
      'latitude': lat,
      'longitude': lng,
      'radius_km': radiusKm,
    };
    if (category != 'all') body['category'] = category;
    Future<http.Response> request() => client.post(Uri.parse(baseUrl + '/api/ai/nearby'),
      headers: const {'Content-Type': 'application/json', 'Origin': baseUrl},
      body: jsonEncode(body),
    ).timeout(const Duration(seconds: 8));
    var response = await request();
    if (response.statusCode == 400 && body.containsKey('category')) {
      // The earlier Worker accepts only latitude, longitude and radius.
      body.remove('category');
      response = await request();
    }
    return _parse(response).where((item) => category == 'all' || item.category == category).toList();
  }
  Future<({YukListing listing, List<String> photos})> detail(String id) async {
    final response = await client.get(
      Uri.parse('$baseUrl/api/listings/${Uri.encodeComponent(id)}'),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode == 404) {
      throw ListingUnavailable();
    }
    if (response.statusCode != 200) throw StateError('İlan yüklenemedi.');
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is! Map || body['listing'] is! Map || body['photos'] is! List) {
      throw const FormatException('Geçersiz ilan yanıtı');
    }
    final listing = YukListing.fromJson(Map<String, dynamic>.from(body['listing'] as Map));
    if (listing.id != id || listing.title.isEmpty) {
      throw const FormatException('İlan bilgileri uyuşmuyor');
    }
    final photos = (body['photos'] as List).whereType<String>()
        .where((path) => path.startsWith('/api/listing-photo/') && !path.contains('..'))
        .toList(growable: false);
    return (listing: listing, photos: photos);
  }

  Map<String, String> memberHeaders({bool jsonBody = false}) {
    final cookie = MemberAuth._cookie;
    if (cookie == null || cookie.isEmpty) throw StateError('Önce hesabına giriş yap.');
    return {'Accept':'application/json','Origin':baseUrl,'Cookie':'__Host-yv_member=' + cookie,
      if (jsonBody) 'Content-Type':'application/json'};
  }

  Map<String, dynamic> memberBody(http.Response response) {
    Map<String, dynamic> body = {};
    try { final d = jsonDecode(utf8.decode(response.bodyBytes)); if (d is Map) body = Map<String,dynamic>.from(d); } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300)
      throw StateError((body['error'] ?? body['message'] ?? 'İşlem tamamlanamadı.').toString());
    return body;
  }

  Future<List<Map<String,dynamic>>> myListings() async {
    final response = await client.get(Uri.parse(baseUrl + '/api/listings/mine'),headers:memberHeaders()).timeout(const Duration(seconds:15));
    final items = memberBody(response)['items'];
    if (items is! List) throw const FormatException('İlan yanıtı geçersiz.');
    return items.whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList(growable:false);
  }
  Future<Map<String,dynamic>> createListing(Map<String,dynamic> listing,List<Map<String,dynamic>> photos) async {
    final response=await client.post(Uri.parse(baseUrl+'/api/listings'),headers:memberHeaders(jsonBody:true),
      body:jsonEncode({'listing':listing,'photos':photos,'privacy_ok':true,'hp':''})).timeout(const Duration(seconds:30));
    return memberBody(response);
  }
  Future<Map<String,dynamic>> updateListing(String id,Map<String,dynamic> listing,List<Map<String,dynamic>>? photos) async {
    final payload=<String,dynamic>{'listing':listing,'privacy_ok':true}; if(photos!=null) payload['photos']=photos;
    final response=await client.patch(Uri.parse(baseUrl+'/api/listings/'+Uri.encodeComponent(id)),headers:memberHeaders(jsonBody:true),body:jsonEncode(payload)).timeout(const Duration(seconds:30));
    return memberBody(response);
  }
  Future<void> appealListing(String id, String message) async {
    final response=await client.patch(Uri.parse(baseUrl+'/api/listings/'+Uri.encodeComponent(id)),
      headers:memberHeaders(jsonBody:true),body:jsonEncode({'action':'appeal','message':message}))
      .timeout(const Duration(seconds:15));
    memberBody(response);
  }

  Future<void> deleteListing(String id) async {
    final response=await client.delete(Uri.parse(baseUrl+'/api/listings/'+Uri.encodeComponent(id)),headers:memberHeaders()).timeout(const Duration(seconds:15));
    memberBody(response);
  }

  Future<List<YukListing>> savedListings(Iterable<String> ids) async {
    final pendingIds = ids.toList();
    final results = <YukListing>[];
    for (var offset = 0; offset < pendingIds.length; offset += 4) {
      final batch = pendingIds.skip(offset).take(4);
      final items = await Future.wait(batch.map((id) async {
        try {
          final result = await detail(id);
          return YukListing.fromJson({
            'id': result.listing.id, 'title': result.listing.title,
            'city': result.listing.city, 'district': result.listing.district,
            'category': result.listing.category,
            'description': result.listing.description,
            'photo_url': result.photos.isEmpty ? null : result.photos.first,
          });
        } on ListingUnavailable {
          return null;
        }
      }));
      results.addAll(items.whereType<YukListing>());
    }
    return results;
  }

  List<YukListing> _parse(http.Response response) {
    if (response.statusCode != 200) {
      throw Exception('Sunucu hatası: ' + response.statusCode.toString());
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is! Map || body['items'] is! List) {
      throw const FormatException('Beklenmeyen sunucu yanıtı');
    }
    return (body['items'] as List).whereType<Map>()
        .map((v) => YukListing.fromJson(Map<String, dynamic>.from(v)))
        .where((v) => v.title.isNotEmpty && v.id.isNotEmpty).toList(growable: false);
  }
}

final api = YukApi();
Future<void> _openMemberScreen(BuildContext context, Widget screen) async {
  if (!context.mounted) return;
  if (MemberAuth.user.value == null) {
    final signedIn = await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(
      builder: (_) => const MemberSignInScreen(),
    ));
    if (signedIn != true || MemberAuth.user.value == null || !context.mounted) return;
  }
  await Navigator.of(context).push<void>(MaterialPageRoute<void>(
    builder: (_) => screen,
  ));
}

class MemberSignInScreen extends StatefulWidget {
  const MemberSignInScreen({super.key});
  @override State<MemberSignInScreen> createState() => _MemberSignInScreenState();
}

class _MemberSignInScreenState extends State<MemberSignInScreen> {
  Future<void> signIn() async {
    await MemberAuth.beginGoogleSignIn();
    if (mounted && MemberAuth.user.value != null) Navigator.of(context).pop(true);
  }

  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Hesabınla devam et')),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460),
      child: Padding(padding: const EdgeInsets.all(22), child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.account_circle_outlined, size: 56),
          const SizedBox(height: 12),
          Text('İlan vermek için giriş yap', textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          const Text('Girişten sonra seçtiğin ilan formu açılacak.', textAlign: TextAlign.center),
          const SizedBox(height: 18),
          ValueListenableBuilder<bool>(valueListenable: MemberAuth.busy,
            builder: (context, busy, _) => FilledButton.icon(
              onPressed: busy ? null : signIn,
              icon: busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.login_rounded),
              label: Text(busy ? 'Google açılıyor…' : 'Google ile devam et'),
            )),
          ValueListenableBuilder<String>(valueListenable: MemberAuth.status,
            builder: (context, status, _) => status.isEmpty ? const SizedBox.shrink()
              : Padding(padding: const EdgeInsets.only(top: 12), child: Text(status, textAlign: TextAlign.center))),
        ],
      )),
    )),
  );
}
Future<void> openSite(BuildContext context, String path) async {
  if (!context.mounted) return;
  switch (path) {
    case '/hesabim':
    case '/hesabim/':
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(appBar: AppBar(), body: const Account()),
      ));
      return;
    case '/ilan-ver/':
      unawaited(_openMemberScreen(context, const ListingEditorScreen()));
      return;
    case '/is-talepleri/':
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const OpportunityHub()));
      return;
    default:
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bu bölüm uygulama içi ekrana taşınıyor.')));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const ['YükVinç • İl ve ilçe verileri'],
        await rootBundle.loadString('assets/location-data-license.txt'));
  });
  try { await AppAppearance.load(); } catch (_) {}
  try { await MemberAuth.initialize(); } catch (_) {}
  runApp(const YukVincApp());
}

class YukVincApp extends StatelessWidget {
  const YukVincApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: AppAppearance.mode,
    builder: (context, mode, child) => MaterialApp(
      title: 'YükVinç', debugShowCheckedModeBanner: false,
      theme: AppAppearance.theme(Brightness.light),
      darkTheme: AppAppearance.theme(Brightness.dark),
      themeMode: mode,
      home: const Shell(),
    ),
  );
}

class ListingUnavailable extends StateError {
  ListingUnavailable() : super('İlan artık yayında değil.');
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override State<Shell> createState() => _ShellState();
}
class _ShellState extends State<Shell> {
  int tab = 2;
  bool checkingUpdate = false;
  bool get supportsUpdate => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (supportsUpdate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) checkUpdate();
      });
    }
  }

  Future<void> checkUpdate({bool manual = false}) async {
    if (checkingUpdate) return;
    checkingUpdate = true;
    final client = http.Client();
    var installingUpdate = false;
    var openingInstaller = false;
    try {
      final update = await AndroidUpdates.check(client);
      if (!mounted) return;
      if (update == null) {
        if (manual) updateMessage('YükVinç v$installedVersion güncel.');
        return;
      }
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('YükVinç ${update.version} hazır'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(update.notes),
              const SizedBox(height: 12),
              const Text('Uygulama içinde indirilecek, SHA-256 ile doğrulanacak '
                  've Android kurulum ekranı açılacak. Uygulamayı silmene gerek yok.'),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Daha sonra')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true),
              child: const Text('İndir ve güncelle')),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
      installingUpdate = true;
      final progress = ValueNotifier<double?>(0.0);
      final messenger = ScaffoldMessenger.of(context);
      final downloadBar = messenger.showSnackBar(SnackBar(
        duration: const Duration(minutes: 10),
        content: ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (context, ratio, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ratio == null
                  ? 'YükVinç ${update.version} indiriliyor…'
                  : 'YükVinç ${update.version} indiriliyor: %${(ratio * 100).round()}'),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: ratio),
            ],
          ),
        ),
      ));
      final apk = await VerifiedAndroidInstaller.downloadVerified(client, update,
        onProgress: (ratio) { if (mounted) progress.value = ratio; },
      ).whenComplete(() {
        if (mounted) downloadBar.close();
        unawaited(downloadBar.closed.then((_) => progress.dispose()));
      });
      if (!mounted) return;
      openingInstaller = true;
      if (!await VerifiedAndroidInstaller.mayInstall()) {
        if (!mounted) return;
        final open = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          title: const Text('YükVinç için kurulum izni'),
          content: const Text('Android, bu uygulamadan güncelleme kurma iznini kapalı gösteriyor. '
              'APK hazır. İzni açıp geri döndüğünde kuruluma devam edebilirsin.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Daha sonra')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('YükVinç ayarını aç')),
          ],
        ));
        if (open != true || !mounted) return;
        if (!await VerifiedAndroidInstaller.openSettings()) {
          if (mounted) updateMessage('Android, YükVinç için kurulum iznini hâlâ kapalı gösteriyor. APK telefonda hazır.');
          return;
        }
      }
      if (!mounted) return;
      await VerifiedAndroidInstaller.requestInstall(apk);
    } catch (error) {
      if (mounted && (manual || installingUpdate)) {
        updateMessage(VerifiedAndroidInstaller.describe(error, download: installingUpdate, installer: openingInstaller));
      }
    } finally {
      client.close();
      checkingUpdate = false;
    }
  }

  void updateMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
  final openedTabs = <int>{2};

  void openTab(int index) => setState(() {
    tab = index;
    openedTabs.add(index);
  });
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Image.asset(
              Theme.of(context).brightness == Brightness.dark
                  ? 'assets/yukvinc-night.png'
                  : 'assets/yukvinc.png',
              width: 139, height: 38, fit: BoxFit.contain,
              semanticLabel: 'YükVinç',
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const Text('YükVinç',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            ),
            const Text('Ekipman ve yol yardım',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
      actions: [
        if (supportsUpdate) IconButton(
          icon: const Icon(Icons.system_update_rounded),
          tooltip: 'Güncellemeleri kontrol et',
          onPressed: () => checkUpdate(manual: true),
        ),
      ],
    ),
    body: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: IndexedStack(index: tab, children: [
        Opportunities(
          onExplore: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('İlanları keşfet')),
              body: const ListingsScreen(),
            ),
          )),
          onNearby: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const Text('Yakınımda')),
              body: const Nearby(),
            ),
          )),
          onRoadHelp: () => openTab(2),
          onOpportunities: () => openTab(3),
        ),
        if (openedTabs.contains(1)) const Nearby() else const SizedBox.shrink(),
        Nearby(roadside: true, onSignIn: () => openTab(4)),
        if (openedTabs.contains(3)) const OpportunityHub() else const SizedBox.shrink(),
        if (openedTabs.contains(4)) const Account() else const SizedBox.shrink(),
      ]),
    ))),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: openTab,
      destinations: const [
        NavigationDestination(icon: Icon(Icons.explore_outlined), label: 'Keşfet'),
        NavigationDestination(icon: Icon(Icons.near_me_outlined), label: 'Yakınımda'),
        NavigationDestination(icon: Icon(Icons.car_repair_rounded, color: Colors.deepOrange), label: 'Yol yardım'),
        NavigationDestination(icon: Icon(Icons.work_outline_rounded), label: 'Fırsatlar'),
        NavigationDestination(icon: Icon(Icons.person_outline_rounded), label: 'Hesabım'),
      ],
    ),
  );
}

class Opportunities extends StatefulWidget {
  const Opportunities({super.key, required this.onExplore, required this.onNearby,
    required this.onRoadHelp, required this.onOpportunities, this.client});
  final VoidCallback onExplore, onNearby, onRoadHelp, onOpportunities;
  final YukApi? client;
  @override State<Opportunities> createState() => _OpportunitiesState();
}
class _OpportunitiesState extends State<Opportunities> {
  late Future<List<YukListing>> future;
  final workQuery = TextEditingController();
  YukApi get source => widget.client ?? api;

  @override
  void initState() {
    super.initState();
    future = source.initialListings();
  }

  Future<void> refresh() async {
    final next = source.listings();
    setState(() => future = next);
    try { await next; } catch (_) {}
  }

  @override void dispose() { workQuery.dispose(); super.dispose(); }

  Future<void> search(String query) async {
    if (query.trim().isEmpty) return;
    final index = await DistrictIndex.load();
    if (!mounted) return;
    final intent = WorkIntent.parse(query, {
      for (final entry in index.places.entries) entry.key: entry.value.keys.toList(growable: false),
    });
    final request = await showModalBottomSheet<WorkSearchRequest>(context: context,
      isScrollControlled: true, useSafeArea: true,
      builder: (_) => WorkIntentReview(intent: intent, places: index.places));
    if (request == null || !mounted) return;
    final terms = [if (request.district.isNotEmpty) request.district,
      if (request.capacityTons != null) '${request.capacityTons} ton'].join(' ');
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('İlanları keşfet')),
        body: ListingsScreen(initialQuery: terms, initialCity: request.city,
          initialCategory: request.category, client: widget.client),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
        children: [
          Text('YÜKVİNÇ  ·  TÜRKİYE', style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: colors.primary, fontWeight: FontWeight.w800, letterSpacing: 1.1)),
          const SizedBox(height: 8),
          Text('İşin için doğru\nekipmanı bul.', style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w900, height: 1.08, letterSpacing: -0.6)),
          const SizedBox(height: 8),
          Text('Vinç, çekici ve iş makineleri için ilanlar tek yerde.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant)),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: navy, borderRadius: BorderRadius.circular(24),
              gradient: const LinearGradient(
                begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [Color(0xFF172D35), Color(0xFF25464D)],
              ),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(width: 42, height: 42,
                  decoration: BoxDecoration(color: yellow.withValues(alpha: .17), borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.near_me_rounded, color: yellow)),
                const SizedBox(width: 12),
                const Expanded(child: Text('Konumuna göre hizmet ara',
                  style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: 8),
              const Text('Yakındaki ilanları gör veya çekici ve mobil lastikçi bul.',
                style: TextStyle(color: Color(0xFFD9E5E6), height: 1.4)),
              const SizedBox(height: 16),
              Wrap(spacing: 9, runSpacing: 8, children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: yellow, foregroundColor: navy),
                  onPressed: widget.onNearby,
                  icon: const Icon(Icons.my_location_rounded),
                  label: const Text('Yakınımda ara'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0x66FFFFFF))),
                  onPressed: widget.onRoadHelp,
                  icon: const Icon(Icons.car_repair_rounded),
                  label: const Text('Yol yardım'),
                ),
              ]),
            ]),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: workQuery,
            textInputAction: TextInputAction.search,
            onSubmitted: search,
            decoration: InputDecoration(
              hintText: 'İşi tarif et · Örn. Kahramankazan’da 35 tonluk vinç',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(tooltip: 'Ara', onPressed: () => search(workQuery.text),
                icon: const Icon(Icons.arrow_forward_rounded)),
            ),
          ),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: Text('Kısayollar', style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800))),
            TextButton.icon(
              onPressed: () => openSite(context, '/ilan-ver/'),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('İlan ver'),
            ),
          ]),
          const SizedBox(height: 10),
          AccountLink(icon: Icons.work_outline_rounded, title: 'Fırsatları gör',
            subtitle: 'İş talepleri ve doğrulanmış ihale duyuruları', onTap: widget.onOpportunities),
          Row(children: [
            Expanded(child: _HomeAction(
              icon: Icons.location_searching_rounded, title: 'Yakınımda',
              subtitle: 'Mesafeye göre ara', onTap: widget.onNearby)),
            const SizedBox(width: 10),
            Expanded(child: _HomeAction(
              icon: Icons.car_repair_rounded, title: 'Yol yardım',
              subtitle: 'Çekici ve lastikçi', onTap: widget.onRoadHelp)),
          ]),
          const SizedBox(height: 25),
          Row(children: [
            Expanded(child: Text('Yeni ilanlar', style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w900))),
            TextButton(onPressed: widget.onExplore, child: const Text('Tümünü gör')),
          ]),
          const SizedBox(height: 4),
          FutureBuilder<List<YukListing>>(
            future: future,
            builder: (context, snapshot) {
              if (!snapshot.hasData && !snapshot.hasError) {
                return const SizedBox(height: 250, child: Loading());
              }
              if (snapshot.hasError) return Retry(onTap: refresh);
              final items = snapshot.data ?? const <YukListing>[];
              if (items.isEmpty) return const Empty('Şu anda görüntülenecek ilan yok.');
              return SizedBox(
                height: 312,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.take(10).length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) => _HomeListingTile(item: items[index], client: widget.client),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          AccountLink(
            icon: Icons.bookmark_outline_rounded,
            title: 'Kaydettiklerin ve son baktıkların',
            subtitle: 'Favoriler ve görüntüleme geçmişi',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const FavoriteListings(),
            )),
          ),
        ],
      ),
    );
  }
}

class WorkSearchRequest {
  const WorkSearchRequest({required this.city, required this.district,
    required this.category, required this.capacityTons});
  final String city, district, category;
  final int? capacityTons;
}

class WorkIntentReview extends StatefulWidget {
  const WorkIntentReview({super.key, required this.intent, required this.places});
  final WorkIntent intent;
  final Map<String, Map<String, GeoPoint>> places;
  @override State<WorkIntentReview> createState() => _WorkIntentReviewState();
}

class _WorkIntentReviewState extends State<WorkIntentReview> {
  late String city, district, category;
  late final TextEditingController capacity;
  static const categories = <String, String>{
    'all': 'Belirtme', 'crane': 'Vinç', 'tow': 'Çekici', 'mobile_tire': 'Mobil lastikçi',
    'basket': 'Sepetli platform', 'manlift': 'Manlift', 'machine': 'İş makinesi',
    'lift': 'Nakliyat asansörü',
  };

  @override void initState() {
    super.initState();
    city = widget.places.containsKey(widget.intent.city) ? widget.intent.city : '';
    district = widget.places[city]?.containsKey(widget.intent.district) == true ? widget.intent.district : '';
    category = categories.containsKey(widget.intent.category) ? widget.intent.category : 'all';
    capacity = TextEditingController(text: widget.intent.capacityTons?.toString() ?? '');
  }

  @override void dispose() { capacity.dispose(); super.dispose(); }

  void submit() {
    final value = capacity.text.trim().isEmpty ? null : int.tryParse(capacity.text.trim());
    if (capacity.text.trim().isNotEmpty && (value == null || value < 1 || value > 10000)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tonajı 1–10.000 arasında tam sayı olarak yaz.')));
      return;
    }
    Navigator.of(context).pop(WorkSearchRequest(city: city, district: district,
      category: category, capacityTons: value));
  }

  @override Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text('Aradığın işi doğrula', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
      const SizedBox(height: 5),
      const Text('Yazdıklarından bulduğumuz filtreleri düzenleyebilirsin.'),
      if (widget.intent.ambiguousLocation) const Padding(padding: EdgeInsets.only(top: 8),
        child: Text('Bu yer adı birden fazla konuma uyuyor. İl ve ilçeyi seç.')),
      if (widget.intent.ambiguousCategory) const Padding(padding: EdgeInsets.only(top: 8),
        child: Text('Kategori net değil. Bir kategori seç veya Belirtme olarak bırak.')),
      if (widget.intent.ambiguousCapacity) const Padding(padding: EdgeInsets.only(top: 8),
        child: Text('Birden fazla tonaj bulundu; tek makine tonajı varsaymadım.')),
      const SizedBox(height: 14),
      DropdownButtonFormField<String>(initialValue: city, isExpanded: true,
        decoration: const InputDecoration(labelText: 'İl'),
        items: [const DropdownMenuItem(value: '', child: Text('İl seç')),
          for (final name in widget.places.keys) DropdownMenuItem(value: name, child: Text(name))],
        onChanged: (value) => setState(() { city = value ?? ''; district = ''; }),
      ),
      if (city.isNotEmpty) DropdownButtonFormField<String>(key: ValueKey(city), initialValue: district, isExpanded: true,
        decoration: const InputDecoration(labelText: 'İlçe (isteğe bağlı)'),
        items: [const DropdownMenuItem(value: '', child: Text('Tüm ilçeler')),
          for (final name in widget.places[city]!.keys) DropdownMenuItem(value: name, child: Text(name))],
        onChanged: (value) => setState(() => district = value ?? ''),
      ),
      DropdownButtonFormField<String>(initialValue: category, isExpanded: true,
        decoration: const InputDecoration(labelText: 'Makine / hizmet'),
        items: [for (final entry in categories.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))],
        onChanged: (value) => setState(() => category = value ?? 'all'),
      ),
      TextField(controller: capacity, keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Tonaj (isteğe bağlı)', suffixText: 'ton')),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: submit, icon: const Icon(Icons.search_rounded), label: const Text('İlanları göster')),
    ])),
  );
}

class _HomeAction extends StatelessWidget {
  const _HomeAction({required this.icon, required this.title, required this.subtitle, required this.onTap});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: colors.primary, size: 23),
            const SizedBox(height: 13),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 3),
            Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant)),
          ]),
        ),
      ),
    );
  }
}

class _HomeListingTile extends StatelessWidget {
  const _HomeListingTile({required this.item, this.client});
  final YukListing item;
  final YukApi? client;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final photo = listingPhotoUrl(item);
    return SizedBox(
      width: 272,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ListingDetail(itemId: item.id, client: client),
          )),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              height: 158,
              width: double.infinity,
              child: photo == null
                  ? const ListingPlaceholder()
                  : Image.network(photo, fit: BoxFit.cover, cacheWidth: 700,
                      errorBuilder: (_, _, _) => const ListingPlaceholder()),
            ),
            Expanded(child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(categoryName(item.category).toUpperCase(),
                  style: TextStyle(color: colors.primary, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .8)),
                const SizedBox(height: 5),
                Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                const Spacer(),
                Row(children: [
                  Icon(Icons.location_on_outlined, size: 16, color: colors.onSurfaceVariant),
                  const SizedBox(width: 3),
                  Expanded(child: Text([item.city, item.district].where((v) => v.isNotEmpty).join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant))),
                  if (item.priceAmount != null && item.priceAmount! > 0)
                    Text(formatListingPrice(item.priceAmount!),
                      style: TextStyle(color: colors.primary, fontWeight: FontWeight.w900)),
                ]),
              ]),
            )),
          ]),
        ),
      ),
    );
  }
}

class Spotlight extends StatelessWidget {
  const Spotlight({super.key, required this.icon, required this.title,
    required this.subtitle, required this.action, required this.actionIcon,
    required this.onTap});

  final IconData icon, actionIcon;
  final String title, subtitle, action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(28),
    child: DecoratedBox(
      decoration: const BoxDecoration(gradient: LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0xFF10272C), Color(0xFF18434A)],
      )),
      child: Stack(children: [
        Positioned(top: -24, right: -23,
          child: ExcludeSemantics(child: Icon(icon, size: 156, color: const Color(0x224EF0CC)))),
        Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: const Color(0xFF94FFE4), size: 28),
            const SizedBox(height: 16),
            Text(title, style: const TextStyle(color: Colors.white,
              fontSize: 32, height: 1.08, fontWeight: FontWeight.w800, letterSpacing: -.8)),
            const SizedBox(height: 10),
            Text(subtitle, style: const TextStyle(color: Color(0xFFD1E6E4), height: 1.4)),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: yellow, foregroundColor: navy,
                disabledBackgroundColor: const Color(0x334EF0CC),
                disabledForegroundColor: const Color(0xFFD1E6E4), minimumSize: const Size(0, 48)),
              onPressed: onTap, icon: Icon(actionIcon), label: Text(action),
            ),
          ]),
        ),
      ]),
    ),
  );
}

class ShortcutCard extends StatelessWidget {
  const ShortcutCard({super.key, required this.icon, required this.title,
    required this.subtitle, required this.onTap});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  @override Widget build(BuildContext context) => Card(
    child: InkWell(borderRadius: BorderRadius.circular(18), onTap: onTap,
      child: Padding(padding: const EdgeInsets.all(15),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 27), const SizedBox(height: 12),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 3),
          Text(subtitle, style: const TextStyle(fontSize: 11)),
        ]))),
  );
}

class ListingsScreen extends StatefulWidget {
  const ListingsScreen({super.key, this.initialQuery = '', this.initialCity = '',
    this.initialCategory = 'all', this.client});
  final String initialQuery, initialCity, initialCategory;
  final YukApi? client;
  @override State<ListingsScreen> createState() => _ListingsState();
}
class _ListingsState extends State<ListingsScreen> {
  final search=TextEditingController();
  final scroll=ScrollController();
  final appended=<YukListing>[];
  Timer? timer;
  String category='all';
  String? cursor;
  bool hasMore=true,loadingMore=false,offline=false;
  int generation=0;
  late Future<List<YukListing>> future;
  YukApi get source => widget.client ?? api;
  static const filters=<String,String>{
    'all':'Tümü','crane':'Vinç','tow':'Çekici','basket':'Sepetli',
    'mobile_tire':'Lastik','manlift':'Manlift','machine':'Makine',
    'lift':'Asansör','operator':'Operatör',
  };
  @override void initState(){
    super.initState();
    search.text=widget.initialQuery;
    category=filters.containsKey(widget.initialCategory)?widget.initialCategory:'all';
    scroll.addListener(checkForMore);
    future=firstPage(generation);
  }
  Future<List<YukListing>> firstPage(int requestGeneration)async{
    final requestedQuery=search.text,requestedCategory=category;
    final page=await source.listingPage(query:requestedQuery,category:requestedCategory,city:widget.initialCity);
    if(mounted&&generation==requestGeneration)setState((){cursor=page.nextCursor;hasMore=cursor!=null;offline=page.offline;});
    return page.items;
  }
  void load(){
    timer?.cancel();
    generation++;
    setState((){
      appended.clear();cursor=null;hasMore=true;loadingMore=false;offline=false;
      future=firstPage(generation);
    });
    if(scroll.hasClients)scroll.jumpTo(0);
  }
  Future<void> refresh()async{
    load();
    try{await future;}catch(_){}
  }
  void checkForMore(){
    if(scroll.hasClients&&scroll.position.extentAfter<500)unawaited(loadMore());
  }
  Future<void> loadMore()async{
    if(loadingMore||!hasMore||cursor==null)return;
    final requestGeneration=generation,requestedCursor=cursor;
    final requestedQuery=search.text,requestedCategory=category;
    setState(()=>loadingMore=true);
    try{
      final page=await source.listingPage(query:requestedQuery,category:requestedCategory,
        city:widget.initialCity,cursor:requestedCursor);
      if(!mounted||generation!=requestGeneration)return;
      setState((){
        appended.addAll(page.items);
        cursor=page.nextCursor;
        hasMore=cursor!=null;offline=page.offline;
      });
    }catch(_){
      if(mounted&&generation==requestGeneration)ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:const Text('Diğer ilanlar yüklenemedi.'),action:SnackBarAction(label:'Tekrar dene',onPressed:()=>unawaited(loadMore()))));
    }finally{if(mounted&&generation==requestGeneration)setState(()=>loadingMore=false);}
  }
  @override void dispose(){
    timer?.cancel();search.dispose();scroll.dispose();super.dispose();
  }
  @override Widget build(BuildContext context)=>Column(children:[
    Padding(padding:const EdgeInsets.fromLTRB(18,14,18,0),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text([widget.initialCity, if (widget.initialCity.isNotEmpty) 'İlanları', if (widget.initialCity.isEmpty) 'İlanlar'].join(' · '),
          style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w900)),
        const SizedBox(height:3),
        Text('Şehir, kategori ve ekipman türüne göre ara.',
          style:Theme.of(context).textTheme.bodySmall?.copyWith(color:Theme.of(context).colorScheme.onSurfaceVariant)),
      ])),
    Padding(padding:const EdgeInsets.fromLTRB(18,10,18,3),child:TextField(
      controller:search,textInputAction:TextInputAction.search,
      decoration:InputDecoration(hintText:'Şehir, ilan veya ekipman ara',
        prefixIcon:const Icon(Icons.search),filled:true,
        border:OutlineInputBorder(borderRadius:BorderRadius.circular(15),borderSide:BorderSide.none)),
      onSubmitted:(_){timer?.cancel();load();},
      onChanged:(_){timer?.cancel();timer=Timer(const Duration(milliseconds:450),load);},
    )),
    SizedBox(height:53,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:18),
      children:[for(final filter in filters.entries)Padding(padding:const EdgeInsets.only(right:7),
        child:ChoiceChip(label:Text(filter.value),selected:category==filter.key,onSelected:(selected){
          if(!selected||category==filter.key)return;
          category=filter.key;load();
        }))])),
    if(offline)const Padding(padding:EdgeInsets.symmetric(horizontal:18,vertical:4),
      child:Align(alignment:Alignment.centerLeft,child:Text('Çevrimdışısın · kaydedilmiş ilanlar gösteriliyor.'))),
    Expanded(child:FutureBuilder<List<YukListing>>(future:future,builder:(context,snap){
      if(!snap.hasData&&!snap.hasError)return const Loading();
      if(snap.hasError)return Retry(onTap:refresh);
      final items=[...(snap.data??const <YukListing>[]),...appended];
      if(items.isEmpty)return const Empty('Bu aramaya uygun ilan yok.');
      return RefreshIndicator(onRefresh:refresh,child:ListView.builder(
        controller:scroll,padding:const EdgeInsets.fromLTRB(18,4,18,20),
        physics:const AlwaysScrollableScrollPhysics(),
        itemCount:items.length+(loadingMore?1:0),
        itemBuilder:(context,i)=>i<items.length?ListingCard(item:items[i],client:widget.client):
          const Padding(padding:EdgeInsets.all(20),child:Center(child:CircularProgressIndicator())),
      ));
    })),
  ]);
}

class OpportunityHub extends StatefulWidget {
  const OpportunityHub({super.key, this.initialTab = 0, this.client});
  final int initialTab;
  final YukApi? client;
  @override State<OpportunityHub> createState() => _OpportunityHubState();
}
class _OpportunityHubState extends State<OpportunityHub> {
  late int tab;
  final search = TextEditingController();
  String query = '';
  late Future<MobileOpportunityFeed> future;
  YukApi get source => widget.client ?? api;

  @override void initState() {
    super.initState();
    tab = widget.initialTab == 1 ? 1 : 0;
    future = source.mobileFeed(tab == 0 ? 'jobs' : 'tenders');
  }
  void select(int value) => setState(() {
    tab = value; query = ''; search.clear();
    future = source.mobileFeed(value == 0 ? 'jobs' : 'tenders');
  });
  Future<void> refresh() async {
    final next = source.mobileFeed(tab == 0 ? 'jobs' : 'tenders');
    setState(() => future = next);
    try { await next; } catch (_) {}
  }
  void showDetails(Map<String, dynamic> item) {
    final place = [item['city'], item['district']].whereType<String>().where((v) => v.isNotEmpty).join(' · ');
    final organization = (item['organization'] ?? item['category'] ?? item['service_type'] ?? '').toString();
    final summary = (item['public_summary'] ?? item['summary'] ?? item['description'] ?? '').toString().trim();
    final rawDate = item['actionAt'] ?? item['deadline'] ?? item['published_at'] ?? item['created_at'];
    final eventDate = opportunityDate(rawDate);
    final actionLabel = (item['actionLabel'] ?? (tab == 1 ? 'İhale tarihi' : 'Başlangıç tarihi')).toString();
    final verified = item['actionTimeVerified'] == true;
    final sourceUrl = opportunityOfficialUrl(item['officialUrl']);
    showDialog<void>(context: context, builder: (dialog) => AlertDialog(
      title: Text((item['title'] ?? 'Fırsat ayrıntısı').toString()),
      content: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(tab == 1 ? 'İhale fırsatı' : 'Açık iş talebi',
            style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w800)),
          if (organization.trim().isNotEmpty) Padding(
            padding: const EdgeInsets.only(top: 10), child: Text(organization)),
          if (place.isNotEmpty) Padding(
            padding: const EdgeInsets.only(top: 6), child: Text(place)),
          if (eventDate != null) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text('$actionLabel · ${formatOpportunityDate(eventDate)}${tab == 1 ? (verified ? ' · doğrulandı' : ' · teyit et') : ''}')),
          const Divider(height: 24),
          Text(summary.isEmpty ? 'Bu kayıt için ek açıklama paylaşılmamış.' : summary),
          if (tab == 1 && item['offerScope'] == 'whole') const Padding(padding: EdgeInsets.only(top: 10),
            child: Text('Teklif kapsamı: İşin tamamı. Kendi makine eşleşmeni ayrıca kontrol et.')),
        ],
      )),
      actions: [
        if (sourceUrl != null) TextButton(onPressed: () => unawaited(launchUrl(sourceUrl, mode: LaunchMode.externalApplication)),
          child: const Text('Resmî kaynağı aç')),
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Kapat')),
      ],
    ));
  }
  @override void dispose() { search.dispose(); super.dispose(); }

  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tab == 1 ? 'İhaleler' : 'İş talepleri'),
      actions: [IconButton(tooltip: 'Yenile', onPressed: refresh, icon: const Icon(Icons.refresh_rounded))],
    ),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(16), child: SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 0, label: Text('İş talepleri'), icon: Icon(Icons.work_outline)),
          ButtonSegment(value: 1, label: Text('İhaleler'), icon: Icon(Icons.gavel_outlined)),
        ],
        selected: {tab}, onSelectionChanged: (value) => select(value.first),
      )),
      Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: TextField(
        controller: search,
        decoration: InputDecoration(
          hintText: tab == 1 ? 'İhale, kurum veya şehir ara' : 'İş, kategori veya şehir ara',
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: query.isEmpty ? null : IconButton(
            tooltip: 'Aramayı temizle',
            onPressed: () { search.clear(); setState(() => query = ''); },
            icon: const Icon(Icons.close_rounded)),
        ),
        onChanged: (value) => setState(() => query = value.trim().toLowerCase()),
      )),
      if (tab == 1) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.engineering_outlined), label: const Text('Makineme uygun işler'),
          onPressed: () => unawaited(_openMemberScreen(context, const MachineJobsScreen())),
        )),
      Expanded(child: FutureBuilder<MobileOpportunityFeed>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) return const Loading();
          if (snapshot.hasError) return Retry(onTap: refresh);
          final feed = snapshot.data ?? const MobileOpportunityFeed();
          final items = feed.items;
          final visible = items.where((item) {
            final place = [item['city'], item['district']].whereType<String>().join(' ');
            final organization = item['organization'] ?? item['category'] ?? item['service_type'] ?? '';
            final summary = item['public_summary'] ?? item['summary'] ?? item['description'] ?? '';
            return [item['title'], place, organization, summary].join(' ').toLowerCase().contains(query);
          }).toList(growable: false);
          if (visible.isEmpty) return RefreshIndicator(
            onRefresh: refresh, child: ListView(physics: const AlwaysScrollableScrollPhysics(),
              children: [
                const SizedBox(height: 80),
                Empty(query.isEmpty
                  ? (tab == 1 ? 'Şu anda yayınlanmış ihale fırsatı yok.' : 'Şu anda açık iş talebi yok.')
                  : 'Aramana uygun kayıt bulunamadı.'),
              ]),
          );
          return RefreshIndicator(onRefresh: refresh, child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
            itemCount: visible.length + (feed.limited ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == visible.length) return const Padding(padding: EdgeInsets.all(12),
                child: Text('Bu liste sunucunun herkese açık sonuç sınırını kullanır.'));
              final item = visible[index];
              final place = [item['city'], item['district']].whereType<String>()
                .where((v) => v.trim().isNotEmpty).join(' · ');
              final summary = (item['public_summary'] ?? item['summary'] ?? item['description'] ?? '').toString().trim();
              final organization = (item['organization'] ?? item['category'] ?? item['service_type'] ?? '').toString().trim();
              final published = item['public_at'] ?? item['published_at'] ?? item['published'] ?? item['created_at'];
              final date = opportunityDate(published);
              final eventDate = opportunityDate(item['actionAt'] ?? item['deadline']);
              final age = date == null ? null : DateTime.now().difference(date);
              final isNew = tab == 1 && age != null && !age.isNegative && age.inHours < 24;
              final official = opportunityOfficialUrl(item['officialUrl']);
              return Card(margin: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => showDetails(item),
                  child: Padding(padding: const EdgeInsets.all(16), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Wrap(spacing: 6, children: [
                        Chip(visualDensity: VisualDensity.compact,
                          avatar: Icon(tab == 1 ? Icons.gavel_outlined : Icons.work_outline, size: 16),
                          label: Text(tab == 1 ? 'İhale' : 'İş talebi')),
                        if (isNew) const Chip(visualDensity: VisualDensity.compact, label: Text('Yeni')),
                      ]),
                      Text((item['title'] ?? 'Yeni fırsat').toString(),
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                      if (organization.isNotEmpty) Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(organization, style: TextStyle(
                          color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700))),
                      if (place.isNotEmpty) Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(place, style: Theme.of(context).textTheme.bodySmall)),
                      if (eventDate != null) Padding(padding: const EdgeInsets.only(top: 6),
                        child: Text('${item['actionLabel'] ?? (tab == 1 ? 'İhale tarihi' : 'Başlangıç tarihi')} · ${formatOpportunityDate(eventDate)}${tab == 1 ? (item['actionTimeVerified'] == true ? ' · doğrulandı' : ' · teyit et') : ''}',
                          style: Theme.of(context).textTheme.bodySmall)),
                      if (summary.isNotEmpty) Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(summary, maxLines: 3, overflow: TextOverflow.ellipsis)),
                      if (official != null) Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                        onPressed: () => unawaited(launchUrl(official, mode: LaunchMode.externalApplication)),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18), label: const Text('Resmî kaynak'))),
                      Align(alignment: Alignment.centerRight, child: TextButton(
                        onPressed: () => showDetails(item), child: const Text('Uygulama içinde incele'))),
                    ],
                  )),
                ),
              );
            },
          ));
        },
      )),
    ]),
  );
}

class MachineJobsScreen extends StatefulWidget {
  const MachineJobsScreen({super.key, this.client});
  final YukApi? client;
  @override State<MachineJobsScreen> createState() => _MachineJobsScreenState();
}

class _MachineJobsScreenState extends State<MachineJobsScreen> {
  YukApi get source => widget.client ?? api;
  late Future<({List<Map<String, dynamic>> machines, MobileOpportunityFeed feed})> future;
  String selectedId = '';

  @override void initState() { super.initState(); future = load(); }

  Future<({List<Map<String, dynamic>> machines, MobileOpportunityFeed feed})> load() async {
    final values = await Future.wait<Object>([source.myListings(), source.mobileFeed('tenders')]);
    final mine = values[0] as List<Map<String, dynamic>>;
    final feed = values[1] as MobileOpportunityFeed;
    final byId = <String, Map<String, dynamic>>{};
    for (final item in [...feed.machines, ...mine]) {
      final id = (item['id'] ?? '').toString();
      if (id.isNotEmpty && (item['category'] ?? '') != 'operator') byId[id] = item;
    }
    return (machines: byId.values.toList(growable: false), feed: feed);
  }

  Future<void> refresh() async {
    final next = load(); setState(() => future = next);
    try { await next; } catch (_) {}
  }

  Future<void> _addMachine() async {
    await _openMemberScreen(context, const ListingEditorScreen());
    if (mounted) await refresh();
  }

  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Makineme uygun işler'), actions: [
      IconButton(tooltip: 'Yenile', onPressed: refresh, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: FutureBuilder<({List<Map<String, dynamic>> machines, MobileOpportunityFeed feed})>(
      future: future, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Loading();
        if (snapshot.hasError) return Retry(onTap: refresh);
        final data = snapshot.data!;
        final machines = data.machines;
        if (machines.isEmpty) return ListView(physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20), children: [
            const Empty('Hesabında eşleştirecek makine ilanı yok.'),
            FilledButton.icon(onPressed: _addMachine, icon: const Icon(Icons.add_rounded),
              label: const Text('Makine ilanı ekle')),
            const SizedBox(height: 14),
            OutlinedButton(onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
              builder: (_) => OpportunityHub(initialTab: 1, client: widget.client))),
              child: const Text('Herkese açık ihaleleri gör')),
          ]);
        final machine = machines.firstWhere((item) => item['id'] == selectedId,
          orElse: () => machines.first);
        final matches = data.feed.items.map((tender) => (tender: tender,
          match: matchMachineToTender(machine, tender)))
          .where((row) => row.match.fit != TenderFit.noMatch).toList(growable: false);
        return RefreshIndicator(onRefresh: refresh, child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28), children: [
            Text('Makine seç', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 7),
            DropdownButtonFormField<String>(key: ValueKey(machine['id']),
              initialValue: (machine['id'] ?? '').toString(), isExpanded: true,
              items: [for (final item in machines) DropdownMenuItem(
                value: (item['id'] ?? '').toString(), child: Text((item['title'] ?? 'Makine').toString(),
                  maxLines: 1, overflow: TextOverflow.ellipsis))],
              onChanged: (value) => setState(() => selectedId = value ?? ''),
            ),
            const SizedBox(height: 8),
            Text('Eşleşme, ilandaki kategori ve açıkça yazılmış teknik bilgilerle hesaplanır. İhale koşullarını kurumdan teyit et.',
              style: Theme.of(context).textTheme.bodySmall),
            if (data.feed.limited) const Padding(padding: EdgeInsets.only(top: 8),
              child: Text('Sunucunun herkese açık ihale sınırı uygulanıyor.')),
            const SizedBox(height: 14),
            if (matches.isEmpty) Empty(data.feed.items.isEmpty
              ? 'Şu anda yayınlanmış ihale fırsatı yok.'
              : 'Bu makineyle eşleşen yayımlanmış fırsat bulunamadı.'),
            for (final row in matches) _tenderMatchCard(context, row.tender, row.match),
          ],
        ));
      },
    ),
  );

  Widget _tenderMatchCard(BuildContext context, Map<String, dynamic> tender, TenderMatch match) {
    final place = (tender['locationLabel'] ?? [tender['city'], tender['district']]
      .whereType<String>().where((v) => v.isNotEmpty).join(' · ')).toString();
    final summary = (tender['summary'] ?? tender['public_summary'] ?? '').toString().trim();
    final event = opportunityDate(tender['actionAt'] ?? tender['deadline']);
    final sourceUrl = opportunityOfficialUrl(tender['officialUrl']);
    final (label, color) = switch (match.fit) {
      TenderFit.match => ('Koşulları karşılıyor', Theme.of(context).colorScheme.primary),
      TenderFit.partial => ('Bazı kalemlerle eşleşiyor', Theme.of(context).colorScheme.tertiary),
      TenderFit.unknown => ('Teknik bilgi gerekli', Theme.of(context).colorScheme.error),
      TenderFit.noMatch => ('Uygun değil', Theme.of(context).colorScheme.onSurfaceVariant),
    };
    return Card(margin: const EdgeInsets.only(bottom: 11), child: Padding(
      padding: const EdgeInsets.all(15), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Chip(visualDensity: VisualDensity.compact, label: Text(label),
          labelStyle: TextStyle(color: color, fontWeight: FontWeight.w800)),
        Text((tender['title'] ?? 'İhale fırsatı').toString(),
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
        if ((tender['organization'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5),
          child: Text(tender['organization'].toString(), style: Theme.of(context).textTheme.bodySmall)),
        if (place.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(place)),
        if (event != null) Padding(padding: const EdgeInsets.only(top: 5), child: Text(
          '${tender['actionLabel'] ?? 'İhale tarihi'} · ${formatOpportunityDate(event)}${tender['actionTimeVerified'] == true ? ' · doğrulandı' : ' · teyit et'}')),
        const SizedBox(height: 8),
        Text(match.reason, style: const TextStyle(fontWeight: FontWeight.w700)),
        if (summary.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 7), child: Text(summary, maxLines: 3, overflow: TextOverflow.ellipsis)),
        if (tender['offerScope'] == 'whole' && tender['partialOffers'] != true) const Padding(padding: EdgeInsets.only(top: 7),
          child: Text('Teklif işin tamamı için veriliyor; bu eşleşme tüm işi karşıladığın anlamına gelmez.')),
        if (sourceUrl != null) Align(alignment: Alignment.centerRight, child: TextButton.icon(
          onPressed: () => unawaited(launchUrl(sourceUrl, mode: LaunchMode.externalApplication)),
          icon: const Icon(Icons.open_in_new_rounded, size: 18), label: const Text('Resmî kaynağı aç'))),
      ]),
    ));
  }
}

DateTime? opportunityDate(Object? value) {
  if (value is num && value > 0) {
    return DateTime.fromMillisecondsSinceEpoch((value < 100000000000 ? value * 1000 : value).round());
  }
  if (value is String) return DateTime.tryParse(value);
  return null;
}

String formatOpportunityDate(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${two(value.day)}.${two(value.month)}.${value.year} ${two(value.hour)}:${two(value.minute)}';
}

Uri? opportunityOfficialUrl(Object? value) {
  final uri = value is String ? Uri.tryParse(value.trim()) : null;
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  return uri;
}

class FavoriteListings extends StatefulWidget {
  const FavoriteListings({super.key, this.recent = false});
  final bool recent;
  @override State<FavoriteListings> createState() => _FavoriteListingsState();
}
class _FavoriteListingsState extends State<FavoriteListings> {
  late Future<List<YukListing>> future;
  @override void initState() { super.initState(); future = _load(); }

  Future<List<YukListing>> _load() async {
    final ids = widget.recent ? await RecentListingsStore.load() : await FavoritesStore.orderedLoad();
    final items = await api.savedListings(ids);
    final available = items.map((item) => item.id).toSet();
    if (available.length != ids.length) {
      if (widget.recent) {
        await RecentListingsStore.retain(available);
      } else {
        await FavoritesStore.retain(available);
      }
    }
    return items;
  }

  Future<void> _refresh() async {
    final next = _load(); setState(() => future = next);
    try { await next; } catch (_) {}
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('Görüntüleme geçmişi temizlensin mi?'),
      content: const Text('Son görüntülenen ilanlar bu cihazdan kaldırılacak.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Temizle')),
      ],
    ));
    if (confirmed != true) return;
    try { await RecentListingsStore.clear(); if (mounted) await _refresh(); }
    catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Geçmiş temizlenemedi.'))); }
  }

  Future<void> _openListings() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('İlanları keşfet')),
        body: const ListingsScreen(),
      ),
    ));
    if (mounted) await _refresh();
  }

  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.recent ? 'Son görüntülenenler' : 'Favorilerim'),
      actions: [if (widget.recent) IconButton(
        tooltip: 'Geçmişi temizle', icon: const Icon(Icons.delete_outline_rounded),
        onPressed: _clearHistory)]),
    body: FutureBuilder<List<YukListing>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Loading();
        if (snapshot.hasError) return Retry(onTap: _refresh);
        final items = snapshot.data ?? const <YukListing>[];
        return RefreshIndicator(onRefresh: _refresh, child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          itemCount: items.isEmpty ? 1 : items.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              if (items.isEmpty) return Column(children: [
                const SizedBox(height: 50),
                Icon(widget.recent ? Icons.history_rounded : Icons.bookmark_border_rounded,
                  size: 42, color: Theme.of(context).colorScheme.primary),
                Empty(widget.recent
                  ? 'Henüz görüntüleme geçmişin yok. Bir ilanı açtığında burada görebilirsin.'
                  : 'Henüz favori ilan eklemedin. İlan kartındaki yer imi simgesine dokun.'),
                OutlinedButton.icon(onPressed: _openListings,
                  icon: const Icon(Icons.search_rounded), label: const Text('İlanları keşfet')),
              ]);
              return Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(
                widget.recent ? 'En son baktığın ilanlar' : 'Kaydettiğin ilanlar · ${items.length}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)));
            }
            return ListingCard(item: items[index - 1],
              onFavoriteChanged: _refresh, onViewed: _refresh);
          },
        ));
      },
    ),
  );
}

class Account extends StatefulWidget {
  const Account({super.key});
  @override State<Account> createState() => _AccountState();
}
class _AccountState extends State<Account> {
  final scroll = ScrollController();
  int favorites = 0, recent = 0;
  int? myListingCount;
  bool statsReady = false;
  int generation = 0;

  @override void initState() {
    super.initState();
    MemberAuth.user.addListener(_reload);
    FavoritesStore.changes.addListener(_reload);
    unawaited(_load());
  }
  @override void dispose() {
    MemberAuth.user.removeListener(_reload);
    FavoritesStore.changes.removeListener(_reload);
    scroll.dispose(); super.dispose();
  }
  void _reload() => unawaited(_load());

  Future<void> _load() async {
    final request = ++generation;
    Set<String> saved = {};
    List<String> history = [];
    int? mine;
    try { saved = await FavoritesStore.load(); } catch (_) {}
    try { history = await RecentListingsStore.load(); } catch (_) {}
    if (MemberAuth.user.value != null) {
      try { mine = (await api.myListings()).length; } catch (_) {}
    }
    if (!mounted || request != generation) return;
    setState(() {
      favorites = saved.length;
      recent = history.length;
      myListingCount = mine;
      statsReady = true;
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) _reload();
  }

  Future<void> _openMember(Widget screen) async {
    await _openMemberScreen(context, screen);
    if (mounted) _reload();
  }

  void _openListings() => unawaited(_open(Scaffold(
    appBar: AppBar(title: const Text('İlanları keşfet')), body: const ListingsScreen())));

  @override Widget build(BuildContext context) {
    final signedIn = MemberAuth.user.value != null;
    String count(int? value) => statsReady ? (value?.toString() ?? '—') : '…';
    return ListView(controller: scroll,
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 30), children: [
        Text('Hesabım', style: Theme.of(context).textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w900, letterSpacing: -.5)),
        const SizedBox(height: 5),
        Text('Hesabını ve ilanlarını uygulama içinden yönet.',
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const SizedBox(height: 18),
        ValueListenableBuilder<MemberIdentity?>(
          valueListenable: MemberAuth.user,
          builder: (context, member, child) => Card(
            color: member == null ? navy : Theme.of(context).colorScheme.surfaceContainerLow,
            child: Padding(padding: const EdgeInsets.all(19),
              child: member == null ? _SignInPanel() : _SignedInPanel(member: member))),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: _AccountSummaryTile(icon: Icons.inventory_2_outlined,
            value: signedIn ? count(myListingCount) : '—', label: 'İlan',
            onTap: () => unawaited(_openMember(const MyListingsScreen())))),
          const SizedBox(width: 8),
          Expanded(child: _AccountSummaryTile(icon: Icons.bookmark_border_rounded,
            value: count(favorites), label: 'Favori',
            onTap: () => unawaited(_open(const FavoriteListings())))),
          const SizedBox(width: 8),
          Expanded(child: _AccountSummaryTile(icon: Icons.history_rounded,
            value: count(recent), label: 'Geçmiş',
            onTap: () => unawaited(_open(const FavoriteListings(recent: true))))),
        ]),
        const SizedBox(height: 22),
        Text('İlan yönetimi', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        AccountLink(icon: Icons.inventory_2_outlined, title: 'İlanlarım',
          subtitle: 'Yayındaki ve incelemedeki ilanlarını yönet',
          badge: signedIn && statsReady ? count(myListingCount) : null,
          onTap: () => unawaited(_openMember(const MyListingsScreen()))),
        AccountLink(icon: Icons.add_circle_outline_rounded, title: 'İlan ver',
          subtitle: 'Makine veya operatör ilanı oluştur',
          onTap: () => unawaited(_openMember(const ListingEditorScreen()))),
        AccountLink(icon: Icons.engineering_outlined, title: 'Makineme uygun işler',
          subtitle: 'İhale koşullarını kendi ilanlarınla karşılaştır',
          onTap: () => unawaited(_openMember(const MachineJobsScreen()))),
        const SizedBox(height: 14),
        Text('Keşfet ve takip et', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        AccountLink(icon: Icons.search_rounded, title: 'İlanları keşfet',
          subtitle: 'Şehir ve kategoriye göre ilan ara', onTap: _openListings),
        AccountLink(icon: Icons.gavel_outlined, title: 'İhaleler',
          subtitle: 'İhale fırsatlarını uygulama içinde incele',
          onTap: () => unawaited(_open(const OpportunityHub(initialTab: 1)))),
        AccountLink(icon: Icons.work_outline_rounded, title: 'İş talepleri',
          subtitle: 'Açık iş fırsatlarını görüntüle',
          onTap: () => unawaited(_open(const OpportunityHub(initialTab: 0)))),
        AccountLink(icon: Icons.bookmark_outline_rounded, title: 'Favorilerim',
          subtitle: 'Kaydettiğin ilanlara hızlıca dön',
          badge: statsReady ? favorites.toString() : null,
          onTap: () => unawaited(_open(const FavoriteListings()))),
        AccountLink(icon: Icons.history_rounded, title: 'Son görüntülenenler',
          subtitle: 'Son baktığın ilanlara devam et',
          badge: statsReady ? recent.toString() : null,
          onTap: () => unawaited(_open(const FavoriteListings(recent: true)))),
        const SizedBox(height: 8),
        Card(child: Padding(padding: const EdgeInsets.all(16),
          child: ValueListenableBuilder<ThemeMode>(
            valueListenable: AppAppearance.mode,
            builder: (context, mode, child) => DropdownButtonFormField<ThemeMode>(
              initialValue: mode, decoration: const InputDecoration(labelText: 'Görünüm'),
              items: const [
                DropdownMenuItem(value: ThemeMode.system, child: Text('Telefon ayarı')),
                DropdownMenuItem(value: ThemeMode.light, child: Text('Aydınlık')),
                DropdownMenuItem(value: ThemeMode.dark, child: Text('Karanlık')),
              ],
              onChanged: (value) async {
                if (value == null) return;
                try { await AppAppearance.save(value); } catch (_) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Görünüm kaydedilemedi.')));
                }
              },
            ),
          ),
        )),
      ]);
  }
}

class _AccountSummaryTile extends StatelessWidget {
  const _AccountSummaryTile({required this.icon, required this.value, required this.label, required this.onTap});
  final IconData icon;
  final String value, label;
  final VoidCallback onTap;
  @override Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(color: colors.surfaceContainerLow, borderRadius: BorderRadius.circular(17),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(17),
        child: Padding(padding: const EdgeInsets.fromLTRB(9, 12, 9, 11),
          child: Column(children: [
            Icon(icon, size: 20, color: colors.primary),
            const SizedBox(height: 6),
            Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
          ]))));
  }
}

class _SignInPanel extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(children: [
        Container(width: 44, height: 44,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(15)),
          alignment: Alignment.center,
          child: const Text('G', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900,
            color: Color(0xFF4285F4)))),
        const SizedBox(width: 12),
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('YükVinç hesabın', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
          SizedBox(height: 3),
          Text('İlanlarını ve iş taleplerini yönet.', style: TextStyle(color: Color(0xFFD7E0E1))),
        ])),
      ]),
      const SizedBox(height: 16),
      ValueListenableBuilder<bool>(
        valueListenable: MemberAuth.busy,
        builder: (context, busy, child) => FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white, foregroundColor: navy,
            minimumSize: const Size(0, 52),
          ),
          onPressed: busy ? null : () => unawaited(MemberAuth.beginGoogleSignIn()),
          child: busy ? const SizedBox.square(dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Google ile devam et', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ),
      ValueListenableBuilder<bool>(
        valueListenable: MemberAuth.busy,
        builder: (context, busy, _) => busy
            ? Align(alignment: Alignment.centerRight, child: TextButton(
                onPressed: () => unawaited(MemberAuth.cancelSignIn()),
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('Girişten vazgeç')))
            : const SizedBox.shrink(),
      ),
      ValueListenableBuilder<String>(
        valueListenable: MemberAuth.status,
        builder: (context, status, _) {
          if (status.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Semantics(liveRegion: true, child: Text(status,
              style: const TextStyle(color: Color(0xFFFFE3B2), height: 1.4))),
          );
        },
      ),
    ],
  );
}

class _SignedInPanel extends StatelessWidget {
  const _SignedInPanel({required this.member});
  final MemberIdentity member;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(children: [
        CircleAvatar(
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          child: Icon(Icons.person_rounded, color: Theme.of(context).colorScheme.primary),
        ),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Giriş yapıldı', style: TextStyle(fontWeight: FontWeight.w800)),
          Text(member.email, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall),
        ])),
        Icon(Icons.verified_rounded, color: Theme.of(context).colorScheme.primary),
      ]),
      const SizedBox(height: 9),
      Align(alignment: Alignment.centerRight, child: TextButton.icon(
        onPressed: () => unawaited(MemberAuth.logout()),
        icon: const Icon(Icons.logout_rounded), label: const Text('Çıkış yap'),
      )),
      ValueListenableBuilder<String>(
        valueListenable: MemberAuth.status,
        builder: (context, status, _) => status.isEmpty
            ? const SizedBox.shrink()
            : Text(status, style: Theme.of(context).textTheme.bodySmall),
      ),
    ],
  );
}



class MyListingsScreen extends StatefulWidget {
  const MyListingsScreen({super.key});
  @override State<MyListingsScreen> createState() => _MyListingsScreenState();
}
class _MyListingsScreenState extends State<MyListingsScreen> {
  late Future<List<Map<String, dynamic>>> future;
  String filter = 'all';
  static const filters = <String, String>{
    'all': 'Tümü', 'live': 'Yayında', 'review': 'İncelemede', 'attention': 'Dikkat gerekiyor',
  };
  @override void initState() { super.initState(); future = api.myListings(); }
  Future<void> refresh() async {
    final next = api.myListings(); setState(() => future = next);
    try { await next; } catch (_) {}
  }
  Future<void> newListing() async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => const ListingEditorScreen()));
    if (changed == true && mounted) await refresh();
  }
  Future<void> edit(Map<String, dynamic> item) async {
    final changed = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => ListingEditorScreen(existing: item)));
    if (changed == true && mounted) await refresh();
  }
  Future<void> appeal(Map<String, dynamic> item) async {
    final controller = TextEditingController();
    final message = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('İlan incelemesine itiraz'),
      content: TextField(controller: controller, minLines: 3, maxLines: 6, maxLength: 1000,
        decoration: const InputDecoration(hintText: 'En az 10 karakterle açıklamanı yaz.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: const Text('Gönder')),
      ],
    ));
    controller.dispose();
    if (message == null || message.trim().length < 10) return;
    try {
      await api.appealListing((item['id'] ?? '').toString(), message.trim());
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İtirazın iletildi.'))); await refresh(); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))));
    }
  }
  Future<void> remove(Map<String, dynamic> item) async {
    final title = (item['title'] ?? 'İlan').toString();
    final yes = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('İlanı kaldır?'),
      content: Text('"$title" yayından kaldırılacak.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Vazgeç')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Kaldır')),
      ],
    ));
    if (yes != true) return;
    try {
      await api.deleteListing((item['id'] ?? '').toString());
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İlan kaldırıldı.'))); await refresh(); }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Bad state: ', ''))));
    }
  }
  bool _matches(Map<String, dynamic> item, String selected) {
    final status = (item['status'] ?? '').toString();
    return switch (selected) {
      'live' => status == 'approved',
      'review' => status == 'pending',
      'attention' => status == 'flagged' || status == 'rejected',
      _ => true,
    };
  }
  int _count(List<Map<String, dynamic>> rows, String selected) =>
      rows.where((item) => _matches(item, selected)).length;
  String statusLabel(String status) => switch (status) {
    'approved' => 'Yayında', 'pending' => 'İncelemede',
    'flagged' => 'Kontrol gerekiyor', 'rejected' => 'Reddedildi',
    _ => 'Durum: $status',
  };
  Widget _listingCard(Map<String, dynamic> item) {
    final status = (item['status'] ?? '').toString();
    final location = [item['city'], item['district']]
      .where((value) => value != null && value.toString().trim().isNotEmpty).join(' · ');
    final category = categoryName((item['category'] ?? '').toString());
    final colors = Theme.of(context).colorScheme;
    final color = switch (status) {
      'approved' => colors.primary, 'pending' => colors.tertiary,
      'flagged' || 'rejected' => colors.error, _ => colors.onSurfaceVariant,
    };
    final price = listingPriceText(
      item['price_amount'] is num ? item['price_amount'] as num : num.tryParse('${item['price_amount'] ?? ''}'),
      item['price_unit']?.toString(),
    );
    DateTime? unixDate(Object? value) {
      final seconds = value is num ? value.toInt() : int.tryParse('$value');
      if (seconds == null || seconds <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    }
    final paidUntil = unixDate(item['paid_until']);
    final trialUntil = unixDate(item['trial_expires_at']);
    final expiry = paidUntil != null && paidUntil.isAfter(DateTime.now()) ? paidUntil : trialUntil;
    final hasMetrics = ['views', 'phone_clicks', 'whatsapp_clicks'].any(item.containsKey);
    return Card(margin: const EdgeInsets.only(bottom: 10), child: ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
      leading: CircleAvatar(backgroundColor: color.withValues(alpha: .12),
        child: Icon(Icons.local_shipping_outlined, color: color)),
      title: Text((item['title'] ?? 'İlan').toString(), maxLines: 2,
        overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Padding(padding: const EdgeInsets.only(top: 5),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (location.isNotEmpty) Text(location, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text(price, style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w700, color: colors.primary)),
          if (expiry != null) Padding(padding: const EdgeInsets.only(top: 3),
            child: Text('Yayın süresi: ${expiry.day.toString().padLeft(2, '0')}.${expiry.month.toString().padLeft(2, '0')}.${expiry.year}',
              style: Theme.of(context).textTheme.bodySmall)),
          if (hasMetrics) Padding(padding: const EdgeInsets.only(top: 3),
            child: Text('Görüntülenme ${item['views'] ?? 0} · Arama ${item['phone_clicks'] ?? 0} · WhatsApp ${item['whatsapp_clicks'] ?? 0}',
              maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
          const SizedBox(height: 5),
          Wrap(spacing: 7, runSpacing: 5, children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: color.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(8)),
              child: Text(statusLabel(status), style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w800))),
            if (category.isNotEmpty) Text(category,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
          ]),
        ])),
      trailing: PopupMenuButton<String>(
        tooltip: 'İlan işlemleri',
        onSelected: (value) {
          if (value == 'edit') unawaited(edit(item));
          if (value == 'appeal') unawaited(appeal(item));
          if (value == 'remove') unawaited(remove(item));
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: Text('Düzenle')),
          if (['flagged', 'rejected', 'pending'].contains(status))
            const PopupMenuItem(value: 'appeal', child: Text('İtiraz et')),
          const PopupMenuItem(value: 'remove', child: Text('İlanı kaldır')),
        ],
      ),
      onTap: () => unawaited(edit(item)),
    ));
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('İlanlarım'), actions: [
      IconButton(tooltip: 'Yenile', onPressed: refresh, icon: const Icon(Icons.refresh_rounded)),
    ]),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: newListing, icon: const Icon(Icons.add_rounded), label: const Text('Yeni ilan')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Loading();
        if (snapshot.hasError) return Retry(onTap: refresh);
        final rows = snapshot.data ?? const <Map<String, dynamic>>[];
        final visible = rows.where((item) => _matches(item, filter)).toList(growable: false);
        return RefreshIndicator(onRefresh: refresh, child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            Card(child: Padding(padding: const EdgeInsets.all(15),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('İlan durumun', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text('${rows.length} ilan · Durumuna göre filtrele',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
                const SizedBox(height: 10),
                Wrap(spacing: 7, runSpacing: 5, children: [
                  for (final entry in filters.entries)
                    ChoiceChip(label: Text('${entry.value} · ${_count(rows, entry.key)}'),
                      selected: filter == entry.key, onSelected: (_) => setState(() => filter = entry.key)),
                ]),
              ]))),
            const SizedBox(height: 8),
            if (visible.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 26),
              child: Column(children: [
                Empty(rows.isEmpty ? 'Henüz ilan vermedin.' : 'Bu durumda ilan bulunmuyor.'),
                if (rows.isEmpty) FilledButton.icon(onPressed: newListing,
                  icon: const Icon(Icons.add_rounded), label: const Text('İlk ilanını oluştur')),
              ])),
            ...visible.map(_listingCard),
          ],
        ));
      },
    ),
  );
}

class ListingEditorScreen extends StatefulWidget {
  const ListingEditorScreen({super.key,this.existing});
  final Map<String,dynamic>? existing;
  @override State<ListingEditorScreen> createState()=>_ListingEditorScreenState();
}
class _ListingEditorScreenState extends State<ListingEditorScreen>{
  static const categories=<String,String>{
    'crane':'Vinç','tow':'Çekici','basket':'Sepetli platform','machine':'İş makinesi',
    'lift':'Nakliyat asansörü','manlift':'Manlift','mobile_tire':'Mobil lastik',
    'operator':'İş arayan operatör',
  };
  final form=GlobalKey<FormState>();
  final picker=ImagePicker();
  late final TextEditingController title,description,city,district,address,price,phone,business;
  final photos=<({Uint8List bytes,String mime})>[];
  DistrictIndex? locationIndex;
  String category='crane';
  static const priceUnits=<String,String>{
    'teklif':'Teklif alınır','arayiniz':'Fiyat için arayınız','günlük':'Günlük',
    'saatlik':'Saatlik','sefer':'İş başı','aylık':'Aylık',
  };
  String priceUnit='teklif';
  String? originalPriceUnit;
  bool priceUnitChanged=false;
  Timer? draftTimer;
  bool draftLoaded=false;
  bool busy=false;
  @override void initState(){
    super.initState();
    final d=widget.existing??const <String,dynamic>{};
    category=categories.containsKey(d['category'])?(d['category'] as String):'crane';
    title=TextEditingController(text:(d['title']??'').toString());
    description=TextEditingController(text:(d['description']??'').toString());
    city=TextEditingController(text:(d['city']??'').toString());
    district=TextEditingController(text:(d['district']??'').toString());
    address=TextEditingController(text:(d['address']??'').toString());
    price=TextEditingController(text:(d['price_amount']??'').toString());
    phone=TextEditingController(text:(d['contact_phone']??'').toString());
    business=TextEditingController(text:(d['business_name']??'').toString());
    originalPriceUnit=(d['price_unit']??'').toString();
    priceUnit=originalPriceUnit!=null&&originalPriceUnit!.isNotEmpty
        ? originalPriceUnit! : 'teklif';
    draftLoaded=widget.existing!=null;
    if(widget.existing==null) unawaited(_restoreDraft());
    unawaited(loadLocations());
  }
  String? get _draftOwner => MemberAuth.user.value?.id;
  String _draftKey(String owner, String purpose) => 'yv_listing_${purpose}_${crypto.sha256.convert(utf8.encode(owner)).toString()}';
  Future<void> _restoreDraft() async {
    final owner=_draftOwner;
    if(owner!=null&&owner.isNotEmpty){
      try{
        final prefs=await SharedPreferences.getInstance();
        final raw=prefs.getString(_draftKey(owner,'draft'));
        if(raw!=null){
          final decoded=jsonDecode(raw);
          if(decoded is Map){
            if(mounted){
              title.text='${decoded['title']??''}';
              description.text='${decoded['description']??''}';
              city.text='${decoded['city']??''}';
              district.text='${decoded['district']??''}';
              address.text='${decoded['address']??''}';
              price.text='${decoded['price']??''}';
              business.text='${decoded['business']??''}';
              final savedCategory='${decoded['category']??''}';
              if(categories.containsKey(savedCategory))category=savedCategory;
              final savedUnit='${decoded['priceUnit']??''}';
              if(priceUnits.containsKey(savedUnit))priceUnit=savedUnit;
            }
          }
        }
      }catch(_){}
    }
    if(mounted)setState(()=>draftLoaded=true);
    // Text fields use ordinary preferences. Do not keep the entire editor behind
    // an indeterminate spinner while the secure-storage plugin restores the phone.
    if(owner!=null&&owner.isNotEmpty){
      try{
        final savedPhone=await MemberAuth._storage.read(key:_draftKey(owner,'phone'));
        if(savedPhone!=null&&mounted)setState(()=>phone.text=savedPhone);
      }catch(_){}
    }
  }
  void _scheduleDraftSave(){
    if(widget.existing!=null||!draftLoaded)return;
    draftTimer?.cancel();
    draftTimer=Timer(const Duration(milliseconds:450),()=>unawaited(_saveDraft()));
  }
  Future<void> _saveDraft() async {
    final owner=_draftOwner;
    if(owner==null||owner.isEmpty)return;
    final raw=jsonEncode({
      'title':title.text,'description':description.text,'city':city.text,
      'district':district.text,'address':address.text,'price':price.text,
      'business':business.text,'category':category,'priceUnit':priceUnit,
    });
    final savedPhone=phone.text;
    try{
      final prefs=await SharedPreferences.getInstance();
      await prefs.setString(_draftKey(owner,'draft'),raw);
      await MemberAuth._storage.write(key:_draftKey(owner,'phone'),value:savedPhone);
    }catch(_){}
  }
  Future<void> _clearDraft() async {
    final owner=_draftOwner;
    if(owner==null||owner.isEmpty)return;
    try{
      final prefs=await SharedPreferences.getInstance();
      await prefs.remove(_draftKey(owner,'draft'));
      await MemberAuth._storage.delete(key:_draftKey(owner,'phone'));
    }catch(_){}
  }
  Future<void> loadLocations() async {
    try {
      final data = await DistrictIndex.load();
      if (mounted) setState(() => locationIndex = data);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('İl ve ilçe listesi yüklenemedi.')));
    }
  }
  List<String> get cityNames => locationIndex?.places.keys.toList() ?? [];
  List<String> get districtNames => locationIndex?.places[city.text]?.keys.toList() ?? [];
  @override void dispose(){
    if(draftTimer?.isActive==true){draftTimer?.cancel();unawaited(_saveDraft());}
    for(final c in [title,description,city,district,address,price,phone,business]){c.dispose();}
    super.dispose();
  }
  String? validateText(String? value,String label,int min,int max){
    final n=(value??'').trim().length;
    return n<min||n>max?label+' '+min.toString()+'–'+max.toString()+' karakter olmalı.':null;
  }
  Future<void> choosePhotos()async{
    try{
      final files=await picker.pickMultiImage(imageQuality:78,maxWidth:1600);
      if(files.isEmpty)return;
      final selected=<({Uint8List bytes,String mime})>[];
      for(final f in files.take(3)){
        final bytes=await f.readAsBytes();
        if(bytes.length>1800000){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Bir fotoğraf 1,8 MB sınırını aşıyor. Daha küçük fotoğraf seç.')));continue;}
        final ext=f.name.toLowerCase().split('.').last;
        selected.add((bytes:bytes,mime:ext=='png'?'image/png':ext=='webp'?'image/webp':'image/jpeg'));
      }
      if(selected.isNotEmpty){photos..clear()..addAll(selected);}
      if(mounted)setState((){});
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Fotoğraflar açılamadı. Tekrar dene.')));}
  }
  Future<void> submit()async{
    if(busy||!form.currentState!.validate())return;
    if(category!='operator'&&phone.text.trim().replaceAll(RegExp(r'\D'),'').length<10){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('En az 10 rakamlı iletişim telefonu gir.')));return;
    }
    final amount=price.text.trim();
    if(category!='operator'&&amount.isNotEmpty&&int.tryParse(amount)==null){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Fiyatı tam sayı olarak yaz.')));return;}
    if(category!='operator'&&widget.existing==null&&photos.isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Yeni makine ilanı için en az bir fotoğraf ekle.')));return;
    }
    if(priceUnit=='arayiniz'&&amount.isNotEmpty){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('“Fiyat için arayınız” seçildiğinde fiyat tutarını boş bırak.')));return;
    }
    setState(()=>busy=true);
    try{
      final listing=<String,dynamic>{
        'category':category,'title':title.text.trim(),'description':description.text.trim(),
        'city':city.text.trim(),'district':district.text.trim(),'address':address.text.trim(),
        'contact_phone':phone.text.trim(),'business_name':business.text.trim(),
      };
      listing.addAll(listingPriceFields(category:category,amount:amount,unit:priceUnit,
        editing:widget.existing!=null,keepExistingUnit:widget.existing!=null&&!priceUnitChanged,
        existingUnit:originalPriceUnit));
      final payload=photos.map((p)=><String,dynamic>{'mime_type':p.mime,'data':base64Encode(p.bytes)}).toList(growable:false);
      final d=widget.existing;
      final result=d==null?await api.createListing(listing,payload):
        await api.updateListing((d['id']??'').toString(),listing,photos.isEmpty?null:payload);
      if(d==null)await _clearDraft();
      if(!mounted)return;
      final flagged=result['status']=='flagged';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
        flagged?'İlanın ek kontrole alındı.':d==null?'İlan gönderildi; durumunu İlanlarım bölümünde görebilirsin.':'Değişiklik gönderildi; ilan tekrar incelemeye alındı.')));
      Navigator.of(context).pop(true);
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString().replaceFirst('Bad state: ',''))));
    }finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:Text(widget.existing==null?'Yeni ilan':'İlanı düzenle')),
    body:!draftLoaded?const Center(child:CircularProgressIndicator()):Form(key:form,child:ListView(padding:const EdgeInsets.all(18),children:[
      DropdownButtonFormField<String>(initialValue:category,decoration:const InputDecoration(labelText:'Kategori'),
        items:categories.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
        onChanged:busy?null:(v){if(v!=null)setState(()=>category=v);_scheduleDraftSave();}),
      const SizedBox(height:12),
      TextFormField(key:const ValueKey('listing-title'),controller:title,maxLength:120,decoration:const InputDecoration(labelText:'Başlık'),
        validator:(v)=>validateText(v,'Başlık',5,120),onChanged:(_)=>_scheduleDraftSave()),
      TextFormField(key:const ValueKey('listing-description'),controller:description,maxLength:3000,minLines:4,maxLines:8,decoration:const InputDecoration(labelText:'Açıklama'),
        validator:(v)=>validateText(v,'Açıklama',20,3000),onChanged:(_)=>_scheduleDraftSave()),
      DropdownButtonFormField<String>(
        initialValue:cityNames.contains(city.text)?city.text:null,
        decoration:const InputDecoration(labelText:'İl'),
        items:cityNames.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(growable:false),
        onChanged:busy||cityNames.isEmpty?null:(v){if(v!=null)setState(() { city.text=v; district.clear(); });_scheduleDraftSave();},
        validator:(v)=>v==null?'İl seç.':null),
      DropdownButtonFormField<String>(
        initialValue:districtNames.contains(district.text)?district.text:null,
        decoration:InputDecoration(labelText:'İlçe',helperText:city.text.isEmpty?'Önce il seç.':null),
        items:districtNames.map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(growable:false),
        onChanged:busy||city.text.isEmpty?null:(v){if(v!=null)setState(()=>district.text=v);_scheduleDraftSave();},
        validator:(v)=>v==null?'İlçe seç.':null),
      TextFormField(controller:address,maxLength:300,decoration:const InputDecoration(labelText:'Adres (isteğe bağlı)'),onChanged:(_)=>_scheduleDraftSave()),
      if(category!='operator')...
        [TextFormField(controller:price,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Fiyat (isteğe bağlı)'),
          onChanged:(_)=>_scheduleDraftSave()),
         DropdownButtonFormField<String>(key:ValueKey('unit-$priceUnit'),initialValue:priceUnit,
           decoration:const InputDecoration(labelText:'Fiyat birimi'),
           items:{...priceUnits,if(!priceUnits.containsKey(priceUnit))priceUnit:'Mevcut birim: $priceUnit'}
             .entries.map((entry)=>DropdownMenuItem(value:entry.key,child:Text(entry.value))).toList(),
           onChanged:busy?null:(value){if(value!=null&&value!=priceUnit){setState(()=>priceUnit=value);priceUnitChanged=true;}_scheduleDraftSave();})],
      TextFormField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'İletişim telefonu'),onChanged:(_)=>_scheduleDraftSave()),
      TextFormField(controller:business,maxLength:120,decoration:const InputDecoration(labelText:'Firma adı (isteğe bağlı)'),onChanged:(_)=>_scheduleDraftSave()),
      const SizedBox(height:14),
      OutlinedButton.icon(onPressed:busy?null:choosePhotos,icon:const Icon(Icons.add_a_photo_outlined),label:Text('Fotoğraf ekle ('+photos.length.toString()+'/3)')),
      if(widget.existing==null)const Padding(padding:EdgeInsets.only(top:6),child:Text('Taslak alanların bu cihazda hesabına özel saklanır. Uygulamayı yeniden açınca fotoğrafları tekrar seçmen gerekir.')),
      if(photos.isNotEmpty)SizedBox(height:110,child:ListView.separated(scrollDirection:Axis.horizontal,itemCount:photos.length,
        separatorBuilder:(_,_)=>const SizedBox(width:8),itemBuilder:(_,i)=>ClipRRect(borderRadius:BorderRadius.circular(10),
          child:Image.memory(photos[i].bytes,width:140,height:100,fit:BoxFit.cover)))),
      const SizedBox(height:10),
      const Text('İlan, YükVinç’in mevcut doğrulama ve inceleme kurallarından geçer. Değişiklikler tekrar incelemeye alınır.'),
      const SizedBox(height:18),
      FilledButton.icon(onPressed:busy?null:submit,
        icon:busy?const SizedBox.square(dimension:18,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.publish),
        label:Text(busy?'Gönderiliyor…':'İlanı gönder')),
    ])));
}
class AccountLink extends StatelessWidget {
  const AccountLink({super.key, required this.icon, required this.title,
    required this.subtitle, required this.onTap, this.badge});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  final String? badge;
  @override Widget build(BuildContext context) => Card(child: ListTile(
    leading: CircleAvatar(
      backgroundColor: Theme.of(context).colorScheme.primaryContainer, child: Icon(icon)),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    subtitle: Text(subtitle),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      if (badge != null) Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(12)),
        child: Text(badge!, style: TextStyle(
          color: Theme.of(context).colorScheme.onSecondaryContainer,
          fontSize: 12, fontWeight: FontWeight.w900))),
      const SizedBox(width: 6), const Icon(Icons.chevron_right),
    ]),
    onTap: onTap,
  ));
}

String categoryName(String category) => switch (category) {
  'crane' => 'Vinç', 'tow' => 'Çekici', 'basket' => 'Sepetli platform',
  'mobile_tire' => 'Mobil lastikçi', 'operator' => 'Operatör',
  'manlift' => 'Manlift', 'machine' => 'İş makinesi', 'lift' => 'Nakliyat asansörü',
  _ => 'Hizmet ilanı',
};

String formatListingPrice(num value) {
  final formatted = value.toInt().toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return '₺$formatted';
}

String listingPriceUnitLabel(String? value) => switch ((value ?? '').trim().toLowerCase()) {
  'günlük' || 'gunluk' => 'Günlük',
  'saatlik' => 'Saatlik',
  'sefer' || 'sefer başı' || 'sefer basi' || 'iş başı' || 'is başı' || 'is_basi' => 'İş başı',
  'aylık' || 'aylik' => 'Aylık',
  'teklif' => 'Teklif alınır',
  'arayiniz' => 'Fiyat için arayınız',
  '' => '',
  _ => value!.trim(),
};

String listingPriceText(num? amount, String? unit) {
  final label = listingPriceUnitLabel(unit);
  if (amount != null && amount > 0) return '${formatListingPrice(amount)}${label.isEmpty ? '' : ' / $label'}';
  if (label == 'Teklif alınır' || label == 'Fiyat için arayınız') return label;
  return 'Ücret için iletişime geç';
}

Map<String, dynamic> listingPriceFields({required String category,
  required String amount, required String unit, bool editing = false,
  bool keepExistingUnit = false, String? existingUnit}) {
  if (category == 'operator') return {'price_amount': null, 'price_unit': null};
  return {
    'price_amount': amount.trim().isEmpty ? null : int.parse(amount.trim()),
    'price_unit': editing && keepExistingUnit ? existingUnit : unit,
  };
}

String? listingPhotoUrl(YukListing item) {
  final photo = item.photoUrl;
  if (photo == null || photo.isEmpty) return null;
  final uri = Uri.tryParse(photo);
  if (photo.startsWith('/api/listing-photo/')) return '$baseUrl$photo';
  if (uri != null && uri.scheme == 'https' && uri.host == 'yukvinc.com.tr') return uri.toString();
  return null;
}

class ListingCard extends StatelessWidget {
  const ListingCard({super.key, required this.item, this.onFavoriteChanged, this.onViewed, this.client});
  final YukListing item;
  final VoidCallback? onFavoriteChanged;
  final VoidCallback? onViewed;
  final YukApi? client;

  Future<void> contact(BuildContext context, Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('İletişim bağlantısı açılamadı.')),
    );
  }

  String get categoryLabel => categoryName(item.category);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final photo = listingPhotoUrl(item);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push<void>(MaterialPageRoute<void>(
            builder: (_) => ListingDetail(itemId: item.id, client: client),
          ));
          onViewed?.call();
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 1.72,
            child: photo == null
                ? const ListingPlaceholder()
                : Image.network(photo, fit: BoxFit.cover, cacheWidth: 960,
                    semanticLabel: item.title,
                    errorBuilder: (_, _, _) => const ListingPlaceholder()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 15),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(categoryLabel.toUpperCase(),
                  style: TextStyle(color: colors.primary, fontWeight: FontWeight.w900,
                    fontSize: 10, letterSpacing: .9))),
                FavoriteButton(key: ValueKey(item.id),
                  itemId: item.id, onChanged: onFavoriteChanged),
              ]),
              Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Row(children: [
                Icon(Icons.location_on_outlined, size: 17, color: colors.onSurfaceVariant),
                const SizedBox(width: 4),
                Expanded(child: Text(
                  [item.city, item.district].where((value) => value.isNotEmpty).join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurfaceVariant))),
                if (item.distanceKm != null)
                  Text('${item.distanceKm!.toStringAsFixed(1)} km',
                    style: TextStyle(color: colors.onSurfaceVariant)),
              ]),
              if ((item.priceAmount != null && item.priceAmount! > 0) || (item.priceUnit?.isNotEmpty == true)) ...[
                const SizedBox(height: 9),
                Text(listingPriceText(item.priceAmount, item.priceUnit),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900, color: colors.primary)),
              ],
              if (item.businessName != null && item.businessName!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Icon(Icons.verified_outlined, size: 16, color: colors.onSurfaceVariant),
                  const SizedBox(width: 5),
                  Expanded(child: Text(item.businessName!, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant))),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class ListingDetail extends StatefulWidget {
  const ListingDetail({super.key, required this.itemId, this.client});
  final String itemId;
  final YukApi? client;

  @override
  State<ListingDetail> createState() => _ListingDetailState();
}

class _ListingDetailState extends State<ListingDetail> {
  late Future<({YukListing listing, List<String> photos})> future;
  int photoIndex = 0;

  YukApi get source => widget.client ?? api;

  @override
  void initState() {
    super.initState();
    future = _load();
  }

  Future<({YukListing listing, List<String> photos})> _load() =>
      source.detail(widget.itemId).then((value) {
        unawaited(RecentListingsStore.record(widget.itemId).catchError((Object _) {}));
        return value;
      });

  Future<void> refresh() async {
    final next = source.detail(widget.itemId);
    setState(() { future = next; photoIndex = 0; });
    try { await next; } catch (_) {}
  }

  Widget _pageScaffold({required Widget body, Widget? bottom}) => Scaffold(
    appBar: AppBar(
      title: const Text('İlan detayı'),
      actions: [FavoriteButton(itemId: widget.itemId)],
    ),
    body: body,
    bottomNavigationBar: bottom,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<({YukListing listing, List<String> photos})>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
        return _pageScaffold(body: const Loading());
      }
      if (snapshot.hasError) {
        return _pageScaffold(body: Center(child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(snapshot.error is StateError
                ? (snapshot.error as StateError).message.toString()
                : 'İlan yüklenemedi. Bağlantını kontrol et.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(onPressed: refresh,
              icon: const Icon(Icons.refresh_rounded), label: const Text('Tekrar dene')),
          ]),
        )));
      }
      final detail = snapshot.data;
      if (detail == null) return _pageScaffold(body: const Loading());
      final item = detail.listing;
      final contact = FilledButton.icon(
        onPressed: () => showServiceContact(context, item, source),
        icon: const Icon(Icons.phone_in_talk_outlined),
        label: const Text('İlan sahibine ulaş'),
      );
      final colors = Theme.of(context).colorScheme;
      return _pageScaffold(
        bottom: SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(width: double.infinity, child: contact),
        )),
        body: RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: [
              if (detail.photos.isNotEmpty) ...[
                SizedBox(
                  height: 260,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: PageView.builder(
                      key: ValueKey(future),
                      itemCount: detail.photos.length,
                      onPageChanged: (index) => setState(() => photoIndex = index),
                      itemBuilder: (context, index) => InteractiveViewer(
                        minScale: 1, maxScale: 3,
                        child: Image.network(
                          '$baseUrl${detail.photos[index]}',
                          fit: BoxFit.contain, cacheWidth: 1200,
                          semanticLabel: '${item.title}, fotoğraf ${index + 1}',
                          errorBuilder: (_, _, _) => const ListingPlaceholder(),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text('${photoIndex + 1} / ${detail.photos.length}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant)),
                const SizedBox(height: 16),
              ],
              Text(categoryName(item.category).toUpperCase(),
                style: TextStyle(color: colors.primary, fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1)),
              const SizedBox(height: 7),
              Text(item.title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w900, height: 1.12)),
              if (item.businessName != null && item.businessName!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Icon(Icons.verified_outlined, size: 18, color: colors.primary),
                  const SizedBox(width: 6),
                  Text(item.businessName!, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                ]),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _DetailPill(icon: Icons.location_on_outlined,
                  label: [item.city, item.district].where((v) => v.isNotEmpty).join(' · ')),
                if (item.viewCount > 0) _DetailPill(icon: Icons.visibility_outlined,
                  label: '${item.viewCount} görüntülenme'),
              ]),
              if ((item.priceAmount != null && item.priceAmount! > 0) || (item.priceUnit?.isNotEmpty == true)) ...[
                const SizedBox(height: 14),
                Text(listingPriceText(item.priceAmount, item.priceUnit),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: colors.primary, fontWeight: FontWeight.w900)),
              ],
              const SizedBox(height: 21),
              Text('İlan açıklaması', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(item.description.trim().isEmpty ? 'İlan sahibi ek açıklama paylaşmamış.' : item.description.trim(),
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.55)),
              const SizedBox(height: 90),
            ],
          ),
        ),
      );
    },
  );
}

class _DetailPill extends StatelessWidget {
  const _DetailPill({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Chip(
    avatar: Icon(icon, size: 16),
    label: Text(label),
    visualDensity: VisualDensity.compact,
    side: BorderSide.none,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
  );
}

class FavoriteButton extends StatefulWidget {
  const FavoriteButton({super.key, required this.itemId, this.onChanged});
  final String itemId;
  final VoidCallback? onChanged;

  @override
  State<FavoriteButton> createState() => _FavoriteButtonState();
}

class _FavoriteButtonState extends State<FavoriteButton> {
  bool favorite = false;
  bool ready = false;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    FavoritesStore.changes.addListener(reload);
    reload();
  }

  void reload() {
    final id = widget.itemId;
    FavoritesStore.contains(id).then((value) {
      if (mounted && widget.itemId == id) {
        setState(() { favorite = value; ready = true; });
      }
    }).catchError((Object error) {
      if (mounted) setState(() => ready = true);
    });
  }

  @override
  void didUpdateWidget(covariant FavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.itemId != widget.itemId) {
      ready = false;
      reload();
    }
  }

  @override
  void dispose() {
    FavoritesStore.changes.removeListener(reload);
    super.dispose();
  }

  Future<void> toggle() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final ids = await FavoritesStore.toggle(widget.itemId);
      if (mounted) setState(() { favorite = ids.contains(widget.itemId); ready = true; });
      widget.onChanged?.call();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Favori kaydedilemedi. Tekrar dene.')),
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: favorite ? 'Favorilerden kaldır' : 'Favorilere ekle',
    onPressed: ready && !saving ? toggle : null,
    icon: saving ? const SizedBox(
      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2),
    ) : Icon(favorite ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
        color: favorite ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

class ListingPlaceholder extends StatelessWidget {
  const ListingPlaceholder({super.key});
  @override Widget build(BuildContext context) => Container(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Icon(Icons.local_shipping_outlined, size: 32));
}
class Loading extends StatelessWidget {
  const Loading({super.key});
  @override Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
}
class Empty extends StatelessWidget {
  const Empty(this.label, {super.key});
  final String label;
  @override Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(30),
    child: Center(child: Text(label, textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodyMedium)));
}
class Retry extends StatelessWidget {
  const Retry({super.key, required this.onTap});
  final Future<void> Function() onTap;
  @override Widget build(BuildContext context) => Center(child: Column(
    mainAxisSize: MainAxisSize.min, children: [
    const Text('İlanlar yüklenemedi.'),
    const SizedBox(height: 12),
    OutlinedButton.icon(onPressed: onTap,
      icon: const Icon(Icons.refresh), label: const Text('Tekrar dene')),
  ]));
}
