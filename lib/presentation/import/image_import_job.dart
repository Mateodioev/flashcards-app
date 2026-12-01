import 'package:flashcards2/domain/ai/flashcard_prompt.dart';

/// The independent lifecycle of one image in the import queue.
enum ImageImportJobStatus { queued, processing, review, saving, saved, failed }

/// Ephemeral queue state for one selected image.
///
/// Raw image bytes and base64 strings deliberately do not live here: completed
/// jobs retain only their metadata, drafts and outcome.
class ImageImportJob {
  new({
    required this.id,
    required this.fileName,
    required this.mimeType,
    this.status = ImageImportJobStatus.queued,
    List<CardDraft> drafts = const <CardDraft>[],
    this.dropped = 0,
    this.error,
    this.notice,
    this.saveFailed = false,
    this.savedCount = 0,
  }) : drafts = List<CardDraft>.unmodifiable(drafts);

  final int id;
  final String fileName;
  final String mimeType;
  final ImageImportJobStatus status;
  final List<CardDraft> drafts;

  /// Number of malformed model entries omitted from [drafts].
  final int dropped;

  /// A processing or persistence failure shown on this job only.
  final String? error;

  /// A non-fatal parser warning, separate from [error].
  final String? notice;

  /// Distinguishes save-only retries from AI-processing retries.
  final bool saveFailed;
  final int savedCount;

  bool get canRetrySave =>
      status == ImageImportJobStatus.failed && saveFailed && error != null;

  ImageImportJob copyWith({
    ImageImportJobStatus? status,
    List<CardDraft>? drafts,
    int? dropped,
    String? error,
    String? notice,
    bool? saveFailed,
    int? savedCount,
    bool clearError = false,
    bool clearNotice = false,
  }) {
    return ImageImportJob(
      id: id,
      fileName: fileName,
      mimeType: mimeType,
      status: status ?? this.status,
      drafts: drafts ?? this.drafts,
      dropped: dropped ?? this.dropped,
      error: clearError ? null : error ?? this.error,
      notice: clearNotice ? null : notice ?? this.notice,
      saveFailed: saveFailed ?? this.saveFailed,
      savedCount: savedCount ?? this.savedCount,
    );
  }
}
