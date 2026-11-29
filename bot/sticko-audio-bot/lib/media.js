import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { extractAnimatedWebpFrames, isAnimatedWebp } from './webp-exif.js';

const execFileAsync = promisify(execFile);

// Reserve ~2–4 KB headroom below WhatsApp's 100 KB / 500 KB limits so EXIF injection never exceeds limits
const STATIC_STICKER_MAX_BYTES = 98 * 1024;
const ANIMATED_STICKER_MAX_BYTES = 496 * 1024;
const FFMPEG_TIMEOUT_MS = 60_000;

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
    const duration = parseFloat(data.format?.duration || videoStream?.duration || audioStream?.duration || '0');
    return {
      duration: Number.isFinite(duration) && duration > 0 ? duration : 0,
      width: Number(videoStream?.width || 0),
      height: Number(videoStream?.height || 0),
      hasVideo: Boolean(videoStream),
      hasAudio: Boolean(audioStream),
    };
  } catch (_) {
    return { duration: 0, width: 0, height: 0, hasVideo: false, hasAudio: false };
  }
}

export async function probeAudioDurationSeconds(filePath, fallbackSeconds = 5, maxSeconds = 10) {
  const info = await probeMediaInfo(filePath);
  const raw = info.duration > 0 ? info.duration : fallbackSeconds;
  return Math.min(Math.max(Math.ceil(raw), 1), maxSeconds);
}

export async function convertToOpusBuffer(inputPath, workDir, maxSeconds = 10) {
  const outPath = path.join(workDir, `sound_${Date.now()}_${Math.floor(Math.random() * 10000)}.ogg`);
  const clampedMax = Math.min(Math.max(Number(maxSeconds) || 10, 1), 300);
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
    String(clampedMax),
    '-af',
    'aresample=async=1:first_pts=0',
    '-c:a',
    'libopus',
    '-ac',
    '1',
    '-ar',
    '48000',
    '-b:a',
    '32k',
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
  const actualSeconds = await probeAudioDurationSeconds(outPath, clampedMax, clampedMax);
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

export async function convertVideoToAnimatedWebpBuffer(inputPath, workDir) {
  const tiers = [
    { fps: 12, scale: 480, q: 55 },
    { fps: 10, scale: 400, q: 40 },
    { fps: 8, scale: 320, q: 28 },
  ];

  for (const tier of tiers) {
    const outPath = path.join(workDir, `sticker_${tier.fps}_${Date.now()}.webp`);
    const vf = `fps=${tier.fps},scale=${tier.scale}:${tier.scale}:force_original_aspect_ratio=decrease,format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000`;
    await runBin('ffmpeg', [
      '-y',
      '-i',
      inputPath,
      '-an',
      '-t',
      '10',
      '-vf',
      vf,
      '-vcodec',
      'libwebp',
      '-lossless',
      '0',
      '-compression_level',
      '4',
      '-q:v',
      String(tier.q),
      '-loop',
      '0',
      '-preset',
      'default',
      outPath,
    ]);
    const buf = await fs.promises.readFile(outPath);
    if (buf.byteLength <= ANIMATED_STICKER_MAX_BYTES) {
      return buf;
    }
  }

  const fallbackPath = path.join(workDir, `sticker_fallback_${Date.now()}.webp`);
  await runBin('ffmpeg', [
    '-y',
    '-i',
    inputPath,
    '-an',
    '-t',
    '10',
    '-vf',
    'fps=6,scale=256:256:force_original_aspect_ratio=decrease,format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000',
    '-vcodec',
    'libwebp',
    '-lossless',
    '0',
    '-q:v',
    '20',
    '-loop',
    '0',
    fallbackPath,
  ]);
  return fs.promises.readFile(fallbackPath);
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
    console.warn('[BannerLoadWarn]', err?.message || err);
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
