import 'agent_tool.dart';

/// Collection of tools addressed by unique name.
class AgentToolRegistry {
  final Map<String, AgentTool> _byName = {};

  /// Adds [tool]. Throws [ArgumentError] when the name is already registered.
  void add(AgentTool tool) {
    if (_byName.containsKey(tool.name)) {
      throw ArgumentError("Duplicate tool name '${tool.name}'.");
    }
    _byName[tool.name] = tool;
  }

  /// Adds every tool. Stops at the first duplicate name.
  void addAll(Iterable<AgentTool> tools) {
    for (final tool in tools) {
      add(tool);
    }
  }

  /// The tool registered as [name], or null.
  AgentTool? operator [](String name) => _byName[name];

  /// Tools in the sequence they were registered.
  List<AgentTool> get tools => List<AgentTool>.unmodifiable(_byName.values);
}
