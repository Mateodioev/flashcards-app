import 'dart:convert';

import 'package:flashcards2/domain/ai/ai_client.dart';
import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flashcards2/domain/ai/isolate_runner.dart';

Future<String> _encodeImage(IsolateRunner runner, List<int> bytes) =>
    runner(() => base64Encode(bytes));

Future<DraftParseResult> _parseResponse(IsolateRunner runner, String body) =>
    runner(() => FlashcardPrompt.parse(body));

/// The per-attempt image input; this value is not retained in queue state.
class ImageImportSource {
  const new({
    required this.bytes,
    required this.mimeType,
    this.fileName = 'image',
  });

  final List<int> bytes;
  final String mimeType;
  final String fileName;
}

/// A processing failure whose message can safely be shown to the learner.
class ImageImportException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Runs one image through encoding, the AI request and response parsing.
class ImageImportRunner {
  const new({this.isolateRunner = runInIsolate});

  final IsolateRunner isolateRunner;

  Future<DraftParseResult> run({
    required ImageImportSource source,
    required AiClient client,
    required String modelId,
  }) async {
    late final String imageBase64;
    try {
      imageBase64 = await _encodeImage(isolateRunner, source.bytes);
    } on Exception {
      throw const ImageImportException(
        'Could not read the selected image. Try another image.',
      );
    }

    // AiException already carries the sanitized provider/network message.
    final body = await client.generateCardsFromImage(
      modelId: modelId,
      imageBase64: imageBase64,
      mimeType: source.mimeType,
      systemPrompt: FlashcardPrompt.system,
      instruction: FlashcardPrompt.imageInstruction,
    );

    try {
      return await _parseResponse(isolateRunner, body);
    } on Exception {
      throw const ImageImportException(
        'Could not process the generated cards. Try again.',
      );
    }
  }
}
