import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import {
  cleanupDir,
  convertToOpusBuffer,
  convertVideoToAnimatedWebpBuffer,
  createTempWorkDir,
  LONG_AUDIO_STICKER_MAX_BYTES,
  MAX_AUDIO_STICKER_DURATION_SECONDS,
  MAX_STICKER_DURATION_SECONDS,
  probeMediaInfo,
} from '../lib/media.js';
import { extractAnimatedWebpFrames, isAnimatedWebp } from '../lib/webp-exif.js';
import { createCommandRouter } from '../commands/index.js';
import { createMediaSender, ensureSoundStickerProtoPatch } from '../lib/wa-media.js';

const execFileAsync = promisify(execFile);

test('30-second audio sticker (!sa) up to 920 KB and 15-second animated sticker (!s) under 500 KB enforce limits', async () => {
  assert.equal(MAX_STICKER_DURATION_SECONDS, 15);
  assert.equal(MAX_AUDIO_STICKER_DURATION_SECONDS, 30);
  assert.equal(LONG_AUDIO_STICKER_MAX_BYTES, 920 * 1024);
  ensureSoundStickerProtoPatch();

  const workDir = await createTempWorkDir();
  try {
    // Generate a real 30-second animated video + 440Hz audio track for !sa
    const vid30Path = path.join(workDir, 'clip_30s.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=#1e293b:size=320x320:rate=15:duration=30',
      '-f',
      'lavfi',
      '-i',
      'color=c=#38bdf8:size=96x96:rate=15:duration=30',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=30',
      '-filter_complex',
      "[0:v][1:v]overlay=x='(W-w)/2+90*sin(2*PI*t/3)':y='(H-h)/2+60*cos(2*PI*t/4)'",
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      vid30Path,
    ]);

    // And a 15-second clip for !s
    const vid15Path = path.join(workDir, 'clip_15s.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-i',
      vid30Path,
      '-t',
      '15',
      '-c',
      'copy',
      vid15Path,
    ]);

    const [webp30Buf, opus30] = await Promise.all([
      convertVideoToAnimatedWebpBuffer(vid30Path, workDir, {
        maxSeconds: MAX_AUDIO_STICKER_DURATION_SECONDS,
      }),
      convertToOpusBuffer(vid30Path, workDir, MAX_AUDIO_STICKER_DURATION_SECONDS),
    ]);

    assert.ok(isAnimatedWebp(webp30Buf), '30s sound sticker output must be animated WebP');
    assert.ok(
      webp30Buf.byteLength <= LONG_AUDIO_STICKER_MAX_BYTES,
      `30s animated WebP exceeded ${LONG_AUDIO_STICKER_MAX_BYTES} bytes: ${webp30Buf.byteLength}`,
    );
    const { frames: frames30 } = extractAnimatedWebpFrames(webp30Buf);
    const totalMs30 = frames30.reduce((sum, f) => sum + f.durationMs, 0);
    assert.ok(
      totalMs30 >= 27_500 && totalMs30 <= 31_000,
      `Expected ~30s animated duration (not cut at 15s), got ${totalMs30}ms`,
    );
    assert.ok(
      frames30.length >= 360,
      `Expected smooth >=12 FPS (>=360 frames) on 30s sound sticker, got ${frames30.length} frames`,
    );
    assert.equal(opus30.actualSeconds, 30, 'Opus audio must retain full 30 seconds');

    const [vid30Buf, vid15Buf] = await Promise.all([
      fs.promises.readFile(vid30Path),
      fs.promises.readFile(vid15Path),
    ]);
    const texts = [];
    const relayed = [];
    const sender = createMediaSender({ rememberSentMessage: () => {} });
    const router = createCommandRouter({
      sender,
      schedule: { enabled: false },
      downloadMedia: async (msg) =>
        msg?.key?.id === 'SA30' ? vid30Buf : vid15Buf,
    });

    const sock = {
      user: { id: '6285165569106:1@s.whatsapp.net' },
      waUploadToServer: async () => ({
        directPath: '/v/t62.15575-24/mock30',
        mediaUrl: 'https://mmg.whatsapp.net/v/t62.15575-24/mock30',
      }),
      sendMessage: async (jid, content) => {
        if (content?.text) texts.push({ jid, text: content.text });
        return { key: { id: `M_${texts.length}`, remoteJid: jid }, message: { conversation: content?.text || '' } };
      },
      relayMessage: async (jid, payload) => {
        relayed.push({ jid, payload });
      },
    };

    // 30s !sa accepted and embedded AudioMessage keeps seconds=30
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628501@s.whatsapp.net', id: 'SA30', fromMe: false },
        message: { videoMessage: { caption: '!sa Paket30|Sticko', seconds: 30 } },
      },
      replyJid: '628501@s.whatsapp.net',
      rawRemoteJid: '628501@s.whatsapp.net',
    });
    const saRelayed = relayed.find((r) => r.jid === '628501@s.whatsapp.net');
    assert.ok(saRelayed?.payload?.stickerMessage, '!sa 30s must succeed');
    const embeddedAudio = saRelayed.payload.stickerMessage[Symbol.for('sticko.soundStickerAudioMessage')];
    assert.equal(embeddedAudio?.seconds, 30, 'Sound sticker AudioMessage.seconds must be 30');

    // 15s !s accepted
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628502@s.whatsapp.net', id: 'S15', fromMe: false },
        message: { videoMessage: { caption: '!s Anim15|Sticko', seconds: 15 } },
      },
      replyJid: '628502@s.whatsapp.net',
      rawRemoteJid: '628502@s.whatsapp.net',
    });
    assert.ok(
      relayed.some((r) => r.jid === '628502@s.whatsapp.net' && r.payload?.stickerMessage),
      '!s 15s must succeed',
    );

    // 32s !sa rejected with "maksimal 30 detik"; 17s !s rejected with "Maksimal 15 detik"
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628503@s.whatsapp.net', id: 'SA32', fromMe: false },
        message: { videoMessage: { caption: '!sa', seconds: 32 } },
      },
      replyJid: '628503@s.whatsapp.net',
      rawRemoteJid: '628503@s.whatsapp.net',
    });
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628504@s.whatsapp.net', id: 'S17', fromMe: false },
        message: { videoMessage: { caption: '!s', seconds: 17 } },
      },
      replyJid: '628504@s.whatsapp.net',
      rawRemoteJid: '628504@s.whatsapp.net',
    });

    assert.match(
      texts.find((t) => t.jid === '628503@s.whatsapp.net')?.text || '',
      /maksimal 30 detik/i,
    );
    assert.match(
      texts.find((t) => t.jid === '628504@s.whatsapp.net')?.text || '',
      /Maksimal 15 detik/i,
    );
  } finally {
    await cleanupDir(workDir);
  }
});

test('!sa preserves trailing fractional audio & tail cushion even when WhatsApp videoMessage.seconds is floored', async () => {
  ensureSoundStickerProtoPatch();
  const workDir = await createTempWorkDir();
  try {
    const vid485Path = path.join(workDir, 'clip_4850ms.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=#0f172a:size=256x256:rate=15:duration=4.85',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=520:duration=4.85',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      vid485Path,
    ]);

    const opus = await convertToOpusBuffer(vid485Path, workDir);
    const opusInfo = await probeMediaInfo(opus.outPath);
    assert.ok(
      opusInfo.duration >= 5.05,
      `Expected full 4.85s audio + 0.25s tail pad (~5.10s), got ${opusInfo.duration}s`,
    );

    const vidBuf = await fs.promises.readFile(vid485Path);
    let capturedAudioSeconds = 0;
    const sender = createMediaSender({ rememberSentMessage: () => {} });
    const router = createCommandRouter({
      sender,
      schedule: { enabled: false },
      downloadMedia: async () => vidBuf,
    });

    const sock = {
      user: { id: '6285165569106:1@s.whatsapp.net' },
      waUploadToServer: async () => ({
        directPath: '/v/t62.15575-24/mock485',
        mediaUrl: 'https://mmg.whatsapp.net/v/t62.15575-24/mock485',
      }),
      sendMessage: async (jid, content) => ({
        key: { id: 'M_485', remoteJid: jid },
        message: { conversation: content?.text || '' },
      }),
      relayMessage: async (_jid, payload) => {
        const audio = payload?.stickerMessage?.[Symbol.for('sticko.soundStickerAudioMessage')];
        if (audio) capturedAudioSeconds = audio.seconds;
      },
    };

    // WhatsApp floors 4.85s videoMessage.seconds to integer 4
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628599@s.whatsapp.net', id: 'SA_485', fromMe: false },
        message: { videoMessage: { caption: '!sa', seconds: 4 } },
      },
      replyJid: '628599@s.whatsapp.net',
      rawRemoteJid: '628599@s.whatsapp.net',
    });

    assert.ok(
      capturedAudioSeconds >= 5,
      `!sa must NOT truncate audio to floored videoMessage.seconds=4 (got ${capturedAudioSeconds}s)`,
    );
  } finally {
    await cleanupDir(workDir);
  }
});

test('!sa keeps strict A/V sync: trims audio cleanly before tail cushion, preserves start offset, and caps mismatched audio to video length', async () => {
  ensureSoundStickerProtoPatch();
  const workDir = await createTempWorkDir();
  try {
    // 1. 30.8s clip capped to 30s must have pure silence in trailing 200ms (no audio overrun past video)
    const vid308 = path.join(workDir, 'clip_308.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=#1e293b:size=128x128:rate=15:duration=30.8',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=880:duration=30.8',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      vid308,
    ]);
    const opus308 = await convertToOpusBuffer(vid308, workDir, MAX_AUDIO_STICKER_DURATION_SECONDS);
    assert.equal(opus308.actualSeconds, 30);
    const tailVol = await execFileAsync('ffmpeg', [
      '-sseof',
      '-0.2',
      '-i',
      opus308.outPath,
      '-af',
      'volumedetect',
      '-f',
      'null',
      '-',
    ]).then(
      (r) => r.stderr,
      (e) => e.stderr || '',
    );
    const tailDb = Number((tailVol.match(/mean_volume:\s*([-\d.]+)/) || [])[1]);
    assert.ok(
      Number.isFinite(tailDb) && tailDb <= -60,
      `Expected pure silence tail cushion after 30.0s trim, got ${tailDb} dB`,
    );

    // 2. Audio starting 0.5s after video keeps first 400ms silent (lip-sync preserved)
    const vidDelay = path.join(workDir, 'clip_delay.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=#1e293b:size=128x128:rate=20:duration=4',
      '-itsoffset',
      '0.5',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=660:duration=3.5',
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      vidDelay,
    ]);
    const opusDelay = await convertToOpusBuffer(vidDelay, workDir, 15);
    const leadVol = await execFileAsync('ffmpeg', [
      '-i',
      opusDelay.outPath,
      '-t',
      '0.4',
      '-af',
      'volumedetect',
      '-f',
      'null',
      '-',
    ]).then(
      (r) => r.stderr,
      (e) => e.stderr || '',
    );
    const leadDb = Number((leadVol.match(/mean_volume:\s*([-\d.]+)/) || [])[1]);
    assert.ok(
      Number.isFinite(leadDb) && leadDb <= -60,
      `Expected 0.5s audio start offset to stay silent in first 400ms, got ${leadDb} dB`,
    );

    // 3. Mismatched stream lengths (4s video + 8s audio): WebP extends via tpad to match full audio up to 30s
    const vidMismatch = path.join(workDir, 'clip_mismatch.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=#1e293b:size=128x128:rate=20:duration=4',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=8',
      '-map',
      '0:v:0',
      '-map',
      '1:a:0',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      vidMismatch,
    ]);
    const mismatchBuf = await fs.promises.readFile(vidMismatch);
    let capturedMismatchSeconds = 0;
    let capturedMismatchWebp = null;
    const sender = createMediaSender({ rememberSentMessage: () => {} });
    const router = createCommandRouter({
      sender,
      schedule: { enabled: false },
      downloadMedia: async () => mismatchBuf,
    });
    const sock = {
      user: { id: '6285165569106:1@s.whatsapp.net' },
      waUploadToServer: async () => ({
        directPath: '/v/t62.15575-24/mockmm',
        mediaUrl: 'https://mmg.whatsapp.net/v/t62.15575-24/mockmm',
      }),
      sendMessage: async (jid, content) => ({
        key: { id: 'M_MM', remoteJid: jid },
        message: { conversation: content?.text || '' },
      }),
      relayMessage: async (_jid, payload) => {
        capturedMismatchWebp = payload?.stickerMessage || null;
        const audio = payload?.stickerMessage?.[Symbol.for('sticko.soundStickerAudioMessage')];
        if (audio) capturedMismatchSeconds = audio.seconds;
      },
    };
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628598@s.whatsapp.net', id: 'SA_MM', fromMe: false },
        message: { videoMessage: { caption: '!sa', seconds: 4 } },
      },
      replyJid: '628598@s.whatsapp.net',
      rawRemoteJid: '628598@s.whatsapp.net',
    });
    assert.ok(capturedMismatchWebp, '!sa mismatch clip must send sound sticker');
    assert.ok(
      capturedMismatchSeconds >= 8 && capturedMismatchSeconds <= 9,
      `!sa must preserve full 8s audio alongside tpad-extended WebP (got ${capturedMismatchSeconds}s)`,
    );
  } finally {
    await cleanupDir(workDir);
  }
});
