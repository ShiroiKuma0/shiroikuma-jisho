import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiroikumanojisho/src/utils/misc/file_access.dart';
import 'package:shiroikumanojisho/utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('what a page accepts becomes endings', () {
    expect(FileChoice.pageEndings([]), isNull);
    expect(FileChoice.pageEndings(['.htmlz', '.epub']), {'htmlz', 'epub'});
    expect(FileChoice.pageEndings(['.jpg']), {'jpg', 'jpeg'});
    expect(FileChoice.pageEndings(['image/*']), FileChoice.pictures);
    expect(FileChoice.pageEndings(['.zip', 'application/x-odd']), isNull);
    expect(FileChoice.pageEndings(['*/*']), isNull);
  });

  test('the request of a page arrives and is answered', () async {
    late PageRequest got;
    FileAccess.servePages((asked) async {
      got = asked;
      return ['/a'];
    });
    const codec = StandardMethodCodec();
    Object? answer;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'shiroikuma.jisho/files',
          codec.encodeMethodCall(
            const MethodCall('choose', {
              'site': 'example.org',
              'mode': 1,
              'accept': ['.epub'],
            }),
          ),
          (data) => answer = codec.decodeEnvelope(data!),
        );
    expect(
      (got.site, got.mode, got.accept.single),
      ('example.org', 1, '.epub'),
    );
    expect(answer, ['/a']);
  });
}
