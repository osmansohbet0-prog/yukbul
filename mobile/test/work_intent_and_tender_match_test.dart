import 'package:flutter_test/flutter_test.dart';
import 'package:yukvinc_mobile/main.dart';
import 'package:yukvinc_mobile/tender_match.dart';
import 'package:yukvinc_mobile/work_intent.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Iterable<String>> places;
  setUpAll(() async {
    final index = await DistrictIndex.load();
    places = {
      for (final city in index.places.entries)
        city.key: city.value.keys.toList(growable: false),
    };
  });

  test('parses Turkish district suffix, crane category and capacity', () {
    final intent = WorkIntent.parse('Kahramankazan’da 35 tonluk vinç arıyorum', places);
    expect(intent.city, 'Ankara');
    expect(intent.district, 'Kahramankazan');
    expect(intent.category, 'crane');
    expect(intent.capacityTons, 35);
    expect(intent.ambiguousLocation, isFalse);
    expect(intent.ambiguousCapacity, isFalse);
  });

  test('does not collapse tonnage ranges or conflicting categories to one value', () {
    final range = WorkIntent.parse('Konya’da 10–110 tonluk vinç lazım', places);
    expect(range.city, 'Konya');
    expect(range.capacityTons, isNull);
    expect(range.ambiguousCapacity, isTrue);
    final conflict = WorkIntent.parse('Ankara’da vinç ve çekici arıyorum', places);
    expect(conflict.category, isEmpty);
    expect(conflict.ambiguousCategory, isTrue);
  });

  const crane35 = {'id': 'machine-35', 'category': 'crane', 'capacity_tons': 35};

  test('matches minimum capacity only when known and sufficient', () {
    final min30 = {'requirements': {'category': 'crane', 'capacity': {'minimum': 30}}};
    final min60 = {'requirements': {'category': 'crane', 'capacity': {'minimum': 60}}};
    final unknown = {'requirements': {'category': 'crane', 'capacity': {'minimum': 30}}};
    expect(matchMachineToTender(crane35, min30).fit, TenderFit.match);
    expect(matchMachineToTender(crane35, min60).fit, TenderFit.noMatch);
    expect(matchMachineToTender({'id': 'machine-unknown', 'category': 'crane'}, unknown).fit,
      TenderFit.unknown);
  });

  test('marks one matching machine as partial when a whole tender has multiple equipment items', () {
    final tender = {
      'offerScope': 'whole',
      'requirements': {
        'items': [
          {'category': 'crane', 'label': '35 ton vinç', 'capacity': {'minimum': 30}},
          {'category': 'tow', 'label': 'Ağır nakliye çekicisi'},
        ],
      },
    };
    final result = matchMachineToTender(crane35, tender);
    expect(result.fit, TenderFit.partial);
    expect(result.items, ['35 ton vinç']);
    expect(result.reason, contains('yalnızca'));
  });

  test('ambiguous or incomplete requirements never become a confirmed match', () {
    expect(matchMachineToTender(crane35, {
      'requirements': {'category': 'crane', 'capacityAmbiguous': true},
    }).fit, TenderFit.unknown);
    expect(matchMachineToTender(crane35, {'requirements': {}}).fit, TenderFit.unknown);
  });
}
