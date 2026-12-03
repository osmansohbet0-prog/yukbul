part of 'main.dart';

enum ListingContactAction { call, whatsapp }

Uri _validatedContactDestination(Uri uri, ListingContactAction action) {
  if (action == ListingContactAction.call && uri.scheme == 'tel' && uri.host.isEmpty &&
      uri.userInfo.isEmpty && uri.query.isEmpty && uri.fragment.isEmpty &&
      RegExp(r'^\+?[0-9]{10,15}$').hasMatch(uri.path)) return uri;
  if (action == ListingContactAction.whatsapp && uri.scheme == 'https' &&
      uri.userInfo.isEmpty && const {'wa.me', 'api.whatsapp.com'}.contains(uri.host.toLowerCase())) return uri;
  throw const FormatException('İlan iletişim adresi geçersiz.');
}

Future<Uri> listingContactDestination(
    YukApi source, YukListing item, ListingContactAction action) async {
  final name = action == ListingContactAction.call ? 'call' : 'whatsapp';
  final uri = Uri.parse('$baseUrl/api/listing-contact/${Uri.encodeComponent(item.id)}/$name');
  final request = http.Request('GET', uri)..followRedirects = false;
  if (MemberAuth._cookie != null) request.headers.addAll(source.memberHeaders());
  request.headers['Accept'] = 'text/plain';
  final response = await source.client.send(request).timeout(const Duration(seconds: 12));
  await response.stream.listen((_) {}).cancel();
  if (response.statusCode == 404) throw ListingUnavailable();
  final location = response.headers['location'];
  if (![301, 302, 303, 307, 308].contains(response.statusCode) || location == null) {
    throw StateError('İletişim bağlantısı alınamadı.');
  }
  return _validatedContactDestination(uri.resolve(location), action);
}

Future<void> _openListingContact(BuildContext context, YukListing item, YukApi source,
    ListingContactAction action) async {
  try {
    final destination = await listingContactDestination(source, item, action);
    if (!await launchUrl(destination, mode: LaunchMode.externalApplication) && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        action == ListingContactAction.call
          ? 'Arama ekranı açılamadı.'
          : 'WhatsApp açılamadı. İlan sahibine telefonla ulaşmayı dene.')));
    }
  } catch (error) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      error is ListingUnavailable ? 'Bu ilan artık yayında değil.' : 'İletişim bağlantısı açılamadı. Tekrar dene.')));
  }
}

Future<void> showServiceContact(BuildContext context, YukListing item, YukApi source) async {
  await showModalBottomSheet<void>(context: context, isScrollControlled: true, useSafeArea: true,
    builder: (sheet) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(item.title, style: Theme.of(sheet).textTheme.titleLarge),
        const SizedBox(height: 5),
        Text([item.city, item.district].where((v) => v.isNotEmpty).join(' / ')),
        if (item.category == 'tow' || item.category == 'mobile_tire') ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(icon: const Icon(Icons.location_on_outlined), label: const Text('Konumumu göster'),
            onPressed: () => showRoadsidePosition(sheet)),
        ],
        const SizedBox(height: 14),
        FilledButton.icon(
          icon: const Icon(Icons.call_outlined), label: const Text('Ara'),
          onPressed: () => unawaited(_openListingContact(sheet, item, source, ListingContactAction.call))),
        OutlinedButton.icon(
          icon: const Icon(Icons.chat_outlined), label: const Text('WhatsApp'),
          onPressed: () => unawaited(_openListingContact(sheet, item, source, ListingContactAction.whatsapp))),
        const SizedBox(height: 4),
        Text('Numara ekranda gösterilmez. İletişim seçimin açıldığında ilgili uygulama açılır.',
          style: Theme.of(sheet).textTheme.bodySmall),
      ]),
    ));
}
