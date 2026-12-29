import crypto from 'node:crypto';

const RIFF_MAGIC = 'RIFF';
const WEBP_MAGIC = 'WEBP';
const VP8X_FLAG_ALPHA = 0x10;
const VP8X_FLAG_EXIF = 0x08;
const VP8X_FLAG_ANIM = 0x02;

export const DEFAULT_PACK_NAME = 'pkri';
export const DEFAULT_PUBLISHER_NAME = 'Sticko';
export const STICKER_WEB_URL = 'https://pkri-sticko.vercel.app/';
export const DEFAULT_AUTHOR_NAME = `${DEFAULT_PUBLISHER_NAME}\n${STICKER_WEB_URL}`;

function assertWebpBuffer(buf) {
  if (
    !Buffer.isBuffer(buf) ||
    buf.byteLength < 12 ||
    buf.toString('ascii', 0, 4) !== RIFF_MAGIC ||
    buf.toString('ascii', 8, 12) !== WEBP_MAGIC
  ) {
    throw new Error('Buffer bukan file WebP yang valid.');
  }
}

export function parseWebpChunks(buf) {
  assertWebpBuffer(buf);
  const chunks = [];
  let offset = 12;
  while (offset + 8 <= buf.byteLength) {
    const fourCC = buf.toString('ascii', offset, offset + 4);
    const size = buf.readUInt32LE(offset + 4);
    const dataStart = offset + 8;
    const dataEnd = Math.min(dataStart + size, buf.byteLength);
    chunks.push({ fourCC, data: buf.subarray(dataStart, dataEnd) });
    offset = dataStart + size + (size & 1);
  }
  return chunks;
}

function encodeWebpChunks(chunks) {
  const parts = [];
  let bodyLength = 4; // 'WEBP'

  for (const { fourCC, data } of chunks) {
    const header = Buffer.alloc(8);
    header.write(fourCC, 0, 4, 'ascii');
    header.writeUInt32LE(data.byteLength, 4);
    parts.push(header, data);
    bodyLength += 8 + data.byteLength;
    if (data.byteLength & 1) {
      parts.push(Buffer.from([0x00]));
      bodyLength += 1;
    }
  }

  const riffHeader = Buffer.alloc(12);
  riffHeader.write(RIFF_MAGIC, 0, 4, 'ascii');
  riffHeader.writeUInt32LE(bodyLength, 4);
  riffHeader.write(WEBP_MAGIC, 8, 4, 'ascii');
  return Buffer.concat([riffHeader, ...parts]);
}

function read24LE(buf, offset) {
  return buf[offset] | (buf[offset + 1] << 8) | (buf[offset + 2] << 16);
}

function write24LE(buf, value, offset) {
  buf[offset] = value & 0xff;
  buf[offset + 1] = (value >> 8) & 0xff;
  buf[offset + 2] = (value >> 16) & 0xff;
}

function probeSimpleChunkGeometry(chunks) {
  const vp8 = chunks.find((c) => c.fourCC === 'VP8 ');
  if (vp8 && vp8.data.byteLength >= 10 && vp8.data[3] === 0x9d && vp8.data[4] === 0x01 && vp8.data[5] === 0x2a) {
    return {
      width: vp8.data.readUInt16LE(6) & 0x3fff,
      height: vp8.data.readUInt16LE(8) & 0x3fff,
      hasAlpha: chunks.some((c) => c.fourCC === 'ALPH'),
    };
  }

  const vp8l = chunks.find((c) => c.fourCC === 'VP8L');
  if (vp8l && vp8l.data.byteLength >= 5 && vp8l.data[0] === 0x2f) {
    const bits = vp8l.data.readUInt32LE(1);
    return {
      width: (bits & 0x3fff) + 1,
      height: ((bits >> 14) & 0x3fff) + 1,
      hasAlpha: Boolean((bits >> 28) & 1),
    };
  }

  return { width: 512, height: 512, hasAlpha: chunks.some((c) => c.fourCC === 'ALPH') };
}

export function isAnimatedWebp(buf) {
  try {
    const chunks = parseWebpChunks(buf);
    const vp8x = chunks.find((c) => c.fourCC === 'VP8X');
    if (vp8x && vp8x.data.byteLength >= 1 && (vp8x.data[0] & VP8X_FLAG_ANIM) !== 0) {
      return true;
    }
    return chunks.some((c) => c.fourCC === 'ANIM' || c.fourCC === 'ANMF');
  } catch (_) {
    return false;
  }
}

export function buildWhatsAppExifPayload({
  packName = DEFAULT_PACK_NAME,
  authorName = DEFAULT_AUTHOR_NAME,
  emojis = ['✨'],
  packId = `com.pkri.sticko.${crypto.randomBytes(6).toString('hex')}`,
} = {}) {
  const metadata = {
    'sticker-pack-id': packId,
    'sticker-pack-name': String(packName || DEFAULT_PACK_NAME).slice(0, 128),
    'sticker-pack-publisher': String(authorName ?? DEFAULT_AUTHOR_NAME).slice(0, 128),
    emojis: Array.isArray(emojis) && emojis.length > 0 ? emojis : ['✨'],
  };
  const jsonBuf = Buffer.from(JSON.stringify(metadata), 'utf8');

  // Intel Little-Endian TIFF header (22 bytes) expected by WhatsApp sticker EXIF parser
  const header = Buffer.from([
    0x49, 0x49, 0x2a, 0x00, // "II" + TIFF magic 42
    0x08, 0x00, 0x00, 0x00, // IFD0 offset = 8
    0x01, 0x00,             // 1 IFD entry
    0x41, 0x57,             // Tag 0x5741 ('AW')
    0x07, 0x00,             // Type: UNDEFINED
    0x00, 0x00, 0x00, 0x00, // Byte count (filled below)
    0x16, 0x00, 0x00, 0x00, // Value offset = 22 (0x16)
  ]);
  header.writeUInt32LE(jsonBuf.byteLength, 14);
  return Buffer.concat([header, jsonBuf]);
}

export function injectStickerExif(webpBuffer, options = {}) {
  const chunks = parseWebpChunks(webpBuffer);
  const exifData = buildWhatsAppExifPayload(options);
  const filtered = chunks.filter((c) => c.fourCC !== 'EXIF');
  const vp8xIndex = filtered.findIndex((c) => c.fourCC === 'VP8X');

  if (vp8xIndex >= 0 && filtered[vp8xIndex].data.byteLength >= 10) {
    const vp8xData = Buffer.from(filtered[vp8xIndex].data);
    vp8xData[0] |= VP8X_FLAG_EXIF;
    filtered[vp8xIndex] = { fourCC: 'VP8X', data: vp8xData };
  } else {
    const { width, height, hasAlpha } = probeSimpleChunkGeometry(filtered);
    const vp8xData = Buffer.alloc(10);
    vp8xData[0] = VP8X_FLAG_EXIF | (hasAlpha ? VP8X_FLAG_ALPHA : 0);
    write24LE(vp8xData, Math.max(width - 1, 0), 4);
    write24LE(vp8xData, Math.max(height - 1, 0), 7);
    filtered.unshift({ fourCC: 'VP8X', data: vp8xData });
  }

  filtered.push({ fourCC: 'EXIF', data: exifData });
  return encodeWebpChunks(filtered);
}

export function readStickerExif(webpBuffer) {
  try {
    const chunks = parseWebpChunks(webpBuffer);
    const exif = chunks.find((c) => c.fourCC === 'EXIF');
    if (!exif || exif.data.byteLength <= 22) return null;
    const raw = exif.data.subarray(22).toString('utf8');
    const jsonStart = raw.indexOf('{');
    if (jsonStart < 0) return null;
    return JSON.parse(raw.slice(jsonStart));
  } catch (_) {
    return null;
  }
}

// Extracts individual ANMF frames into standalone single-frame WebP buffers
// (used as a zero-dependency fallback when older FFmpeg builds cannot decode animated WebP).
export function extractAnimatedWebpFrames(webpBuffer) {
  const chunks = parseWebpChunks(webpBuffer);
  const vp8x = chunks.find((c) => c.fourCC === 'VP8X');
  const canvasWidth = vp8x && vp8x.data.byteLength >= 10 ? read24LE(vp8x.data, 4) + 1 : 512;
  const canvasHeight = vp8x && vp8x.data.byteLength >= 10 ? read24LE(vp8x.data, 7) + 1 : 512;
  const frames = [];

  for (const chunk of chunks) {
    if (chunk.fourCC !== 'ANMF' || chunk.data.byteLength <= 16) continue;
    const x = read24LE(chunk.data, 0) * 2;
    const y = read24LE(chunk.data, 3) * 2;
    const width = read24LE(chunk.data, 6) + 1;
    const height = read24LE(chunk.data, 9) + 1;
    const durationMs = Math.max(read24LE(chunk.data, 12), 20);
    const flags = chunk.data[15];

    const subChunks = [];
    let offset = 16;
    while (offset + 8 <= chunk.data.byteLength) {
      const fourCC = chunk.data.toString('ascii', offset, offset + 4);
      const size = chunk.data.readUInt32LE(offset + 4);
      const start = offset + 8;
      const end = Math.min(start + size, chunk.data.byteLength);
      subChunks.push({ fourCC, data: chunk.data.subarray(start, end) });
      offset = start + size + (size & 1);
    }
    if (subChunks.length === 0) continue;

    let frameChunks = subChunks;
    if (subChunks.some((c) => c.fourCC === 'ALPH')) {
      const frameVp8x = Buffer.alloc(10);
      frameVp8x[0] = VP8X_FLAG_ALPHA;
      write24LE(frameVp8x, Math.max(width - 1, 0), 4);
      write24LE(frameVp8x, Math.max(height - 1, 0), 7);
      frameChunks = [{ fourCC: 'VP8X', data: frameVp8x }, ...subChunks];
    }

    frames.push({
      x,
      y,
      width,
      height,
      durationMs,
      dispose: Boolean(flags & 0x01),
      blend: !Boolean(flags & 0x02),
      webpBuffer: encodeWebpChunks(frameChunks),
    });
  }

  return { canvasWidth, canvasHeight, frames };
}
