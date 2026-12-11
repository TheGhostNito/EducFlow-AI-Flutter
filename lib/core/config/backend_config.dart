class BackendConfig {
  const BackendConfig._();

  static const _testing =
      String.fromEnvironment('EDUFLOW_APP_ENVIRONMENT') == 'testing';

  static const supabaseUrl = String.fromEnvironment(
    'EDUFLOW_SUPABASE_URL',
    defaultValue: _testing ? '' : 'https://ubjmdfwkjgblnjgmufpc.supabase.co',
  );

  static const supabasePublishableKey = String.fromEnvironment(
    'EDUFLOW_SUPABASE_PUBLISHABLE_KEY',
    defaultValue: _testing
        ? ''
        : 'sb_publishable_DmUj02VfZSkZOzoR11oq5A_TumX6rfA',
  );

  static String get supabaseProjectRef {
    final host = Uri.tryParse(supabaseUrl)?.host ?? '';
    final separator = host.indexOf('.');
    return separator <= 0 ? '' : host.substring(0, separator);
  }
}
