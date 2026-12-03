String _foldWorkText(String value) => value
    .toLowerCase()
    .replaceAll('ı', 'i').replaceAll('ş', 's').replaceAll('ğ', 'g')
    .replaceAll('ü', 'u').replaceAll('ö', 'o').replaceAll('ç', 'c')
    .replaceAll(RegExp(r"['’`´]"), '')
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim();

bool _containsPlace(List<String> words, List<String> placeWords) {
  if (placeWords.isEmpty || words.length < placeWords.length) return false;
  const suffixes = ['da', 'de', 'ta', 'te', 'nda', 'nde', 'dan', 'den', 'tan', 'ten', 'ya', 'ye', 'na', 'ne', 'a', 'e'];
  for (var start = 0; start + placeWords.length <= words.length; start++) {
    var matches = true;
    for (var offset = 0; offset < placeWords.length; offset++) {
      final actual = words[start + offset];
      final expected = placeWords[offset];
      final last = offset == placeWords.length - 1;
      if (actual == expected || (last && suffixes.any((suffix) => actual == '$expected$suffix'))) continue;
      matches = false;
      break;
    }
    if (matches) return true;
  }
  return false;
}

class WorkIntent {
  const WorkIntent({this.city = '', this.district = '', this.category = '',
    this.capacityTons, this.ambiguousLocation = false,
    this.ambiguousCategory = false, this.ambiguousCapacity = false});

  final String city;
  final String district;
  final String category;
  final int? capacityTons;
  final bool ambiguousLocation;
  final bool ambiguousCategory;
  final bool ambiguousCapacity;

  factory WorkIntent.parse(String input, Map<String, Iterable<String>> places) {
    final normalized = _foldWorkText(input);
    final words = normalized.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList();
    final cities = <String>{};
    final districts = <(String, String)>{};
    for (final entry in places.entries) {
      if (_containsPlace(words, _foldWorkText(entry.key).split(' '))) cities.add(entry.key);
      for (final district in entry.value) {
        if (_containsPlace(words, _foldWorkText(district).split(' '))) districts.add((entry.key, district));
      }
    }
    final scopedDistricts = cities.length == 1
        ? districts.where((pair) => pair.$1 == cities.single).toSet()
        : districts;
    final locationConflict = cities.length > 1 || scopedDistricts.length > 1 ||
        (cities.isNotEmpty && districts.isNotEmpty && scopedDistricts.isEmpty);
    final district = !locationConflict && scopedDistricts.length == 1 ? scopedDistricts.single : null;
    final city = !locationConflict ? (cities.length == 1 ? cities.first : district?.$1 ?? '') : '';

    const aliases = <String, List<String>>{
      'mobile_tire': ['mobil lastikci', 'mobil lastik', 'lastik tamiri', 'lastik degisimi',
        'yerinde lastik', 'lastigim patladi', 'patlak lastik', 'lastikci'],
      'basket': ['sepetli platform', 'sepetli vinc', 'sepetli'],
      'manlift': ['manlift', 'makasli platform', 'eklemli platform'],
      'lift': ['nakliyat asansoru', 'yuk asansoru'],
      'tow': ['oto kurtarici', 'oto kurtarma', 'yol yardim', 'cekici', 'kurtarici'],
      'machine': ['is makinesi', 'forklift', 'kepce', 'ekskavator'],
      'crane': ['mobil vinc', 'vinc', 'tonaj'],
    };
    final found = <(String, String, int)>[];
    for (final entry in aliases.entries) {
      for (final alias in entry.value) {
        final phrase = _foldWorkText(alias);
        if (RegExp(r'(?:^| )' + RegExp.escape(phrase) + r'(?: |$)').hasMatch(normalized)) {
          found.add((entry.key, phrase, phrase.split(' ').length));
        }
      }
    }
    if (found.any((value) => value.$1 == 'mobile_tire')) {
      found.removeWhere((value) => value.$1 == 'tow');
    }
    final strongest = found.isEmpty ? <String>{} : found
        .where((value) => value.$3 == found.map((e) => e.$3).reduce((a, b) => a > b ? a : b))
        .map((value) => value.$1).toSet();
    final category = strongest.length == 1 ? strongest.single : '';

    final tonMatches = RegExp(r'\b(\d{1,4})\s*(ton(?:luk)?|t)\b').allMatches(normalized)
        .map((match) => int.parse(match.group(1)!)).toSet();
    final range = RegExp(r'\b\d{1,4}\s*(?:(?:-|–|—|/|,|ve|ile)\s*\d{1,4}\s*)+ton(?:luk)?\b',
      caseSensitive: false).hasMatch(input);
    final ambiguousCapacity = range || tonMatches.length > 1;
    return WorkIntent(
      city: city,
      district: district?.$2 ?? '',
      category: category,
      capacityTons: !ambiguousCapacity && tonMatches.length == 1 ? tonMatches.single : null,
      ambiguousLocation: locationConflict,
      ambiguousCategory: strongest.length > 1,
      ambiguousCapacity: ambiguousCapacity,
    );
  }
}
