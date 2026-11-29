import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/locations.dart';
import 'package:livekit_translate/services/peer_local_time.dart';

void main() {
  test('chaque pays proposé a une heure, même sans ville', () {
    final missing = [
      for (final c in kCountries)
        if (resolvePeerLocalTime(city: '', country: c.name) == null) c.name,
    ];
    expect(missing, isEmpty);
  });
}
