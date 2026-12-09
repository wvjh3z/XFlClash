// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../../providers/email_suffixes_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(emailSuffixes)
final emailSuffixesProvider = EmailSuffixesProvider._();

final class EmailSuffixesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<String>>,
          List<String>,
          FutureOr<List<String>>
        >
    with $FutureModifier<List<String>>, $FutureProvider<List<String>> {
  EmailSuffixesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'emailSuffixesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$emailSuffixesHash();

  @$internal
  @override
  $FutureProviderElement<List<String>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<String>> create(Ref ref) {
    return emailSuffixes(ref);
  }
}

String _$emailSuffixesHash() => r'd0d74c2ca3318b6a7655a95a7768ab141a59e3c5';
