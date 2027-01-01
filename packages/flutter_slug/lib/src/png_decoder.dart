import 'dart:typed_data';

/// Decoded premultiplied RGBA8888 bitmap image produced by [decodePngToPremulRgba].
final class DecodedPngImage {
  /// Creates a decoded premultiplied RGBA8888 image record.
  const DecodedPngImage({
    required this.width,
    required this.height,
    required this.premultipliedRgba,
  });

  /// Image width in pixels.
  final int width;

  /// Image height in pixels.
  final int height;

  /// Row-major top-to-bottom premultiplied RGBA8888 bytes (`width * height * 4`).
  final Uint8List premultipliedRgba;
}

/// Synchronously decodes a standard PNG byte buffer (RFC 2083 + RFC 1950/1951
/// DEFLATE) into premultiplied RGBA8888 bytes.
///
/// Works identically across Dart VM and Dart2Wasm without async image codecs
/// or platform color-space drift, so `sbix`/`CBDT` color emoji strikes render
/// synchronously on the very first frame.
DecodedPngImage decodePngToPremulRgba(Uint8List bytes) {
  if (bytes.length < 33 ||
      bytes[0] != 0x89 ||
      bytes[1] != 0x50 ||
      bytes[2] != 0x4E ||
      bytes[3] != 0x47 ||
      bytes[4] != 0x0D ||
      bytes[5] != 0x0A ||
      bytes[6] != 0x1A ||
      bytes[7] != 0x0A) {
    throw const FormatException('Invalid PNG signature.');
  }

  final view = ByteData.sublistView(bytes);
  var width = 0;
  var height = 0;
  var bitDepth = 0;
  var colorType = 0;
  var interlace = 0;
  Uint8List? palette;
  Uint8List? transparency;
  final idatChunks = <Uint8List>[];
  var totalIdatBytes = 0;

  var offset = 8;
  while (offset + 12 <= bytes.length) {
    final length = view.getUint32(offset, Endian.big);
    final type = view.getUint32(offset + 4, Endian.big);
    final dataStart = offset + 8;
    final dataEnd = dataStart + length;
    if (dataEnd + 4 > bytes.length) {
      throw const FormatException('Truncated PNG chunk.');
    }

    switch (type) {
      case 0x49484452: // IHDR
        if (length < 13) {
          throw const FormatException('Invalid PNG IHDR chunk length.');
        }
        width = view.getUint32(dataStart, Endian.big);
        height = view.getUint32(dataStart + 4, Endian.big);
        bitDepth = bytes[dataStart + 8];
        colorType = bytes[dataStart + 9];
        final compression = bytes[dataStart + 10];
        final filterMethod = bytes[dataStart + 11];
        interlace = bytes[dataStart + 12];
        if (width <= 0 || height <= 0) {
          throw FormatException('Invalid PNG dimensions: ${width}x$height.');
        }
        if (compression != 0 || filterMethod != 0) {
          throw FormatException(
            'Unsupported PNG compression ($compression) or filter ($filterMethod).',
          );
        }
        if (interlace != 0 && interlace != 1) {
          throw FormatException(
            'Unsupported PNG interlace method: $interlace.',
          );
        }
      case 0x504C5445: // PLTE
        palette = Uint8List.sublistView(bytes, dataStart, dataEnd);
      case 0x74524E53: // tRNS
        transparency = Uint8List.sublistView(bytes, dataStart, dataEnd);
      case 0x49444154: // IDAT
        final slice = Uint8List.sublistView(bytes, dataStart, dataEnd);
        idatChunks.add(slice);
        totalIdatBytes += length;
      case 0x49454E44: // IEND
        offset = bytes.length;
        continue;
    }

    offset = dataEnd + 4; // Skip 4-byte CRC.
  }

  if (width <= 0 || height <= 0 || totalIdatBytes == 0) {
    throw const FormatException('Missing required PNG IHDR or IDAT chunks.');
  }

  final compressed = Uint8List(totalIdatBytes);
  var copyPos = 0;
  for (final chunk in idatChunks) {
    compressed.setRange(copyPos, copyPos + chunk.length, chunk);
    copyPos += chunk.length;
  }

  final raw = _inflateZlib(compressed);
  final outRgba = Uint8List(width * height * 4);

  final channels = switch (colorType) {
    0 => 1,
    2 => 3,
    3 => 1,
    4 => 2,
    6 => 4,
    _ => throw FormatException('Unsupported PNG color type: $colorType.'),
  };
  final bitsPerPixel = channels * bitDepth;
  final bytesPerPixel = (bitsPerPixel + 7) >> 3;

  if (interlace == 0) {
    final rowBytes = (width * bitsPerPixel + 7) >> 3;
    final unfiltered = _unfilterPass(
      raw: raw,
      rawOffset: 0,
      passWidth: width,
      passHeight: height,
      rowBytes: rowBytes,
      bpp: bytesPerPixel,
    );
    _decodePassToPremulRgba(
      unfiltered: unfiltered.data,
      outRgba: outRgba,
      imageWidth: width,
      passWidth: width,
      passHeight: height,
      rowBytes: rowBytes,
      startX: 0,
      stepX: 1,
      startY: 0,
      stepY: 1,
      colorType: colorType,
      bitDepth: bitDepth,
      palette: palette,
      transparency: transparency,
    );
  } else {
    const startXs = [0, 4, 0, 2, 0, 1, 0];
    const stepXs = [8, 8, 4, 4, 2, 2, 1];
    const startYs = [0, 0, 4, 0, 2, 0, 1];
    const stepYs = [8, 8, 8, 4, 4, 2, 2];

    var rawPos = 0;
    for (var pass = 0; pass < 7; pass++) {
      final pw = (width - startXs[pass] + stepXs[pass] - 1) ~/ stepXs[pass];
      final ph = (height - startYs[pass] + stepYs[pass] - 1) ~/ stepYs[pass];
      if (pw <= 0 || ph <= 0) {
        continue;
      }
      final rowBytes = (pw * bitsPerPixel + 7) >> 3;
      final unfiltered = _unfilterPass(
        raw: raw,
        rawOffset: rawPos,
        passWidth: pw,
        passHeight: ph,
        rowBytes: rowBytes,
        bpp: bytesPerPixel,
      );
      rawPos = unfiltered.nextOffset;
      _decodePassToPremulRgba(
        unfiltered: unfiltered.data,
        outRgba: outRgba,
        imageWidth: width,
        passWidth: pw,
        passHeight: ph,
        rowBytes: rowBytes,
        startX: startXs[pass],
        stepX: stepXs[pass],
        startY: startYs[pass],
        stepY: stepYs[pass],
        colorType: colorType,
        bitDepth: bitDepth,
        palette: palette,
        transparency: transparency,
      );
    }
  }

  return DecodedPngImage(
    width: width,
    height: height,
    premultipliedRgba: outRgba,
  );
}

({Uint8List data, int nextOffset}) _unfilterPass({
  required Uint8List raw,
  required int rawOffset,
  required int passWidth,
  required int passHeight,
  required int rowBytes,
  required int bpp,
}) {
  final needed = passHeight * (rowBytes + 1);
  if (rawOffset + needed > raw.length) {
    throw const FormatException('Decompressed PNG image data is truncated.');
  }
  final out = Uint8List(passHeight * rowBytes);
  var src = rawOffset;

  for (var y = 0; y < passHeight; y++) {
    final filter = raw[src++];
    final rowStart = y * rowBytes;
    final prevStart = (y - 1) * rowBytes;

    switch (filter) {
      case 0: // None
        for (var i = 0; i < rowBytes; i++) {
          out[rowStart + i] = raw[src + i];
        }
      case 1: // Sub
        for (var i = 0; i < rowBytes; i++) {
          final left = i >= bpp ? out[rowStart + i - bpp] : 0;
          out[rowStart + i] = (raw[src + i] + left) & 0xFF;
        }
      case 2: // Up
        for (var i = 0; i < rowBytes; i++) {
          final up = y > 0 ? out[prevStart + i] : 0;
          out[rowStart + i] = (raw[src + i] + up) & 0xFF;
        }
      case 3: // Average
        for (var i = 0; i < rowBytes; i++) {
          final left = i >= bpp ? out[rowStart + i - bpp] : 0;
          final up = y > 0 ? out[prevStart + i] : 0;
          out[rowStart + i] = (raw[src + i] + ((left + up) >> 1)) & 0xFF;
        }
      case 4: // Paeth
        for (var i = 0; i < rowBytes; i++) {
          final a = i >= bpp ? out[rowStart + i - bpp] : 0;
          final b = y > 0 ? out[prevStart + i] : 0;
          final c = (y > 0 && i >= bpp) ? out[prevStart + i - bpp] : 0;
          out[rowStart + i] = (raw[src + i] + _paethPredictor(a, b, c)) & 0xFF;
        }
      default:
        throw FormatException('Unsupported PNG scanline filter: $filter.');
    }
    src += rowBytes;
  }

  return (data: out, nextOffset: src);
}

int _paethPredictor(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

void _decodePassToPremulRgba({
  required Uint8List unfiltered,
  required Uint8List outRgba,
  required int imageWidth,
  required int passWidth,
  required int passHeight,
  required int rowBytes,
  required int startX,
  required int stepX,
  required int startY,
  required int stepY,
  required int colorType,
  required int bitDepth,
  required Uint8List? palette,
  required Uint8List? transparency,
}) {
  final maxSample = (1 << bitDepth) - 1;
  final trnsGray =
      (colorType == 0 && transparency != null && transparency.length >= 2)
      ? ((transparency[0] << 8) | transparency[1])
      : -1;
  final trnsR =
      (colorType == 2 && transparency != null && transparency.length >= 6)
      ? ((transparency[0] << 8) | transparency[1])
      : -1;
  final trnsG =
      (colorType == 2 && transparency != null && transparency.length >= 6)
      ? ((transparency[2] << 8) | transparency[3])
      : -1;
  final trnsB =
      (colorType == 2 && transparency != null && transparency.length >= 6)
      ? ((transparency[4] << 8) | transparency[5])
      : -1;

  for (var py = 0; py < passHeight; py++) {
    final rowStart = py * rowBytes;
    final dstY = startY + py * stepY;

    for (var px = 0; px < passWidth; px++) {
      final dstX = startX + px * stepX;
      final dstIdx = (dstY * imageWidth + dstX) * 4;

      var r = 0;
      var g = 0;
      var b = 0;
      var a = 255;

      switch (colorType) {
        case 6: // RGBA
          if (bitDepth == 8) {
            final s = rowStart + px * 4;
            r = unfiltered[s];
            g = unfiltered[s + 1];
            b = unfiltered[s + 2];
            a = unfiltered[s + 3];
          } else if (bitDepth == 16) {
            final s = rowStart + px * 8;
            r = unfiltered[s];
            g = unfiltered[s + 2];
            b = unfiltered[s + 4];
            a = unfiltered[s + 6];
          }
        case 2: // RGB
          if (bitDepth == 8) {
            final s = rowStart + px * 3;
            r = unfiltered[s];
            g = unfiltered[s + 1];
            b = unfiltered[s + 2];
            if (trnsR >= 0 && r == trnsR && g == trnsG && b == trnsB) {
              a = 0;
            }
          } else if (bitDepth == 16) {
            final s = rowStart + px * 6;
            final r16 = (unfiltered[s] << 8) | unfiltered[s + 1];
            final g16 = (unfiltered[s + 2] << 8) | unfiltered[s + 3];
            final b16 = (unfiltered[s + 4] << 8) | unfiltered[s + 5];
            r = unfiltered[s];
            g = unfiltered[s + 2];
            b = unfiltered[s + 4];
            if (trnsR >= 0 && r16 == trnsR && g16 == trnsG && b16 == trnsB) {
              a = 0;
            }
          }
        case 3: // Indexed palette
          final idx = _readSubByteSample(unfiltered, rowStart, px, bitDepth);
          if (palette != null && idx * 3 + 2 < palette.length) {
            r = palette[idx * 3];
            g = palette[idx * 3 + 1];
            b = palette[idx * 3 + 2];
          }
          if (transparency != null && idx < transparency.length) {
            a = transparency[idx];
          }
        case 4: // Grayscale + alpha
          if (bitDepth == 8) {
            final s = rowStart + px * 2;
            r = g = b = unfiltered[s];
            a = unfiltered[s + 1];
          } else if (bitDepth == 16) {
            final s = rowStart + px * 4;
            r = g = b = unfiltered[s];
            a = unfiltered[s + 2];
          }
        case 0: // Grayscale
          if (bitDepth == 16) {
            final s = rowStart + px * 2;
            final g16 = (unfiltered[s] << 8) | unfiltered[s + 1];
            r = g = b = unfiltered[s];
            if (trnsGray >= 0 && g16 == trnsGray) a = 0;
          } else {
            final sample = _readSubByteSample(
              unfiltered,
              rowStart,
              px,
              bitDepth,
            );
            final scaled = bitDepth == 8
                ? sample
                : ((sample * 255 + (maxSample >> 1)) ~/ maxSample);
            r = g = b = scaled;
            if (trnsGray >= 0 && sample == trnsGray) a = 0;
          }
      }

      if (a == 255) {
        outRgba[dstIdx] = r;
        outRgba[dstIdx + 1] = g;
        outRgba[dstIdx + 2] = b;
        outRgba[dstIdx + 3] = 255;
      } else if (a == 0) {
        outRgba[dstIdx] = 0;
        outRgba[dstIdx + 1] = 0;
        outRgba[dstIdx + 2] = 0;
        outRgba[dstIdx + 3] = 0;
      } else {
        outRgba[dstIdx] = (r * a + 127) ~/ 255;
        outRgba[dstIdx + 1] = (g * a + 127) ~/ 255;
        outRgba[dstIdx + 2] = (b * a + 127) ~/ 255;
        outRgba[dstIdx + 3] = a;
      }
    }
  }
}

int _readSubByteSample(Uint8List data, int rowStart, int px, int bitDepth) {
  if (bitDepth == 8) {
    return data[rowStart + px];
  }
  final bitOffset = px * bitDepth;
  final byte = data[rowStart + (bitOffset >> 3)];
  final shift = 8 - bitDepth - (bitOffset & 7);
  return (byte >> shift) & ((1 << bitDepth) - 1);
}

// --- Pure-Dart RFC 1950 (zlib) + RFC 1951 (DEFLATE) inflater ---

Uint8List _inflateZlib(Uint8List data) {
  if (data.length < 6) {
    throw const FormatException('Truncated zlib stream.');
  }
  final cmf = data[0];
  final flg = data[1];
  if ((cmf & 0x0F) != 8) {
    throw FormatException(
      'Unsupported zlib compression method: ${cmf & 0x0F}.',
    );
  }
  if (((cmf << 8) | flg) % 31 != 0) {
    throw const FormatException('Invalid zlib header checksum.');
  }
  var startOffset = 2;
  if ((flg & 0x20) != 0) {
    startOffset += 4; // Preset dictionary ID.
  }

  final reader = _BitReader(data, startOffset);
  final out = _ByteBufferBuilder(data.length * 3);

  while (true) {
    final bFinal = reader.readBits(1);
    final bType = reader.readBits(2);

    if (bType == 0) {
      reader.alignToByte();
      final len = reader.readUint16Le();
      final nlen = reader.readUint16Le();
      if ((len ^ 0xFFFF) != nlen) {
        throw const FormatException('Corrupt DEFLATE stored block length.');
      }
      out.addSlice(data, reader.byteOffset, len);
      reader.skipBytes(len);
    } else if (bType == 1 || bType == 2) {
      final _HuffmanTree litLenTree;
      final _HuffmanTree distTree;
      if (bType == 1) {
        litLenTree = _fixedLitLenTree;
        distTree = _fixedDistTree;
      } else {
        (litLenTree, distTree) = _readDynamicTrees(reader);
      }

      while (true) {
        final sym = litLenTree.decode(reader);
        if (sym < 256) {
          out.addByte(sym);
        } else if (sym == 256) {
          break;
        } else {
          final lenIdx = sym - 257;
          if (lenIdx < 0 || lenIdx >= _lengthBases.length) {
            throw FormatException('Invalid DEFLATE length symbol: $sym.');
          }
          final length =
              _lengthBases[lenIdx] + reader.readBits(_lengthExtraBits[lenIdx]);
          final distSym = distTree.decode(reader);
          if (distSym < 0 || distSym >= _distBases.length) {
            throw FormatException('Invalid DEFLATE distance symbol: $distSym.');
          }
          final distance =
              _distBases[distSym] + reader.readBits(_distExtraBits[distSym]);
          out.copyBackReference(distance, length);
        }
      }
    } else {
      throw FormatException('Invalid DEFLATE block type: $bType.');
    }

    if (bFinal != 0) {
      break;
    }
  }

  return out.toUint8List();
}

final class _BitReader {
  _BitReader(this._data, this._bytePos);

  final Uint8List _data;
  int _bytePos;
  int _bitBuf = 0;
  int _bitCount = 0;

  int get byteOffset => _bytePos;

  int readBits(int count) {
    while (_bitCount < count) {
      if (_bytePos >= _data.length) {
        throw const FormatException('Unexpected end of DEFLATE bitstream.');
      }
      _bitBuf |= _data[_bytePos++] << _bitCount;
      _bitCount += 8;
    }
    final value = _bitBuf & ((1 << count) - 1);
    _bitBuf >>= count;
    _bitCount -= count;
    return value;
  }

  void alignToByte() {
    _bitBuf = 0;
    _bitCount = 0;
  }

  int readUint16Le() {
    if (_bytePos + 2 > _data.length) {
      throw const FormatException('Unexpected end of DEFLATE stored block.');
    }
    final v = _data[_bytePos] | (_data[_bytePos + 1] << 8);
    _bytePos += 2;
    return v;
  }

  void skipBytes(int count) {
    if (_bytePos + count > _data.length) {
      throw const FormatException('Unexpected end of DEFLATE stored block.');
    }
    _bytePos += count;
  }
}

final class _ByteBufferBuilder {
  _ByteBufferBuilder([int initialCapacity = 4096])
    : _buf = Uint8List(initialCapacity < 64 ? 64 : initialCapacity);

  Uint8List _buf;
  int _len = 0;

  void _ensure(int extra) {
    final needed = _len + extra;
    if (needed <= _buf.length) return;
    var cap = _buf.length * 2;
    while (cap < needed) {
      cap *= 2;
    }
    final next = Uint8List(cap);
    next.setRange(0, _len, _buf);
    _buf = next;
  }

  void addByte(int value) {
    _ensure(1);
    _buf[_len++] = value;
  }

  void addSlice(Uint8List src, int start, int length) {
    _ensure(length);
    _buf.setRange(_len, _len + length, src, start);
    _len += length;
  }

  void copyBackReference(int distance, int length) {
    if (distance <= 0 || distance > _len) {
      throw FormatException(
        'Invalid DEFLATE back-reference distance: $distance.',
      );
    }
    _ensure(length);
    var src = _len - distance;
    var dst = _len;
    for (var i = 0; i < length; i++) {
      _buf[dst++] = _buf[src++];
    }
    _len = dst;
  }

  Uint8List toUint8List() => Uint8List.sublistView(_buf, 0, _len);
}

final class _HuffmanTree {
  _HuffmanTree._(this._counts, this._symbols, this._maxBits);

  factory _HuffmanTree.fromCodeLengths(List<int> lengths) {
    const maxAllowed = 15;
    final counts = Int32List(maxAllowed + 1);
    var maxBits = 0;
    for (final len in lengths) {
      if (len > 0) {
        counts[len]++;
        if (len > maxBits) maxBits = len;
      }
    }
    final offsets = Int32List(maxAllowed + 1);
    var total = 0;
    for (var bits = 1; bits <= maxBits; bits++) {
      offsets[bits] = total;
      total += counts[bits];
    }
    final symbols = Int32List(total);
    for (var sym = 0; sym < lengths.length; sym++) {
      final len = lengths[sym];
      if (len > 0) {
        symbols[offsets[len]++] = sym;
      }
    }
    return _HuffmanTree._(counts, symbols, maxBits);
  }

  final Int32List _counts;
  final Int32List _symbols;
  final int _maxBits;

  int decode(_BitReader reader) {
    var code = 0;
    var first = 0;
    var index = 0;
    for (var len = 1; len <= _maxBits; len++) {
      code = (code << 1) | reader.readBits(1);
      final count = _counts[len];
      if (code - count < first) {
        return _symbols[index + (code - first)];
      }
      index += count;
      first = (first + count) << 1;
    }
    throw const FormatException('Invalid Huffman code in DEFLATE stream.');
  }
}

(_HuffmanTree, _HuffmanTree) _readDynamicTrees(_BitReader reader) {
  final hlit = reader.readBits(5) + 257;
  final hdist = reader.readBits(5) + 1;
  final hclen = reader.readBits(4) + 4;

  const order = [
    16,
    17,
    18,
    0,
    8,
    7,
    9,
    6,
    10,
    5,
    11,
    4,
    12,
    3,
    13,
    2,
    14,
    1,
    15,
  ];
  final codeLenLengths = Int32List(19);
  for (var i = 0; i < hclen; i++) {
    codeLenLengths[order[i]] = reader.readBits(3);
  }
  final codeLenTree = _HuffmanTree.fromCodeLengths(codeLenLengths);

  final totalLengths = hlit + hdist;
  final lengths = Int32List(totalLengths);
  var i = 0;
  while (i < totalLengths) {
    final sym = codeLenTree.decode(reader);
    if (sym < 16) {
      lengths[i++] = sym;
    } else if (sym == 16) {
      if (i == 0) {
        throw const FormatException('Invalid DEFLATE repeat code at index 0.');
      }
      final repeat = 3 + reader.readBits(2);
      final prev = lengths[i - 1];
      for (var r = 0; r < repeat && i < totalLengths; r++) {
        lengths[i++] = prev;
      }
    } else if (sym == 17) {
      final repeat = 3 + reader.readBits(3);
      i = (i + repeat).clamp(0, totalLengths);
    } else if (sym == 18) {
      final repeat = 11 + reader.readBits(7);
      i = (i + repeat).clamp(0, totalLengths);
    } else {
      throw FormatException('Invalid DEFLATE code-length symbol: $sym.');
    }
  }

  return (
    _HuffmanTree.fromCodeLengths(lengths.sublist(0, hlit)),
    _HuffmanTree.fromCodeLengths(lengths.sublist(hlit, totalLengths)),
  );
}

final _HuffmanTree _fixedLitLenTree = _HuffmanTree.fromCodeLengths([
  for (var i = 0; i < 144; i++) 8,
  for (var i = 144; i < 256; i++) 9,
  for (var i = 256; i < 280; i++) 7,
  for (var i = 280; i < 288; i++) 8,
]);

final _HuffmanTree _fixedDistTree = _HuffmanTree.fromCodeLengths(
  List<int>.filled(32, 5),
);

const List<int> _lengthBases = [
  3,
  4,
  5,
  6,
  7,
  8,
  9,
  10,
  11,
  13,
  15,
  17,
  19,
  23,
  27,
  31,
  35,
  43,
  51,
  59,
  67,
  83,
  99,
  115,
  131,
  163,
  195,
  227,
  258,
];

const List<int> _lengthExtraBits = [
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  1,
  1,
  1,
  1,
  2,
  2,
  2,
  2,
  3,
  3,
  3,
  3,
  4,
  4,
  4,
  4,
  5,
  5,
  5,
  5,
  0,
];

const List<int> _distBases = [
  1,
  2,
  3,
  4,
  5,
  7,
  9,
  13,
  17,
  25,
  33,
  49,
  65,
  97,
  129,
  193,
  257,
  385,
  513,
  769,
  1025,
  1537,
  2049,
  3073,
  4097,
  6145,
  8193,
  12289,
  16385,
  24577,
];

const List<int> _distExtraBits = [
  0,
  0,
  0,
  0,
  1,
  1,
  2,
  2,
  3,
  3,
  4,
  4,
  5,
  5,
  6,
  6,
  7,
  7,
  8,
  8,
  9,
  9,
  10,
  10,
  11,
  11,
  12,
  12,
  13,
  13,
];
