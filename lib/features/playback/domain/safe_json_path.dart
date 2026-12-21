/// Safe, non-executable JSON path parser and extractor.
///
/// Supports only `$` (root) or dot-separated `[a-zA-Z0-9_-]+` segments with
/// optional `[index]` array indexing (`0..999`), up to a maximum depth of 8.
/// Disallows wildcards (`*`), recursive descent (`..`), filter expressions,
/// regular expressions, and arbitrary scripts.
class SafeJsonPath {
  const SafeJsonPath._();

  static const int maxDepth = 8;

  static final RegExp _segmentRegex = RegExp(
    r'^([a-zA-Z0-9_-]+)(?:\[([0-9]{1,3})\])?$',
  );

  /// Returns `true` if [path] conforms to the safe JSON path grammar.
  static bool isValid(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed == r'$') return true;
    if (trimmed.contains('..') ||
        trimmed.contains('*') ||
        trimmed.contains('?') ||
        trimmed.contains('(') ||
        trimmed.contains(')')) {
      return false;
    }

    final segments = trimmed.split('.');
    if (segments.length > maxDepth) return false;

    for (final segment in segments) {
      if (!_segmentRegex.hasMatch(segment)) return false;
    }
    return true;
  }

  /// Extracts a value from [root] at [path], returning `null` if [path] is
  /// invalid or any intermediate segment is missing or incompatible.
  static Object? extract(Object? root, String path) {
    if (!isValid(path)) return null;
    final trimmed = path.trim();
    if (trimmed == r'$') return root;

    Object? current = root;
    for (final segment in trimmed.split('.')) {
      final match = _segmentRegex.firstMatch(segment);
      if (match == null) return null;

      final key = match.group(1)!;
      final indexStr = match.group(2);

      if (current is! Map) return null;
      current = current[key];
      if (current == null) return null;

      if (indexStr != null) {
        final idx = int.tryParse(indexStr);
        if (idx == null || current is! List || idx < 0 || idx >= current.length) {
          return null;
        }
        current = current[idx];
      }
    }
    return current;
  }

  /// Convenience helper for extracting a non-empty trimmed string.
  static String? extractString(Object? root, String? path) {
    if (path == null || path.trim().isEmpty) return null;
    final value = extract(root, path);
    if (value == null) return null;
    final str = value.toString().trim();
    return str.isEmpty ? null : str;
  }

  /// Convenience helper for extracting an integer value.
  static int? extractInt(Object? root, String? path) {
    if (path == null || path.trim().isEmpty) return null;
    final value = extract(root, path);
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString().trim() ?? '');
  }
}
