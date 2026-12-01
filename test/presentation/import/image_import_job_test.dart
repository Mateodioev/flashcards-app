import 'package:flashcards2/domain/ai/flashcard_prompt.dart';
import 'package:flashcards2/presentation/import/image_import_job.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('jobs start queued without generated or persisted content', () {
    final job = ImageImportJob(
      id: 7,
      fileName: 'notes.png',
      mimeType: 'image/png',
    );

    expect(job.id, 7);
    expect(job.fileName, 'notes.png');
    expect(job.mimeType, 'image/png');
    expect(job.status, ImageImportJobStatus.queued);
    expect(job.drafts, isEmpty);
    expect(job.error, isNull);
    expect(job.notice, isNull);
    expect(job.savedCount, 0);
    expect(job.canRetrySave, isFalse);
  });

  test('copying preserves independent state and can clear messages', () {
    final original = ImageImportJob(
      id: 1,
      fileName: 'notes.png',
      mimeType: 'image/png',
      status: ImageImportJobStatus.review,
      drafts: const <CardDraft>[CardDraft(front: 'Q', back: 'A')],
      dropped: 2,
      error: 'save failed',
      notice: 'one skipped',
      saveFailed: true,
      savedCount: 3,
    );

    final cleared = original.copyWith(clearError: true, clearNotice: true);

    expect(cleared.status, ImageImportJobStatus.review);
    expect(cleared.drafts, original.drafts);
    expect(cleared.dropped, 2);
    expect(cleared.error, isNull);
    expect(cleared.notice, isNull);
    expect(cleared.savedCount, 3);
    expect(cleared.canRetrySave, isFalse);

    final failedSave = cleared.copyWith(
      status: ImageImportJobStatus.failed,
      error: 'disk full',
      saveFailed: true,
    );
    expect(failedSave.canRetrySave, isTrue);
  });

  test('drafts are immutable and independent of callers and copies', () {
    const a = CardDraft(front: 'A', back: 'a');
    const b = CardDraft(front: 'B', back: 'b');
    const c = CardDraft(front: 'C', back: 'c');
    final input = <CardDraft>[a];
    final original = ImageImportJob(
      id: 1,
      fileName: 'notes.png',
      mimeType: 'image/png',
      drafts: input,
    );

    input.add(b);
    expect(original.drafts, const <CardDraft>[a]);

    final copy = original.copyWith();
    expect(() => original.drafts.add(c), throwsUnsupportedError);
    expect(() => copy.drafts.add(c), throwsUnsupportedError);
    expect(original.drafts, const <CardDraft>[a]);
    expect(copy.drafts, const <CardDraft>[a]);
  });
}
