import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flashcards2/data/ai/openai_compatible_client.dart';
import 'package:flashcards2/data/database.dart';
import 'package:flashcards2/data/repositories/drift_card_repository.dart';
import 'package:flashcards2/data/repositories/drift_settings_repository.dart';
import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/ai_settings_service.dart';
import 'package:flashcards2/domain/ai/isolate_runner.dart';
import 'package:flashcards2/domain/entities/card.dart' as domain;
import 'package:flashcards2/domain/enums.dart';
import 'package:flashcards2/domain/repositories/card_repository.dart';
import 'package:flashcards2/presentation/import/image_import_controller.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:flashcards2/presentation/screens/image_import_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

Future<T> _runInline<T>(FutureOr<T> Function() computation) =>
    Future<T>.sync(computation);

class _FakeImagePicker extends ImagePicker {
  new([this.imageCount = 1, this.error]);

  final int imageCount;
  final Object? error;

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    final error = this.error;
    if (error != null) await Future<void>.error(error);
    return <XFile>[
      for (var id = 1; id <= imageCount; id++)
        XFile.fromData(
          Uint8List.fromList(<int>[id]),
          mimeType: 'image/png',
          path: '/synthetic/image$id.png',
        ),
    ];
  }

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) {
    return Future<XFile>.value(
      XFile.fromData(Uint8List.fromList(<int>[1, 2, 3]), mimeType: 'image/png'),
    );
  }
}

class _FailOnCallIsolateRunner {
  new(this.failureCall);

  final int failureCall;
  int calls = 0;

  Future<T> call<T>(FutureOr<T> Function() computation) {
    calls++;
    if (calls == failureCall) {
      return Future<T>.error(Exception('isolate failed'));
    }
    return Future<T>.sync(computation);
  }
}

class _PendingIsolateRunner {
  final release = Completer<void>();
  int calls = 0;

  Future<T> call<T>(FutureOr<T> Function() computation) async {
    calls++;
    await release.future;
    return await computation();
  }
}

class _FakeAiClient implements AiClient {
  const new(this.response);

  final String response;

  @override
  Future<String> generateCardsFromImage({
    required String modelId,
    required String imageBase64,
    required String mimeType,
    required String systemPrompt,
    required String instruction,
  }) => Future<String>.value(response);

  @override
  Future<List<AiModel>> listModels() => throw UnimplementedError();

  @override
  Future<CredentialCheck> verify() => throw UnimplementedError();
}

class _FakeAiSettingsService extends AiSettingsService {
  const new(super._settings, super._keys, this._client);

  final AiClient _client;

  @override
  Future<AiClient> client() => Future<AiClient>.value(_client);
}

class _DelayedSaveRepository extends DriftCardRepository {
  new(super.db);

  final gate = Completer<void>();
  Object? failure;
  bool wait = false;

  @override
  Future<domain.Card> createCard(domain.Card card) async {
    if (wait) await gate.future;
    final failure = this.failure;
    if (failure != null) await Future<void>.error(failure);
    return await super.createCard(card);
  }
}

class _ImportHost extends StatelessWidget {
  const new({required this.picker, required this.isolateRunner});

  final ImagePicker picker;
  final IsolateRunner isolateRunner;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () async {
              final result = await Navigator.of(context).push<Object?>(
                MaterialPageRoute<Object?>(
                  builder: (_) => ImageImportScreen(
                    picker: picker,
                    isolateRunner: isolateRunner,
                  ),
                ),
              );
              if (!context.mounted) return;
              if (result is ({int count, String theme})) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      '${result.count} cards added to "${result.theme}".',
                    ),
                  ),
                );
              }
            },
            child: const Text('Open import'),
          ),
        ),
      ),
    );
  }
}

void main() {
  late AppDatabase db;
  late InMemoryApiKeyStore keys;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    keys = InMemoryApiKeyStore();
    final courseId = await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            name: 'Biology',
            newCardsPerDay: const Value(10),
            interleaveMode: const Value(InterleaveMode.blocked),
          ),
        );
    await db
        .into(db.themes)
        .insert(ThemesCompanion.insert(courseId: courseId, name: 'Cells'));
  });

  tearDown(() => db.close());

  Widget app({
    IsolateRunner? isolateRunner,
    AiSettingsService? settings,
    int imageCount = 1,
    bool hosted = false,
    Object? pickerError,
    CardRepository? cardRepository,
  }) {
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        if (cardRepository != null)
          cardRepositoryProvider.overrideWithValue(cardRepository),
        if (settings != null)
          aiSettingsServiceProvider.overrideWithValue(settings),
      ],
      child: MaterialApp(
        home: hosted
            ? _ImportHost(
                picker: _FakeImagePicker(imageCount, pickerError),
                isolateRunner: isolateRunner ?? _runInline,
              )
            : ImageImportScreen(
                picker: _FakeImagePicker(imageCount, pickerError),
                isolateRunner: isolateRunner ?? _runInline,
              ),
      ),
    );
  }

  Future<void> chooseTheme(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text('Biology'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cells'));
    await tester.pump();
  }

  Future<AiSettingsService> configuredService(AiClient client) async {
    final service = _FakeAiSettingsService(
      DriftSettingsRepository(db),
      keys,
      client,
    );
    await service.save(
      baseUrl: 'https://example.test/v1',
      apiKey: 'test-key',
      modelId: 'vision-model',
      verifiedAt: DateTime(2026),
    );
    return service;
  }

  testWidgets('base64 isolate failure restores image selection', (
    tester,
  ) async {
    final runner = _FailOnCallIsolateRunner(1);
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(isolateRunner: runner.call, settings: settings),
    );

    await chooseTheme(tester);
    await tester.pumpAndSettle();

    expect(
      find.text('Could not read the selected image. Try another image.'),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('Cells'), findsOneWidget);
  });

  testWidgets('parser isolate failure restores image selection', (
    tester,
  ) async {
    final runner = _FailOnCallIsolateRunner(2);
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(isolateRunner: runner.call, settings: settings),
    );

    await chooseTheme(tester);
    await tester.pumpAndSettle();

    expect(
      find.text('Could not process the generated cards. Try again.'),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('Cells'), findsOneWidget);
  });

  testWidgets('real isolates complete image encoding and response parsing', (
    tester,
  ) async {
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(isolateRunner: runInIsolate, settings: settings),
    );

    await tester.runAsync(() async {
      await chooseTheme(tester);
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (find.text('Review').evaluate().isEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('Real isolates did not finish');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    await tester.pump();
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();

    expect(
      find.text('1 cards proposed. Review and edit before saving.'),
      findsOneWidget,
    );
    expect(find.text('Save 1'), findsOneWidget);
  });

  testWidgets('multiple real-isolate jobs review and save independently', (
    tester,
  ) async {
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(
        isolateRunner: runInIsolate,
        settings: settings,
        imageCount: 2,
        hosted: true,
      ),
    );

    await tester.tap(find.text('Open import'));
    await tester.runAsync(() async {
      Future<void> waitFor(bool Function() ready) async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!ready()) {
          if (DateTime.now().isAfter(deadline)) {
            throw TimeoutException('Concurrent import timed out');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      }

      await chooseTheme(tester);
      await waitFor(() => find.text('Review').evaluate().length == 2);
      expect(find.text('image1.png'), findsOneWidget);
      expect(find.text('image2.png'), findsOneWidget);

      await tester.tap(find.text('Review').first);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Front'),
        'Edited by learner',
      );
      await tester.tap(find.text('Save 1'));
      await tester.pumpAndSettle();
      await waitFor(() => find.text('1 card saved').evaluate().isNotEmpty);

      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save 1'));
      await tester.pumpAndSettle();
      await waitFor(() => find.text('1 card saved').evaluate().length == 2);
    });
    await tester.pumpAndSettle();

    final cards = await db.select(db.cards).get();
    expect(cards, hasLength(2));
    expect(
      cards.map((card) => card.front),
      containsAll(<String>['Edited by learner', 'Q']),
    );

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('2 cards added to "Cells".'), findsOneWidget);
  });

  testWidgets('picker failures restore the error and enable Add images', (
    tester,
  ) async {
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(settings: settings, pickerError: Exception('picker failed')),
    );

    await chooseTheme(tester);
    await tester.pumpAndSettle();

    expect(find.text('Could not select images. Try again.'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add images'),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('selection stops before reading too many pending images', (
    tester,
  ) async {
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(
        settings: settings,
        imageCount: ImageImportController.maxPendingImages + 1,
      ),
    );

    await chooseTheme(tester);
    await tester.pumpAndSettle();

    expect(
      find.text(
        'You can add up to ${ImageImportController.maxPendingImages} more '
        'images at a time.',
      ),
      findsOneWidget,
    );
    expect(find.text('image1.png'), findsNothing);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Add images'),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('Back waits for an active save before returning a result', (
    tester,
  ) async {
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    final repository = _DelayedSaveRepository(db)..wait = true;
    await tester.pumpWidget(
      app(settings: settings, hosted: true, cardRepository: repository),
    );

    await tester.tap(find.text('Open import'));
    await chooseTheme(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save 1'));
    await tester.pump();
    expect(find.text('Saving...'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    final backButton = find.byKey(const ValueKey('image-import-back'));

    await tester.tap(backButton);
    await tester.pump();
    expect(find.text('Wait for the current saves to finish.'), findsWidgets);
    expect(find.text('Import from image'), findsOneWidget);
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .clearSnackBars();
    await tester.pump(const Duration(milliseconds: 300));

    repository.gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 card saved'), findsOneWidget);
    await tester.tap(backButton);
    await tester.pumpAndSettle();
    expect(find.text('Open import'), findsOneWidget);
    expect(find.text('1 cards added to "Cells".'), findsOneWidget);
  });

  testWidgets('a failed save does not trap closing', (tester) async {
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    final repository = _DelayedSaveRepository(db)
      ..failure = StateError('database unavailable');
    await tester.pumpWidget(
      app(settings: settings, hosted: true, cardRepository: repository),
    );

    await tester.tap(find.text('Open import'));
    await chooseTheme(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save 1'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save these cards. Try saving again.'),
      findsOneWidget,
    );

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Open import'), findsOneWidget);
  });

  testWidgets('pending image encoding cannot update a disposed screen', (
    tester,
  ) async {
    final runner = _PendingIsolateRunner();
    final settings = await configuredService(
      const _FakeAiClient('{"cards":[{"front":"Q","back":"A"}]}'),
    );
    await tester.pumpWidget(
      app(isolateRunner: runner.call, settings: settings),
    );

    await chooseTheme(tester);
    await tester.pump();
    expect(runner.calls, 1);

    await tester.pumpWidget(const SizedBox());
    runner.release.complete();
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
