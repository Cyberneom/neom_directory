import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:neom_core/app_config.dart';
import 'package:neom_core/data/firestore/profile_firestore.dart';
import 'package:neom_core/data/implementations/user_controller.dart';
import 'package:neom_core/domain/model/app_profile.dart';
import 'package:neom_core/domain/repository/account_repository.dart';
import 'package:neom_core/utils/constants/app_route_constants.dart';
import 'package:neom_core/utils/enums/app_hive_box.dart';
import 'package:neom_core/utils/enums/app_in_use.dart';
import 'package:neom_core/utils/enums/profile_type.dart';
import 'package:neom_core/utils/enums/usage_reason.dart';
import 'package:neom_core/utils/enums/verification_level.dart';
import 'package:neom_directory/ui/directory_controller.dart';
import 'package:neom_directory/ui/widgets/directory_profile_card.dart';
import 'package:neom_directory/utils/constants/directory_translation_constants.dart';
import 'package:sint/sint.dart';

class _NoFirestore extends Fake implements FirebaseFirestore {}

class _NoAccounts extends Fake implements AccountRepository {}

class _FakeProfileFirestore extends ProfileFirestore {
  _FakeProfileFirestore(this.batch) : super(firestore: _NoFirestore());

  final List<AppProfile> batch;

  @override
  Future<List<AppProfile>> getWithParameters({
    bool needsPhone = false,
    bool needsPosts = false,
    List<ProfileType>? profileTypes,
    facilityType,
    placeType,
    List<UsageReason>? usageReasons,
    Position? currentPosition,
    int maxDistance = 150,
    int? limit,
    bool isFirstCall = true,
  }) async {
    return batch;
  }
}

class _TestDirectoryController extends DirectoryController {
  _TestDirectoryController(ProfileFirestore firestore)
      : super(profileFirestore: firestore);

  @override
  void onReady() {}
}

Position _pos(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime(2026),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppInUse previousApp;
  _TestDirectoryController? controller;

  setUp(() async {
    previousApp = AppConfig.instance.appInUse;
    AppConfig.instance.appInUse = AppInUse.g;
    Sint.reset();
    Sint.put<UserController>(UserController(userFirestore: _NoAccounts()));
    tempDir = await Directory.systemTemp.createTemp('neom-directory-sort-');
    Hive.init(tempDir.path);
    await Hive.openBox(AppHiveBox.directory.name);
  });

  tearDown(() async {
    if (controller != null && !controller!.isClosed) {
      controller!.onClose();
    }
    controller = null;
    Sint.reset();
    await Hive.close();
    await tempDir.delete(recursive: true);
    AppConfig.instance.appInUse = previousApp;
  });

  test(
    'filters out corrupt names like "...." while preserving valid alphanumeric and accented names',
    () async {
      final firestore = _FakeProfileFirestore([
        AppProfile(id: 'corrupt-dots', name: '....', type: ProfileType.host),
        AppProfile(id: 'corrupt-empty', name: '   ', type: ProfileType.host),
        AppProfile(id: 'corrupt-symbols', name: '---!@#', type: ProfileType.host),
        AppProfile(id: 'valid-accent', name: 'Álvaro Sound', type: ProfileType.host),
        AppProfile(id: 'valid-num', name: '404 Studio', type: ProfileType.host),
        AppProfile(id: 'valid-name', name: 'Estudio Norte', type: ProfileType.host),
      ]);

      final directory = controller = _TestDirectoryController(firestore);
      await directory.getDirectoryProfiles();

      final ids = directory.directoryProfiles.values.map((p) => p.id).toList();
      expect(ids, isNot(contains('corrupt-dots')));
      expect(ids, isNot(contains('corrupt-empty')));
      expect(ids, isNot(contains('corrupt-symbols')));
      expect(ids, containsAll(['valid-accent', 'valid-num', 'valid-name']));
      expect(ids, hasLength(3));
    },
  );

  test(
    'preserves verification-tier priority first and sorts by distance then case-insensitive name within each tier even when some profiles lack position',
    () async {
      final visitorPos = _pos(20.6597, -103.3496);

      final firestore = _FakeProfileFirestore([
        // Free tier (none): very close, far, zero-position, and null-position
        AppProfile(
          id: 'free-very-near',
          name: 'Zeta Free',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.none,
          position: _pos(20.6600, -103.3496),
        ),
        AppProfile(
          id: 'free-no-pos-b',
          name: 'bravo free',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.none,
          position: null,
        ),
        AppProfile(
          id: 'free-zero-pos-a',
          name: 'Alpha Free',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.none,
          position: _pos(0.0, 0.0),
        ),
        // Platinum tier (8): far away and one without position
        AppProfile(
          id: 'platinum-no-pos',
          name: 'Omega Platinum',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.platinum,
          position: null,
        ),
        AppProfile(
          id: 'platinum-far',
          name: 'Zeta Platinum',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.platinum,
          position: _pos(22.0, -103.3496),
        ),
        AppProfile(
          id: 'platinum-near',
          name: 'Beta Platinum',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.platinum,
          position: _pos(20.7, -103.3496),
        ),
        // Premium tier (7): no position at all
        AppProfile(
          id: 'premium-no-pos-2',
          name: 'delta Premium',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.premium,
          position: null,
        ),
        AppProfile(
          id: 'premium-no-pos-1',
          name: 'Charlie Premium',
          type: ProfileType.host,
          verificationLevel: VerificationLevel.premium,
          position: null,
        ),
      ]);

      final directory = controller = _TestDirectoryController(firestore);
      directory.position = visitorPos;
      await directory.getDirectoryProfiles();

      expect(
        directory.directoryProfiles.values.map((p) => p.id).toList(),
        [
          // Platinum tier first: positioned by distance asc, then missing position
          'platinum-near',
          'platinum-far',
          'platinum-no-pos',
          // Premium tier next: missing positions sorted case-insensitively
          'premium-no-pos-1',
          'premium-no-pos-2',
          // Free tier last: positioned first, then missing/zero-position by name case-insensitively
          'free-very-near',
          'free-zero-pos-a',
          'free-no-pos-b',
        ],
      );
    },
  );

  testWidgets(
    'DirectoryProfileCard always shows fallback avatar, passes AppProfile on card tap, and Contactar pill consumes edge taps without navigating',
    (tester) async {
      final firestore = _FakeProfileFirestore([]);
      final directory = controller = _TestDirectoryController(firestore);
      final target = AppProfile(
        id: 'studio-42',
        name: 'Estudio 42',
        photoUrl: '',
        phoneNumber: '+523312345678',
        showPhone: true,
        type: ProfileType.host,
      );

      Object? receivedArguments;
      var mateNavigations = 0;

      await tester.pumpWidget(
        SintMaterialApp(
          initialRoute: '/card-host',
          sintPages: [
            SintPage(
              name: '/card-host',
              page: () {
                if (!Sint.isRegistered<DirectoryController>()) {
                  Sint.put<DirectoryController>(directory);
                }
                return Scaffold(body: DirectoryProfileCard(target));
              },
            ),
            SintPage(
              name: AppRouteConstants.mateDetails,
              page: () {
                mateNavigations++;
                receivedArguments = Sint.arguments;
                return const Scaffold(body: Text('Mate Details Destination'));
              },
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Fallback avatar icon renders even when photoUrl is empty.
      expect(find.byType(CircleAvatar), findsOneWidget);
      expect(find.byIcon(Icons.person), findsOneWidget);

      // Contactar pill is wrapped in Material + InkWell containing the Padding.
      final contactTextFinder = find.text(DirectoryTranslationConstants.toContact.tr);
      expect(contactTextFinder, findsOneWidget);
      final inkWellFinder = find.ancestor(
        of: contactTextFinder,
        matching: find.byType(InkWell),
      );
      expect(inkWellFinder, findsOneWidget);

      // Tap inside the 10px horizontal and vertical padding of the Contactar pill
      // (outside the inner Text bounds): both taps must be consumed by the pill's
      // InkWell and NEVER leak into the outer card's GestureDetector.
      final pillRect = tester.getRect(inkWellFinder);
      final textRect = tester.getRect(contactTextFinder);
      expect(pillRect.left, lessThan(textRect.left));
      expect(pillRect.top, lessThan(textRect.top));

      await tester.tapAt(Offset(pillRect.left + 3, pillRect.center.dy));
      await tester.pump();
      expect(
        mateNavigations,
        0,
        reason: 'Left padding of Contactar pill (pill=$pillRect, text=$textRect) leaked tap to card',
      );

      if (Sint.isDialogOpen == true || Sint.isBottomSheetOpen == true) {
        Sint.back();
        await tester.pumpAndSettle();
      }

      await tester.tapAt(Offset(pillRect.center.dx, pillRect.top + 3));
      await tester.pump();
      expect(
        mateNavigations,
        0,
        reason: 'Top padding of Contactar pill (pill=$pillRect, text=$textRect) leaked tap to card',
      );

      // Dismiss any guest auth-guard sheet/dialog if shown, then tap the profile name.
      if (Sint.isDialogOpen == true || Sint.isBottomSheetOpen == true) {
        Sint.back();
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('Estudio 42'));
      await tester.pumpAndSettle();

      expect(mateNavigations, 1);
      expect(receivedArguments, same(target));
      expect(find.text('Mate Details Destination'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
