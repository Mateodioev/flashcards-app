import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flashcards2/data/ai/openai_compatible_client.dart';
import 'package:flashcards2/data/database.dart';
import 'package:flashcards2/data/repositories/drift_card_repository.dart';
import 'package:flashcards2/data/repositories/drift_settings_repository.dart';
import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/ai_settings_service.dart';
import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flashcards2/domain/entities/card.dart' as domain;
import 'package:flashcards2/domain/entities/theme.dart';
import 'package:flashcards2/domain/enums.dart';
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
  Object? error;

  @override
  Future<String> generateCardsFromImage({
    required String modelId,
    required String imageBase64,
    required String mimeType,
    required String systemPrompt,
    required String instruction,
  }) {
    final error = this.error;
    if (error != null) return Future<String>.error(error);
    final request = _PendingRequest();
    requests.add(request);
    return request.response.future;
  }

  @override
  Future<List<AiModel>> listModels() => throw UnimplementedError();

  @override
  Future<CredentialCheck> verify() => throw UnimplementedError();
}

class _FailOnceCardRepository extends DriftCardRepository {
  new(super.db);

  Object? failure;
  int failOnCall = 1;
  int calls = 0;

  @override
  Future<domain.Card> createCard(domain.Card card) {
    calls++;
    final failure = this.failure;
    if (failure != null && calls == failOnCall) {
      this.failure = null;
      return Future<domain.Card>.error(failure);
    }
    return super.createCard(card);
  }
}

class _FakeSettingsService extends AiSettingsService {
  new(super._settings, super._keys, this.clientImpl);

  final AiClient clientImpl;
  bool returnNullClient = false;
  bool configured = true;

  @override
  Future<AiConfiguration?> read() {
    if (!configured) return Future<AiConfiguration?>.value();
    return Future<AiConfiguration?>.value(
      const AiConfiguration(
        baseUrl: 'https://example.test/v1',
        apiKey: 'test-key',
        modelId: 'vision-model',
      ),
    );
  }

  @override
  Future<AiClient?> client() async => returnNullClient ? null : clientImpl;
}

void main() {
  late AppDatabase db;
  late InMemoryApiKeyStore keys;
  late _ControlledClient client;
  late _FakeSettingsService settings;
  late _FailOnceCardRepository repository;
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
    repository = _FailOnceCardRepository(db);
    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: const Value(7),
            name: 'Biology',
            newCardsPerDay: const Value(10),
            interleaveMode: const Value(InterleaveMode.blocked),
          ),
        );
    await db
        .into(db.themes)
        .insert(
          ThemesCompanion.insert(
            id: const Value(42),
            courseId: 7,
            name: 'Biology',
          ),
        );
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
        cardRepositoryProvider.overrideWithValue(repository),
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
      expect(jobs()[1].notice, isNull);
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

  test('excess unprocessed sources are rejected before changing the queue', () {
    enqueue(ImageImportController.maxPendingImages);
    final selected = container.read(imageImportControllerProvider);

    expect(
      () => controller().enqueue(
        theme: _theme,
        sources: const <ImageImportSource>[
          ImageImportSource(bytes: <int>[99], mimeType: 'image/png'),
        ],
      ),
      throwsArgumentError,
    );
    expect(
      identical(container.read(imageImportControllerProvider), selected),
      isTrue,
    );
  });

  test('empty enqueue and cross-theme rejection preserve the snapshot', () {
    final initial = container.read(imageImportControllerProvider);
    controller().enqueue(theme: _theme, sources: const <ImageImportSource>[]);
    expect(
      identical(container.read(imageImportControllerProvider), initial),
      isTrue,
    );

    enqueue(1);
    final selected = container.read(imageImportControllerProvider);
    final otherTheme = Theme(
      id: 99,
      courseId: 7,
      name: 'Other',
      createdAt: DateTime.utc(2026),
    );
    expect(
      () => controller().enqueue(
        theme: otherTheme,
        sources: const <ImageImportSource>[
          ImageImportSource(bytes: <int>[1], mimeType: 'image/png'),
        ],
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          'An import batch cannot change themes.',
        ),
      ),
    );
    expect(
      identical(container.read(imageImportControllerProvider), selected),
      isTrue,
    );
  });

  for (final (label, error, expected) in <(String, Object, String)>[
    (
      'runner',
      const ImageImportException('encoding failed'),
      'encoding failed',
    ),
    (
      'generic',
      Exception('internal detail'),
      'The image could not be processed. Try again.',
    ),
  ]) {
    test('maps $label processing errors without leaking internals', () async {
      client.error = error;
      enqueue(1);
      await flush();

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(jobs().single.error, expected);
      if (label == 'generic') {
        expect(jobs().single.error, isNot(contains('internal detail')));
      }
    });
  }

  test('a partial success preserves dropped count and notice', () async {
    enqueue(1);
    await flush();
    client.requests.single.response.complete(
      '{"cards":[{"front":"Q","back":"A"},{"front":"bad"}]}',
    );
    await flush();

    expect(jobs().single.status, ImageImportJobStatus.review);
    expect(jobs().single.drafts.single.front, 'Q');
    expect(jobs().single.dropped, 1);
    expect(jobs().single.notice, '1 malformed entry was skipped.');
  });

  test(
    'saving writes only approved edits once and accumulates the result',
    () async {
      const approved = <CardDraft>[
        CardDraft(front: 'Edited question', back: 'Correct answer'),
      ];
      enqueue(1);
      await flush();

      await controller().saveApproved(1, approved);
      expect(await repository.findCardsByTheme(42), isEmpty);

      client.requests.single.response.complete(_body('original'));
      await flush();
      final firstSave = controller().saveApproved(1, approved);
      final repeatedSave = controller().saveApproved(1, approved);
      await Future.wait(<Future<void>>[firstSave, repeatedSave]);

      final saved = await repository.findCardsByTheme(42);
      expect(saved, hasLength(1));
      expect(saved.single.front, 'Edited question');
      expect(saved.single.back, 'Correct answer');
      expect(jobs().single.status, ImageImportJobStatus.saved);
      expect(jobs().single.savedCount, 1);
      expect(container.read(imageImportControllerProvider).savedCount, 1);
    },
  );

  test(
    'a partial save retries only unfinished drafts and counts real writes',
    () async {
      enqueue(1);
      await flush();
      client.requests.single.response.complete(_body('original'));
      await flush();
      const approved = <CardDraft>[
        CardDraft(front: 'one edited', back: 'one answer'),
        CardDraft(front: 'two edited', back: 'two answer'),
      ];
      repository
        ..failure = Exception('second insert failed')
        ..failOnCall = 2;

      await controller().saveApproved(1, approved);

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(jobs().single.savedCount, 1);
      expect(container.read(imageImportControllerProvider).savedCount, 1);
      expect(
        (await repository.findCardsByTheme(42)).single.front,
        'one edited',
      );

      await controller().retrySave(1);

      final saved = await repository.findCardsByTheme(42);
      expect(
        saved.map((card) => card.front),
        containsAll(<String>['one edited', 'two edited']),
      );
      expect(saved, hasLength(2));
      expect(repository.calls, 3);
      expect(client.requests, hasLength(1));
      expect(jobs().single.savedCount, 2);
      expect(container.read(imageImportControllerProvider).savedCount, 2);
    },
  );

  test(
    'state errors restore failed-save state instead of trapping saving',
    () async {
      enqueue(1);
      await flush();
      client.requests.single.response.complete(_body('original'));
      await flush();
      repository.failure = StateError('database unavailable');

      await controller().saveApproved(1, const <CardDraft>[
        CardDraft(front: 'Q', back: 'A'),
      ]);

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(jobs().single.saveFailed, isTrue);
      expect(jobs().single.canRetrySave, isTrue);
      expect(jobs().single.drafts, isNotEmpty);
    },
  );

  test(
    'a save failure keeps drafts and retries without another AI call',
    () async {
      enqueue(1);
      await flush();
      client.requests.single.response.complete(_body('original'));
      await flush();

      repository.failure = Exception('injected save failure');
      await controller().saveApproved(1, const <CardDraft>[
        CardDraft(front: 'Edited', back: 'Answer'),
      ]);

      expect(jobs().single.status, ImageImportJobStatus.failed);
      expect(jobs().single.saveFailed, isTrue);
      expect(jobs().single.canRetrySave, isTrue);
      expect(jobs().single.drafts.single.front, 'Edited');
      expect(jobs().single.savedCount, 0);
      expect(container.read(imageImportControllerProvider).savedCount, 0);
      expect(client.requests, hasLength(1));

      await controller().retrySave(1);

      expect(jobs().single.status, ImageImportJobStatus.saved);
      expect(client.requests, hasLength(1));
      final saved = await repository.findCardsByTheme(42);
      expect(saved.single.front, 'Edited');
      expect(container.read(imageImportControllerProvider).savedCount, 1);
    },
  );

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
      settings.configured = false;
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
