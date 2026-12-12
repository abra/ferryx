import 'package:domain_models/domain_models.dart';
import 'package:test/test.dart';

void main() {
  test('drive, UNC and POSIX components preserve exact filenames', () {
    for (final root in [r'C:\', r'\\server\share\']) {
      final folder = Location.native(root).join('docs');
      expect(folder.name, 'docs');
      expect(folder.ancestry, hasLength(2));
      expect(folder.parent!.parent, isNull);
      final file = DuplicateFile(path: folder.join('draft ').path);
      expect(file.parentPath, folder.path);
      expect(file.name, 'draft ');
      expect(
        Location.inArchive(archive: folder.join('a.zip').path).name,
        'a.zip',
      );
    }
    expect(const Location.native(r'/a\b').name, r'a\b');
    expect(const Location.native('/').name, '/');
  });
}
