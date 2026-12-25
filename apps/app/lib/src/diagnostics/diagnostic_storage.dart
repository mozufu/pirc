export 'diagnostic_storage_stub.dart'
    if (dart.library.js_interop) 'diagnostic_storage_web.dart'
    if (dart.library.io) 'diagnostic_storage_io.dart';
