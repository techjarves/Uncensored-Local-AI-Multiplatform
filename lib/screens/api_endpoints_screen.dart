import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;

import '../services/local_api_server_service.dart';
import '../theme/app_colors.dart';

class ApiEndpointsScreen extends StatefulWidget {
  const ApiEndpointsScreen({super.key});

  @override
  State<ApiEndpointsScreen> createState() => _ApiEndpointsScreenState();
}

class _ApiEndpointsScreenState extends State<ApiEndpointsScreen> {
  final apiServer = Get.find<LocalApiServerService>();
  final _scrollCtrl = ScrollController();

  String? _testingPath;
  String _testResult = '';

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToOutput() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _testEndpoint(String path) async {
    if (!apiServer.isRunning.value) {
      Get.snackbar(
        'Error',
        'API server is not running',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }

    setState(() {
      _testingPath = path;
      _testResult = 'Fetching $path…';
    });
    _scrollToOutput();

    try {
      final url = 'http://127.0.0.1:${apiServer.port.value}$path';
      final headers = <String, String>{};
      if (apiServer.isAuthRequired && apiServer.authToken.value.isNotEmpty) {
        headers['Authorization'] = 'Bearer ${apiServer.authToken.value}';
      }
      final response = await http
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 5));

      if (!mounted) return;
      if (response.statusCode == 200) {
        final jsonStr =
            const JsonEncoder.withIndent('  ').convert(jsonDecode(response.body));
        setState(() {
          _testResult = 'GET $path — 200 OK\n\n$jsonStr';
        });
      } else {
        setState(() {
          _testResult =
              'GET $path — Error ${response.statusCode}\n${response.body}';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testResult = 'Request failed. Ensure the server is running.\n($e)';
      });
    } finally {
      if (mounted) {
        setState(() {
          _testingPath = null;
        });
        _scrollToOutput();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.bg,
      body: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top,
              left: 12,
              right: 12,
              bottom: 8,
            ),
            decoration: BoxDecoration(
              color: context.bg,
              border: Border(
                bottom: BorderSide(color: context.borderFaint, width: 1),
              ),
            ),
            child: SizedBox(
              height: 52,
              child: Row(
                children: [
                  Tooltip(
                    message: 'Back',
                    child: Material(
                      color: context.bgCard,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => Get.back(),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: context.border),
                          ),
                          child: Icon(
                            Icons.arrow_back_rounded,
                            size: 19,
                            color: context.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'API Endpoints',
                    style: AppColors.serifStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: context.text,
                      letterSpacing: -0.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Obx(() {
                  final baseUrl = apiServer.baseUrl;
                  final running = apiServer.isRunning.value;
                  final starting = apiServer.isStarting.value;
                  final hasModel = apiServer.hasLoadedModel;
                  final allIf = apiServer.allInterfaces.value;
                  final authRequired = apiServer.isAuthRequired;

                  final statusTitle = starting
                      ? 'Server Status: Starting…'
                      : !running
                          ? 'Server Status: Stopped'
                          : hasModel
                              ? 'Server Status: Running (Ready)'
                              : 'Server Status: Running (No Model Loaded)';
                  final statusBase = running && hasModel
                      ? AppColors.green
                      : (running || starting)
                          ? AppColors.orange
                          : AppColors.red;
                  final statusFg = running && hasModel
                      ? context.greenText
                      : (running || starting)
                          ? context.orangeText
                          : context.redText;
                  final statusIcon = starting
                      ? Icons.hourglass_top_rounded
                      : running && hasModel
                          ? Icons.check_circle_rounded
                          : running
                              ? Icons.warning_amber_rounded
                              : Icons.error_outline_rounded;

                  final curlAuth = authRequired
                      ? ' \\\n  -H "Authorization: Bearer <your-token>"'
                      : '';
                  final curlExample =
                      'curl -X POST $baseUrl/chat/completions \\\n'
                      '  -H "Content-Type: application/json"$curlAuth \\\n'
                      '  -d \'{\n'
                      '    "model": "${apiServer.modelId}",\n'
                      '    "messages": [{"role": "user", "content": "Hello!"}],\n'
                      '    "stream": false\n'
                      '  }\'';

                  return ListView(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: context.bgCard,
                          border: Border.all(
                            color: statusBase.withValues(alpha: 0.4),
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(statusIcon, color: statusFg, size: 20),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    statusTitle,
                                    style: TextStyle(
                                      color: statusFg,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (running) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: context.bgPanel,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: context.borderFaint),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: SelectableText(
                                        baseUrl,
                                        style: TextStyle(
                                          color: context.text,
                                          fontFamily: 'monospace',
                                          fontSize: 12.5,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Copy Base URL',
                                      icon: Icon(
                                        Icons.copy_rounded,
                                        size: 16,
                                        color: context.textM,
                                      ),
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: baseUrl),
                                        );
                                        Get.snackbar(
                                          'Copied',
                                          'Base URL copied to clipboard.',
                                          snackPosition: SnackPosition.BOTTOM,
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                allIf
                                    ? 'Binding: 0.0.0.0 (LAN — plaintext HTTP, Bearer token required)'
                                    : 'Binding: 127.0.0.1 (loopback only)',
                                style: TextStyle(
                                  color: allIf
                                      ? context.orangeText
                                      : context.textM,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'How to Access',
                        style: AppColors.serifStyle(
                          color: context.text,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'The app runs a local HTTP server compatible with the OpenAI API format. '
                        'When API Key Auth or External Access is enabled, send Authorization: Bearer <token>.',
                        style: TextStyle(
                          color: context.textM,
                          fontSize: 13.5,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 20),
                      _buildEndpointCard(
                        context: context,
                        method: 'GET',
                        path: '/healthz',
                        description:
                            'Health check and active model/auth status.',
                        onTest: () => _testEndpoint('/healthz'),
                      ),
                      const SizedBox(height: 14),
                      _buildEndpointCard(
                        context: context,
                        method: 'GET',
                        path: '/v1/models',
                        description:
                            'List available models (currently loaded model).',
                        onTest: () => _testEndpoint('/v1/models'),
                      ),
                      const SizedBox(height: 14),
                      _buildEndpointCard(
                        context: context,
                        method: 'POST',
                        path: '/v1/chat/completions',
                        description:
                            'Generate a chat completion. Accepts OpenAI-style messages array.',
                        codeSnippet: curlExample,
                        onTest: null,
                      ),
                      const SizedBox(height: 24),
                      if (_testResult.isNotEmpty) ...[
                        Text(
                          'TEST OUTPUT',
                          style: TextStyle(
                            color: context.textM,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.7,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: context.bgCard,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: context.border),
                          ),
                          child: SelectableText(
                            _testResult,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              color: context.text,
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEndpointCard({
    required BuildContext context,
    required String method,
    required String path,
    required String description,
    String? codeSnippet,
    VoidCallback? onTest,
  }) {
    final isGet = method == 'GET';
    final methodBase = isGet ? AppColors.green : AppColors.orange;
    final methodFg = isGet ? context.greenText : context.orangeText;
    final isThisTesting = _testingPath == path;

    return Container(
      decoration: BoxDecoration(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.border),
        boxShadow: context.isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: methodBase.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    method,
                    style: TextStyle(
                      color: methodFg,
                      fontWeight: FontWeight.w700,
                      fontSize: 11.5,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    path,
                    style: TextStyle(
                      color: context.text,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                ),
                if (onTest != null)
                  ElevatedButton(
                    onPressed: _testingPath != null ? null : onTest,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: context.primaryFill,
                      foregroundColor: context.onPrimaryFill,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      minimumSize: const Size(68, 42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: isThisTesting
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: context.onPrimaryFill,
                            ),
                          )
                        : const Text(
                            'Test',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: context.borderFaint),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  description,
                  style: TextStyle(color: context.textM, fontSize: 13),
                ),
                if (codeSnippet != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: context.bgPanel,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: context.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'curl example',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: context.textM,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: codeSnippet),
                                );
                                Get.snackbar(
                                  'Copied',
                                  'curl command copied.',
                                  snackPosition: SnackPosition.BOTTOM,
                                );
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: context.text,
                                minimumSize: const Size(0, 34),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              icon: const Icon(Icons.copy_rounded, size: 14),
                              label: const Text(
                                'Copy',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          codeSnippet,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            color: context.text,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
