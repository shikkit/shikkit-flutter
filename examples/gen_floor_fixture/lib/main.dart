import 'package:shikkit_annotations/shikkit_annotations.dart';
import 'package:flutter/material.dart';

@AgentAction(description: 'Look up the status of an item')
Future<String> getItemStatus(@Param('Item id') String id) async => id;

void main() {
  runApp(const GenFloorApp());
}

/// Trivial host used to prove codegen on the Flutter 3.32 floor.
class GenFloorApp extends StatelessWidget {
  /// Creates the fixture app.
  const GenFloorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(home: Scaffold(body: SizedBox.shrink()));
  }
}
