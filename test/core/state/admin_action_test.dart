import 'package:flutter_test/flutter_test.dart';
import 'package:hostel_admin/core/state/admin_actions_bus.dart';

void main() {
  test('broadcasts normalize nested payloads and preserve direct fields', () {
    final direct = parseAdminAction({
      'event': 'rent_updated',
      'user_id': 'fixture',
    });
    final nested = parseAdminAction({
      'event': 'rent_updated',
      'payload': {'user_id': 'fixture'},
    });
    expect(direct?.targets('fixture'), isTrue);
    expect(nested?.targets('fixture'), isTrue);
    expect(nested?.targets('other'), isFalse);
    expect(
      parseAdminAction({'event': 'refresh', 'user_id': '*'})?.targets('any'),
      isTrue,
    );
  });

  test('invalid events and payload types cannot crash realtime listeners', () {
    expect(parseAdminAction({'event': 42}), isNull);
    expect(parseAdminAction({'event': ''}), isNull);
    final action = parseAdminAction({
      'event': 'refresh',
      'payload': {42: 'invalid', 'user_id': 'fixture'},
    });
    expect(action?.targets('fixture'), isTrue);
    expect(() => action!.data['user_id'] = 'other', throwsUnsupportedError);
  });
}
