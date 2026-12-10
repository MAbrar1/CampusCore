import 'package:flutter/material.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';

class CampusCoreConsoleApp extends StatelessWidget {
  const CampusCoreConsoleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'CampusCore Platform Console',
        debugShowCheckedModeBanner: false,
        theme: CampusCoreTheme.light(),
        home: const ConsoleBootstrapScreen(),
      );
}

class ConsoleBootstrapScreen extends StatelessWidget {
  const ConsoleBootstrapScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('CampusCore Platform Console')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text('Platform console scaffold. Connect platform SSO, MFA, device binding and server-enforced operator scopes before exposing tenant or billing controls.'),
          ),
        ),
      );
}
