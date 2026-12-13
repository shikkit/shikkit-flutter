/// A field of [Address] that a host may require before checkout.
enum AddressField {
  /// Person who receives the delivery.
  recipient,

  /// First street line.
  line1,

  /// Second street line.
  line2,

  /// City.
  city,

  /// Region, state, or governorate.
  region,

  /// Postal code.
  postalCode,

  /// Country.
  country,

  /// Phone number.
  phone,
}

/// A delivery address. Nothing is required at construction.
///
/// Which fields are required is the host's config. [missingFields] reports the
/// ones that are null or blank.
class Address {
  /// Creates an address. Every field may be omitted.
  const Address({
    this.id,
    this.label,
    this.recipient,
    this.line1,
    this.line2,
    this.city,
    this.region,
    this.postalCode,
    this.country,
    this.phone,
  });

  /// Present for a saved address.
  final String? id;

  /// Short host label for the model, for example `Home, Cairo`.
  final String? label;

  /// Recipient name.
  final String? recipient;

  /// First street line.
  final String? line1;

  /// Second street line.
  final String? line2;

  /// City.
  final String? city;

  /// Region, state, or governorate.
  final String? region;

  /// Postal code.
  final String? postalCode;

  /// Country.
  final String? country;

  /// Phone number.
  final String? phone;

  /// Required fields that are null or blank.
  Set<AddressField> missingFields(Set<AddressField> required) {
    return {
      for (final field in required)
        if (_isBlank(_value(field))) field,
    };
  }

  String? _value(AddressField field) {
    return switch (field) {
      AddressField.recipient => recipient,
      AddressField.line1 => line1,
      AddressField.line2 => line2,
      AddressField.city => city,
      AddressField.region => region,
      AddressField.postalCode => postalCode,
      AddressField.country => country,
      AddressField.phone => phone,
    };
  }
}

bool _isBlank(String? value) => value == null || value.trim().isEmpty;
