import '../models/address.dart';

/// Settings for one ecommerce preset.
class CommerceConfig {
  /// Creates a config. [maxSearchResults] must be from 1 to 10.
  const CommerceConfig({
    this.storeName,
    this.extraGuidance,
    this.maxSearchResults = 5,
    this.maxQuantityPerAdd = 10,
    this.maxCartLinesInModelView = 30,
    this.requireSeenProducts = true,
    this.allowInlineAddress = true,
    this.requiredAddressFields = const {
      AddressField.recipient,
      AddressField.line1,
      AddressField.city,
      AddressField.country,
    },
    this.duplicateWindow = const Duration(minutes: 10),
    this.draftTtl = const Duration(minutes: 30),
    this.shareExtraAttributes = const <String>{},
    this.onDiagnostic,
  }) : assert(
         maxSearchResults >= 1 && maxSearchResults <= 10,
         'maxSearchResults must be from 1 to 10',
       );

  /// Store name appended after the fixed shopping prompt.
  final String? storeName;

  /// Extra guidance appended after the fixed shopping prompt.
  final String? extraGuidance;

  /// Products included in a search model view. Default 5, allowed 1..10.
  final int maxSearchResults;

  /// Largest quantity one add accepts.
  final int maxQuantityPerAdd;

  /// Cart lines included in a cart model view.
  final int maxCartLinesInModelView;

  /// When true, add-to-cart accepts only an opaque product ref from search.
  final bool requireSeenProducts;

  /// When true, the shopper may type an address in chat.
  final bool allowInlineAddress;

  /// Address fields that must be present before a draft is ready.
  final Set<AddressField> requiredAddressFields;

  /// How long a placed checkout blocks an identical new one.
  final Duration duplicateWindow;

  /// How long a prepared draft stays usable.
  final Duration draftTtl;

  /// Extra attribute keys that may be copied into the model view.
  final Set<String> shareExtraAttributes;

  /// Receives unexpected host errors. A throw here is the host's concern.
  final void Function(Object error, StackTrace stack)? onDiagnostic;
}
