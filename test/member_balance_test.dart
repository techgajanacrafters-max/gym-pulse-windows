import 'package:flutter_test/flutter_test.dart';
import 'package:gympulse/data/gym_store.dart';

void main() {
  String isoDate(DateTime d) => d.toIso8601String().substring(0, 10);

  test('returns 0 when paid_through matches a future due_date', () {
    final future = isoDate(DateTime.now().add(const Duration(days: 30)));
    expect(
      memberPendingBalance({
        'price_minor': 150000,
        'admission_minor': 0,
        'discount_percent': 0,
        'due_date': future,
        'paid_through': future,
        'paid_in_period': 0,
      }),
      equals(0),
    );
  });

  test(
    'returns pending plan fee when due_date is today even if paid_through matches',
    () {
      final today = isoDate(DateTime.now());
      expect(
        memberPendingBalance({
          'price_minor': 150000,
          'admission_minor': 0,
          'discount_percent': 0,
          'due_date': today,
          'paid_through': today,
          'paid_in_period': 0,
        }),
        equals(150000),
      );
    },
  );

  test('deducts partial payments and applies discount', () {
    final future = isoDate(DateTime.now().add(const Duration(days: 15)));
    expect(
      memberPendingBalance({
        'price_minor': 200000,
        'admission_minor': 50000,
        'discount_percent': 20,
        'due_date': future,
        'paid_through': '',
        'paid_in_period': 50000,
      }),
      equals(150000),
    );
  });
}
