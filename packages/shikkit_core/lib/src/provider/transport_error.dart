/// Whether [error] is a low-level transport failure on platforms without
/// `dart:io`.
bool isPlatformTransportError(Object error) => false;
