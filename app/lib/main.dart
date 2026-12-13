import 'package:flutter/material.dart';
import 'package:infra_assist/core/config/app_config.dart';

void main() {
  final config = AppConfig.requireFromEnvironment();
  runApp(InfraAssistApp(config: config));
}

class InfraAssistApp extends StatelessWidget {
  const InfraAssistApp({required this.config, super.key});

  final AppConfig config;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'InfraAssist',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F4C81)),
        useMaterial3: true,
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('InfraAssist')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'InfraAssist Foundation Ready',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text('API Target: ${config.apiBaseUrl}'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
