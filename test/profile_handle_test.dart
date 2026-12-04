import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/profile_api.dart';

void main() {
  const id = 'e06d3629-79d6-489a-968e-ed3833e8c635';

  test('plain ASCII name keeps its letters', () {
    expect(ProfileApi.deriveHandle('JUNIOR', id), 'junior-e06d36');
  });

  test('names with accents, spaces, hyphens or other scripts never throw', () {
    expect(ProfileApi.deriveHandle('Zoé', id), 'zo-e06d36');
    expect(ProfileApi.deriveHandle('Jean-Marc', id), 'jeanmarc-e06d36');
    expect(ProfileApi.deriveHandle('Mary Ann', id), 'maryann-e06d36');
    expect(ProfileApi.deriveHandle('さくら', id), 'user-e06d36');
    expect(ProfileApi.deriveHandle('Мария', id), 'user-e06d36');
    expect(ProfileApi.deriveHandle('🌸', id), 'user-e06d36');
  });

  test('long names are cut at 24 characters', () {
    final h = ProfileApi.deriveHandle('a' * 40, id);
    expect(h, '${'a' * 24}-e06d36');
  });
}
