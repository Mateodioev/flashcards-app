import 'dart:async';

import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/presentation/import/image_import_runner.dart';
import 'package:flutter_test/flutter_test.dart';

Future<T> _inline<T>(FutureOr<T> Function() computation) =>
    Future<T>.sync(computation);

class _FailOnCallRunner {
  new(this.failureCall);

  final int failureCall;
  int calls = 0;

  Future<T> call<T>(FutureOr<T> Function() computation) {
    calls++;
    if (calls == failureCall) {
      return Future<T>.error(Exception('injected failure'));
    }
    return Future<T>.sync(computation);
  }
}

class _FakeClient implements AiClient {
  new(this.body);

  final String body;
  int calls = 0;
  String? modelId;
  String? imageBase64;
  String? mimeType;

  @override
  Future<String> generateCardsFromImage({
    required String modelId,
    required String imageBase64,
    required String mimeType,
    required String systemPrompt,
    required String instruction,
  }) async {
    calls++;
    this.modelId = modelId;
    this.imageBase64 = imageBase64;
    this.mimeType = mimeType;
    return body;
  }

  @override
  Future<List<AiModel>> listModels() => throw UnimplementedError();

  @override
  Future<CredentialCheck> verify() => throw UnimplementedError();
}

void main() {
  const source = ImageImportSource(
    bytes: <int>[1, 2, 3],
    mimeType: 'image/png',
  );

  test('real isolates encode, request and parse one image', () async {
    final client = _FakeClient(
      '{"cards":[{"front":"Q","back":"A"},{"front":"bad"}]}',
    );
    const runner = ImageImportRunner();

    final result = await runner.run(
      source: source,
      client: client,
      modelId: 'vision-model',
    );

    expect(client.modelId, 'vision-model');
    expect(client.imageBase64, 'AQID');
    expect(client.mimeType, 'image/png');
    expect(result.drafts.single.front, 'Q');
    expect(result.drafts.single.back, 'A');
    expect(result.dropped, 1);
    expect(result.hasDrafts, isTrue);
  });

  test('an encoding failure does not call the AI client', () async {
    final client = _FakeClient('{"cards":[]}');
    final runner = ImageImportRunner(isolateRunner: _FailOnCallRunner(1).call);

    await expectLater(
      runner.run(source: source, client: client, modelId: 'm'),
      throwsA(
        isA<ImageImportException>().having(
          (error) => error.message,
          'message',
          'Could not read the selected image. Try another image.',
        ),
      ),
    );
    expect(client.calls, 0);
  });

  test('a parser failure has an actionable error', () async {
    final client = _FakeClient('{"cards":[{"front":"Q","back":"A"}]}');
    final runner = ImageImportRunner(isolateRunner: _FailOnCallRunner(2).call);

    await expectLater(
      runner.run(source: source, client: client, modelId: 'm'),
      throwsA(
        isA<ImageImportException>().having(
          (error) => error.message,
          'message',
          'Could not process the generated cards. Try again.',
        ),
      ),
    );
    expect(client.calls, 1);
  });

  test('AI errors retain their existing user-facing message', () async {
    final client = _ThrowingClient();
    const runner = ImageImportRunner(isolateRunner: _inline);

    await expectLater(
      runner.run(source: source, client: client, modelId: 'm'),
      throwsA(
        isA<AiException>().having(
          (error) => error.message,
          'message',
          'The model request failed.',
        ),
      ),
    );
  });

  test('an empty model answer remains a parse result', () async {
    final client = _FakeClient('{"cards":[]}');
    const runner = ImageImportRunner(isolateRunner: _inline);

    final result = await runner.run(
      source: source,
      client: client,
      modelId: 'm',
    );

    expect(result.hasDrafts, isFalse);
    expect(result.error, isNotNull);
  });
}

class _ThrowingClient implements AiClient {
  @override
  Future<String> generateCardsFromImage({
    required String modelId,
    required String imageBase64,
    required String mimeType,
    required String systemPrompt,
    required String instruction,
  }) => throw const AiException('The model request failed.');

  @override
  Future<List<AiModel>> listModels() => throw UnimplementedError();

  @override
  Future<CredentialCheck> verify() => throw UnimplementedError();
}
