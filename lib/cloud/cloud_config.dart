/// Cloud settings are supplied when the app is built (GitHub secrets SUPABASE_URL and SUPABASE_ANON_KEY),
/// so no key ever sits in the source code. Without them the app runs in local-only mode.
class CloudConfig {
  static const String url = String.fromEnvironment('SUPABASE_URL');
  static const String anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// The build contains cloud settings.
  static bool get configured => url.isNotEmpty && anonKey.isNotEmpty;

  /// Cloud client started successfully (set by main()).
  static bool ready = false;
}
