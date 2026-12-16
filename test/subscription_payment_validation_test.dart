import 'package:flutter_test/flutter_test.dart';
import 'package:gympulse/services/subscription_payment_service.dart';

void main() {
  group('subscription transaction ID validation', () {
    test('accepts valid UPI references and trims surrounding spaces', () {
      expect(
        SubscriptionPaymentService.transactionIdError('  425612345678  '),
        isNull,
      );
      expect(
        SubscriptionPaymentService.transactionIdError('UPI/Ref-2026_11'),
        isNull,
      );
    });

    test('rejects references that are too short or too long', () {
      expect(SubscriptionPaymentService.transactionIdError('12345'), isNotNull);
      expect(
        SubscriptionPaymentService.transactionIdError(
          List.filled(129, 'A').join(),
        ),
        isNotNull,
      );
    });

    test('rejects spaces and unsupported punctuation in the reference', () {
      expect(
        SubscriptionPaymentService.transactionIdError('UPI REF 1234'),
        isNotNull,
      );
      expect(
        SubscriptionPaymentService.transactionIdError('UPI#REF123'),
        isNotNull,
      );
    });
  });
}
