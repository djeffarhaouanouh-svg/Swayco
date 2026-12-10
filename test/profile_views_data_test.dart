import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_translate/services/profile_views_api.dart';

void main() {
  final now = DateTime(2026, 11, 28, 15);
  ProfileVisit visit(String id, int daysAgo, [int hour = 10]) => (
        viewerId: id,
        at: DateTime(2026, 11, 28 - daysAgo, hour),
      );

  final data = ProfileViewsData(
    visits: [
      visit('a', 0),
      visit('b', 0, 1),
      visit('a', 1),
      visit('c', 6, 0),
      visit('d', 7, 23),
      visit('e', 10),
      visit('f', 40),
    ],
  );

  test('visiteurs uniques, en jours calendaires', () {
    // a revient deux jours : compté une seule fois.
    expect(data.count(7, now), 3);
    expect(data.count(30, now), 5);
  });

  test('évolution comparée à la période précédente', () {
    // 3 visiteurs sur 7 jours contre 2 (d, e) les 7 jours d'avant.
    expect(data.deltaPercent(7, now), 50);
    // 5 contre 1 (f).
    expect(data.deltaPercent(30, now), 400);
  });

  test('pas de pourcentage sans période précédente', () {
    expect(ProfileViewsData(visits: [visit('a', 0)]).deltaPercent(7, now),
        isNull);
  });

  test('les barres : un jour chacune, aujourd’hui en dernier', () {
    // a, venu hier et aujourd'hui, ne compte qu'aujourd'hui.
    expect(data.lastWeek(now), [1, 0, 0, 0, 0, 0, 2]);
    expect(data.lastWeek(now).reduce((x, y) => x + y), data.count(7, now));
  });
}
