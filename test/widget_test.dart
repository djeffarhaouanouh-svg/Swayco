import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:livekit_translate/main.dart';
import 'package:livekit_translate/screens/login_screen.dart';
import 'package:livekit_translate/screens/root_shell.dart';
import 'package:livekit_translate/services/user_prefs.dart';

/// Le démarrage de l'application.
///
/// Ce fichier affirmait `find.text('Calls')` et `find.text('Join a room')`,
/// deux écrans de l'époque où le projet était une démo LiveKit. Ils ont
/// disparu depuis longtemps, donc le test échouait en permanence — et un
/// `flutter test` toujours rouge ne distingue plus une vraie régression de
/// l'échec habituel. Il est réécrit ici sur le démarrage réel.
///
/// Ce qu'il garde (`lib/main.dart:951`) : sans session Supabase, l'application
/// s'arrête sur `LoginScreen`. Un bug qui laisserait passer un visiteur non
/// authentifié jusqu'à `RootShell` exposerait Discover et les messages, donc
/// c'est la porte qu'il faut surveiller.

/// Fait démarrer l'app et attend la fin du splash.
///
/// `main.dart:326` impose un splash minimal de 3 s via un `Future.delayed`.
/// `pumpAndSettle()` seul ne l'épuise pas : le minuteur reste armé, et le
/// framework de test échoue alors en fin de test sur « A Timer is still
/// pending ». On avance donc le temps au-delà du splash avant de conclure.
Future<void> _bootApp(WidgetTester tester) async {
  await tester.pumpWidget(const LiveKitTranslateApp());
  await tester.pump(const Duration(seconds: 4));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('sans session, le démarrage s\'arrête sur la connexion', (tester) async {
    // Onboarding marqué comme fait : on vérifie bien la porte
    // d'authentification, pas l'écran d'accueil des nouveaux comptes.
    SharedPreferences.setMockInitialValues({
      UserPrefs.keyOnboardingDone: true,
      UserPrefs.keyFirstName: 'Alex',
      UserPrefs.keySourceLang: 'en',
      UserPrefs.keyTargetLang: 'fr',
    });

    await _bootApp(tester);

    expect(
      find.byType(LoginScreen),
      findsOneWidget,
      reason: 'un visiteur sans session doit voir la connexion',
    );
    // Le point qui compte vraiment : la coquille authentifiée ne doit jamais
    // être montée sans session.
    expect(
      find.byType(RootShell),
      findsNothing,
      reason: 'RootShell ne doit pas être atteint sans session',
    );
  });

  testWidgets('un démarrage sans aucune préférence ne jette pas', (tester) async {
    // Première installation : rien en cache. Le bootstrap doit aboutir, pas
    // rester bloqué sur le splash ni lever une exception.
    SharedPreferences.setMockInitialValues({});

    await _bootApp(tester);

    expect(tester.takeException(), isNull);
  });
}
