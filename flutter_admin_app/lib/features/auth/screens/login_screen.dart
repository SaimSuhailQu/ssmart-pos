import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/glass_card.dart';
import 'package:ssmart_pos_admin/core/widgets/liquid_scaffold.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Login screen with email/password and Google (owner master) authentication
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _googleLoading = false;
  bool _resetSending = false;
  bool _obscurePassword = true;
  String? _errorMessage;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// Handle login button press
  Future<void> _handleLogin() async {
    // Clear previous error
    setState(() {
      _errorMessage = null;
    });

    // Validate form
    if (!_formKey.currentState!.validate()) {
      return;
    }

    // Show loading
    setState(() {
      _isLoading = true;
    });

    try {
      final authService = context.read<AuthService>();
      await authService.signInWithEmailAndPassword(
        email: _emailController.text,
        password: _passwordController.text,
      );

      // Navigation is handled by auth state listener in main.dart
    } on AuthException catch (e) {
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'An unexpected error occurred. Please try again.';
        _isLoading = false;
      });
    }
  }

  /// Forgot password: send a reset email to the address typed above,
  /// using the existing AuthService method. No account state changes
  /// here — Firebase sends the reset link.
  Future<void> _handleForgotPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty || !email.contains('@')) {
      setState(() {
        _errorMessage = 'Enter your email address above first, then tap Forgot password.';
      });
      return;
    }
    setState(() {
      _errorMessage = null;
      _resetSending = true;
    });
    try {
      await context.read<AuthService>().sendPasswordResetEmail(email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Password reset email sent to $email. Check your inbox.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Could not send the reset email. Please try again.';
      });
    } finally {
      if (mounted) setState(() => _resetSending = false);
    }
  }

  /// Handle Google sign-in button press (owner / master account).
  Future<void> _handleGoogleSignIn() async {
    if (_isLoading || _googleLoading) return;
    setState(() {
      _errorMessage = null;
      _googleLoading = true;
    });

    try {
      final authService = context.read<AuthService>();
      await authService.signInWithGoogle();

      // Navigation is handled by auth state listener in main.dart
    } on AuthException catch (e) {
      setState(() {
        _errorMessage = e.message;
        _googleLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = 'Google sign-in failed. Please try again.';
        _googleLoading = false;
      });
    }
  }

  /// Test-mode sign-in: the SAME Google sign-in flow (owner account
  /// only — a second test account is rejected by the owner check by
  /// design; there is no credential or bypass), but the app then runs
  /// against the sandboxed `demo/` data namespace instead of the real
  /// shop data.
  ///
  /// The flag is set BEFORE authenticate() returns: the auth-state
  /// listener in main.dart may build the dashboard before this handler
  /// resumes, and FirebaseService binds its listeners to the namespace
  /// that is current at construction. If sign-in fails or is cancelled,
  /// the flag is turned back off so a later normal sign-in is real.
  Future<void> _handleTestModeSignIn() async {
    if (_isLoading || _googleLoading) return;
    setState(() {
      _errorMessage = null;
      _googleLoading = true;
    });

    await DemoMode.setDemo(true);
    try {
      final authService = context.read<AuthService>();
      await authService.signInWithGoogle();

      // Force the service to exist NOW, under the demo namespace, so
      // its constructor-time bindings (offline sync, khata listeners)
      // are demo-bound even if the dashboard builds a frame later.
      // The collection getters rebind lazily as a second safety net.
      if (mounted) context.read<FirebaseService>();

      // Navigation is handled by auth state listener in main.dart
    } on AuthException catch (e) {
      await DemoMode.setDemo(false);
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _googleLoading = false;
      });
    } catch (e) {
      await DemoMode.setDemo(false);
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Google sign-in failed. Please try again.';
        _googleLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return LiquidScaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.spacingL),
            child: GlassCard(
              material: LiquidMaterial.thick,
              padding: const EdgeInsets.all(AppTheme.spacingL),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Logo or App Icon
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppTheme.radiusL),
                        child: Image.asset(
                          'assets/images/ss_mart_logo.png',
                          height: 90,
                          width: 90,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              const Icon(
                            CupertinoIcons.chart_bar_square_fill,
                            size: 80,
                            color: AppTheme.primaryBlue,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingL),

                    // Title
                    Text(
                      'SS MART Admin',
                      style: AppTheme.displayLarge,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppTheme.spacingS),

                    // Subtitle
                    Text(
                      'Sales Monitoring Dashboard',
                      style: AppTheme.bodyMedium.copyWith(
                        color: AppTheme.textSecondary,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppTheme.spacingXL * 2),

                    // Error message
                    if (_errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.all(AppTheme.spacingM),
                        decoration: BoxDecoration(
                          color: AppTheme.errorRed.withValues(alpha: 0.1),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusM),
                          border: Border.all(
                            color: AppTheme.errorRed.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.exclamationmark_circle_fill,
                              color: AppTheme.errorRed,
                              size: 20,
                            ),
                            const SizedBox(width: AppTheme.spacingS),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: AppTheme.bodyMedium.copyWith(
                                  color: AppTheme.errorRed,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppTheme.spacingL),
                    ],

                    // Email field
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      enabled: !_isLoading && !_googleLoading,
                      decoration: const InputDecoration(
                        labelText: 'Email',
                        hintText: 'admin@example.com',
                        prefixIcon: Icon(CupertinoIcons.mail),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Please enter your email';
                        }
                        if (!value.contains('@')) {
                          return 'Please enter a valid email';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: AppTheme.spacingM),

                    // Password field
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      enabled: !_isLoading && !_googleLoading,
                      onFieldSubmitted: (_) => _handleLogin(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        hintText: 'Enter your password',
                        prefixIcon: const Icon(CupertinoIcons.lock),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? CupertinoIcons.eye
                                : CupertinoIcons.eye_slash,
                          ),
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Please enter your password';
                        }
                        if (value.length < 6) {
                          return 'Password must be at least 6 characters';
                        }
                        return null;
                      },
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: (_isLoading || _googleLoading || _resetSending)
                            ? null
                            : _handleForgotPassword,
                        child: Text(
                          _resetSending ? 'Sending…' : 'Forgot password?',
                          style: AppTheme.bodyMedium.copyWith(
                            color: AppTheme.primaryCyan,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingXL),

                    // Frosted Liquid Glass Sign In Button
                    GlassCard(
                      onTap: _isLoading ? null : _handleLogin,
                      material: LiquidMaterial.thin,
                      borderRadius: AppTheme.radiusM,
                      enableGlow: true,
                      glowColor: AppTheme.primaryCyan,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      gradient: const LinearGradient(
                        colors: [
                          Color(0xFFFFFFFF),
                          Color(0xFFE2E8F0),
                        ],
                      ),
                      child: Center(
                        child: _isLoading
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    Colors.black,
                                  ),
                                ),
                              )
                            : const Text(
                                'Sign In',
                                style: TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  letterSpacing: 0.3,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingL),

                    // OR divider
                    Row(
                      children: [
                        const Expanded(
                          child: Divider(color: AppTheme.borderColor),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppTheme.spacingM,
                          ),
                          child: Text(
                            'OR',
                            style: AppTheme.labelSmall.copyWith(
                              color: AppTheme.textTertiary,
                              letterSpacing: 1.5,
                            ),
                          ),
                        ),
                        const Expanded(
                          child: Divider(color: AppTheme.borderColor),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.spacingL),

                    // Google Sign-In (owner master account)
                    GestureDetector(
                      onTap: _googleLoading ? null : _handleGoogleSignIn,
                      child: Container(
                        height: 50,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(AppTheme.radiusM),
                          border: Border.all(color: AppTheme.borderColor),
                        ),
                        child: Center(
                          child: _googleLoading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // Official Google "G" mark
                                    SizedBox(
                                      width: 20,
                                      height: 20,
                                      child:
                                          CustomPaint(painter: _GoogleGPainter()),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Sign in with Google',
                                      style: AppTheme.labelLarge.copyWith(
                                        color: const Color(0xFF1F1F1F),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingM),

                    // Test mode is still ON from an earlier session:
                    // signing in (either button) lands in the demo
                    // namespace until "Exit test mode" turns it off.
                    if (DemoMode.isDemo) ...[
                      Container(
                        padding: const EdgeInsets.all(AppTheme.spacingM),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDC2626).withValues(alpha: 0.1),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusM),
                          border: Border.all(
                            color: const Color(0xFFDC2626).withValues(alpha: 0.4),
                          ),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.science_outlined,
                              color: Color(0xFFDC2626),
                              size: 20,
                            ),
                            SizedBox(width: AppTheme.spacingS),
                            Expanded(
                              child: Text(
                                'Test mode is ON — signing in shows demo '
                                'data only. Real shop data is untouched.',
                                style: TextStyle(
                                  color: Color(0xFFDC2626),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppTheme.spacingM),
                    ],

                    // Test mode: same Google sign-in (owner account only),
                    // sandboxed demo data instead of the real shop data.
                    GestureDetector(
                      onTap: _googleLoading ? null : _handleTestModeSignIn,
                      child: Container(
                        height: 50,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(AppTheme.radiusM),
                          border: Border.all(
                            color: const Color(0xFFD97706),
                          ),
                        ),
                        child: Center(
                          child: _googleLoading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.science_outlined,
                                      size: 20,
                                      color: Color(0xFF92400E),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      'Test mode — demo data',
                                      style: AppTheme.labelLarge.copyWith(
                                        color: const Color(0xFF92400E),
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppTheme.spacingS),
                    Text(
                      'Same Google sign-in · sandboxed demo data, real data untouched',
                      style: AppTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppTheme.spacingL),

                    // Additional info
                    Text(
                      'Owner master access · Secure admin sign-in',
                      style: AppTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints the official four-colour Google "G" logo.
class _GoogleGPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final stroke = size.width * 0.24;
    final rect = Rect.fromCircle(center: center, radius: size.width / 2);

    final blue = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0xFF4285F4)
      ..strokeCap = StrokeCap.butt;
    final green = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0xFF34A853)
      ..strokeCap = StrokeCap.butt;
    final yellow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0xFFFBBC05)
      ..strokeCap = StrokeCap.butt;
    final red = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0xFFEA4335)
      ..strokeCap = StrokeCap.butt;

    // Blue arc: from ~top (270°) counter-clockwise down to 180° (left).
    canvas.drawArc(rect, math.pi * 0.92, math.pi * 1.08, false, blue);
    // Green arc: 180° → 270° (bottom-left quadrant).
    canvas.drawArc(rect, math.pi, math.pi * 0.5, false, green);
    // Yellow arc: 270° → ~338° (bottom-right, stopping before the bar).
    canvas.drawArc(rect, math.pi * 1.5, math.pi * 0.48, false, yellow);

    // Red arc: 338° → 360°/0° and the horizontal bar to the right of centre.
    final redPath = Path()
      ..addArc(rect, -math.pi * 0.02, math.pi * 0.02)
      ..moveTo(center.dx + stroke / 2, center.dy - stroke / 2)
      ..lineTo(size.width - stroke / 2, center.dy - stroke / 2)
      ..lineTo(size.width - stroke / 2, center.dy + stroke / 2)
      ..lineTo(center.dx + stroke / 2, center.dy + stroke / 2)
      ..close();
    canvas.drawPath(redPath, red);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
