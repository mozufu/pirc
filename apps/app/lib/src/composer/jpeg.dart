import 'dart:math' as math;
import 'dart:typed_data';

/// [rgba] pixels (straight, 4 bytes each, [width] by [height]) as a baseline
/// JPEG in full colour resolution, so that thin coloured lines stay sharp.
/// Flutter has no JPEG encoder of its own. The file holds the picture and
/// nothing else: no place, no camera, no date. What is transparent is white.
Uint8List encodeJpeg(
  Uint8List rgba,
  int width,
  int height, {
  int quality = 90,
}) {
  final jpeg = JpegWriter(rgba, width, height, quality: quality);
  while (!jpeg.done) {
    jpeg.writeRows();
  }
  return jpeg.finish();
}

/// [encodeJpeg] in steps, for the Web, where the work shares the thread of the
/// page.
class JpegWriter {
  JpegWriter(this.rgba, this.width, this.height, {int quality = 90})
    : assert(rgba.length >= width * height * 4) {
    if (width < 1 || height < 1 || width > 65535 || height > 65535) {
      throw ArgumentError('A JPEG has 1 to 65535 pixels a side.');
    }
    _setTables(quality.clamp(1, 100));
    _header();
  }

  final Uint8List rgba;
  final int width;
  final int height;

  Uint8List _out = Uint8List(1 << 16);
  int _length = 0;

  final _quantY = Uint8List(64);
  final _quantC = Uint8List(64);
  final _scaleY = Float64List(64);
  final _scaleC = Float64List(64);

  final _blocks = [Float64List(64), Float64List(64), Float64List(64)];
  final _coefficients = Int32List(64);
  final _dc = [0, 0, 0];
  int _row = 0;
  int _bits = 0;
  int _bitCount = 0;

  bool get done => _row >= height;

  void _setTables(int quality) {
    final scale = quality < 50 ? 5000 ~/ quality : 200 - quality * 2;
    for (var i = 0; i < 64; i++) {
      _quantY[i] = ((_luminance[i] * scale + 50) ~/ 100).clamp(1, 255);
      _quantC[i] = ((_chrominance[i] * scale + 50) ~/ 100).clamp(1, 255);
    }
    // The fast transform leaves each coefficient scaled by these factors.
    for (var i = 0; i < 64; i++) {
      final factor = _transformScale[i >> 3] * _transformScale[i & 7] * 8;
      _scaleY[i] = 1 / (_quantY[i] * factor);
      _scaleC[i] = 1 / (_quantC[i] * factor);
    }
  }

  void _byte(int value) {
    if (_length == _out.length) {
      _out = Uint8List(_out.length * 2)..setRange(0, _length, _out);
    }
    _out[_length++] = value;
  }

  void _word(int value) {
    _byte(value >> 8);
    _byte(value & 0xFF);
  }

  void _bytes(List<int> values) => values.forEach(_byte);

  void _header() {
    _word(0xFFD8);
    _word(0xFFE0); // JFIF, without a density or a preview.
    _word(16);
    _bytes(const [0x4A, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]);
    _word(0xFFDB);
    _word(132);
    for (final (id, table) in [(0, _quantY), (1, _quantC)]) {
      _byte(id);
      for (var i = 0; i < 64; i++) {
        _byte(table[_zigzag[i]]);
      }
    }
    _word(0xFFC0);
    _word(17);
    _byte(8);
    _word(height);
    _word(width);
    _bytes(const [3, 1, 0x11, 0, 2, 0x11, 1, 3, 0x11, 1]);
    _word(0xFFC4);
    _word(2 + 2 * (17 + 12) + 2 * (17 + 162));
    for (final (id, table) in [
      (0x00, _dcY),
      (0x10, _acY),
      (0x01, _dcC),
      (0x11, _acC),
    ]) {
      _byte(id);
      _bytes(table.counts);
      _bytes(table.values);
    }
    _word(0xFFDA);
    _word(12);
    _bytes(const [3, 1, 0, 2, 0x11, 3, 0x11, 0, 0x3F, 0]);
  }

  void _write(int code, int size) {
    _bits = (_bits << size) | code;
    _bitCount += size;
    while (_bitCount >= 8) {
      _bitCount -= 8;
      final value = (_bits >> _bitCount) & 0xFF;
      _byte(value);
      if (value == 0xFF) _byte(0);
    }
    // Small, so that it stays exact where a number has 32 bits for this.
    _bits &= (1 << _bitCount) - 1;
  }

  /// Writes the next row of blocks.
  void writeRows() {
    final y = _blocks[0];
    final cb = _blocks[1];
    final cr = _blocks[2];
    for (var left = 0; left < width; left += 8) {
      var at = 0;
      for (var dy = 0; dy < 8; dy++) {
        final line = math.min(_row + dy, height - 1) * width;
        for (var dx = 0; dx < 8; dx++) {
          final column = math.min(left + dx, width - 1);
          final pixel = (line + column) * 4;
          var r = rgba[pixel];
          var g = rgba[pixel + 1];
          var b = rgba[pixel + 2];
          final alpha = rgba[pixel + 3];
          if (alpha != 255) {
            r = 255 + (r - 255) * alpha ~/ 255;
            g = 255 + (g - 255) * alpha ~/ 255;
            b = 255 + (b - 255) * alpha ~/ 255;
          }
          y[at] = 0.299 * r + 0.587 * g + 0.114 * b - 128;
          cb[at] = -0.168736 * r - 0.331264 * g + 0.5 * b;
          cr[at] = 0.5 * r - 0.418688 * g - 0.081312 * b;
          at++;
        }
      }
      _dc[0] = _block(y, _scaleY, _dcY, _acY, _dc[0]);
      _dc[1] = _block(cb, _scaleC, _dcC, _acC, _dc[1]);
      _dc[2] = _block(cr, _scaleC, _dcC, _acC, _dc[2]);
    }
    _row += 8;
  }

  /// The file, once every row was written.
  Uint8List finish() {
    assert(done);
    if (_bitCount > 0) _write((1 << (8 - _bitCount)) - 1, 8 - _bitCount);
    _word(0xFFD9);
    return Uint8List.sublistView(_out, 0, _length);
  }

  int _block(
    Float64List block,
    Float64List scale,
    _Huffman dcTable,
    _Huffman acTable,
    int lastDc,
  ) {
    _transform(block);
    for (var i = 0; i < 64; i++) {
      final from = _zigzag[i];
      _coefficients[i] = (block[from] * scale[from]).round();
    }
    final dc = _coefficients[0];
    final change = dc - lastDc;
    final size = change.abs().bitLength;
    _write(dcTable.codes[size], dcTable.sizes[size]);
    if (size > 0) _write(_magnitude(change, size), size);

    var last = 63;
    while (last > 0 && _coefficients[last] == 0) {
      last--;
    }
    var zeros = 0;
    for (var i = 1; i <= last; i++) {
      final value = _coefficients[i];
      if (value == 0) {
        zeros++;
        continue;
      }
      while (zeros >= 16) {
        _write(acTable.codes[0xF0], acTable.sizes[0xF0]);
        zeros -= 16;
      }
      final size = value.abs().bitLength;
      final symbol = (zeros << 4) | size;
      _write(acTable.codes[symbol], acTable.sizes[symbol]);
      _write(_magnitude(value, size), size);
      zeros = 0;
    }
    if (last != 63) _write(acTable.codes[0], acTable.sizes[0]);
    return dc;
  }

  static int _magnitude(int value, int size) =>
      value < 0 ? value + (1 << size) - 1 : value;

  /// The forward cosine transform of Arai, Agui and Nakajima.
  static void _transform(Float64List d) {
    for (var pass = 0; pass < 2; pass++) {
      final step = pass == 0 ? 1 : 8;
      final next = pass == 0 ? 8 : 1;
      for (var line = 0; line < 8; line++) {
        final o = line * next;
        final i1 = o + step;
        final i2 = i1 + step;
        final i3 = i2 + step;
        final i4 = i3 + step;
        final i5 = i4 + step;
        final i6 = i5 + step;
        final i7 = i6 + step;
        final s0 = d[o] + d[i7];
        final s7 = d[o] - d[i7];
        final s1 = d[i1] + d[i6];
        final s6 = d[i1] - d[i6];
        final s2 = d[i2] + d[i5];
        final s5 = d[i2] - d[i5];
        final s3 = d[i3] + d[i4];
        final s4 = d[i3] - d[i4];

        final e0 = s0 + s3;
        final e3 = s0 - s3;
        final e1 = s1 + s2;
        final e2 = s1 - s2;
        d[o] = e0 + e1;
        d[i4] = e0 - e1;
        final z1 = (e2 + e3) * 0.7071067811865476;
        d[i2] = e3 + z1;
        d[i6] = e3 - z1;

        final o0 = s4 + s5;
        final o1 = s5 + s6;
        final o2 = s6 + s7;
        final z5 = (o0 - o2) * 0.3826834323650898;
        final z2 = 0.541196100146197 * o0 + z5;
        final z4 = 1.3065629648763766 * o2 + z5;
        final z3 = o1 * 0.7071067811865476;
        final z11 = s7 + z3;
        final z13 = s7 - z3;
        d[i5] = z13 + z2;
        d[i3] = z13 - z2;
        d[i1] = z11 + z4;
        d[i7] = z11 - z4;
      }
    }
  }
}

const _transformScale = [
  1.0,
  1.3870398453221475,
  1.3065629648763766,
  1.1758756024193588,
  1.0,
  0.7856949583871022,
  0.5411961001461971,
  0.2758993792829431,
];

const _zigzag = [
  0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, //
  12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28, //
  35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, //
  58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63, //
];

// The tables of the standard (ITU-T T.81, annex K).
const _luminance = [
  16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, //
  14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62, //
  18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, //
  49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99, //
];

const _chrominance = [
  17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, //
  24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99, //
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, //
  99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, //
];

class _Huffman {
  _Huffman(this.counts, this.values) {
    var code = 0;
    var at = 0;
    for (var size = 1; size <= 16; size++) {
      for (var i = 0; i < counts[size - 1]; i++) {
        codes[values[at]] = code++;
        sizes[values[at]] = size;
        at++;
      }
      code <<= 1;
    }
  }

  /// How many codes there are of each length, 1 to 16.
  final List<int> counts;
  final List<int> values;
  final codes = Uint16List(256);
  final sizes = Uint8List(256);
}

final _dcY = _Huffman(
  const [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0],
  const [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
);
final _dcC = _Huffman(
  const [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0],
  const [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11],
);
final _acY = _Huffman(
  const [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D],
  const [
    0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, //
    0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, //
    0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0, 0x24, 0x33, 0x62, 0x72, //
    0x82, 0x09, 0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28, //
    0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, //
    0x46, 0x47, 0x48, 0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, //
    0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, //
    0x76, 0x77, 0x78, 0x79, 0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, //
    0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, //
    0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, //
    0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, //
    0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2, //
    0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF1, 0xF2, 0xF3, 0xF4, //
    0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA, //
  ],
);
final _acC = _Huffman(
  const [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77],
  const [
    0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, //
    0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, //
    0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0, 0x15, 0x62, 0x72, 0xD1, //
    0x0A, 0x16, 0x24, 0x34, 0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26, //
    0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, //
    0x45, 0x46, 0x47, 0x48, 0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, //
    0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, //
    0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, //
    0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, //
    0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, //
    0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, //
    0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, //
    0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF2, 0xF3, 0xF4, //
    0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA, //
  ],
);
