import 'dart:async';

import 'package:drift/native.dart';
import 'package:flashcards2/data/ai/openai_compatible_client.dart';
import 'package:flashcards2/data/database.dart';
import 'package:flashcards2/data/repositories/drift_settings_repository.dart';
import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/ai_settings_service.dart';
import 'package:flashcards2/domain/entities/theme.dart';
import 'package:flashcards2/presentation/import/image_import_controller.dart';
import 'package:flashcards2/presentation/import/image_import_job.dart';
import 'package:flashcards2/presentation/import/image_import_runner.dart';
import 'package:flashcards2/presentation/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<T> _inline<T>(FutureOr<T> Function() computation) =>
    Future<T>.sync(computation);

String _body(String front) =>
    '{"cards":[{"front":"$front","back":"answer-$front"}]}';

final _theme = Theme(
  id: 42,
  courseId: 7,
  name: 'Biology',
  createdAt: DateTime.utc(2026),
);

class _PendingRequest {
  final response = Completer<String>();
}

class _ControlledClient implements AiClient {
  final requests = <_PendingRequest>[];

  @override
  Future<String> generateCardsFromImage({
    required String modelId,
    required String imageBase64,
    required String mimeType,
    required String systemPrompt,
    required String instruction,
  }) {
    final request = _PendingRequest();
    requests.add(request);
    return request.response.future;
  }

  @override
  Future<List<AiModel>> listModels() => throw UnimplementedError();

  @override
  Future<CredentialCheck> verify() => throw UnimplementedError();
}

class _FakeSettingsService extends AiSettingsService {
  new(super._settings, super._keys, this.clientImpl);

  final AiClient clientImpl;
  bool returnNullClient = false;

  @override
  Future<AiClient?> client() async => returnNullClient ? null : clientImpl;
}

void main() {
  late AppDatabase db;
  late InMemoryApiKeyStore keys;
  late _ControlledClient client;
  late _FakeSettingsService settings;
  late ProviderContainer container;
  late ProviderSubscription<ImageImportQueueState> keepAlive;

  Future<void> flush([int turns = 5]) async {
    for (var i = 0; i < turns; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  ImageImportController controller() =>
      container.read(imageImportControllerProvider.notifier);

  List<ImageImportJob> jobs() =>
      container.read(imageImportControllerProvider).jobs;

  void enqueue(int count) {
    controller().enqueue(
      theme: _theme,
      sources: <ImageImportSource>[
        for (var id = 1; id <= count; id++)
          ImageImportSource(
            bytes: <int>[id],
            mimeType: 'image/png',
            fileName: 'image$id.png',
          ),
      ],
      isolateRunner: _inline,
    );
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    keys = InMemoryApiKeyStore();
    client = _ControlledClient();
    settings = _FakeSettingsService(DriftSettingsRepository(db), keys, client);
    await settings.save(
      baseUrl: 'https://example.test/v1',
      apiKey: 'test-key',
      modelId: 'vision-model',
      verifiedAt: DateTime(2026),
    );
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        aiSettingsServiceProvider.overrideWithValue(settings),
      ],
    );
    keepAlive = container.listen(
      imageImportControllerProvider,
      (_, _) {},
      fireImmediately: true,
    );
  });

  tearDown(() async {
    keepAlive.close();
    container.dispose();
    await db.close();
  });

  test(
    'two jobs run, FIFO waits, and out-of-order results stay independent',
    () async {
      enqueue(3);
      await flush();

      expect(client.requests, hasLength(2));
      expect(jobs()[0].status, ImageImportJobStatus.processing);
      expect(jobs()[1].status, ImageImportJobStatus.processing);
      expect(jobs()[2].status, ImageImportJobStatus.queued);

      client.requests[1].response.complete(_body('second'));
      await flush();

      expect(jobs()[0].status, ImageImportJobStatus.processing);
      expect(jobs()[1].status, ImageImportJobStatus.review);
      expect(jobs()[1].drafts.single.front, 'second');
      expect(jobs()[2].status, ImageImportJobStatus.processing);
      expect(client.requests, hasLength(3));

      client.requests[2].response.complete(_body('third'));
      await flush();
      client.requests[0].response.complete(_body('first'));
      await flush();

      expect(jobs()[0].drafts.single.front, 'first');
      expect(jobs()[1].drafts.single.front, 'second');
      expect(jobs()[2].drafts.single.front, 'third');
      expect(
        jobs().every((job) => job.status == ImageImportJobStatus.review),
        isTrue,
      );
    },
  );

  test('one failure and retry does not disturb a successful job', () async {
    enqueue(2);
    await flush();

    client.requests[0].response.completeError(
      const AiException('first failed'),
    );
    client.requests[1].response.complete(_body('second'));
    await flush();

    expect(jobs()[0].status, ImageImportJobStatus.failed);
    expect(jobs()[0].error, 'first failed');
    expect(jobs()[1].status, ImageImportJobStatus.review);
    expect(jobs()[1].drafts.single.front, 'second');

    controller().retryProcessing(1);
    await flush();
    expect(client.requests, hasLength(3));
    client.requests[2].response.complete(_body('retried'));
    await flush();

    expect(jobs()[0].status, ImageImportJobStatus.review);
    expect(jobs()[0].error, isNull);
    expect(jobs()[0].drafts.single.front, 'retried');
    expect(jobs()[1].drafts.single.front, 'second');
  });

  test(
    'an empty result fails only its own job with the parser message',
    () async {
      enqueue(1);
      await flush();
      client.requests.single.response.complete('{"cards":[]}');
      await flush();

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(
        jobs().single.error,
        'The model returned no cards. The material may have had nothing worth '
        'memorising.',
      );
    },
  );

  test(
    'missing AI configuration produces the existing configuration error',
    () async {
      await keys.clear();
      enqueue(1);
      await flush();

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(
        jobs().single.error,
        'Configure an API and choose a model in Settings first.',
      );
      expect(client.requests, isEmpty);
    },
  );

  test(
    'a disappearing client fails and can be retried after reconfiguration',
    () async {
      settings.returnNullClient = true;
      enqueue(1);
      await flush();

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(
        jobs().single.error,
        'Configure an API and choose a model in Settings first.',
      );
      expect(client.requests, isEmpty);

      settings.returnNullClient = false;
      controller().retryProcessing(1);
      await flush();
      expect(client.requests, hasLength(1));

      client.requests.single.response.complete(_body('recovered'));
      await flush();
      expect(jobs().single.status, ImageImportJobStatus.review);
      expect(jobs().single.drafts.single.front, 'recovered');
    },
  );

  test('completions after provider disposal emit no updates', () async {
    final statuses = <ImageImportJobStatus>[];
    keepAlive.close();
    final subscription = container.listen(imageImportControllerProvider, (
      _,
      next,
    ) {
      if (next.jobs.isNotEmpty) statuses.add(next.jobs.single.status);
    }, fireImmediately: true);

    enqueue(1);
    await flush();
    expect(client.requests, hasLength(1));
    container.dispose();
    subscription.close();
    final count = statuses.length;

    client.requests.single.response.complete(_body('late'));
    await flush();

    expect(statuses.length, count);
  });
}
