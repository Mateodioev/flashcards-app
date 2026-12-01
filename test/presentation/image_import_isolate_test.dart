import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flashcards2/data/ai/openai_compatible_client.dart';
import 'package:flashcards2/data/database.dart';
import 'package:flashcards2/data/repositories/drift_settings_repository.dart';
import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/ai_settings_service.dart';
import 'package:flashcards2/domain/ai/isolate_runner.dart';
import 'package:flashcards2/domain/enums.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:flashcards2/presentation/screens/image_import_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

Future<T> _runInline<T>(FutureOr<T> Function() computation) =>
    Future<T>.sync(computation);

class _FakeImagePicker extends ImagePicker {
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

  Widget app({IsolateRunner? isolateRunner, AiSettingsService? settings}) {
    return ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        if (settings != null)
          aiSettingsServiceProvider.overrideWithValue(settings),
      ],
      child: MaterialApp(
        home: ImageImportScreen(
          picker: _FakeImagePicker(),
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
    await tester.pumpWidget(app(isolateRunner: runner.call));

    await chooseTheme(tester);
    await tester.pumpAndSettle();

    expect(
      find.text('Could not read the selected image. Try another image.'),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Cells'), findsOneWidget);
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
    expect(find.text('Cells'), findsOneWidget);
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
      while (find.text('Save 1').evaluate().isEmpty) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('Real isolates did not finish');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    await tester.pump();

    expect(
      find.text('1 cards proposed. Review and edit before saving.'),
      findsOneWidget,
    );
    expect(find.text('Save 1'), findsOneWidget);
  });

  testWidgets('pending image encoding cannot update a disposed screen', (
    tester,
  ) async {
    final runner = _PendingIsolateRunner();
    await tester.pumpWidget(app(isolateRunner: runner.call));

    await chooseTheme(tester);
    await tester.pump();
    expect(runner.calls, 1);

    await tester.pumpWidget(const SizedBox());
    runner.release.complete();
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
