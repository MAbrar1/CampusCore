import 'package:flutter/material.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';

class CampusCoreApp extends StatelessWidget {
  const CampusCoreApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CampusCore',
      debugShowCheckedModeBanner: false,
      theme: CampusCoreTheme.light(),
      darkTheme: CampusCoreTheme.dark(),
      home: const TenantIdentitySetupScreen(),
    );
  }
}

/// Neutral first-run state. A school identity is never fabricated or pre-filled.
class TenantIdentitySetupScreen extends StatelessWidget {
  const TenantIdentitySetupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('CampusCore setup')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Set up your school identity', style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 12),
                const Text('Your school name, logo, colours and branch details are configured by your School Admin. No sample identity is pre-filled.'),
                const SizedBox(height: 24),
                const Text('Identity setup is a UI scaffold. Connect the authenticated tenant configuration flow before enabling school operations.'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
