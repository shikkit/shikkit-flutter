/// Marks a class as a record type that an action parameter can carry.
///
/// The annotation goes on a class whose constructor parameters are the
/// record's fields. Each field is described with `@Param`, like any other
/// action parameter:
///
/// ```dart
/// @ActionObject()
/// class Contact {
///   const Contact({
///     @Param('Full name') required this.fullName,
///     @Param('Email') required this.email,
///     @Param('Nickname') this.nickname,
///   });
///
///   final String fullName;
///   final String email;
///   final String? nickname;
/// }
/// ```
///
/// An action parameter of type `Contact` or `List<Contact>` then carries the
/// record, and the model sees one field per property. Records nest at most
/// three levels deep.
class ActionObject {
  /// Creates the annotation.
  const ActionObject();
}
