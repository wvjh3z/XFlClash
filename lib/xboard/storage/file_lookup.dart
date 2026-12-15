import 'dart:io';

/// type()/stat()/exists() can hide lookup errors. When type is unknown,
/// enumerate the parent without following links; this preserves I/O failures
/// and distinguishes an absent entry from an inaccessible one.
Future<FileSystemEntityType> fileTypeWithErrors(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type != FileSystemEntityType.notFound) return type;
  String basename(Uri uri) =>
      uri.pathSegments.where((part) => part.isNotEmpty).last;
  final target = File(path);
  if (target.uri.pathSegments.every((part) => part.isEmpty)) {
    throw FileSystemException('Cannot determine filesystem root type', path);
  }
  final wanted = basename(target.uri);
  try {
    await for (final entry in target.parent.list(followLinks: false)) {
      final name = basename(entry.uri);
      if (Platform.isWindows
          ? name.toLowerCase() != wanted.toLowerCase()
          : name != wanted) {
        continue;
      }
      if (entry is Link) return FileSystemEntityType.link;
      if (entry is Directory) return FileSystemEntityType.directory;
      if (entry is File) return FileSystemEntityType.file;
      throw FileSystemException('Cannot determine profile entry type', path);
    }
    return FileSystemEntityType.notFound;
  } on FileSystemException catch (error) {
    if (isMissingFileError(error) &&
        target.parent.absolute.path != target.absolute.path &&
        await fileTypeWithErrors(target.parent.path) ==
            FileSystemEntityType.notFound) {
      return FileSystemEntityType.notFound;
    }
    rethrow;
  }
}

bool isMissingFileError(FileSystemException error) {
  final code = error.osError?.errorCode;
  return code == 2 || (Platform.isWindows && code == 3);
}
