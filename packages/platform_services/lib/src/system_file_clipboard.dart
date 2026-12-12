import 'package:flutter/services.dart';
import 'package:super_clipboard/super_clipboard.dart';

mixin SystemFileClipboard {
  Future<void> writeFilePaths(List<String> paths) async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) throw MissingPluginException();
    await clipboard.write([
      for (final path in paths)
        DataWriterItem()..add(Formats.fileUri(Uri.file(path))),
    ]);
  }

  Future<List<String>?> readFilePaths() async {
    final reader = await SystemClipboard.instance?.read();
    if (reader == null || !reader.canProvide(Formats.fileUri)) return null;
    final paths = <String>[];
    for (final item in reader.items) {
      if (!item.canProvide(Formats.fileUri)) return const [];
      final uri = await item.readValue(Formats.fileUri);
      if (uri == null ||
          !uri.isScheme('file') ||
          uri.hasQuery ||
          uri.hasFragment) {
        return const [];
      }
      try {
        paths.add(uri.toFilePath());
      } on UnsupportedError {
        return const [];
      } on ArgumentError {
        return const [];
      }
    }
    return paths;
  }
}
