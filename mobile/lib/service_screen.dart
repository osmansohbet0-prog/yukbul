part of 'main.dart';

class Nearby extends StatefulWidget {
  const Nearby({super.key, this.onBrowse, this.roadside = false, this.client,
    this.initialCity = '', this.locate = devicePoint, this.onSignIn});
  final VoidCallback? onBrowse;
  final bool roadside;
  final YukApi? client;
  final String initialCity;
  final Future<GeoPoint> Function() locate;
  final VoidCallback? onSignIn;
  @override State<Nearby> createState() => _NearbyState();
}

class _NearbyState extends State<Nearby> {
  DistrictIndex? index;
  String city = '', district = '';
  late String category;
  String? suggestedCity;
  int radius = 100, generation = 0;
  bool locating = false, loading = true, newest = false;
  String? error, locationMessage;
  Future<bool> Function()? settings;
  GeoPoint? point;
  ServiceResults? results;
  List<LiveOperator> live = const [];
  bool liveLoaded = false;
  Timer? _liveRefresh;
  RoadsideSharing? sharing;
  bool shareChecked = false, shareEligible = false, shareBusy = false;

  @override
  void dispose() {
    _liveRefresh?.cancel();
    sharing?.dispose();
    super.dispose();
  }

  @override void initState() {
    super.initState();
    category = widget.roadside ? 'tow' : 'all';
    unawaited(initialize());
  }

  Future<void> initialize() async {
    setState(() { loading = true; error = null; });
    try {
      final data = await DistrictIndex.load();
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString('service_search_city');
        if (data.places.containsKey(widget.initialCity)) {
          city = widget.initialCity;
        } else if (saved != null && data.places.containsKey(saved)) {
          city = saved;
        }
      } catch (_) {}
      if (city.isEmpty && data.places.containsKey(widget.initialCity)) city = widget.initialCity;
      if (!mounted) return;
      setState(() => index = data);
      if (city.isNotEmpty) {
        await search();
      } else if (mounted) {
        setState(() { loading = false; results = null; });
      }
    } catch (_) {
      if (mounted) setState(() { loading = false; error = 'İl ve ilçe listesi yüklenemedi.'; });
    }
  }

  Future<void> search() async {
    final data = index;
    if (data == null) return;
    if (point == null && city.isEmpty) {
      _liveRefresh?.cancel();
      setState(() { loading = false; results = null; error = null; });
      return;
    }
    _liveRefresh?.cancel();
    final token = ++generation;
    final source = ServiceSearch(widget.client ?? api, data);
    final current = point;
    setState(() { loading = true; results = null; error = null; live = const []; liveLoaded = false; });
    unawaited(loadLive(token));
    if (widget.roadside && current != null) {
      _liveRefresh = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(loadLive(token)));
    }
    try {
      final next = current == null ? await source.region(city, district, category)
          : await source.nearby(current, radius, category);
      if (mounted && token == generation) setState(() => results = next);
    } catch (_) {
      if (mounted && token == generation) setState(() => error = 'İlanlar yüklenemedi. İnternet bağlantını kontrol et.');
    } finally {
      if (mounted && token == generation) setState(() => loading = false);
    }
  }

  /// Canlı operatör konumlarını ortak konum API'sinden çeker.
  /// Hizmet dağıtılmamışsa sessizce boş kalır; arama sonuçları etkilenmez.
  Future<void> loadLive(int token) async {
    final current = point;
    if (!widget.roadside || current == null) return;
    final operators = await RoadsideLive((widget.client ?? api).client)
        .operators(current, radius);
    if (mounted && token == generation) setState(() { live = operators; liveLoaded = true; });
  }

  Future<GeoPoint?> _silentPoint() async {
    try { return await widget.locate(); } catch (_) { return null; }
  }

  Future<void> _startSharing() async {
    if (shareBusy || sharing?.busy == true) return;
    setState(() => shareBusy = true);
    try {
      shareEligible = await canShareOperatorPosition(widget.client ?? api);
    } catch (_) {
      shareEligible = false;
    } finally {
      shareChecked = true;
      if (mounted) setState(() => shareBusy = false);
    }
    if (!mounted || !shareEligible) return;
    sharing ??= RoadsideSharing(widget.client ?? api, readPoint: _silentPoint,
        onChanged: () { if (mounted) setState(() {}); });
    await sharing!.start();
    if (mounted) setState(() {});
  }

  Future<void> locate() async {
    if (locating) return;
    final token = ++generation;
    setState(() { locating = true; loading = false; locationMessage = null; settings = null; error = null; });
    try {
      final fix = await widget.locate();
      if (!mounted || token != generation) return;
      setState(() { point = fix; suggestedCity = index!.closestProvince(fix); locating = false; newest = false; });
      await search();
    } catch (e) {
      if (!mounted || token != generation) return;
      setState(() {
        locating = false; point = null;
        locationMessage = e is _LocationIssue ? e.message : 'Konum alınamadı. Aşağıdan il ve ilçe seçebilirsin.';
        settings = e is _LocationIssue ? e.settings : null;
      });
      await search();
    }
  }

  void manual(String province, String borough) {
    setState(() { point = null; locating = false; settings = null; locationMessage = null;
      city = province; district = borough; });
    unawaited(search());
    unawaited(SharedPreferences.getInstance().then((p) => p.setString('service_search_city', province))
        .catchError((_) => false));
  }

  @override Widget build(BuildContext context) {
    final data = index;
    final result = results;
    final hits = result?.hits.toList() ?? <ServiceHit>[];
    if (newest) hits.sort((a,b) => b.listing.createdAt.compareTo(a.listing.createdAt));
    final labels = widget.roadside ? const {'tow': 'Çekici', 'mobile_tire': 'Mobil lastikçi'} : _ListingsState.filters;
    final byGps = point != null;
    return RefreshIndicator(onRefresh: byGps ? locate : search, child: ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      itemCount: hits.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.roadside ? 'Yol yardım' : 'Yakınımda', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: 12),
          if (widget.roadside)
            Wrap(spacing: 8, children: [for (final entry in labels.entries)
              ChoiceChip(label: Text(entry.value), selected: category == entry.key,
                onSelected: data == null || locating ? null : (yes) {
                  if (yes && category != entry.key) { category = entry.key; unawaited(search()); }
                })])
          else DropdownButtonFormField<String>(initialValue: category, isExpanded: true,
            decoration: const InputDecoration(labelText: 'Kategori'),
            items: [for (final e in labels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: data == null || locating ? null : (v) {
              if (v != null && category != v) { category = v; unawaited(search()); }
            }),
          const SizedBox(height: 10),
          FilledButton.icon(icon: const Icon(Icons.my_location), label: Text(locating ? 'Konum alınıyor…' :
            byGps ? 'Konumumu yenile' : 'Konumumdan ara'), onPressed: data == null || locating ? null : locate),
          if (widget.roadside) OutlinedButton.icon(
            icon: const Icon(Icons.location_on_outlined), label: const Text('Konumumu göster'),
            onPressed: locating ? null : () => showRoadsidePosition(context)),
          if (locationMessage != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(locationMessage!)),
          if (settings != null) TextButton(onPressed: () async { await settings?.call(); }, child: const Text('Ayarları aç')),
          if (byGps) ...[
            Wrap(spacing: 6, children: [for (final km in [5, 10, 25, 50, 100]) ChoiceChip(
              label: Text('$km km'), selected: radius == km, onSelected: locating ? null : (yes) {
                if (yes && radius != km) { radius = km; unawaited(search()); }
              })]),
            if (suggestedCity != null) TextButton(
              onPressed: () => manual(suggestedCity!, ''),
              child: Text('${suggestedCity!} ilindeki tüm ilçelerde ara')),
            TextButton(onPressed: () => manual(city, district), child: const Text('İl ve ilçeyle ara')),
          ] else if (data != null) ...[
            DropdownButtonFormField<String>(initialValue: city, isExpanded: true,
              decoration: const InputDecoration(labelText: 'İl'),
              items: [const DropdownMenuItem(value: '', child: Text('İl seç')),
                for (final c in data.places.keys) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (c) { if (c != null) manual(c, ''); }),
            if (city.isNotEmpty) DropdownButtonFormField<String>(key: ValueKey(city), initialValue: district, isExpanded: true,
              decoration: const InputDecoration(labelText: 'İlçe'),
              items: [const DropdownMenuItem(value: '', child: Text('Tüm ilçeler')),
                for (final d in data.places[city]!.keys) DropdownMenuItem(value: d, child: Text(d))],
              onChanged: (d) { if (d != null) manual(city, d); }),
          ],
          const SizedBox(height: 16),
          if (widget.roadside) ..._liveOperatorsSection(byGps),
          if (widget.roadside) _operatorShareCard(),
          const SizedBox(height: 8),
          if (loading || locating) const LinearProgressIndicator(),
          if (error != null) ...[Text(error!), OutlinedButton(onPressed: data == null ? initialize : search, child: const Text('Tekrar dene'))],
          if (result != null && !locating) ...[
            Text(byGps ? '$radius km içinde • ${hits.length} ilan' :
              [city, if (district.isNotEmpty) district, '${hits.length} ilan'].join(' · '),
              style: Theme.of(context).textTheme.titleMedium),
            if (byGps && hits.length > 1) SwitchListTile(contentPadding: EdgeInsets.zero,
              title: const Text('En yeni ilanlar önce'), value: newest,
              onChanged: (v) => setState(() => newest = v)),
            if (result.incomplete) TextButton.icon(icon: const Icon(Icons.refresh),
              label: const Text('Sonuçlar eksik olabilir. Yenile'), onPressed: search),
            if (hits.isEmpty && !result.incomplete) Padding(padding: const EdgeInsets.symmetric(vertical: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(byGps ? 'Bu mesafede ilan bulunamadı. Mesafeyi artırabilir veya il seçebilirsin.' :
                  'Seçtiğin bölge ve kategoride ilan bulunamadı.'),
                if (!byGps && district.isNotEmpty) TextButton.icon(
                  icon: const Icon(Icons.map_outlined), label: Text('$city geneline bak'),
                  onPressed: () => manual(city, '')),
              ])),
          ],
        ]);
        if (i > hits.length) return widget.onBrowse == null ? const SizedBox.shrink() :
          OutlinedButton(onPressed: widget.onBrowse, child: const Text('Tüm Türkiye ilanları'));
        final hit = hits[i-1], item = hit.listing;
        final km = hit.km;
        return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(item.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text([item.city, item.district].where((v) => v.isNotEmpty).join(' / ')),
            if (km != null) Text((hit.districtCenter ? 'İlçe merkezine' : 'İlan konumuna') +
              ' yaklaşık ${km.toStringAsFixed(1).replaceAll('.', ',')} km'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              if (widget.roadside || item.category == 'tow' || item.category == 'mobile_tire')
                FilledButton.tonalIcon(icon: const Icon(Icons.phone_outlined),
                  label: const Text('İletişim'), onPressed: () => showServiceContact(context, item, widget.client ?? api)),
              TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ListingDetail(itemId: item.id, client: widget.client))),
                child: const Text('İlan detayı')),
            ]),
          ],
        )));
      },
    ));
  }

  /// Canlı konum paylaşan operatörler (web sitesi ve uygulama ortak API'si).
  List<Widget> _liveOperatorsSection(bool byGps) {
    if (!byGps) return const [SizedBox.shrink()];
    if (!liveLoaded) return const [SizedBox.shrink()];
    if (live.isEmpty) {
      return const [
        Padding(padding: EdgeInsets.only(bottom: 4),
          child: Text('Şu anda canlı konum paylaşan operatör yok. Aşağıdaki ilanlara bakabilirsin.',
            style: TextStyle(fontWeight: FontWeight.w500))),
        SizedBox(height: 4),
      ];
    }
    return [
      Padding(padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          const Icon(Icons.sensors_rounded, size: 18),
          const SizedBox(width: 6),
          Text('Canlı konum paylaşan operatörler',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        ])),
      for (final op in live) Card(child: Padding(padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.near_me_rounded, size: 16),
            const SizedBox(width: 6),
            Expanded(child: Text(op.title,
              style: Theme.of(context).textTheme.titleMedium)),
          ]),
          const SizedBox(height: 4),
          Text([op.city, op.district].where((v) => v.isNotEmpty).join(' / ')),
          if (op.distanceKm != null)
            Text('Sana yaklaşık ${op.distanceKm!.toStringAsFixed(1).replaceAll('.', ',')} km'),
          if (liveUpdatedText(op.updatedAt).isNotEmpty)
            Text(liveUpdatedText(op.updatedAt),
              style: const TextStyle(fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            FilledButton.tonalIcon(icon: const Icon(Icons.phone_outlined),
              label: const Text('İletişim'),
              onPressed: () => showServiceContact(context, YukListing(
                id: op.listingId, title: op.title, city: op.city, district: op.district,
                category: op.category, description: ''), widget.client ?? api)),
            TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => ListingDetail(itemId: op.listingId, client: widget.client))),
              child: const Text('İlan detayı')),
          ]),
        ]))),
      const SizedBox(height: 8),
    ];
  }

  /// Operatör konum paylaşım kartı.
  Widget _operatorShareCard() {
    return Card(child: Padding(padding: const EdgeInsets.all(14),
      child: ValueListenableBuilder<MemberIdentity?>(
        valueListenable: MemberAuth.user,
        builder: (context, identity, _) {
          if (identity == null) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.share_location_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('Çekici veya mobil lastikçi misin?',
                  style: Theme.of(context).textTheme.titleMedium)),
              ]),
              const SizedBox(height: 6),
              const Text('Hesabına giriş yapıp konumunu paylaş; yakınındaki müşteriler seni bulsun.'),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                icon: const Icon(Icons.login_rounded, size: 18),
                label: const Text('Giriş yap ve konumunu paylaş'),
                onPressed: widget.onSignIn)),
            ]);
          }
          final share = sharing;
          if (share != null && share.active) {
            final last = share.lastSharedAt;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Icon(Icons.sensors_rounded, size: 20, color: Colors.green),
                const SizedBox(width: 8),
                Expanded(child: Text('Konum paylaşımın aktif',
                  style: Theme.of(context).textTheme.titleMedium)),
              ]),
              const SizedBox(height: 6),
              if (last != null) Text('Son gönderim · ${last.hour.toString().padLeft(2, '0')}:'
                '${last.minute.toString().padLeft(2, '0')} · arka planda da güncellenir.'),
              const Text('Konum güncellenmezse en geç 3 dakika içinde görünmez olur.'),
              if (share.error != null) Padding(padding: const EdgeInsets.only(top: 4),
                child: Text(share.error!, style: const TextStyle(fontWeight: FontWeight.w500))),
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: const Text('Paylaşımı durdur'),
                onPressed: () async { await share.stop(); if (mounted) setState(() {}); })),
            ]);
          }
          if (shareBusy) {
            return const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              LinearProgressIndicator(),
              SizedBox(height: 8),
              Text('İlanların kontrol ediliyor…'),
            ]);
          }
          if (shareChecked && !shareEligible) {
            return const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Konum paylaşımı için yayında bir çekici veya mobil lastikçi ilanın olmalı.'),
              SizedBox(height: 4),
              Text('İlan verdikten sonra bu ekrandan konumunu paylaşabilirsin.'),
            ]);
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Icon(Icons.share_location_outlined, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text('Operatör konum paylaşımı',
                style: Theme.of(context).textTheme.titleMedium)),
            ]),
            const SizedBox(height: 6),
            const Text('İsteğe bağlı yaklaşık konum paylaşımı arka planda da sürer. Bildirim görünür; istediğin zaman durdurabilirsin.'),
            if (share?.error != null) Text(share!.error!),
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerLeft, child: FilledButton.icon(
              icon: const Icon(Icons.my_location_rounded, size: 18),
              label: const Text('Konumumu paylaş'),
              onPressed: _startSharing)),
          ]);
        },
      )),
    );
  }
}
