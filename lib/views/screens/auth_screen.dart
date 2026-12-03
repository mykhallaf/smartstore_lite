import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/utils/validators.dart';
import '../../data/models/user_model.dart';
import '../../viewmodels/auth_viewmodel.dart';
import '../../core/theme/app_theme.dart';

enum AuthMode { signIn, register, forgotPassword }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();

  AuthMode _mode = AuthMode.signIn;
  UserRole _role = UserRole.staff;
  bool _obscurePassword = true;
  bool _resetSent = false;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _switchMode(AuthMode mode) {
    context.read<AuthViewModel>().clearError();
    _formKey.currentState?.reset();
    _passwordController.clear();
    _confirmController.clear();
    setState(() {
      _mode = mode;
      _resetSent = false;
    });
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthViewModel>();
    final email = _emailController.text;
    final password = _passwordController.text;

    switch (_mode) {
      case AuthMode.signIn:
        await auth.signIn(email, password);
      case AuthMode.register:
        await auth.register(
          name: _nameController.text,
          email: email,
          password: password,
          role: _role,
        );
      case AuthMode.forgotPassword:
        final sent = await auth.sendPasswordReset(email);
        if (mounted && sent) setState(() => _resetSent = true);
    }
    // Successful sign-in/register navigates via the router redirect.

    if (!mounted) return;
    final error = auth.errorMessage;
    if (error != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error)));
    }
  }

  String get _title => switch (_mode) {
        AuthMode.signIn => 'Sign In',
        AuthMode.register => 'Create Account',
        AuthMode.forgotPassword => 'Reset Password',
      };

  String get _submitLabel => switch (_mode) {
        AuthMode.signIn => 'Sign In',
        AuthMode.register => 'Register',
        AuthMode.forgotPassword => 'Send reset link',
      };

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthViewModel>();
    final busy = auth.isLoading;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(_title)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(context.spacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _formKey,
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        Icons.inventory_2_outlined,
                        size: 56,
                        color: theme.colorScheme.primary,
                      ),
                      SizedBox(height: context.spacing.sm),
                      Text(
                        'SmartStore Lite',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall,
                      ),
                      SizedBox(height: context.spacing.lg),
                      if (_mode == AuthMode.forgotPassword && _resetSent)
                        _ResetConfirmation(email: _emailController.text.trim())
                      else
                        ..._buildFields(busy),
                      if (auth.errorMessage != null) ...[
                        SizedBox(height: context.spacing.md),
                        Text(
                          auth.errorMessage!,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: theme.colorScheme.error),
                          textAlign: TextAlign.center,
                        ),
                      ],
                      SizedBox(height: context.spacing.lg),
                      if (!(_mode == AuthMode.forgotPassword && _resetSent))
                        FilledButton(
                          onPressed: busy ? null : _submit,
                          child: busy
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(_submitLabel),
                        ),
                      SizedBox(height: context.spacing.md),
                      ..._buildModeLinks(busy),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildFields(bool busy) {
    final isRegister = _mode == AuthMode.register;
    final needsPassword = _mode != AuthMode.forgotPassword;

    return [
      if (isRegister) ...[
        TextFormField(
          controller: _nameController,
          enabled: !busy,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.name],
          decoration: const InputDecoration(
            labelText: 'Full name',
            prefixIcon: Icon(Icons.person_outline),
          ),
          validator: (v) => Validators.validateRequiredText(v, 'Name'),
        ),
        SizedBox(height: context.spacing.md),
      ],
      TextFormField(
        controller: _emailController,
        enabled: !busy,
        keyboardType: TextInputType.emailAddress,
        textInputAction:
            needsPassword ? TextInputAction.next : TextInputAction.done,
        autofillHints: const [AutofillHints.email],
        decoration: const InputDecoration(
          labelText: 'Email',
          prefixIcon: Icon(Icons.email_outlined),
        ),
        validator: Validators.validateEmail,
        onFieldSubmitted: needsPassword ? null : (_) => _submit(),
      ),
      if (needsPassword) ...[
        SizedBox(height: context.spacing.md),
        TextFormField(
          controller: _passwordController,
          enabled: !busy,
          obscureText: _obscurePassword,
          textInputAction:
              isRegister ? TextInputAction.next : TextInputAction.done,
          autofillHints: [
            isRegister ? AutofillHints.newPassword : AutofillHints.password,
          ],
          decoration: InputDecoration(
            labelText: 'Password',
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              tooltip: _obscurePassword ? 'Show password' : 'Hide password',
              icon: Icon(
                _obscurePassword ? Icons.visibility : Icons.visibility_off,
              ),
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
          validator: Validators.validatePassword,
          onFieldSubmitted: isRegister ? null : (_) => _submit(),
        ),
      ],
      if (isRegister) ...[
        SizedBox(height: context.spacing.md),
        TextFormField(
          controller: _confirmController,
          enabled: !busy,
          obscureText: _obscurePassword,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Confirm password',
            prefixIcon: Icon(Icons.lock_outline),
          ),
          validator: (v) =>
              Validators.validatePasswordMatch(v, _passwordController.text),
        ),
        SizedBox(height: context.spacing.md),
        Text('Role', style: Theme.of(context).textTheme.labelLarge),
        SizedBox(height: context.spacing.sm),
        SegmentedButton<UserRole>(
          segments: const [
            ButtonSegment(
              value: UserRole.manager,
              label: Text('Manager'),
              icon: Icon(Icons.admin_panel_settings_outlined),
            ),
            ButtonSegment(
              value: UserRole.staff,
              label: Text('Staff'),
              icon: Icon(Icons.badge_outlined),
            ),
          ],
          selected: {_role},
          onSelectionChanged:
              busy ? null : (s) => setState(() => _role = s.first),
        ),
      ],
      if (_mode == AuthMode.signIn)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: busy ? null : () => _switchMode(AuthMode.forgotPassword),
            child: const Text('Forgot password?'),
          ),
        ),
    ];
  }

  List<Widget> _buildModeLinks(bool busy) {
    return switch (_mode) {
      AuthMode.signIn => [
          TextButton(
            onPressed: busy ? null : () => _switchMode(AuthMode.register),
            child: const Text("Don't have an account? Register"),
          ),
        ],
      AuthMode.register => [
          TextButton(
            onPressed: busy ? null : () => _switchMode(AuthMode.signIn),
            child: const Text('Already have an account? Sign in'),
          ),
        ],
      AuthMode.forgotPassword => [
          TextButton(
            onPressed: busy ? null : () => _switchMode(AuthMode.signIn),
            child: const Text('Back to sign in'),
          ),
        ],
    };
  }
}

class _ResetConfirmation extends StatelessWidget {
  final String email;

  const _ResetConfirmation({required this.email});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: EdgeInsets.all(context.spacing.md),
        child: Column(
          children: [
            Icon(
              Icons.mark_email_read_outlined,
              size: 40,
              color: Theme.of(context).colorScheme.primary,
            ),
            SizedBox(height: context.spacing.sm),
            Text(
              'If an account exists for $email, a password reset link is on '
              'its way. Check your inbox and spam folder.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
