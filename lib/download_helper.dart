import 'dart:typed_data';

import 'download_helper_stub.dart'
    if (dart.library.js_interop) 'download_helper_web.dart';

void downloadFile(Uint8List bytes, String fileName) {
  downloadBytes(bytes, fileName, 'audio/mpeg');
}
