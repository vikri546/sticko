import assert from 'node:assert/strict';
import test from 'node:test';
import {
  cleanupDir,
  createBratStickerWebpBuffer,
  createTempWorkDir,
  probeMediaInfo,
} from '../lib/media.js';
import {
  DEFAULT_AUTHOR_NAME,
  DEFAULT_PACK_NAME,
  isAnimatedWebp,
  readStickerExif,
} from '../lib/webp-exif.js';
import { createCommandRouter } from '../commands/index.js';
import { parseBratArgs } from '../commands/media-studio.js';

test('parseBratArgs handles default white, -hitam, -hijau, and quoted fallback', () => {
  assert.equal(parseBratArgs('', ''), null);
  assert.deepEqual(parseBratArgs('santai dulu'), {
    text: 'santai dulu',
    bgColor: 'white',
    textColor: 'black',
  });
  assert.deepEqual(parseBratArgs('-hitam mode gelap'), {
    text: 'mode gelap',
    bgColor: 'black',
    textColor: 'white',
  });
  assert.deepEqual(parseBratArgs('-hijau brat klasik'), {
    text: 'brat klasik',
    bgColor: '#8ACE00',
    textColor: 'black',
  });
  assert.deepEqual(parseBratArgs('-hijau', 'teks dari balasan'), {
    text: 'teks dari balasan',
    bgColor: '#8ACE00',
    textColor: 'black',
  });
});

test('createBratStickerWebpBuffer renders valid 512x512 static WebP under 98 KB', async () => {
  const workDir = await createTempWorkDir();
  try {
    const whiteBuf = await createBratStickerWebpBuffer('sticko brat vibes banget', workDir);
    assert.equal(whiteBuf.subarray(0, 4).toString('ascii'), 'RIFF');
    assert.equal(whiteBuf.subarray(8, 12).toString('ascii'), 'WEBP');
    assert.equal(isAnimatedWebp(whiteBuf), false);
    assert.ok(whiteBuf.byteLength > 100 && whiteBuf.byteLength <= 98 * 1024);

    const blackBuf = await createBratStickerWebpBuffer('dark mode brat', workDir, {
      bgColor: 'black',
      textColor: 'white',
    });
    assert.ok(blackBuf.byteLength > 100 && blackBuf.byteLength <= 98 * 1024);

    const greenBuf = await createBratStickerWebpBuffer('hijau neon', workDir, {
      bgColor: '#8ACE00',
      textColor: 'black',
    });
    assert.ok(greenBuf.byteLength > 100 && greenBuf.byteLength <= 98 * 1024);

    const probePath = `${workDir}/probe_brat.webp`;
    const fs = await import('node:fs');
    await fs.promises.writeFile(probePath, whiteBuf);
    const info = await probeMediaInfo(probePath);
    assert.equal(info.width, 512);
    assert.equal(info.height, 512);
  } finally {
    await cleanupDir(workDir);
  }
});

test('!brat command creates EXIF-tagged sticker, supports quoted text, shows guide on empty, and appears in !menu', async () => {
  const sentStickers = [];
  const sentTexts = [];
  const reactions = [];

  const mockSender = {
    async sendSticker(_sock, jid, buffer, opts) {
      sentStickers.push({ jid, buffer, opts });
    },
    async sendText(_sock, jid, text, opts) {
      sentTexts.push({ jid, text, opts });
    },
    async sendImage(_sock, jid, payload) {
      sentTexts.push({ jid, text: payload.caption || '' });
    },
    async sendReaction(_sock, jid, _msg, emoji) {
      reactions.push({ jid, emoji });
    },
  };

  const router = createCommandRouter({
    sender: mockSender,
    schedule: { enabled: false },
  });
  const sock = { user: { id: '6285165569106:1@s.whatsapp.net' } };

  // 1. !menu includes !brat
  await router.handleMessage({
    sock,
    replyJid: '628111@s.whatsapp.net',
    rawRemoteJid: '628111@s.whatsapp.net',
    msg: {
      key: { id: 'm-menu', remoteJid: '628111@s.whatsapp.net' },
      message: { conversation: '!menu' },
    },
  });
  assert.ok(sentTexts.at(-1).text.includes('!brat'));

  // 2. Empty !brat shows usage guide
  await router.handleMessage({
    sock,
    replyJid: '628111@s.whatsapp.net',
    rawRemoteJid: '628111@s.whatsapp.net',
    msg: {
      key: { id: 'm-empty', remoteJid: '628111@s.whatsapp.net' },
      message: { conversation: '!brat' },
    },
  });
  assert.ok(sentTexts.at(-1).text.includes('STIKER BRAT'));

  // 3. Inline !brat generates valid sticker with pkri | Sticko EXIF watermark
  await router.handleMessage({
    sock,
    replyJid: '628222@s.whatsapp.net',
    rawRemoteJid: '628222@s.whatsapp.net',
    msg: {
      key: { id: 'm-inline', remoteJid: '628222@s.whatsapp.net' },
      message: { conversation: '!brat lagi santai dulu' },
    },
  });
  assert.equal(sentStickers.length, 1);
  assert.equal(sentStickers[0].opts.isAnimated, false);
  const exif = readStickerExif(sentStickers[0].buffer);
  assert.equal(exif['sticker-pack-name'], DEFAULT_PACK_NAME);
  assert.equal(exif['sticker-pack-publisher'], DEFAULT_AUTHOR_NAME);

  // 4. Quoted reply !brat -hijau works with quoted text
  await router.handleMessage({
    sock,
    replyJid: '628333@s.whatsapp.net',
    rawRemoteJid: '628333@s.whatsapp.net',
    msg: {
      key: { id: 'm-quoted', remoteJid: '628333@s.whatsapp.net' },
      message: {
        extendedTextMessage: {
          text: '!brat -hijau',
          contextInfo: {
            quotedMessage: { conversation: 'teks dari pesan yang dibalas' },
          },
        },
      },
    },
  });
  assert.equal(sentStickers.length, 2);
  assert.ok(reactions.some((r) => r.jid === '628333@s.whatsapp.net' && r.emoji === '✨'));
});
