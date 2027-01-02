import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { extractAnimatedWebpFrames, isAnimatedWebp } from './webp-exif.js';
import { sysLog } from './logger.js';

const execFileAsync = promisify(execFile);

// Reserve ~2–4 KB headroom below WhatsApp's limits so EXIF injection never exceeds limits
const STATIC_STICKER_MAX_BYTES = 98 * 1024;
const ANIMATED_STICKER_MAX_BYTES = 496 * 1024;
// Direct bot-sent 16–30s audio stickers use ~920 KB (within WhatsApp's ~800–950 KB bot tolerance
// under 1 MB) so 30s clips preserve smooth FPS and sharp detail instead of heavy macro-blocking.
export const LONG_AUDIO_STICKER_MAX_BYTES = 920 * 1024;
export const MAX_STICKER_DURATION_SECONDS = 15;
export const MAX_AUDIO_STICKER_DURATION_SECONDS = 30;
const FFMPEG_TIMEOUT_MS = 120_000;
const AUDIO_TAIL_PAD_SECONDS = 0.25;

const FONT_CANDIDATES = [
  process.env.STICKO_FONT_PATH,
  '/system/fonts/Roboto-Bold.ttf',
  '/system/fonts/DroidSans-Bold.ttf',
  '/system/fonts/Roboto-Regular.ttf',
  '/data/data/com.termux/files/usr/share/fonts/TTF/DejaVuSans-Bold.ttf',
  '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
  '/usr/share/fonts/TTF/DejaVuSans-Bold.ttf',
  '/usr/share/fonts/liberation/LiberationSans-Bold.ttf',
  '/usr/share/fonts/gnu-free/FreeSansBold.otf',
].filter(Boolean);

let cachedFontPath;

export async function createTempWorkDir() {
  return fs.promises.mkdtemp(path.join(os.tmpdir(), 'sticko-bot-'));
}

export async function cleanupDir(dirPath) {
  if (!dirPath) return;
  try {
    await fs.promises.rm(dirPath, { recursive: true, force: true });
  } catch (_) {}
}

async function runBin(bin, args, opts = {}) {
  return execFileAsync(bin, args, {
    timeout: FFMPEG_TIMEOUT_MS,
    maxBuffer: 16 * 1024 * 1024,
    ...opts,
  });
}

export function findAvailableFontPath() {
  if (cachedFontPath !== undefined) return cachedFontPath;
  for (const candidate of FONT_CANDIDATES) {
    try {
      if (fs.existsSync(candidate)) {
        cachedFontPath = candidate;
        return cachedFontPath;
      }
    } catch (_) {}
  }
  cachedFontPath = null;
  return null;
}

function parseFrameRateFraction(rateStr) {
  const raw = String(rateStr || '').trim();
  if (!raw || raw === '0/0') return 0;
  if (raw.includes('/')) {
    const [numStr, denStr] = raw.split('/');
    const num = Number(numStr);
    const den = Number(denStr);
    if (Number.isFinite(num) && Number.isFinite(den) && den > 0) {
      return num / den;
    }
    return 0;
  }
  const parsed = Number(raw);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 0;
}

export async function probeMediaInfo(filePath) {
  try {
    const { stdout } = await runBin('ffprobe', [
      '-v',
      'error',
      '-print_format',
      'json',
      '-show_format',
      '-show_streams',
      filePath,
    ]);
    const data = JSON.parse(String(stdout || '{}'));
    const videoStream = (data.streams || []).find((s) => s.codec_type === 'video');
    const audioStream = (data.streams || []).find((s) => s.codec_type === 'audio');
    const videoDuration = parseFloat(videoStream?.duration || '0');
    const audioDuration = parseFloat(audioStream?.duration || '0');
    const duration = parseFloat(data.format?.duration || videoStream?.duration || audioStream?.duration || '0');
    const avgFps = parseFrameRateFraction(videoStream?.avg_frame_rate);
    const rFps = parseFrameRateFraction(videoStream?.r_frame_rate);
    const fps = avgFps > 0 && avgFps <= 240 ? avgFps : (rFps > 0 && rFps <= 240 ? rFps : 0);
    return {
      duration: Number.isFinite(duration) && duration > 0 ? duration : 0,
      videoDuration: Number.isFinite(videoDuration) && videoDuration > 0 ? videoDuration : 0,
      audioDuration: Number.isFinite(audioDuration) && audioDuration > 0 ? audioDuration : 0,
      width: Number(videoStream?.width || 0),
      height: Number(videoStream?.height || 0),
      fps,
      nominalFps: rFps > 0 && rFps <= 240 ? rFps : 0,
      hasVideo: Boolean(videoStream),
      hasAudio: Boolean(audioStream),
    };
  } catch (_) {
    return {
      duration: 0,
      videoDuration: 0,
      audioDuration: 0,
      width: 0,
      height: 0,
      fps: 0,
      hasVideo: false,
      hasAudio: false,
    };
  }
}

export async function probeAudioDurationSeconds(
  filePath,
  fallbackSeconds = 5,
  maxSeconds = MAX_STICKER_DURATION_SECONDS,
  tailPadSeconds = 0,
) {
  const info = await probeMediaInfo(filePath);
  const raw = info.duration > 0 ? info.duration : fallbackSeconds;
  const effectiveRaw = tailPadSeconds > 0 ? Math.max(raw - tailPadSeconds, 0.1) : raw;
  const maxInt = Math.max(Math.ceil(Number(maxSeconds) || MAX_STICKER_DURATION_SECONDS), 1);
  return Math.min(Math.max(Math.ceil(effectiveRaw), 1), maxInt);
}

export async function convertToOpusBuffer(
  inputPath,
  workDir,
  maxSeconds = MAX_STICKER_DURATION_SECONDS,
  { tailPadSeconds = AUDIO_TAIL_PAD_SECONDS } = {},
) {
  const outPath = path.join(workDir, `sound_${Date.now()}_${Math.floor(Math.random() * 10000)}.ogg`);
  const clampedMax = Math.min(Math.max(Number(maxSeconds) || MAX_STICKER_DURATION_SECONDS, 0.5), 300);
  const safeTailPad = Math.min(Math.max(Number(tailPadSeconds) || 0, 0), 1);
  // Align audio timeline to t=0, trim real audio at exact `clampedMax` (matching video), then append
  // pure trailing silence cushion (250ms) so WhatsApp Opus teardown never clips the final word/beat
  // and audio never overruns the video cut.
  const trimEnd = Number(clampedMax.toFixed(3));
  const baseAudioFilter = `aresample=async=1:first_pts=0,atrim=0:${trimEnd},asetpts=PTS-STARTPTS`;
  const audioFilter =
    safeTailPad > 0
      ? `${baseAudioFilter},apad=pad_dur=${safeTailPad}`
      : baseAudioFilter;
  const encodeLimit = Number((clampedMax + safeTailPad).toFixed(3));
  await runBin('ffmpeg', [
    '-y',
    '-i',
    inputPath,
    '-vn',
    '-map',
    '0:a:0',
    '-map_metadata',
    '-1',
    '-t',
    String(encodeLimit),
    '-af',
    audioFilter,
    '-c:a',
    'libopus',
    '-application',
    'audio',
    '-ac',
    '1',
    '-ar',
    '48000',
    '-b:a',
    '48k',
    '-vbr',
    'on',
    '-page_duration',
    '20000',
    '-avoid_negative_ts',
    'make_zero',
    '-f',
    'ogg',
    outPath,
  ]);
  const buf = await fs.promises.readFile(outPath);
  // Verify valid OggS container header ('OggS' = 0x4F 0x67 0x67 0x53) & non-empty payload
  if (
    buf.byteLength < 120 ||
    buf[0] !== 0x4f ||
    buf[1] !== 0x67 ||
    buf[2] !== 0x67 ||
    buf[3] !== 0x53
  ) {
    throw new Error('Hasil konversi audio Ogg Opus kosong atau tidak valid.');
  }
  const actualSeconds = await probeAudioDurationSeconds(
    outPath,
    clampedMax,
    clampedMax,
    safeTailPad,
  );
  return { opusBuffer: buf, actualSeconds, outPath };
}

export async function generateAudioWaveform(audioPath, bars = 64) {
  try {
    const { stdout } = await runBin(
      'ffmpeg',
      ['-v', 'error', '-i', audioPath, '-ac', '1', '-ar', '4000', '-f', 's16le', 'pipe:1'],
      { encoding: 'buffer', maxBuffer: 24 * 1024 * 1024 },
    );
    const totalSamples = Math.floor(stdout.byteLength / 2);
    if (totalSamples < bars) return undefined;

    const bucketSize = Math.floor(totalSamples / bars);
    const rawValues = new Array(bars);
    let maxPeak = 1;

    for (let i = 0; i < bars; i++) {
      let sum = 0;
      const start = i * bucketSize;
      const end = i === bars - 1 ? totalSamples : start + bucketSize;
      for (let s = start; s < end; s++) {
        sum += Math.abs(stdout.readInt16LE(s * 2));
      }
      const avg = sum / Math.max(end - start, 1);
      rawValues[i] = avg;
      if (avg > maxPeak) maxPeak = avg;
    }

    return Buffer.from(
      rawValues.map((v) => Math.min(100, Math.max(6, Math.round((v / maxPeak) * 100)))),
    );
  } catch (_) {
    return undefined;
  }
}

export async function convertMediaToVoiceNote(inputPath, workDir, maxSeconds = 300) {
  const { opusBuffer, actualSeconds, outPath } = await convertToOpusBuffer(
    inputPath,
    workDir,
    maxSeconds,
    { tailPadSeconds: 0 },
  );
  const waveform = await generateAudioWaveform(outPath, 64);
  return { opusBuffer, actualSeconds, waveform };
}

export async function convertMediaToMp3(inputPath, workDir, maxSeconds = 600) {
  const outPath = path.join(workDir, `audio_${Date.now()}.mp3`);
  await runBin('ffmpeg', [
    '-y',
    '-i',
    inputPath,
    '-vn',
    '-map',
    '0:a:0',
    '-map_metadata',
    '-1',
    '-t',
    String(maxSeconds),
    '-c:a',
    'libmp3lame',
    '-b:a',
    '128k',
    '-ar',
    '44100',
    outPath,
  ]);
  const mp3Buffer = await fs.promises.readFile(outPath);
  if (mp3Buffer.byteLength < 256) {
    throw new Error('Hasil ekstraksi MP3 kosong atau tidak memiliki trek audio.');
  }
  const actualSeconds = await probeAudioDurationSeconds(outPath, 5, maxSeconds);
  return { mp3Buffer, actualSeconds };
}

export async function convertImageToStaticWebpBuffer(inputPath, workDir) {
  const qualities = [80, 65, 50, 35, 22];
  const vf = 'scale=512:512:force_original_aspect_ratio=decrease,format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000';
  let lastBuf = null;

  for (const q of qualities) {
    const outPath = path.join(workDir, `static_${q}_${Date.now()}.webp`);
    await runBin('ffmpeg', [
      '-y',
      '-i',
      inputPath,
      '-frames:v',
      '1',
      '-vf',
      vf,
      '-vcodec',
      'libwebp',
      '-lossless',
      '0',
      '-compression_level',
      '6',
      '-q:v',
      String(q),
      outPath,
    ]);
    lastBuf = await fs.promises.readFile(outPath);
    if (lastBuf.byteLength <= STATIC_STICKER_MAX_BYTES) {
      return lastBuf;
    }
  }
  return lastBuf;
}

// Prefer FFmpeg's `libwebp` encoder over `libwebp_anim` for animated stickers:
// FFmpeg's `libwebp_anim` wrapper ignores `-g` (GOP) and leaves kmax=INT_MAX, causing severe
// inter-frame delta smearing (-12 to -22 dB PSNR collapse) at smooth 24-30 FPS under 500 KB.
// `libwebp` writes clean independent VP8 frames (zero ghosting drift) so 20-30 FPS stays crisp.
let preferredAnimatedWebpCodec = null;
let img2webpAvailable = null;

async function resolveAnimatedWebpCodec() {
  if (preferredAnimatedWebpCodec) return preferredAnimatedWebpCodec;
  try {
    const { stdout } = await runBin('ffmpeg', ['-hide_banner', '-encoders']);
    const list = String(stdout || '');
    preferredAnimatedWebpCodec = /\blibwebp\b/.test(list)
      ? 'libwebp'
      : list.includes('libwebp_anim')
        ? 'libwebp_anim'
        : 'libwebp';
  } catch (_) {
    preferredAnimatedWebpCodec = 'libwebp';
  }
  return preferredAnimatedWebpCodec;
}

// Optional `img2webp` (paket `libwebp`) hanya menyimpan bagian frame yang berubah. Pada video berlatar
// diam hasilnya bisa 3x+ lebih kecil, sehingga stiker 30 detik bisa memakai FPS/detail lebih tinggi.
async function hasImg2Webp() {
  if (img2webpAvailable !== null) return img2webpAvailable;
  try {
    await runBin('img2webp', ['-version']);
    img2webpAvailable = true;
  } catch (_) {
    img2webpAvailable = false;
  }
  return img2webpAvailable;
}

// FFmpeg's `webp` muxer with `-vcodec libwebp` emits full-canvas ANMF frames with flags=0x00
// (alpha-blend over previous frame). Setting bit 1 (0x02 = NO_BLEND / overwrite) prevents ghost
// trails on moving transparent GIFs/WebMs while keeping opaque videos 100% identical (0 extra bytes).
export function patchAnimatedWebpNoBlendFlags(webpBuffer) {
  if (!Buffer.isBuffer(webpBuffer) || webpBuffer.byteLength < 28) return webpBuffer;
  if (webpBuffer.toString('ascii', 0, 4) !== 'RIFF' || webpBuffer.toString('ascii', 8, 12) !== 'WEBP') {
    return webpBuffer;
  }
  const out = Buffer.from(webpBuffer);
  let offset = 12;
  while (offset + 8 <= out.byteLength) {
    const fourcc = out.toString('ascii', offset, offset + 4);
    const size = out.readUInt32LE(offset + 4);
    if (fourcc === 'ANMF' && size >= 16 && offset + 24 <= out.byteLength) {
      out[offset + 8 + 15] = (out[offset + 8 + 15] & 0xfe) | 0x02;
    }
    offset += 8 + size + (size & 1);
  }
  return out;
}

function resolveTargetStickerFps(sourceFps) {
  if (!Number.isFinite(sourceFps) || sourceFps <= 0) return 24;
  // Di atas 30 FPS dibagi bilangan bulat (60->30, 50->25, 48->24) agar jarak antar frame tetap rata.
  const divisor = Math.max(1, Math.ceil(sourceFps / 30.5));
  return Math.max(8, Math.min(Number((sourceFps / divisor).toFixed(3)), 30));
}

function buildStickerVideoFilter({ fps, scale, isFullSquare, denoise = false }) {
  // Always preserve full 512px display size (never shrink into a small floating box with thick padding).
  // Use `fps=...:start_time=0:round=near` so video PTS starts at exact t=0 matching audio `first_pts=0`,
  // and `bgra`/`rgba` + `accurate_rnd+full_chroma_int` so BT.709 videos never suffer BT.601 color shift.
  const fpsFilter = `fps=${fps}:start_time=0:round=near`;
  const crispFlags = 'lanczos+accurate_rnd+full_chroma_int';
  // Resolusi internal kecil memakai bilinear: tepi lebih halus, file lebih kecil.
  const softUpFlags = `${scale < 384 ? 'bilinear' : 'bicubic'}+accurate_rnd+full_chroma_int`;
  const cleanFilter = denoise ? ',hqdn3d=1.5:1.2:2.5:2' : '';
  if (isFullSquare) {
    return scale >= 512
      ? `${fpsFilter},scale=512:512:flags=${crispFlags}${cleanFilter},format=bgra`
      : `${fpsFilter},scale=${scale}:${scale}:flags=area${cleanFilter},scale=512:512:flags=${softUpFlags},format=bgra`;
  }
  return scale >= 512
    ? `${fpsFilter},scale=512:512:force_original_aspect_ratio=decrease:flags=${crispFlags}${cleanFilter},format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000`
    : `${fpsFilter},scale=${scale}:${scale}:force_original_aspect_ratio=decrease:flags=area${cleanFilter},scale=512:512:force_original_aspect_ratio=decrease:flags=${softUpFlags},format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000`;
}

async function encodeAnimatedStickerWithImg2Webp({
  inputPath,
  workDir,
  fps,
  scale,
  q,
  isFullSquare,
  denoise,
  maxSeconds,
}) {
  const framesDir = await fs.promises.mkdtemp(path.join(workDir, 'i2w_'));
  try {
    const vf = buildStickerVideoFilter({ fps, scale, isFullSquare, denoise });
    await runBin('ffmpeg', [
      '-y', '-i', inputPath, '-an', '-t', String(maxSeconds), '-vf', vf,
      path.join(framesDir, 'f_%05d.png'),
    ]);
    const files = (await fs.promises.readdir(framesDir)).filter((f) => f.endsWith('.png')).sort();
    // Durasi dibulatkan secara kumulatif: `Math.round(1000 / fps)` yang sama untuk semua frame
    // membuat video bergeser dari audio (mis. 24 FPS x 30 detik = 30,24 detik).
    const frameArgs = files.flatMap((file, i) => [
      '-d',
      String(Math.round(((i + 1) * 1000) / fps) - Math.round((i * 1000) / fps)),
      file,
    ]);
    const outPath = path.join(framesDir, 'out.webp');
    await runBin(
      'img2webp',
      ['-loop', '0', '-kmin', '9', '-kmax', '16', '-lossy', '-q', String(q), '-m', '4',
        ...frameArgs, '-o', outPath],
      { cwd: framesDir },
    );
    return await fs.promises.readFile(outPath);
  } finally {
    await cleanupDir(framesDir);
  }
}

async function encodeAnimatedStickerPass({
  inputPath,
  workDir,
  codec,
  fps,
  scale,
  q,
  compressionLevel = 6,
  preset = 'picture',
  isFullSquare = false,
  denoise = false,
  maxSeconds = MAX_STICKER_DURATION_SECONDS,
}) {
  const outPath = path.join(
    workDir,
    `sticker_${Math.round(fps)}fps_${scale}_${q}_${Date.now()}_${Math.floor(Math.random() * 1000)}.webp`,
  );
  const vf = buildStickerVideoFilter({ fps, scale, isFullSquare, denoise });

  await runBin('ffmpeg', [
    '-y',
    '-i',
    inputPath,
    '-an',
    '-t',
    String(maxSeconds),
    '-vf',
    vf,
    '-vcodec',
    codec,
    '-lossless',
    '0',
    '-compression_level',
    String(compressionLevel),
    '-q:v',
    String(q),
    '-loop',
    '0',
    '-preset',
    preset,
    outPath,
  ]);
  const rawBuf = await fs.promises.readFile(outPath);
  return codec === 'libwebp' ? patchAnimatedWebpNoBlendFlags(rawBuf) : rawBuf;
}

// Empirical single-frame `libwebp` VP8 size sensitivity is ~0.82% per quality point across q=16..75
// (with zero inter-frame ghosting drift, so q=20..45 still stays crisp at 27-37 dB PSNR).
function estimateWebpQualityForBudget(measuredBytes, measuredQ, targetBytes, minQ = 18, maxQ = 75) {
  if (!Number.isFinite(measuredBytes) || measuredBytes <= targetBytes) {
    return Math.min(maxQ, Math.max(minQ, Math.round(measuredQ)));
  }
  const neededReduction = (measuredBytes - targetBytes) / measuredBytes;
  const est = Math.round(measuredQ - neededReduction / 0.0082);
  return Math.min(maxQ, Math.max(minQ, est));
}

// Tangga kualitas stiker audio, urut dari yang terbesar ke terkecil.
// `div` = pembagi FPS sumber. Hanya bilangan bulat, supaya gerakan tidak tersendat (judder):
// sumber 30 FPS -> 30 / 15 / 10, sumber 25 FPS -> 25 / 12,5.
// `scale` = resolusi internal sebelum di-upscale lagi ke kanvas 512x512.
const AUDIO_STICKER_LADDER = [
  { div: 1, scale: 512, q: 70 },
  { div: 1, scale: 512, q: 55 },
  { div: 1, scale: 512, q: 40 },
  // Setengah FPS: pertahankan resolusi penuh 512 selama mungkin (teks dan tepi tetap tajam).
  { div: 2, scale: 512, q: 60 },
  { div: 2, scale: 512, q: 45 },
  { div: 2, scale: 512, q: 35 },
  { div: 2, scale: 512, q: 28 },
  { div: 2, scale: 512, q: 22 },
  { div: 2, scale: 512, q: 17 },
  { div: 2, scale: 512, q: 13 },
  { div: 2, scale: 512, q: 10 },
  { div: 2, scale: 512, q: 7 },
  { div: 2, scale: 384, q: 9 },
  { div: 2, scale: 320, q: 9 },
  { div: 2, scale: 256, q: 10 },
  // Darurat: klip sangat padat yang tidak muat pada setengah FPS.
  { div: 3, scale: 384, q: 10 },
  { div: 3, scale: 256, q: 10 },
  { div: 3, scale: 192, q: 8 },
  { div: 3, scale: 160, q: 5 },
  { div: 3, scale: 128, q: 2 },
];

// Binary search anak tangga terbaik yang muat (sekitar 4-5 kali encode).
async function searchLadder(encode, { baseFps, targetMaxBytes }) {
  let low = 0;
  let high = AUDIO_STICKER_LADDER.length - 1;
  let fitted = null;
  let smallest = null;

  while (low <= high) {
    const mid = Math.floor((low + high) / 2);
    const { div, scale, q } = AUDIO_STICKER_LADDER[mid];
    // Jangan turun di bawah 10 FPS walau sumbernya sudah ber-FPS rendah.
    const fps = Math.max(Number((baseFps / div).toFixed(3)), Math.min(baseFps, 10));
    const buf = await encode({ fps, scale, q });
    if (!smallest || buf.byteLength < smallest.byteLength) smallest = buf;
    if (buf.byteLength <= targetMaxBytes) {
      fitted = buf;
      high = mid - 1;
    } else {
      low = mid + 1;
    }
  }
  return { fitted, smallest };
}

// Decode + perkecil sumber (mis. 4K) SEKALI ke file lossless 512px, lalu semua percobaan memakainya.
async function createStickerProxy({ inputPath, workDir, baseFps, targetSeconds }) {
  const proxyPath = path.join(workDir, `proxy_${Date.now()}.mkv`);
  try {
    await runBin('ffmpeg', [
      '-y', '-i', inputPath, '-an', '-t', String(targetSeconds),
      '-vf',
      `fps=${baseFps}:start_time=0:round=near,scale=512:512:force_original_aspect_ratio=decrease:flags=lanczos+accurate_rnd+full_chroma_int,format=bgra,tpad=stop_mode=clone:stop_duration=${targetSeconds}`,
      '-c:v', 'ffv1', proxyPath,
    ]);
    return proxyPath;
  } catch (err) {
    sysLog.warn(`Proxy stiker gagal, memakai file asli: ${err?.message || err}`);
    return inputPath;
  }
}

async function fitAudioSticker({ codec, baseFps, targetMaxBytes, ...source }) {
  const inputPath = await createStickerProxy({ ...source, baseFps });
  const input = { ...source, inputPath, maxSeconds: source.targetSeconds };
  const options = { baseFps, targetMaxBytes };

  // `img2webp` jauh lebih hemat (sekitar 1,6x pada video asli), jadi jadi pilihan utama.
  if (await hasImg2Webp()) {
    try {
      const { fitted } = await searchLadder(
        (rung) => encodeAnimatedStickerWithImg2Webp({ ...input, ...rung }),
        options,
      );
      if (fitted) return fitted;
    } catch (err) {
      sysLog.warn(`img2webp gagal, memakai FFmpeg: ${err?.message || err}`);
    }
  } else {
    sysLog.warn('img2webp tidak ditemukan (pkg install libwebp): kualitas stiker audio turun jauh.');
  }

  const { fitted, smallest } = await searchLadder(
    (rung) => encodeAnimatedStickerPass({ ...input, ...rung, codec, compressionLevel: 4 }),
    options,
  );
  return fitted || smallest;
}

// Prioritizes smooth high FPS with clean independent `libwebp` frames (full 512px, zero ghosting
// drift, accurate BT.709->RGB colors): stiker biasa tetap di bawah 500 KB (496 KB raw), sedangkan
// stiker audio (berapapun durasinya) memakai ~920 KB lewat AUDIO_STICKER_LADDER.
export async function convertVideoToAnimatedWebpBuffer(
  inputPath,
  workDir,
  {
    maxSeconds = MAX_STICKER_DURATION_SECONDS,
    maxBytes,
    // WAJIB `true` untuk stiker audio yang `maxSeconds`-nya <= 15.
    audioSticker = Number(maxSeconds) > MAX_STICKER_DURATION_SECONDS,
  } = {},
) {
  const clampedMaxSeconds = Math.min(
    Math.max(Number(maxSeconds) || MAX_STICKER_DURATION_SECONDS, 0.5),
    MAX_AUDIO_STICKER_DURATION_SECONDS,
  );
  const [info, codec] = await Promise.all([
    probeMediaInfo(inputPath),
    resolveAnimatedWebpCodec(),
  ]);
  // Video unduhan sering punya FPS rata-rata ganjil (mis. 29,14 padahal 30). Memakai angka itu
  // membuat frame terlewat berkala, jadi pakai FPS nominal bila selisihnya kecil.
  const isNearNominal = info.nominalFps > 0 && Math.abs(info.nominalFps - info.fps) < info.nominalFps * 0.1;
  const baseFps = resolveTargetStickerFps(isNearNominal ? info.nominalFps : info.fps);
  const rawVideoDuration = info.videoDuration > 0 ? info.videoDuration : info.duration;
  const effectiveDuration =
    rawVideoDuration > 0 ? Math.min(rawVideoDuration, clampedMaxSeconds) : clampedMaxSeconds;
  const useAudioBudget = audioSticker || effectiveDuration > MAX_STICKER_DURATION_SECONDS + 0.5;
  const targetMaxBytes =
    Number.isFinite(Number(maxBytes)) && Number(maxBytes) > 0
      ? Math.round(Number(maxBytes))
      : useAudioBudget
        ? LONG_AUDIO_STICKER_MAX_BYTES
        : ANIMATED_STICKER_MAX_BYTES;
  const aspect = info.width > 0 && info.height > 0 ? info.width / info.height : 0;
  const isFullSquare = aspect >= 0.96 && aspect <= 1.04;
  const safeTargetBytes = Math.floor(targetMaxBytes * 0.965);

  if (useAudioBudget) {
    // Animasi harus sepanjang audionya (termasuk jeda hening di akhir dari `convertToOpusBuffer`),
    // kalau tidak, gambar mengulang dari awal sementara suara masih berjalan.
    const longest = Math.max(rawVideoDuration, info.audioDuration) || clampedMaxSeconds;
    const targetSeconds = Number(
      (Math.min(longest, clampedMaxSeconds) + (info.hasAudio ? AUDIO_TAIL_PAD_SECONDS : 0)).toFixed(3),
    );
    return fitAudioSticker({
      targetSeconds,
      inputPath,
      workDir,
      codec,
      baseFps,
      targetMaxBytes,
      isFullSquare,
      maxSeconds: clampedMaxSeconds,
    });
  }

  let bestBuf = null;
  const triedKeys = new Set();

  const runPass = async (fps, scale, q) => {
    const roundedFps = Number(fps.toFixed(2));
    const key = `${roundedFps}_${scale}_${q}`;
    if (triedKeys.has(key)) return null;
    triedKeys.add(key);

    const buf = await encodeAnimatedStickerPass({
      inputPath,
      workDir,
      codec,
      fps: roundedFps,
      scale,
      q,
      isFullSquare,
      maxSeconds: clampedMaxSeconds,
    });
    if (!bestBuf || buf.byteLength < bestBuf.byteLength) {
      bestBuf = buf;
    }
    return buf;
  };

  // Pass 1: native FPS at full 512px, so clean clips finish in one pass.
  const probeFps = baseFps;
  const probeQ = 75;
  const probeBuf = await runPass(probeFps, 512, probeQ);
  if (probeBuf.byteLength <= targetMaxBytes) {
    return probeBuf;
  }

  const overshoot = probeBuf.byteLength / targetMaxBytes;
  const smoothFpsTiers = [24, 20, 18, 15].filter((f) => f < probeFps);

  // Stage 1: Keep probe FPS at full crisp 512px (zero downscale blur) whenever quality scaling can fit.
  const stage1MaxOvershoot = smoothFpsTiers.length === 0 ? 2.1 : 1.85;
  if (overshoot <= stage1MaxOvershoot) {
    const q1 = estimateWebpQualityForBudget(probeBuf.byteLength, probeQ, safeTargetBytes, 20, 68);
    const buf1 = await runPass(probeFps, 512, q1);
    if (buf1 && buf1.byteLength <= targetMaxBytes) return buf1;

    if (buf1 && buf1.byteLength <= targetMaxBytes * 1.15 && q1 > 18) {
      const qTrim = Math.max(
        18,
        Math.min(q1 - 4, estimateWebpQualityForBudget(buf1.byteLength, q1, safeTargetBytes, 18, q1 - 4) - 2),
      );
      const buf2 = await runPass(probeFps, 512, qTrim);
      if (buf2 && buf2.byteLength <= targetMaxBytes) return buf2;
    }
  }

  // Stage 2: Smooth FPS ladder at full crisp 512px before any resolution downscale.
  // Compute dynamic compression gain from `probeQ` down to clean q=20 (~0.82% per quality point).
  const q20Ratio = Math.max(0.55, 1 - Math.max(probeQ - 20, 0) * 0.0082);
  const predictedFps = (probeFps * safeTargetBytes) / (probeBuf.byteLength * q20Ratio);
  let started = false;
  for (let i = 0; i < smoothFpsTiers.length; i++) {
    const fps = smoothFpsTiers[i];
    const isLastTier = i === smoothFpsTiers.length - 1;
    if (!started && fps > predictedFps * 1.18 && !isLastTier) {
      continue;
    }
    started = true;

    const estProbeBytes = probeBuf.byteLength * (fps / probeFps);
    const qTry = estimateWebpQualityForBudget(estProbeBytes, probeQ, safeTargetBytes, 20, 72);
    const buf = await runPass(fps, 512, qTry);
    if (buf && buf.byteLength <= targetMaxBytes) return buf;

    if (buf && buf.byteLength <= targetMaxBytes * 1.18 && qTry > 16) {
      const qTrim = Math.max(
        16,
        Math.min(qTry - 4, estimateWebpQualityForBudget(buf.byteLength, qTry, safeTargetBytes, 16, qTry - 4) - 2),
      );
      const bufTrim = await runPass(fps, 512, qTrim);
      if (bufTrim && bufTrim.byteLength <= targetMaxBytes) return bufTrim;
    }
  }

  // Stage 3: Dense high-motion clips.
  const stage3Plans = [
    { fps: Math.min(baseFps, 20), scale: 416, q: 26 },
    { fps: Math.min(baseFps, 18), scale: 416, q: 24 },
    { fps: Math.min(baseFps, 18), scale: 368, q: 20 },
    { fps: Math.min(baseFps, 15), scale: 416, q: 24 },
    { fps: Math.min(baseFps, 15), scale: 368, q: 18 },
    { fps: Math.min(baseFps, 12), scale: 384, q: 22 },
    { fps: Math.min(baseFps, 12), scale: 320, q: 16 },
    { fps: Math.min(baseFps, 10), scale: 320, q: 15 },
    { fps: Math.min(baseFps, 8), scale: 288, q: 14 },
    { fps: Math.min(baseFps, 8), scale: 256, q: 10 },
  ];
  for (const plan of stage3Plans) {
    const buf = await runPass(plan.fps, plan.scale, plan.q);
    if (buf && buf.byteLength <= targetMaxBytes) return buf;
  }

  return bestBuf;
}

export async function generateJpegThumbnail(inputPath, workDir, maxDim = 160) {
  try {
    const thumbPath = path.join(workDir, `thumb_${Date.now()}.jpg`);
    // Flatten alpha onto white before MJPEG encode so transparent stickers never produce black/broken thumbnails
    await runBin('ffmpeg', [
      '-y',
      '-i',
      inputPath,
      '-frames:v',
      '1',
      '-filter_complex',
      `[0:v]scale=${maxDim}:${maxDim}:force_original_aspect_ratio=decrease,format=rgba,split[a][b];[a]drawbox=color=white:t=fill[bg];[bg][b]overlay=0:0,format=yuvj420p`,
      '-q:v',
      '8',
      thumbPath,
    ]);
    return await fs.promises.readFile(thumbPath);
  } catch (_) {
    return undefined;
  }
}

const bannerImageCache = new Map();

// Loads a local `.webp` banner and transcodes it once into WhatsApp-compatible `image/jpeg`
// (WhatsApp `imageMessage` with caption reliably renders JPEG, whereas raw `image/webp` is reserved for stickers).
export async function loadBannerImageForWhatsApp(bannerWebpPath) {
  if (!bannerWebpPath || !fs.existsSync(bannerWebpPath)) return null;
  if (bannerImageCache.has(bannerWebpPath)) {
    return bannerImageCache.get(bannerWebpPath);
  }

  let workDir = null;
  try {
    workDir = await createTempWorkDir();
    const outJpgPath = path.join(workDir, 'banner.jpg');
    await runBin('ffmpeg', [
      '-y',
      '-i',
      bannerWebpPath,
      '-frames:v',
      '1',
      '-q:v',
      '3',
      outJpgPath,
    ]);
    const buffer = await fs.promises.readFile(outJpgPath);
    const info = await probeMediaInfo(outJpgPath);
    const jpegThumbnail = await generateJpegThumbnail(outJpgPath, workDir, 320);
    const cached = {
      buffer,
      mimetype: 'image/jpeg',
      width: info.width || 3840,
      height: info.height || 2160,
      jpegThumbnail,
    };
    bannerImageCache.set(bannerWebpPath, cached);
    return cached;
  } catch (err) {
    sysLog.warn(`Banner gagal dimuat: ${err?.message || err}`);
    return null;
  } finally {
    await cleanupDir(workDir);
  }
}

export async function convertWebpToPng(webpBuffer, workDir) {
  const inputPath = path.join(workDir, `in_${Date.now()}.webp`);
  const outPath = path.join(workDir, `out_${Date.now()}.png`);
  await fs.promises.writeFile(inputPath, webpBuffer);

  try {
    await runBin('ffmpeg', ['-y', '-i', inputPath, '-frames:v', '1', outPath]);
  } catch (_) {
    // Older FFmpeg builds cannot decode animated WebP directly: extract frame 0 via RIFF parser
    const { frames } = extractAnimatedWebpFrames(webpBuffer);
    if (frames.length === 0) {
      throw new Error('Gagal mendekode file stiker WebP menjadi gambar PNG.');
    }
    const frame0Path = path.join(workDir, 'frame0.webp');
    await fs.promises.writeFile(frame0Path, frames[0].webpBuffer);
    await runBin('ffmpeg', ['-y', '-i', frame0Path, '-frames:v', '1', outPath]);
  }

  const pngBuffer = await fs.promises.readFile(outPath);
  const info = await probeMediaInfo(outPath);
  const jpegThumbnail = await generateJpegThumbnail(outPath, workDir);
  return {
    pngBuffer,
    width: info.width || 512,
    height: info.height || 512,
    jpegThumbnail,
  };
}

async function encodeImageSequenceToMp4(concatFilePath, outPath) {
  await runBin('ffmpeg', [
    '-y',
    '-f',
    'concat',
    '-safe',
    '0',
    '-i',
    concatFilePath,
    '-vf',
    'scale=trunc(iw/2)*2:trunc(ih/2)*2',
    '-pix_fmt',
    'yuv420p',
    '-movflags',
    '+faststart',
    '-an',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '23',
    outPath,
  ]);
}

export async function convertWebpToMp4(webpBuffer, workDir) {
  const inputPath = path.join(workDir, `anim_${Date.now()}.webp`);
  const outPath = path.join(workDir, `anim_${Date.now()}.mp4`);
  await fs.promises.writeFile(inputPath, webpBuffer);

  const animated = isAnimatedWebp(webpBuffer);
  let converted = false;

  if (!animated) {
    // Turn static sticker into a clean 2-second MP4 so `!tovid` never fails on static stickers
    await runBin('ffmpeg', [
      '-y',
      '-loop',
      '1',
      '-i',
      inputPath,
      '-t',
      '2',
      '-vf',
      'scale=trunc(iw/2)*2:trunc(ih/2)*2',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      '-an',
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '23',
      outPath,
    ]);
    converted = true;
  }

  // Stage 1: Direct FFmpeg animated WebP decode (works on modern FFmpeg 8+/9+)
  if (!converted) {
    try {
      await runBin('ffmpeg', [
        '-y',
        '-i',
        inputPath,
        '-vf',
        'scale=trunc(iw/2)*2:trunc(ih/2)*2',
        '-pix_fmt',
        'yuv420p',
        '-movflags',
        '+faststart',
        '-an',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '23',
        outPath,
      ]);
      const stat = await fs.promises.stat(outPath).catch(() => null);
      if (stat && stat.size > 512) converted = true;
    } catch (_) {}
  }

  // Stage 2: libwebp `anim_dump` (fully composited PNG frames) + RIFF frame durations
  if (!converted) {
    try {
      const framesDir = path.join(workDir, 'anim_dump_frames');
      await fs.promises.mkdir(framesDir, { recursive: true });
      await runBin('anim_dump', ['-folder', framesDir, '-prefix', 'f_', inputPath]);
      const dumped = (await fs.promises.readdir(framesDir))
        .filter((f) => f.endsWith('.png'))
        .sort();
      if (dumped.length > 0) {
        const { frames } = extractAnimatedWebpFrames(webpBuffer);
        const lines = [];
        for (let i = 0; i < dumped.length; i++) {
          const full = path.join(framesDir, dumped[i]).replace(/'/g, "'\\''");
          const durSec = ((frames[i]?.durationMs || 80) / 1000).toFixed(3);
          lines.push(`file '${full}'`, `duration ${durSec}`);
        }
        const lastFull = path.join(framesDir, dumped[dumped.length - 1]).replace(/'/g, "'\\''");
        lines.push(`file '${lastFull}'`);
        const concatPath = path.join(workDir, 'anim_dump.txt');
        await fs.promises.writeFile(concatPath, lines.join('\n') + '\n');
        await encodeImageSequenceToMp4(concatPath, outPath);
        converted = true;
      }
    } catch (_) {}
  }

  // Stage 3: ImageMagick (`magick` / `convert`) -> GIF -> FFmpeg MP4
  if (!converted) {
    for (const bin of ['magick', 'convert']) {
      try {
        const gifPath = path.join(workDir, 'fallback.gif');
        await runBin(bin, [inputPath, gifPath]);
        await runBin('ffmpeg', [
          '-y',
          '-i',
          gifPath,
          '-vf',
          'scale=trunc(iw/2)*2:trunc(ih/2)*2',
          '-pix_fmt',
          'yuv420p',
          '-movflags',
          '+faststart',
          '-an',
          '-c:v',
          'libx264',
          '-preset',
          'veryfast',
          '-crf',
          '23',
          outPath,
        ]);
        converted = true;
        break;
      } catch (_) {}
    }
  }

  // Stage 4: Pure-Node RIFF ANMF extraction -> single-frame WebP -> FFmpeg concat
  // shortcut: sub-frame delta stickers without `libwebp` or modern FFmpeg render individual frames; install `pkg install libwebp` on older Termux FFmpeg for full delta compositing.
  if (!converted) {
    const { frames } = extractAnimatedWebpFrames(webpBuffer);
    if (frames.length === 0) {
      throw new Error('FFmpeg di perangkat ini belum mendukung decode stiker animasi. Jalankan: pkg install libwebp');
    }
    const framesDir = path.join(workDir, 'riff_frames');
    await fs.promises.mkdir(framesDir, { recursive: true });
    const lines = [];
    for (let i = 0; i < frames.length; i++) {
      const fWebp = path.join(framesDir, `f_${String(i).padStart(4, '0')}.webp`);
      const fPng = path.join(framesDir, `f_${String(i).padStart(4, '0')}.png`);
      await fs.promises.writeFile(fWebp, frames[i].webpBuffer);
      await runBin('ffmpeg', [
        '-y',
        '-i',
        fWebp,
        '-frames:v',
        '1',
        '-vf',
        'scale=512:512:force_original_aspect_ratio=decrease,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=black',
        fPng,
      ]);
      const full = fPng.replace(/'/g, "'\\''");
      lines.push(`file '${full}'`, `duration ${(frames[i].durationMs / 1000).toFixed(3)}`);
    }
    const lastFull = path
      .join(framesDir, `f_${String(frames.length - 1).padStart(4, '0')}.png`)
      .replace(/'/g, "'\\''");
    lines.push(`file '${lastFull}'`);
    const concatPath = path.join(workDir, 'riff_concat.txt');
    await fs.promises.writeFile(concatPath, lines.join('\n') + '\n');
    await encodeImageSequenceToMp4(concatPath, outPath);
    converted = true;
  }

  const mp4Buffer = await fs.promises.readFile(outPath);
  const info = await probeMediaInfo(outPath);
  const jpegThumbnail = await generateJpegThumbnail(outPath, workDir);
  return {
    mp4Buffer,
    seconds: Math.max(Math.ceil(info.duration || 2), 1),
    width: info.width || 512,
    height: info.height || 512,
    jpegThumbnail,
  };
}

function wrapMemeText(rawText, maxCharsPerLine = 16) {
  const cleaned = String(rawText || '').replace(/\s+/g, ' ').trim().toUpperCase();
  if (!cleaned) return '';
  const words = cleaned.split(' ');
  const lines = [];
  let current = '';

  for (const word of words) {
    if (!current) {
      current = word;
    } else if ((current + ' ' + word).length <= maxCharsPerLine) {
      current += ' ' + word;
    } else {
      lines.push(current);
      current = word;
    }
    if (lines.length >= 3) break;
  }
  if (current && lines.length < 3) lines.push(current);
  return lines.join('\n');
}

function escapeFilterPath(filePath) {
  return filePath.replace(/\\/g, '/').replace(/:/g, '\\:').replace(/'/g, "\\'");
}

export async function createStickerMemeWebpBuffer(inputPath, workDir, { topText = '', bottomText = '' }) {
  const topWrapped = wrapMemeText(topText, 16);
  const bottomWrapped = wrapMemeText(bottomText, 16);
  if (!topWrapped && !bottomWrapped) {
    throw new Error('Teks meme tidak boleh kosong.');
  }

  const fontPath = findAvailableFontPath();
  const fontArg = fontPath ? `fontfile='${escapeFilterPath(fontPath)}':` : '';
  const filters = [
    'scale=512:512:force_original_aspect_ratio=decrease',
    'format=rgba',
    'pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000',
  ];

  const calcFontSize = (wrapped) => {
    const longest = Math.max(...wrapped.split('\n').map((l) => l.length));
    if (longest > 15) return 36;
    if (longest > 11) return 42;
    return 48;
  };

  // Draw one filter per wrapped line so horizontal centering works across all FFmpeg versions
  // (avoids `text_align=C` which is unavailable on older FFmpeg < 6.1 builds).
  if (topWrapped) {
    const topLines = topWrapped.split('\n');
    const fontSize = calcFontSize(topWrapped);
    const lineStep = Math.round(fontSize * 1.15);
    for (let i = 0; i < topLines.length; i++) {
      const lineFile = path.join(workDir, `meme_top_${i}.txt`);
      await fs.promises.writeFile(lineFile, topLines[i], 'utf8');
      const yPos = 18 + i * lineStep;
      filters.push(
        `drawtext=${fontArg}textfile='${escapeFilterPath(lineFile)}':expansion=none:fontcolor=white:fontsize=${fontSize}:borderw=5:bordercolor=black:x=(w-text_w)/2:y=${yPos}`,
      );
    }
  }

  if (bottomWrapped) {
    const bottomLines = bottomWrapped.split('\n');
    const fontSize = calcFontSize(bottomWrapped);
    const lineStep = Math.round(fontSize * 1.15);
    for (let i = 0; i < bottomLines.length; i++) {
      const lineFile = path.join(workDir, `meme_bot_${i}.txt`);
      await fs.promises.writeFile(lineFile, bottomLines[i], 'utf8');
      const linesBelow = bottomLines.length - 1 - i;
      const yExpr = `h-text_h-${18 + linesBelow * lineStep}`;
      filters.push(
        `drawtext=${fontArg}textfile='${escapeFilterPath(lineFile)}':expansion=none:fontcolor=white:fontsize=${fontSize}:borderw=5:bordercolor=black:x=(w-text_w)/2:y=${yExpr}`,
      );
    }
  }

  const vf = filters.join(',');
  const qualities = [80, 65, 50, 35, 22];
  let lastBuf = null;

  for (const q of qualities) {
    const outPath = path.join(workDir, `smeme_${q}_${Date.now()}.webp`);
    await runBin('ffmpeg', [
      '-y',
      '-i',
      inputPath,
      '-frames:v',
      '1',
      '-vf',
      vf,
      '-vcodec',
      'libwebp',
      '-lossless',
      '0',
      '-compression_level',
      '6',
      '-q:v',
      String(q),
      outPath,
    ]);
    lastBuf = await fs.promises.readFile(outPath);
    if (lastBuf.byteLength <= STATIC_STICKER_MAX_BYTES) {
      return lastBuf;
    }
  }
  return lastBuf;
}

function wrapBratText(rawText, maxCharsPerLine = 14, maxLines = 7) {
  const cleaned = String(rawText || '').replace(/\s+/g, ' ').trim().slice(0, 160);
  if (!cleaned) return [];
  const words = cleaned.split(' ');
  const lines = [];
  let current = '';

  const pushChunkedWord = (word) => {
    let rest = word;
    while (rest.length > maxCharsPerLine && lines.length < maxLines) {
      lines.push(rest.slice(0, maxCharsPerLine));
      rest = rest.slice(maxCharsPerLine);
    }
    return rest;
  };

  for (const word of words) {
    if (lines.length >= maxLines) break;
    if (!current) {
      current = word.length > maxCharsPerLine ? pushChunkedWord(word) : word;
    } else if ((current.length + 1 + word.length) <= maxCharsPerLine) {
      current += ' ' + word;
    } else {
      lines.push(current);
      if (lines.length >= maxLines) {
        current = '';
        break;
      }
      current = word.length > maxCharsPerLine ? pushChunkedWord(word) : word;
    }
  }
  if (current && lines.length < maxLines) {
    lines.push(current);
  }
  return lines;
}

/**
 * Generates a 512x512 Brat-style text sticker WebP (<= 98 KB) using pure FFmpeg.
 * Matches Sticko's authentic Brat aesthetic: 86% condensed horizontal squish,
 * auto-fitted lowercase sans-serif layout, and subtle lo-fi Gaussian blur.
 */
export async function createBratStickerWebpBuffer(
  rawText,
  workDir,
  { bgColor = 'white', textColor = 'black', lowercase = true, blur = true } = {},
) {
  const cleaned = String(rawText || '').replace(/\s+/g, ' ').trim();
  if (!cleaned) {
    throw new Error('Teks brat tidak boleh kosong.');
  }

  const display = lowercase ? cleaned.toLowerCase() : cleaned;
  const charCount = display.length;

  let maxCharsPerLine;
  let fontSize;
  if (charCount <= 8) {
    maxCharsPerLine = 8;
    fontSize = 104;
  } else if (charCount <= 18) {
    maxCharsPerLine = 10;
    fontSize = 84;
  } else if (charCount <= 36) {
    maxCharsPerLine = 13;
    fontSize = 68;
  } else if (charCount <= 64) {
    maxCharsPerLine = 15;
    fontSize = 56;
  } else if (charCount <= 105) {
    maxCharsPerLine = 18;
    fontSize = 46;
  } else {
    maxCharsPerLine = 22;
    fontSize = 38;
  }

  const lines = wrapBratText(display, maxCharsPerLine, 7);
  if (lines.length === 0) {
    throw new Error('Teks brat tidak boleh kosong.');
  }

  // Re-adjust font size downward if many lines were wrapped so block stays inside 512px height
  const maxBlockHeight = 436;
  let lineStep = Math.round(fontSize * 1.08);
  while (lines.length * lineStep > maxBlockHeight && fontSize > 26) {
    fontSize -= 4;
    lineStep = Math.round(fontSize * 1.08);
  }

  const fontPath = findAvailableFontPath();
  const fontArg = fontPath ? `fontfile='${escapeFilterPath(fontPath)}':` : '';

  // Render on wider 595x512 canvas then scale to 512x512 for authentic ~86% horizontal squish
  const canvasW = 595;
  const canvasH = 512;
  const totalBlockH = (lines.length - 1) * lineStep + fontSize;
  const startY = Math.max(36, Math.round((canvasH - totalBlockH) / 2));

  const filters = [];
  for (let i = 0; i < lines.length; i++) {
    const lineFile = path.join(workDir, `brat_line_${i}.txt`);
    await fs.promises.writeFile(lineFile, lines[i], 'utf8');
    const yPos = startY + i * lineStep;
    filters.push(
      `drawtext=${fontArg}textfile='${escapeFilterPath(lineFile)}':expansion=none:fontcolor=${textColor}:fontsize=${fontSize}:x=(w-text_w)/2:y=${yPos}`,
    );
  }

  filters.push('scale=512:512:flags=lanczos');
  if (blur) {
    filters.push('gblur=sigma=1.35');
  }

  const vf = filters.join(',');
  const qualities = [85, 72, 58, 42, 28];
  let lastBuf = null;

  for (const q of qualities) {
    const outPath = path.join(workDir, `brat_${q}_${Date.now()}.webp`);
    await runBin('ffmpeg', [
      '-y',
      '-f',
      'lavfi',
      '-i',
      `color=c=${bgColor}:s=${canvasW}x${canvasH}:d=1`,
      '-frames:v',
      '1',
      '-vf',
      vf,
      '-vcodec',
      'libwebp',
      '-lossless',
      '0',
      '-compression_level',
      '6',
      '-q:v',
      String(q),
      outPath,
    ]);
    lastBuf = await fs.promises.readFile(outPath);
    if (lastBuf.byteLength <= STATIC_STICKER_MAX_BYTES) {
      return lastBuf;
    }
  }
  return lastBuf;
}