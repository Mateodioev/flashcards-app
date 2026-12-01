// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'image_import_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// FIFO image processing with bounded concurrency and independent job outcomes.

@ProviderFor(ImageImportController)
final imageImportControllerProvider = ImageImportControllerProvider._();

/// FIFO image processing with bounded concurrency and independent job outcomes.
final class ImageImportControllerProvider
    extends $NotifierProvider<ImageImportController, ImageImportQueueState> {
  /// FIFO image processing with bounded concurrency and independent job outcomes.
  ImageImportControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'imageImportControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$imageImportControllerHash();

  @$internal
  @override
  ImageImportController create() => ImageImportController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ImageImportQueueState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ImageImportQueueState>(value),
    );
  }
}

String _$imageImportControllerHash() =>
    r'2f44ed201e775b04a30d15ea0457fc88c918b6ce';

/// FIFO image processing with bounded concurrency and independent job outcomes.

abstract class _$ImageImportController
    extends $Notifier<ImageImportQueueState> {
  ImageImportQueueState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<ImageImportQueueState, ImageImportQueueState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ImageImportQueueState, ImageImportQueueState>,
              ImageImportQueueState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
