import 'dart:async';

import 'package:flutter/material.dart';

import 'auth_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/auth_api.dart';
import '../../state/auth_controller.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/primary_button.dart';
import 'verify_email_screen.dart';

class SignUpScreen extends ConsumerStatefulWidget {
  const SignUpScreen({super.key});

  @override
  ConsumerState<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends ConsumerState<SignUpScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _openVerify() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VerifyEmailScreen(
          email: _email.text.trim(),
          password: _password.text,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signUp() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final auth = ref.read(authControllerProvider.notifier);
    try {
      await auth.signUpEmail(_name.text, _email.text, _password.text);
      // On success the router redirect moves to the gallery.
    } on AuthException catch (e) {
      if (e.emailNotVerified) {
        // The account was created; it just can't sign in until the email is verified.
        unawaited(_openVerify());
      } else if (e.code?.startsWith('USER_ALREADY_EXISTS') ?? false) {
        // Often someone who signed up before and never verified, trying again:
        // the same details sign them in, or lead to the verify screen.
        try {
          await auth.signInEmail(_email.text, _password.text);
        } on AuthException catch (e2) {
          if (e2.emailNotVerified) {
            unawaited(_openVerify());
          } else if (mounted) {
            setState(
              () => _error =
                  'An account with this email already exists. Sign in instead.',
            );
          }
        }
      } else if (mounted) {
        setState(() => _error = e.toString());
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.x6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.x2),
              const AuthBrandHeader(
                title: 'Create your account',
                subtitle: 'Your mosaics are saved to it, on the web and in the app.',
              ),
              const SizedBox(height: AppSpacing.x8),
              AppTextField(
                label: 'Name',
                controller: _name,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.name],
                enabled: !_busy,
              ),
              const SizedBox(height: AppSpacing.x4),
              AppTextField(
                label: 'Email',
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.email],
                enabled: !_busy,
              ),
              const SizedBox(height: AppSpacing.x4),
              AppTextField(
                label: 'Password',
                controller: _password,
                obscureText: true,
                keyboardType: TextInputType.visiblePassword,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.newPassword],
                autocorrect: false,
                enableSuggestions: false,
                enabled: !_busy,
                onSubmitted: (_) => _signUp(),
              ),
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.x3),
                Text(
                  _error!,
                  style: AppTypography.caption.copyWith(color: AppColors.error),
                ),
              ],
              const SizedBox(height: AppSpacing.x6),
              PrimaryButton(
                label: 'Create account',
                loading: _busy,
                onPressed: _busy ? null : _signUp,
              ),
              const SizedBox(height: AppSpacing.x6),
            ],
          ),
        ),
      ),
    );
  }
}
