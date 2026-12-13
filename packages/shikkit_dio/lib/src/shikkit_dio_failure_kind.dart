/// The kind of Dio failure carried by [ShikKitDioException].
///
/// There is deliberately no badResponse value: the adapter validates no
/// status, so every HTTP status passes through as a response.
///
/// New values may be added in 0.x minor versions.
enum ShikKitDioFailureKind {
  /// Could not establish or keep the connection (incl. a dropped socket).
  connection,

  /// The server's certificate was rejected.
  badCertificate,

  /// A Dio timeout the CALLER configured (connect/send/receive). The adapter
  /// adds no timeout of its own; core owns all timeouts.
  timeout,

  /// Dio cancelled the request for a reason other than this adapter's abort
  /// — for example a caller interceptor cancelling or rejecting.
  cancelledByDio,

  /// Anything else.
  unknown,
}
