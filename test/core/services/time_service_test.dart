import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/services/time_service.dart';

void main() {
  group('IST dates and instants', () {
    test(
      'selected evening converts to actual UTC rather than UTC wall time',
      () {
        final departure = TimeService.utcFromIst(2026, 10, 7, 18, 30);
        expect(departure.toIso8601String(), '2026-10-07T13:00:00.000Z');
        expect(
          TimeService.toIstWallClock(departure),
          DateTime.utc(2026, 10, 7, 18, 30),
        );
      },
    );
    test('IST midnight rolls over the UTC date', () {
      expect(
        TimeService.utcFromIst(2026, 10, 8, 0, 15),
        DateTime.utc(2026, 10, 7, 18, 45),
      );
      expect(
        TimeService.parseIst('2026-10-07T23:30:00Z'),
        DateTime.utc(2026, 10, 8, 5),
      );
    });
    test('offset timestamps identify the same instant', () {
      expect(
        TimeService.parseIst('2026-10-07T18:30:00+05:30'),
        TimeService.parseIst('2026-10-07T13:00:00Z'),
      );
      expect(TimeService.parseIst('bad date'), isNull);
    });
  });
}
