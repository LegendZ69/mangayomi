import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/services/anime_extractors/mp4upload_extractor.dart';

void main() {
  test('extracts the video from the packed player script', () async {
    final client = MockClient(
      (request) async => http.Response(_packedPage, 200),
    );

    final videos = await Mp4uploadExtractor(client: client)
        .videosFromUrl('https://mp4upload.example/embed-1.html', {});

    expect(videos, hasLength(1));
    expect(videos.single.url, 'https://cdn.example/v.mp4');
  });

  test('a script without a player source yields no video', () async {
    final client = MockClient(
      (request) async => http.Response(_packedPageWithoutSource, 200),
    );

    final videos = await Mp4uploadExtractor(client: client)
        .videosFromUrl('https://mp4upload.example/embed-1.html', {});

    expect(videos, isEmpty);
  });
}

// Packs `player.src({src:"https://cdn.example/v.mp4"})`.
const _packedPage = '''
<html><body><script>
eval(function(p,a,c,k,e,d){while(c--)if(k[c])p=p.replace(new RegExp('\\\\b'+c.toString(a)+'\\\\b','g'),k[c]);return p}('0.1({1:"2://3.4/5.6"})',10,7,'player|src|https|cdn|example|v|mp4'.split('|'),0,{}))
</script></body></html>
''';

// Packs `player.src({src:""})`.
const _packedPageWithoutSource = '''
<html><body><script>
eval(function(p,a,c,k,e,d){while(c--)if(k[c])p=p.replace(new RegExp('\\\\b'+c.toString(a)+'\\\\b','g'),k[c]);return p}('0.1({1:""})',10,2,'player|src'.split('|'),0,{}))
</script></body></html>
''';
