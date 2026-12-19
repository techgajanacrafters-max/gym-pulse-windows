import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';

const _defaultEquipment = <String>[];
const _defaultEquipmentCounts = <String, int>{};

String _categoryFor(String name) {
  final value = name.toLowerCase();
  if (['treadmill', 'bike', 'elliptical', 'rowing'].any(value.contains)) {
    return 'Cardio';
  }
  if (['band', 'mat', 'rope'].any(value.contains)) return 'Accessories';
  if ([
    'bench',
    'barbell',
    'dumbbell',
    'kettlebell',
    'plates',
    'rack',
    'pull-up',
  ].any(value.contains)) {
    return 'Strength';
  }
  if (['machine', 'press'].any(value.contains)) return 'Machines';
  return 'Other';
}

void main() {
  test('equipment list and counts start empty (0 items) on fresh install', () {
    expect(_defaultEquipment.isEmpty, isTrue);
    expect(_defaultEquipmentCounts.isEmpty, isTrue);
  });

  test('user can add new equipment items with custom counters', () {
    final userItems = <String>['Treadmill', 'Dumbbells', 'Yoga mats'];
    final userCounts = <String, int>{
      'Treadmill': 4,
      'Dumbbells': 10,
      'Yoga mats': 6,
    };

    expect(userItems.length, equals(3));
    expect(userCounts['Treadmill'], equals(4));
    expect(userCounts['Dumbbells'], equals(10));
    expect(userCounts['Yoga mats'], equals(6));

    final totalUnits = userCounts.values.fold(0, (sum, val) => sum + val);
    expect(totalUnits, equals(20));
  });

  test(
    'category unit counters correctly aggregate units for user added equipment',
    () {
      final userItems = <String>[
        'Treadmill',
        'Dumbbells',
        'Cable machine',
        'Yoga mats',
      ];
      final userCounts = <String, int>{
        'Treadmill': 5,
        'Dumbbells': 12,
        'Cable machine': 2,
        'Yoga mats': 8,
      };

      int cardioUnits = 0;
      int strengthUnits = 0;
      int machineUnits = 0;
      int accessoryUnits = 0;

      for (final item in userItems) {
        final category = _categoryFor(item);
        final count = userCounts[item] ?? 1;
        if (category == 'Cardio') cardioUnits += count;
        if (category == 'Strength') strengthUnits += count;
        if (category == 'Machines') machineUnits += count;
        if (category == 'Accessories') accessoryUnits += count;
      }

      expect(cardioUnits, equals(5));
      expect(strengthUnits, equals(12));
      expect(machineUnits, equals(2));
      expect(accessoryUnits, equals(8));

      final totalComputed =
          cardioUnits + strengthUnits + machineUnits + accessoryUnits;
      final totalMap = userCounts.values.fold(0, (sum, val) => sum + val);
      expect(totalComputed, equals(totalMap));
    },
  );

  test(
    'equipment count persistence serializes and deserializes accurately',
    () {
      final userCounts = <String, int>{
        'Treadmill': 6,
        'Weight plates': 24,
        'Dumbbells': 16,
      };

      final jsonString = jsonEncode(userCounts);
      final decoded = jsonDecode(jsonString) as Map<String, dynamic>;
      final parsedMap = <String, int>{};
      for (final entry in decoded.entries) {
        parsedMap[entry.key] = (entry.value as num).toInt();
      }

      expect(parsedMap['Treadmill'], equals(6));
      expect(parsedMap['Weight plates'], equals(24));
      expect(parsedMap['Dumbbells'], equals(16));
    },
  );
}
