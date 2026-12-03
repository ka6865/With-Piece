import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/result/result.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/repository_providers.dart';

final providerLabels = {
  OAuthProvider.kakao: '카카오',
  OAuthProvider.apple: 'Apple',
  OAuthProvider.google: 'Google',
};

class LoginPage extends ConsumerWidget {
  const LoginPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authRepositoryProvider);
    final last = auth.lastProvider;
    // 계정이 갈라지지 않게 마지막으로 쓴 방법을 맨 위에 둔다(설계 10.2)
    final providers = [
      ...AuthRepository.providers.where((p) => p == last),
      ...AuthRepository.providers.where((p) => p != last),
    ];
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '우리들의 조각',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                const Text('함께 다녀온 곳을 퍼즐로 채워요', textAlign: TextAlign.center),
                const SizedBox(height: 48),
                for (final provider in providers) ...[
                  FilledButton(
                    style: provider == OAuthProvider.apple
                        ? FilledButton.styleFrom(
                            backgroundColor: Colors.black,
                            foregroundColor: Colors.white,
                            padding: EdgeInsets.zero,
                          )
                        : null,
                    onPressed: () async {
                      final result = await auth.signIn(provider);
                      if (result is Err && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('로그인하지 못했어요')),
                        );
                      }
                    },
                    child: provider == OAuthProvider.apple
                        ? Image.asset(
                            'assets/auth/apple-sign-in-ko.png',
                            width: 240,
                            height: 44,
                            semanticLabel: 'Apple로 로그인',
                          )
                        : Text('${providerLabels[provider]}로 시작하기'),
                  ),
                  if (provider == last)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text('최근에 사용한 방법', textAlign: TextAlign.center),
                    ),
                  const SizedBox(height: 12),
                ],
                if (AuthRepository.reviewSignInEnabled)
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => _ReviewSignInDialog(auth: auth),
                    ),
                    child: const Text('심사용 로그인'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewSignInDialog extends StatefulWidget {
  const _ReviewSignInDialog({required this.auth});

  final AuthRepository auth;

  @override
  State<_ReviewSignInDialog> createState() => _ReviewSignInDialogState();
}

class _ReviewSignInDialogState extends State<_ReviewSignInDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  var _submitting = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() => _error = '이메일과 비밀번호를 입력해 주세요.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final result = await widget.auth.signInForReview(email, password);
    if (!mounted) return;
    if (result is Ok) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {
      _submitting = false;
      _error = '로그인하지 못했어요. 이메일과 비밀번호를 확인해 주세요.';
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_submitting,
    child: AlertDialog(
      title: const Text('심사용 로그인'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _email,
            enabled: !_submitting,
            decoration: const InputDecoration(labelText: '이메일'),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autocorrect: false,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            enabled: !_submitting,
            decoration: const InputDecoration(labelText: '비밀번호'),
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _submit(),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: Text(_submitting ? '로그인 중…' : '로그인'),
        ),
      ],
    ),
  );
}
