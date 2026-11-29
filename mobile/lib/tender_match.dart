enum TenderFit { match, partial, unknown, noMatch }

class TenderMatch {
  const TenderMatch(this.fit, this.reason, {this.items = const []});
  final TenderFit fit;
  final String reason;
  final List<String> items;
}

int? _singleTonnage(Map<String, dynamic> machine) {
  final direct = machine['capacity_tons'] ?? machine['capacityTons'] ?? machine['tonnage'];
  if (direct is num && direct > 0 && direct <= 10000) return direct.round();
  final text = '${machine['title'] ?? ''} ${machine['description'] ?? ''}'.toLowerCase();
  if (RegExp(r'\b\d{1,4}\s*(?:-|–|—|ile|arasi)\s*\d{1,4}\s*ton').hasMatch(text)) return null;
  final values = RegExp(r'\b(\d{1,4})\s*ton(?:luk)?\b').allMatches(text)
      .map((match) => int.parse(match.group(1)!)).toSet();
  return values.length == 1 ? values.single : null;
}

Map<String, dynamic> _asMap(Object? value) => value is Map
    ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

List<String> _strings(Object? value) => value is List
    ? value.whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).toList()
    : const <String>[];

String _category(Map<String, dynamic> value) =>
    (value['category'] ?? value['service_category'] ?? '').toString().trim();

int? _minimumCapacity(Map<String, dynamic> requirement) {
  final raw = requirement['capacity'];
  if (raw is! Map) return null;
  final capacity = Map<String, dynamic>.from(raw);
  final value = capacity['minimum'] ?? capacity['min'];
  return value is num && value > 0 ? value.round() : null;
}

/// Compares one owner's machine listing with server-confirmed tender requirements.
/// Unknown technical requirements are never presented as a confirmed fit.
TenderMatch matchMachineToTender(
    Map<String, dynamic> machine, Map<String, dynamic> tender) {
  final requirements = _asMap(tender['requirements']);
  final machineCategory = _category(machine);
  if (machineCategory.isEmpty || requirements.isEmpty) {
    return const TenderMatch(TenderFit.unknown, 'Makine veya ihale koşulu eksik.');
  }
  if (requirements['capacityAmbiguous'] == true) {
    return const TenderMatch(TenderFit.unknown, 'İhale tonajı belirsiz; teknik şartnameyi kontrol et.');
  }

  // Use server-provided per-item matches when present, while still respecting
  // the overall contract scope returned by the same endpoint.
  final machineId = (machine['id'] ?? '').toString();
  final serverMatches = tender['matches'] ?? machine['matches'];
  final serverItemMatches = tender['itemMatches'] ?? requirements['itemMatches'];
  final serverMatched = <String>[];
  if (serverItemMatches is List) {
    for (final row in serverItemMatches.whereType<Map>()) {
      final item = Map<String, dynamic>.from(row);
      final ownerId = (item['machineId'] ?? item['machine_id'] ?? item['listingId'] ?? item['listing_id'] ?? '').toString();
      if (ownerId.isEmpty || ownerId != machineId) continue;
      final label = (item['label'] ?? item['itemLabel'] ?? item['item_label'] ?? item['title'] ?? '').toString().trim();
      if (label.isNotEmpty) serverMatched.add(label);
    }
  }
  if (serverMatches is List && serverMatches.isNotEmpty) {
    final matchedIds = serverMatches.whereType<Map>().map((row) =>
      (row['machineId'] ?? row['machine_id'] ?? row['listingId'] ?? row['listing_id'] ?? '').toString()).toSet();
    if (matchedIds.contains(machineId) && serverMatched.isEmpty) {
      serverMatched.add('Sunucu eşleşmesi');
    }
  }

  final rawItems = requirements['items'];
  final items = rawItems is List ? rawItems.whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item)).toList() : <Map<String, dynamic>>[];
  final machineCapacity = _singleTonnage(machine);
  final matchedItems = <String>[];
  int? matchedMinimumCapacity;
  var missingTechnicalData = false;
  if (items.isNotEmpty) {
    for (final item in items) {
      final itemCategory = _category(item);
      final label = (item['label'] ?? item['title'] ?? itemCategory).toString().trim();
      final capacity = _minimumCapacity(item);
      if (itemCategory.isEmpty) {
        missingTechnicalData = true;
        continue;
      }
      if (itemCategory != machineCategory) continue;
      if (capacity != null) {
        if (machineCapacity == null) {
          missingTechnicalData = true;
          continue;
        }
        if (machineCapacity < capacity) continue;
        matchedMinimumCapacity = capacity;
      } else if (machineCategory == 'crane' && machineCapacity == null) {
        missingTechnicalData = true;
        continue;
      }
      matchedItems.add(label.isEmpty ? 'Kategori eşleşmesi' : label);
    }
  } else {
    final requiredCategories = _strings(requirements['categories']).isNotEmpty
        ? _strings(requirements['categories']) : _strings(tender['categories']);
    final category = _category(requirements).isNotEmpty
        ? _category(requirements) : _category(tender);
    final candidates = requiredCategories.isNotEmpty ? requiredCategories : [category];
    final categoryCertain = requirements['categoryAmbiguous'] != true &&
        tender['categoryAmbiguous'] != true && candidates.length == 1 && candidates.single.isNotEmpty;
    if (!categoryCertain) missingTechnicalData = true;
    if (candidates.contains(machineCategory)) {
      final requiredCapacity = _minimumCapacity(requirements);
      if (requiredCapacity != null) {
        if (machineCapacity == null) {
          missingTechnicalData = true;
        } else if (machineCapacity >= requiredCapacity && categoryCertain) {
          matchedItems.add('${requiredCapacity} ton ve üzeri');
          matchedMinimumCapacity = requiredCapacity;
        }
      } else if (categoryCertain) {
        if (machineCategory == 'crane' && machineCapacity == null) {
          missingTechnicalData = true;
          continue;
        }
        matchedItems.add('Kategori eşleşmesi');
      }
    }
  }

  if (serverMatched.isNotEmpty) {
    matchedItems
      ..clear()
      ..addAll(serverMatched);
  }
  if (matchedItems.isEmpty) {
    if (missingTechnicalData || requirements['categoryAmbiguous'] == true || requirements['capacityAmbiguous'] == true) {
      return const TenderMatch(TenderFit.unknown, 'Tonajı veya teknik koşulları kontrol et.');
    }
    return const TenderMatch(TenderFit.noMatch, 'İlanındaki makine kategorisi veya kapasitesi bu koşulu karşılamıyor.');
  }

  final wholeOffer = (tender['offerScope'] ?? requirements['offerScope']) == 'whole' &&
      (tender['partialOffers'] ?? requirements['partialOffers']) != true;
  final multipleItems = items.length > 1 ||
      (_strings(requirements['categories']).toSet().length > 1);
  if (items.length > 1 && matchedItems.length < items.length) {
    return TenderMatch(TenderFit.partial,
      'Makinen ilanı yalnızca ${matchedItems.join(', ')} kalemiyle eşleşiyor; diğer kalemleri karşılamıyor.',
      items: matchedItems);
  }
  if (wholeOffer && multipleItems) {
    return TenderMatch(TenderFit.partial,
      'Makinen ilanı ${matchedItems.join(', ')} kalemiyle eşleşiyor; ihale tüm işi kapsıyor. Tek makine tüm işi karşılamaz.',
      items: matchedItems);
  }

  final categories = _strings(requirements['categories']).isNotEmpty
      ? _strings(requirements['categories']) : _strings(tender['categories']);
  final categoryAmbiguous = requirements['categoryAmbiguous'] == true || categories.toSet().length > 1;
  final unverifiedFields = ['height', 'boom', 'radius', 'minimumYear', 'operator']
      .any((key) => requirements[key] != null) || requirements['loadChart'] == true;
  if (categoryAmbiguous || unverifiedFields || missingTechnicalData) {
    return TenderMatch(TenderFit.partial,
      'Makine ilanındaki bilgiler bazı koşullarla eşleşiyor; diğer teknik şartları ve iş kapsamını teyit et.',
      items: matchedItems);
  }
  return TenderMatch(TenderFit.match,
    matchedItems.single == 'Kategori eşleşmesi'
      ? 'İstenen kategori ilanındaki makineyle eşleşiyor; ölçü ve uygunluğu kurumla teyit et.'
      : 'İlanındaki makine $machineCapacity ton; bu kalem en az ${matchedMinimumCapacity ?? machineCapacity} ton istiyor.',
    items: matchedItems);
}
