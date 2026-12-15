import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/anime_extractors/quarkuc_extractor.dart';

/// Answers the drive API from in-memory folders and records every call.
class _FakeDrive extends QuarkUcExtractor {
  _FakeDrive(this.folders) {
    cloudDriveType = CloudDriveType.quark;
  }

  /// Folder fid -> entries in it.
  final Map<String, List<Map<String, dynamic>>> folders;
  final calls = <String>[];
  final deleted = <dynamic>[];

  @override
  Future<Map<String, dynamic>> api(
    String url,
    dynamic data,
    String method,
  ) async {
    calls.add(url);
    if (url.startsWith('file/sort')) {
      final dir = Uri.parse('https://x/$url').queryParameters['pdir_fid'];
      return {
        'data': {'list': folders[dir] ?? []},
      };
    }
    if (url.startsWith('file/delete')) {
      deleted.addAll(data['filelist']);
      return {'data': {}};
    }
    if (url.startsWith('file?')) {
      return {
        'data': {'fid': 'created'},
      };
    }
    return {};
  }
}

void main() {
  test('never empties a user folder that shares a generic name', () async {
    final drive = _FakeDrive({
      '0': [
        {'fid': 'user-tv', 'file_name': 'TV', 'dir': true},
      ],
      'user-tv': [
        {'fid': 'recording-1', 'file_name': 'recording.mp4'},
      ],
    });

    await drive.createSaveDir(true);

    expect(drive.deleted, isEmpty);
    expect(drive.saveDirId, 'created');
  });

  test('empties the folder it owns', () async {
    final drive = _FakeDrive({
      '0': [
        {
          'fid': 'own',
          'file_name': QuarkUcExtractor().saveDirName,
          'dir': true,
        },
      ],
      'own': [
        {'fid': 'saved-1', 'file_name': 'episode.mp4'},
      ],
    });

    await drive.createSaveDir(true);

    expect(drive.saveDirId, 'own');
    expect(drive.deleted, ['saved-1']);
  });
}
