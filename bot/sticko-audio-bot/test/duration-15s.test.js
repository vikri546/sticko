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
  MAX_STICKER_DURATION_SECONDS,
  probeMediaInfo,
} from '../lib/media.js';
import { extractAnimatedWebpFrames, isAnimatedWebp } from '../lib/webp-exif.js';
import { createCommandRouter } from '../commands/index.js';
import { createMediaSender, ensureSoundStickerProtoPatch } from '../lib/wa-media.js';

const execFileAsync = promisify(execFile);

test('15-second animated sticker & audio sticker keep full 15s duration under 500 KB and reject >15s', async () => {
  assert.equal(MAX_STICKER_DURATION_SECONDS, 15);
  ensureSoundStickerProtoPatch();

  const workDir = await createTempWorkDir();
  try {
    // Generate a real 15-second animated video + 440Hz audio track
    const vid15Path = path.join(workDir, 'clip_15s.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=#1e293b:size=320x320:rate=15:duration=15',
      '-f',
      'lavfi',
      '-i',
      'color=c=#38bdf8:size=96x96:rate=15:duration=15',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:duration=15',
      '-filter_complex',
      "[0:v][1:v]overlay=x='(W-w)/2+90*sin(2*PI*t/3)':y='(H-h)/2+60*cos(2*PI*t/4)'",
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-shortest',
      vid15Path,
    ]);

    const [webpBuf, opus] = await Promise.all([
      convertVideoToAnimatedWebpBuffer(vid15Path, workDir),
      convertToOpusBuffer(vid15Path, workDir),
    ]);

    assert.ok(isAnimatedWebp(webpBuf), '15s sticker output must be animated WebP');
    assert.ok(
      webpBuf.byteLength <= 496 * 1024,
      `15s animated WebP exceeded 496 KB: ${webpBuf.byteLength}`,
    );
    const { frames } = extractAnimatedWebpFrames(webpBuf);
    const totalMs = frames.reduce((sum, f) => sum + f.durationMs, 0);
    assert.ok(
      totalMs >= 13_500 && totalMs <= 16_000,
      `Expected ~15s animated duration (not cut at 10s), got ${totalMs}ms`,
    );
    assert.equal(opus.actualSeconds, 15, 'Opus audio must retain full 15 seconds');

    // End-to-end router test for !sa (15s accepted), !s (15s accepted), and 17s rejected
    const vid15Buf = await fs.promises.readFile(vid15Path);
    const texts = [];
    const relayed = [];
    const sender = createMediaSender({ rememberSentMessage: () => {} });
    const router = createCommandRouter({
      sender,
      schedule: { enabled: false },
      downloadMedia: async () => vid15Buf,
    });

    const sock = {
      user: { id: '6285165569106:1@s.whatsapp.net' },
      waUploadToServer: async () => ({
        directPath: '/v/t62.15575-24/mock15',
        mediaUrl: 'https://mmg.whatsapp.net/v/t62.15575-24/mock15',
      }),
      sendMessage: async (jid, content) => {
        if (content?.text) texts.push({ jid, text: content.text });
        return { key: { id: `M_${texts.length}`, remoteJid: jid }, message: { conversation: content?.text || '' } };
      },
      relayMessage: async (jid, payload) => {
        relayed.push({ jid, payload });
      },
    };

    // 15s !sa accepted and embedded AudioMessage keeps seconds=15
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628501@s.whatsapp.net', id: 'SA15', fromMe: false },
        message: { videoMessage: { caption: '!sa Paket15|Sticko', seconds: 15 } },
      },
      replyJid: '628501@s.whatsapp.net',
      rawRemoteJid: '628501@s.whatsapp.net',
    });
    const saRelayed = relayed.find((r) => r.jid === '628501@s.whatsapp.net');
    assert.ok(saRelayed?.payload?.stickerMessage, '!sa 15s must succeed');
    const embeddedAudio = saRelayed.payload.stickerMessage[Symbol.for('sticko.soundStickerAudioMessage')];
    assert.equal(embeddedAudio?.seconds, 15, 'Sound sticker AudioMessage.seconds must be 15');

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

    // 17s rejected politely with "15 detik" notice
    await router.handleMessage({
      sock,
      msg: {
        key: { remoteJid: '628503@s.whatsapp.net', id: 'SA17', fromMe: false },
        message: { videoMessage: { caption: '!sa', seconds: 17 } },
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
      /maksimal 15 detik/i,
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
