/// How much an action can change host state.
enum Risk {
  /// Reads data and does not change it.
  read,

  /// Changes data in a way that can be repeated safely.
  write,

  /// Changes data in a way that needs an explicit user confirmation.
  critical,
}
