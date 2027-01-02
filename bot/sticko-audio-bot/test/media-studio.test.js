import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import {
  extractAnimatedWebpFrames,
  injectStickerExif,
  isAnimatedWebp,
  readStickerExif,
} from '../lib/webp-exif.js';
import {
  cleanupDir,
  convertImageToStaticWebpBuffer,
  convertMediaToMp3,
  convertMediaToVoiceNote,
  convertToOpusBuffer,
  convertVideoToAnimatedWebpBuffer,
  convertWebpToMp4,
  convertWebpToPng,
  createStickerMemeWebpBuffer,
  createTempWorkDir,
  loadBannerImageForWhatsApp,
  probeMediaInfo,
} from '../lib/media.js';
import { MEDIA_PATH_MAP, proto } from '@whiskeysockets/baileys';
import {
  buildQuoteContextInfo,
  createMediaSender,
  encryptMediaBufferForWhatsApp,
  ensureSoundStickerProtoPatch,
} from '../lib/wa-media.js';
import {
  classifyDisconnect,
  computeReconnectDelayMs,
  resolveWhatsAppWebVersion,
} from '../lib/wa-connection.js';
import {
  buildOffHoursAutoReply,
  buildOffHoursStickoAppReply,
  createCommandRouter,
  DEFAULT_ADMIN_NUMBERS,
  DEFAULT_BANNER_WEBP_PATH,
  extractCommandText,
  getOperatingScheduleStatus,
  isAdminSender,
  normalizeAdminPhoneDigits,
  parseAdminNumbers,
  parseBangCommand,
} from '../commands/index.js';
import {
  parseMemeArgs,
  parseWatermarkArgs,
  resolveTargetMedia,
} from '../commands/media-studio.js';
import {
  parseChannelReference,
  parsePostChannelArgs,
} from '../commands/channel-studio.js';

const execFileAsync = promisify(execFile);

async function createSampleImage(workDir) {
  const imgPath = path.join(workDir, 'sample.png');
  await execFileAsync('ffmpeg', [
    '-y',
    '-f',
    'lavfi',
    '-i',
    'color=c=0x1e88e5:s=640x480:d=1',
    '-frames:v',
    '1',
    imgPath,
  ]);
  return imgPath;
}

async function createSampleAvVideo(workDir) {
  const vidPath = path.join(workDir, 'sample.mp4');
  await execFileAsync('ffmpeg', [
    '-y',
    '-f',
    'lavfi',
    '-i',
    'testsrc=duration=2:size=320x240:rate=12',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440:duration=2',
    '-c:v',
    'libx264',
    '-pix_fmt',
    'yuv420p',
    '-c:a',
    'aac',
    '-shortest',
    vidPath,
  ]);
  return vidPath;
}

test('webp-exif injects, replaces, and reads EXIF on static & animated WebP', async () => {
  const workDir = await createTempWorkDir();
  try {
    const imgPath = await createSampleImage(workDir);
    const staticWebp = await convertImageToStaticWebpBuffer(imgPath, workDir);
    assert.equal(isAnimatedWebp(staticWebp), false);
    assert.ok(staticWebp.byteLength <= 100 * 1024);

    const tagged = injectStickerExif(staticWebp, {
      packName: 'Paket Uji',
      authorName: 'Developer Sticko',
    });
    const meta1 = readStickerExif(tagged);
    assert.equal(meta1['sticker-pack-name'], 'Paket Uji');
    assert.equal(meta1['sticker-pack-publisher'], 'Developer Sticko');
    assert.equal(isAnimatedWebp(tagged), false);

    // Replace existing EXIF cleanly (!wm behavior)
    const retagged = injectStickerExif(tagged, {
      packName: 'Paket Baru',
      authorName: 'Tim PKRI',
    });
    const meta2 = readStickerExif(retagged);
    assert.equal(meta2['sticker-pack-name'], 'Paket Baru');
    assert.equal(meta2['sticker-pack-publisher'], 'Tim PKRI');

    // Animated WebP preserves animation flag & frames after EXIF injection
    const vidPath = await createSampleAvVideo(workDir);
    const animWebp = await convertVideoToAnimatedWebpBuffer(vidPath, workDir);
    assert.equal(isAnimatedWebp(animWebp), true);
    assert.ok(animWebp.byteLength <= 500 * 1024);

    const taggedAnim = injectStickerExif(animWebp, {
      packName: 'Anim Pack',
      authorName: 'Sticko',
    });
    assert.equal(isAnimatedWebp(taggedAnim), true);
    assert.equal(readStickerExif(taggedAnim)['sticker-pack-name'], 'Anim Pack');

    const extracted = extractAnimatedWebpFrames(taggedAnim);
    assert.ok(extracted.frames.length >= 2);
    assert.equal(extracted.frames[0].webpBuffer.toString('ascii', 0, 4), 'RIFF');
  } finally {
    await cleanupDir(workDir);
  }
});

test('media studio converters (toimg, tovid, tomp3, tovn, smeme, opus) produce valid files', async () => {
  const workDir = await createTempWorkDir();
  try {
    const imgPath = await createSampleImage(workDir);
    const vidPath = await createSampleAvVideo(workDir);

    // !s (video) -> animated WebP -> !tovid (MP4) & !toimg (PNG)
    const animWebp = await convertVideoToAnimatedWebpBuffer(vidPath, workDir);
    const mp4 = await convertWebpToMp4(animWebp, workDir);
    assert.ok(mp4.mp4Buffer.byteLength > 1000);
    assert.ok(mp4.mp4Buffer.subarray(4, 8).toString('ascii') === 'ftyp');
    assert.ok(mp4.seconds >= 1);

    const png = await convertWebpToPng(animWebp, workDir);
    assert.deepEqual([...png.pngBuffer.subarray(0, 4)], [0x89, 0x50, 0x4e, 0x47]);

    // !tovid on static sticker still produces valid MP4
    const staticWebp = await convertImageToStaticWebpBuffer(imgPath, workDir);
    const staticMp4 = await convertWebpToMp4(staticWebp, workDir);
    assert.ok(staticMp4.mp4Buffer.subarray(4, 8).toString('ascii') === 'ftyp');

    // !sa opus audio
    const opus = await convertToOpusBuffer(vidPath, workDir, 10);
    assert.equal(opus.opusBuffer.subarray(0, 4).toString('ascii'), 'OggS');
    assert.ok(opus.actualSeconds >= 1 && opus.actualSeconds <= 10);

    // !tomp3
    const mp3 = await convertMediaToMp3(vidPath, workDir, 60);
    assert.ok(mp3.mp3Buffer.byteLength > 1000);
    assert.ok(mp3.actualSeconds >= 1);

    // !tovn (PTT with waveform)
    const vn = await convertMediaToVoiceNote(vidPath, workDir, 60);
    assert.equal(vn.opusBuffer.subarray(0, 4).toString('ascii'), 'OggS');
    assert.ok(Buffer.isBuffer(vn.waveform));
    assert.equal(vn.waveform.byteLength, 64);
    assert.ok(vn.waveform.every((v) => v >= 0 && v <= 100));

    // !smeme (including special characters that would break naive FFmpeg drawtext escaping)
    const memeWebp = await createStickerMemeWebpBuffer(imgPath, workDir, {
      topText: "100% KODE: 'AMAN'",
      bottomText: 'JALAN DI TERMUX & LINUX!',
    });
    assert.equal(memeWebp.toString('ascii', 0, 4), 'RIFF');
    assert.equal(memeWebp.toString('ascii', 8, 12), 'WEBP');
    assert.ok(memeWebp.byteLength <= 100 * 1024);
  } finally {
    await cleanupDir(workDir);
  }
});

test('strict ! command parser, argument parsers, and media resolver', () => {
  assert.equal(parseBangCommand('halo'), null);
  assert.equal(parseBangCommand('menu'), null);
  assert.equal(parseBangCommand('!'), null);
  assert.deepEqual(parseBangCommand('!menu'), { name: 'menu', argsText: '', raw: '!menu' });
  assert.deepEqual(parseBangCommand('!WM Paket Keren | Author'), {
    name: 'wm',
    argsText: 'Paket Keren | Author',
    raw: '!WM Paket Keren | Author',
  });

  assert.deepEqual(parseWatermarkArgs(''), {
    packName: 'pkri',
    authorName: 'Sticko\nhttps://pkri-sticko.vercel.app/',
  });
  assert.equal(parseWatermarkArgs('', { requireInput: true }), null);
  assert.deepEqual(parseWatermarkArgs('Anime|pkri'), {
    packName: 'Anime',
    authorName: 'pkri\nhttps://pkri-sticko.vercel.app/',
  });
  assert.deepEqual(parseWatermarkArgs('SoloPack'), {
    packName: 'SoloPack',
    authorName: 'Sticko\nhttps://pkri-sticko.vercel.app/',
  });

  assert.equal(parseMemeArgs(''), null);
  assert.deepEqual(parseMemeArgs('Teks Bawah'), { topText: '', bottomText: 'Teks Bawah' });
  assert.deepEqual(parseMemeArgs('Atas|Bawah'), { topText: 'Atas', bottomText: 'Bawah' });
  assert.deepEqual(parseMemeArgs('Atas|'), { topText: 'Atas', bottomText: '' });

  // Unwraps ephemeral + quoted media accurately
  const quotedStickerMsg = {
    key: { remoteJid: '628123@s.whatsapp.net', id: 'MSG1', fromMe: false },
    message: {
      ephemeralMessage: {
        message: {
          extendedTextMessage: {
            text: '!wm Baru|PKRI',
            contextInfo: {
              stanzaId: 'QUOTED1',
              quotedMessage: {
                stickerMessage: { isAnimated: true, url: 'https://mmg.whatsapp.net/x' },
              },
            },
          },
        },
      },
    },
  };
  assert.equal(extractCommandText(quotedStickerMsg), '!wm Baru|PKRI');
  const resolved = resolveTargetMedia(quotedStickerMsg, ['sticker']);
  assert.ok(resolved);
  assert.equal(resolved.kind, 'sticker');
  assert.equal(resolved.isQuoted, true);
  assert.equal(resolved.targetMsg.key.id, 'QUOTED1');
});

test('command router enforces ! prefix only and displays !menu cleanly', async () => {
  const sentTexts = [];
  const fakeSender = {
    async sendText(_sock, jid, text) {
      sentTexts.push({ jid, text });
    },
  };
  const IN_HOURS_WIB_MS = Date.UTC(2026, 0, 1, 13, 0, 0); // 20:00 WIB (inside 19:00-21:00 WIB)
  const router = createCommandRouter({
    sender: fakeSender,
    now: () => IN_HOURS_WIB_MS,
    getBotStatus: () => ({ connected: true, botNumber: '6285165569106' }),
  });

  const makeMsg = (remoteJid, text, extra = {}) => ({
    key: { remoteJid, id: `ID_${Math.random()}`, fromMe: false },
    message: { conversation: text, ...extra },
  });

  // Plain messages & videos without `!` must be ignored
  const ignoredPlain = await router.handleMessage({
    sock: {},
    msg: makeMsg('628111@s.whatsapp.net', 'halo'),
    replyJid: '628111@s.whatsapp.net',
    rawRemoteJid: '628111@s.whatsapp.net',
  });
  assert.equal(ignoredPlain, false);

  const ignoredVideo = await router.handleMessage({
    sock: {},
    msg: {
      key: { remoteJid: '628111@s.whatsapp.net', id: 'VID1', fromMe: false },
      message: { videoMessage: { seconds: 5 } },
    },
    replyJid: '628111@s.whatsapp.net',
    rawRemoteJid: '628111@s.whatsapp.net',
  });
  assert.equal(ignoredVideo, false);
  assert.equal(sentTexts.length, 0);

  // !menu renders all Category 1 studio commands and bot info without emojis
  const handledMenu = await router.handleMessage({
    sock: {},
    msg: makeMsg('628111@s.whatsapp.net', '!menu'),
    replyJid: '628111@s.whatsapp.net',
    rawRemoteJid: '628111@s.whatsapp.net',
  });
  assert.equal(handledMenu, true);
  assert.equal(sentTexts.length, 1);
  for (const token of ['!sa', '!s', '!wm', '!toimg', '!tovid', '!tomp3', '!tovn', '!smeme', '!menu', '19:00 - 21:00 WIB (7 PM - 9 PM)', 'https://whatsapp.com/channel/0029VbAljqF90x2s4eNaCk0A']) {
    assert.ok(sentTexts[0].text.includes(token), `!menu missing ${token}`);
  }

  // Trigger !status, !sticko, and usage guides to verify every reply stays emoji-free
  for (const [idx, cmd] of ['!status', '!sticko', '!sa', '!s', '!wm', '!toimg', '!tovid', '!tomp3', '!tovn', '!smeme'].entries()) {
    await router.handleMessage({
      sock: {},
      msg: makeMsg(`6283${idx}@s.whatsapp.net`, cmd),
      replyJid: `6283${idx}@s.whatsapp.net`,
      rawRemoteJid: `6283${idx}@s.whatsapp.net`,
    });
  }

  // Unknown !command hints !menu in DM, stays silent in group
  const beforeGroup = sentTexts.length;
  await router.handleMessage({
    sock: {},
    msg: makeMsg('120363000@g.us', '!tidakada'),
    replyJid: '120363000@g.us',
    rawRemoteJid: '120363000@g.us',
  });
  assert.equal(sentTexts.length, beforeGroup);

  await router.handleMessage({
    sock: {},
    msg: makeMsg('628222@s.whatsapp.net', '!tidakada'),
    replyJid: '628222@s.whatsapp.net',
    rawRemoteJid: '628222@s.whatsapp.net',
  });
  assert.equal(sentTexts.length, beforeGroup + 1);
  assert.ok(sentTexts[sentTexts.length - 1].text.includes('!menu'));

  const emojiRegex = /\p{Extended_Pictographic}/u;
  for (const { text } of sentTexts) {
    assert.equal(emojiRegex.test(text), false, `Found emoji in bot reply:\n${text}`);
  }
});

test('wa-media quote helper & encryption produce valid outputs', async () => {
  const sampleMsg = {
    key: { remoteJid: '628111@s.whatsapp.net', id: 'ABC123', fromMe: false },
    message: { conversation: '!menu' },
  };
  const sameJidQuote = buildQuoteContextInfo('628111@s.whatsapp.net', sampleMsg);
  assert.equal(sameJidQuote.stanzaId, 'ABC123');
  assert.equal(sameJidQuote.participant, '628111@s.whatsapp.net');

  // Mismatched @lid -> @s.whatsapp.net skips quote cleanly
  const mismatchQuote = buildQuoteContextInfo('628111@s.whatsapp.net', {
    ...sampleMsg,
    key: { remoteJid: '99999@lid', id: 'ABC123', fromMe: false },
  });
  assert.equal(mismatchQuote, undefined);

  const enc = await encryptMediaBufferForWhatsApp(Buffer.from('sticko-test-media'), 'sticker');
  assert.equal(enc.mediaKey.byteLength, 32);
  assert.equal(enc.fileSha256.byteLength, 32);
  assert.equal(enc.fileEncSha256.byteLength, 32);
  assert.ok(enc.fullEncBuffer.byteLength > 17);
});

test('Sticko 4K 16:9 WebP banner loads, caches, and attaches cleanly to !menu and !sticko', async () => {
  assert.equal(fs.existsSync(DEFAULT_BANNER_WEBP_PATH), true);
  const rawWebp = await fs.promises.readFile(DEFAULT_BANNER_WEBP_PATH);
  assert.equal(rawWebp.toString('ascii', 0, 4), 'RIFF');
  assert.equal(rawWebp.toString('ascii', 8, 12), 'WEBP');

  const webpInfo = await probeMediaInfo(DEFAULT_BANNER_WEBP_PATH);
  assert.equal(webpInfo.width, 3840);
  assert.equal(webpInfo.height, 2160);

  const banner1 = await loadBannerImageForWhatsApp(DEFAULT_BANNER_WEBP_PATH);
  const banner2 = await loadBannerImageForWhatsApp(DEFAULT_BANNER_WEBP_PATH);
  assert.ok(banner1);
  assert.equal(banner1, banner2); // cached in memory
  assert.equal(banner1.mimetype, 'image/jpeg');
  assert.equal(banner1.width, 3840);
  assert.equal(banner1.height, 2160);
  assert.deepEqual([...banner1.buffer.subarray(0, 2)], [0xff, 0xd8]);
  assert.deepEqual([...banner1.jpegThumbnail.subarray(0, 2)], [0xff, 0xd8]);

  const sentImages = [];
  const sentTexts = [];
  const router = createCommandRouter({
    now: () => Date.UTC(2026, 0, 1, 13, 0, 0), // 20:00 WIB
    sender: {
      async sendImage(_sock, jid, payload) {
        sentImages.push({ jid, payload });
      },
      async sendText(_sock, jid, text) {
        sentTexts.push({ jid, text });
      },
    },
    getBotStatus: () => ({ connected: true, botNumber: '6285165569106' }),
  });

  await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '628991@s.whatsapp.net', id: 'M1', fromMe: false }, message: { conversation: '!menu' } },
    replyJid: '628991@s.whatsapp.net',
    rawRemoteJid: '628991@s.whatsapp.net',
  });
  await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '628992@s.whatsapp.net', id: 'M2', fromMe: false }, message: { conversation: '!sticko' } },
    replyJid: '628992@s.whatsapp.net',
    rawRemoteJid: '628992@s.whatsapp.net',
  });

  assert.equal(sentImages.length, 2);
  assert.equal(sentTexts.length, 0);
  for (const { payload } of sentImages) {
    assert.equal(payload.width, 3840);
    assert.equal(payload.height, 2160);
    assert.equal(payload.mimetype, 'image/jpeg');
    assert.ok(payload.caption.length > 0 && payload.caption.length <= 1024, `Caption exceeded 1024 chars: ${payload.caption.length}`);
    assert.equal(/\p{Extended_Pictographic}/u.test(payload.caption), false);
  }
});

test('end-to-end execution of ALL commands via real MediaSender & Baileys MEDIA_PATH_MAP', async () => {
  ensureSoundStickerProtoPatch();
  const workDir = await createTempWorkDir();
  try {
    const imgPath = await createSampleImage(workDir);
    const vidPath = await createSampleAvVideo(workDir);
    const imgBuf = await fs.promises.readFile(imgPath);
    const vidBuf = await fs.promises.readFile(vidPath);
    const animWebpBuf = await convertVideoToAnimatedWebpBuffer(vidPath, workDir);
    const transPngPath = path.join(workDir, 'trans.png');
    await execFileAsync('ffmpeg', [
      '-y', '-f', 'lavfi', '-i', 'color=c=0x00ff00@0.5:s=256x256:d=1,format=rgba', '-frames:v', '1', transPngPath,
    ]);
    const transStickerBuf = await convertImageToStaticWebpBuffer(transPngPath, workDir);

    const uploadedRoutes = [];
    const relayed = [];
    const sentTexts = [];
    const sentReactions = [];
    const cachedSent = new Map();

    const fakeSock = {
      user: { id: '6285165569106:1@s.whatsapp.net' },
      async waUploadToServer(filePath, { mediaType }) {
        // Strictly validate against real Baileys MEDIA_PATH_MAP (catches invalid routes like 'ptt')
        assert.ok(MEDIA_PATH_MAP[mediaType], `Invalid Baileys upload mediaType: ${mediaType}`);
        const stat = await fs.promises.stat(filePath);
        assert.ok(stat.size > 10, `Uploaded encrypted file empty for ${mediaType}`);
        uploadedRoutes.push(mediaType);
        return {
          mediaUrl: `https://mmg.whatsapp.net${MEDIA_PATH_MAP[mediaType]}/mock`,
          directPath: `${MEDIA_PATH_MAP[mediaType]}/mock`,
        };
      },
      async relayMessage(jid, payload, { messageId }) {
        // Verify full WAProto serialization succeeds without error
        const encoded = proto.Message.encode(payload).finish();
        assert.ok(encoded.byteLength > 10);
        const decoded = proto.Message.decode(encoded);
        relayed.push({ jid, messageId, payload, decoded, encoded });
      },
      async sendMessage(jid, content, opts = {}) {
        if (content.react) {
          sentReactions.push({ jid, emoji: content.react.text, msgId: content.react.key?.id });
          return { key: { remoteJid: jid, id: `RCT_${sentReactions.length}` } };
        }
        sentTexts.push({ jid, text: content.text, opts });
        return { key: { remoteJid: jid, id: opts.messageId }, message: { conversation: content.text } };
      },
    };

    const mediaMap = new Map([
      ['VID_ID', vidBuf],
      ['IMG_ID', imgBuf],
      ['ANIM_STK_ID', animWebpBuf],
      ['TRANS_STK_ID', transStickerBuf],
    ]);

    const sender = createMediaSender({
      rememberSentMessage: (jid, id, m) => cachedSent.set(`${jid}:${id}`, m),
    });

    const router = createCommandRouter({
      sender,
      now: () => Date.UTC(2026, 0, 1, 13, 0, 0), // 20:00 WIB
      getBotStatus: () => ({ connected: true, botNumber: '6285165569106' }),
      downloadMedia: async (targetMsg) => {
        const buf = mediaMap.get(targetMsg.key.id);
        assert.ok(buf, `Missing mock media for key ${targetMsg.key.id}`);
        return buf;
      },
    });

    const runCmd = (userId, id, message) =>
      router.handleMessage({
        sock: fakeSock,
        msg: { key: { remoteJid: `${userId}@s.whatsapp.net`, id, fromMe: false }, message },
        replyJid: `${userId}@s.whatsapp.net`,
        rawRemoteJid: `${userId}@s.whatsapp.net`,
      });

    // 1. !menu & !sticko (4K banner imageMessage)
    await runCmd('62801', 'M1', { conversation: '!menu' });
    await runCmd('62801', 'M2', { conversation: '!sticko' });
    // 2. !status & !ping (text)
    await runCmd('62801', 'M3', { conversation: '!status' });
    await runCmd('62801', 'M4', { conversation: '!ping' });
    assert.equal(sentTexts.length, 2);

    // 3. !sa (video -> sound sticker with embedded field 26 AudioMessage)
    await runCmd('62802', 'VID_ID', { videoMessage: { caption: '!sa PaketAudio|PKRI', seconds: 2 } });
    // 4. !s on photo & !s on video
    await runCmd('62803', 'IMG_ID', { imageMessage: { caption: '!s Foto|PKRI' } });
    await runCmd('62804', 'VID_ID', { videoMessage: { caption: '!s Anim|PKRI', seconds: 2 } });
    // 5. !wm on quoted animated sticker
    await runCmd('62805', 'WM1', {
      extendedTextMessage: {
        text: '!wm Baru|Sticko',
        contextInfo: { stanzaId: 'ANIM_STK_ID', quotedMessage: { stickerMessage: { isAnimated: true } } },
      },
    });
    // 6. !toimg on quoted transparent sticker
    await runCmd('62806', 'TI1', {
      extendedTextMessage: {
        text: '!toimg',
        contextInfo: { stanzaId: 'TRANS_STK_ID', quotedMessage: { stickerMessage: { isAnimated: false } } },
      },
    });
    // 7. !tovid & !togif on quoted animated sticker
    await runCmd('62807', 'TV1', {
      extendedTextMessage: {
        text: '!tovid',
        contextInfo: { stanzaId: 'ANIM_STK_ID', quotedMessage: { stickerMessage: { isAnimated: true } } },
      },
    });
    await runCmd('62808', 'TG1', {
      extendedTextMessage: {
        text: '!togif',
        contextInfo: { stanzaId: 'ANIM_STK_ID', quotedMessage: { stickerMessage: { isAnimated: true } } },
      },
    });
    // 8. !tomp3 & !tovn on quoted video (proves PTT uploads via 'audio' route, NOT broken 'ptt'!)
    await runCmd('62809', 'MP1', {
      extendedTextMessage: {
        text: '!tomp3',
        contextInfo: { stanzaId: 'VID_ID', quotedMessage: { videoMessage: { seconds: 2 } } },
      },
    });
    await runCmd('62810', 'VN1', {
      extendedTextMessage: {
        text: '!tovn',
        contextInfo: { stanzaId: 'VID_ID', quotedMessage: { videoMessage: { seconds: 2 } } },
      },
    });
    // 9. !smeme on photo
    await runCmd('62811', 'IMG_ID', { imageMessage: { caption: '!smeme ATAS|BAWAH' } });

    // Verify zero error texts were sent during all 14 command runs
    assert.equal(sentTexts.length, 2, `Unexpected error replies: ${JSON.stringify(sentTexts.slice(2))}`);
    assert.equal(relayed.length, 12);
    assert.ok(!uploadedRoutes.includes('ptt'), 'Must never pass "ptt" to waUploadToServer');

    // Verify specific relayed payloads
    const vnMsg = relayed.find((r) => r.jid === '62810@s.whatsapp.net');
    assert.equal(vnMsg.decoded.audioMessage.ptt, true);
    assert.equal(vnMsg.decoded.audioMessage.mimetype, 'audio/ogg; codecs=opus');
    assert.equal(vnMsg.decoded.audioMessage.waveform.length, 64);

    const mp3Msg = relayed.find((r) => r.jid === '62809@s.whatsapp.net');
    assert.equal(mp3Msg.decoded.audioMessage.ptt, false);
    assert.equal(mp3Msg.decoded.audioMessage.mimetype, 'audio/mpeg');

    const gifMsg = relayed.find((r) => r.jid === '62808@s.whatsapp.net');
    assert.equal(gifMsg.decoded.videoMessage.gifPlayback, true);

    const toImgMsg = relayed.find((r) => r.jid === '62806@s.whatsapp.net');
    assert.equal(toImgMsg.decoded.imageMessage.mimetype, 'image/png');
    assert.ok(toImgMsg.decoded.imageMessage.jpegThumbnail.length > 50);

    // Verify cached messages exist for every relayed & text message (E2EE retry readiness)
    assert.ok(cachedSent.size >= 14);

    // Verify dynamic emoji reaction sequence (⏳ on start -> matching emoji when finished)
    const reactionsFor = (jid, msgId) =>
      sentReactions.filter((r) => r.jid === jid && r.msgId === msgId).map((r) => r.emoji);
    assert.deepEqual(reactionsFor('62801@s.whatsapp.net', 'M1'), ['⏳', '✅']);
    assert.deepEqual(reactionsFor('62802@s.whatsapp.net', 'VID_ID'), ['⏳', '🔊']);
    assert.deepEqual(reactionsFor('62803@s.whatsapp.net', 'IMG_ID'), ['⏳', '✨']);
    assert.deepEqual(reactionsFor('62806@s.whatsapp.net', 'TI1'), ['⏳', '🖼️']);
    assert.deepEqual(reactionsFor('62807@s.whatsapp.net', 'TV1'), ['⏳', '🎬']);
    assert.deepEqual(reactionsFor('62809@s.whatsapp.net', 'MP1'), ['⏳', '🎵']);
    assert.deepEqual(reactionsFor('62810@s.whatsapp.net', 'VN1'), ['⏳', '🎙️']);
    assert.deepEqual(reactionsFor('62811@s.whatsapp.net', 'IMG_ID'), ['⏳', '✨']);

    // 10. Verify burst throttle notifies politely after >6 commands in 10s (and never drops 2 sequential commands!)
    const burstUser = '62899';
    for (let i = 0; i < 7; i++) {
      await runCmd(burstUser, `B${i}`, { conversation: '!ping' });
    }
    const burstReplies = sentTexts.filter((t) => t.jid === `${burstUser}@s.whatsapp.net`);
    assert.equal(burstReplies.length, 7); // 6 normal + 1 polite throttle notice
    assert.ok(burstReplies[6].text.includes('Terlalu banyak perintah'));
  } finally {
    await cleanupDir(workDir);
  }
});

test('convertVideoToAnimatedWebpBuffer preserves native 30 FPS smoothness under 500 KB', async () => {
  const workDir = await createTempWorkDir();
  try {
    const vid30Path = path.join(workDir, 'smooth_30fps.mp4');
    await execFileAsync('ffmpeg', [
      '-y',
      '-f', 'lavfi', '-i', 'color=c=0x1e3a5f:s=720x720:r=30:d=3',
      '-f', 'lavfi', '-i', 'color=c=0xf09a06:s=160x160:r=30:d=3',
      '-filter_complex', "[0:v][1:v]overlay=x='(W-w)/2+160*sin(2*PI*t/2)':y='(H-h)/2+100*cos(2*PI*t/3)'",
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
      vid30Path,
    ]);

    const info = await probeMediaInfo(vid30Path);
    assert.ok(info.fps >= 29 && info.fps <= 31, `Expected ~30fps source, got ${info.fps}`);

    const webpBuf = await convertVideoToAnimatedWebpBuffer(vid30Path, workDir);
    assert.equal(isAnimatedWebp(webpBuf), true);
    assert.ok(webpBuf.byteLength <= 496 * 1024, `Exceeded 496KB: ${webpBuf.byteLength}`);

    const { frames } = extractAnimatedWebpFrames(webpBuf);
    const totalMs = frames.reduce((acc, f) => acc + f.durationMs, 0);
    const effectiveFps = (frames.length * 1000) / Math.max(totalMs, 1);
    assert.ok(frames.length >= 75, `Expected ~90 frames (30fps), got ${frames.length}`);
    assert.ok(effectiveFps >= 25, `Expected >=25fps preserved, got ${effectiveFps.toFixed(1)}fps`);
  } finally {
    await cleanupDir(workDir);
  }
});

test('convertVideoToAnimatedWebpBuffer keeps high visual fidelity (SSIM/PSNR) and accurate BT.709 color under 500 KB', async () => {
  const workDir = await createTempWorkDir();
  try {
    const measureQuality = async (srcPath, webpBuf, isSquare) => {
      const outPath = path.join(workDir, `q_${isSquare ? 'sq' : 'port'}.webp`);
      const decPath = path.join(workDir, `dec_${isSquare ? 'sq' : 'port'}.nut`);
      const refPath = path.join(workDir, `ref_${isSquare ? 'sq' : 'port'}.nut`);
      await fs.promises.writeFile(outPath, webpBuf);

      const { frames } = extractAnimatedWebpFrames(webpBuf);
      const totalMs = frames.reduce((acc, f) => acc + f.durationMs, 0);
      const fps = Math.round((frames.length * 1000) / Math.max(totalMs, 1));

      await execFileAsync('ffmpeg', [
        '-y', '-v', 'error', '-i', outPath, '-fps_mode', 'passthrough',
        '-vf', 'format=rgb24', '-c:v', 'rawvideo', decPath,
      ]);
      const refVf = isSquare
        ? `fps=${fps},scale=512:512:flags=lanczos+accurate_rnd+full_chroma_int,format=rgb24`
        : `fps=${fps},scale=512:512:force_original_aspect_ratio=decrease:flags=lanczos+accurate_rnd+full_chroma_int,format=rgba,pad=512:512:(ow-iw)/2:(oh-ih)/2:color=#00000000,format=rgb24`;
      await execFileAsync('ffmpeg', [
        '-y', '-v', 'error', '-i', srcPath, '-t', '10',
        '-vf', refVf, '-c:v', 'rawvideo', refPath,
      ]);
      const { stderr } = await execFileAsync('ffmpeg', [
        '-v', 'info', '-i', decPath, '-i', refPath,
        '-filter_complex', '[0:v]setpts=N/TB,split[a1][a2];[1:v]setpts=N/TB,split[b1][b2];[a1][b1]ssim;[a2][b2]psnr',
        '-f', 'null', '-',
      ]);
      const ssim = Number((stderr.match(/SSIM.*All:([0-9.]+)/) || [])[1] || 0);
      const psnr = Number((stderr.match(/PSNR.*average:([0-9.]+)/) || [])[1] || 0);
      return { fps, ssim, psnr };
    };

    // 1. Realistic 6s 30fps BT.709 portrait clip (old 30fps-at-all-costs ladder collapsed to ~16.6 dB / 0.72 SSIM)
    const portPath = path.join(workDir, 'bt709_port6s.mp4');
    await execFileAsync('ffmpeg', [
      '-y', '-v', 'error',
      '-f', 'lavfi', '-i', 'smptehdbars=size=540x960:rate=30:duration=6',
      '-f', 'lavfi', '-i', 'testsrc2=size=540x960:rate=30:duration=6',
      '-filter_complex', "[0:v][1:v]blend=all_expr='A*(0.5+0.4*sin(T*2+X/120))+B*(0.5-0.4*sin(T*2+X/120))',format=yuv420p",
      '-c:v', 'libx264', '-crf', '23', '-pix_fmt', 'yuv420p',
      '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709',
      portPath,
    ]);
    const portWebp = await convertVideoToAnimatedWebpBuffer(portPath, workDir);
    assert.equal(isAnimatedWebp(portWebp), true);
    assert.ok(portWebp.byteLength <= 496 * 1024, `Portrait exceeded 496KB: ${portWebp.byteLength}`);
    const portQ = await measureQuality(portPath, portWebp, false);
    assert.ok(portQ.fps >= 20, `Expected smooth >=20fps (not choppy), got ${portQ.fps}fps`);
    assert.ok(portQ.ssim >= 0.86, `Expected crisp SSIM >=0.86, got ${portQ.ssim}`);
    assert.ok(portQ.psnr >= 28.5, `Expected high PSNR >=28.5 dB, got ${portQ.psnr} dB`);

    // Verify ANMF NO_BLEND bit (0x02) is set so transparent moving frames never leave ghost trails
    let offset = 12;
    let checkedAnmf = 0;
    while (offset + 8 <= portWebp.byteLength) {
      const fourcc = portWebp.toString('ascii', offset, offset + 4);
      const sz = portWebp.readUInt32LE(offset + 4);
      if (fourcc === 'ANMF' && sz >= 16) {
        assert.equal((portWebp[offset + 8 + 15] & 0x02) !== 0, true, 'ANMF NO_BLEND flag must be set');
        checkedAnmf += 1;
      }
      offset += 8 + sz + (sz & 1);
    }
    assert.ok(checkedAnmf >= 100, `Expected >=100 ANMF frames, got ${checkedAnmf}`);

    // 2. BT.709 1:1 full-square clip (guards against BT.709->BT.601 color shift & choppy FPS drops)
    const sqPath = path.join(workDir, 'bt709_sq4s.mp4');
    await execFileAsync('ffmpeg', [
      '-y', '-v', 'error',
      '-f', 'lavfi', '-i', 'smptehdbars=size=720x720:rate=30:duration=4',
      '-f', 'lavfi', '-i', 'testsrc2=size=720x720:rate=30:duration=4',
      '-filter_complex', "[0:v][1:v]blend=all_expr='A*(0.5+0.4*sin(T*2+X/120))+B*(0.5-0.4*sin(T*2+X/120))',format=yuv420p",
      '-c:v', 'libx264', '-crf', '23', '-pix_fmt', 'yuv420p',
      '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709',
      sqPath,
    ]);
    const sqWebp = await convertVideoToAnimatedWebpBuffer(sqPath, workDir);
    assert.equal(isAnimatedWebp(sqWebp), true);
    assert.ok(sqWebp.byteLength <= 496 * 1024, `Square exceeded 496KB: ${sqWebp.byteLength}`);
    const sqQ = await measureQuality(sqPath, sqWebp, true);
    assert.ok(sqQ.fps >= 20, `Expected smooth square >=20fps, got ${sqQ.fps}fps`);
    assert.ok(sqQ.ssim >= 0.85, `Expected accurate square SSIM >=0.85, got ${sqQ.ssim}`);
    assert.ok(sqQ.psnr >= 27.5, `Expected accurate BT.709 PSNR >=27.5 dB, got ${sqQ.psnr} dB`);
  } finally {
    await cleanupDir(workDir);
  }
});

test('operating hours (19:00-21:00 WIB) auto-reply outside active hours without downloading media', async () => {
  // Boundary checks (WIB = UTC+7)
  assert.equal(getOperatingScheduleStatus(Date.UTC(2026, 0, 1, 11, 59, 0)).isActive, false); // 18:59 WIB
  assert.equal(getOperatingScheduleStatus(Date.UTC(2026, 0, 1, 12, 0, 0)).isActive, true);   // 19:00 WIB
  assert.equal(getOperatingScheduleStatus(Date.UTC(2026, 0, 1, 13, 59, 0)).isActive, true);  // 20:59 WIB
  assert.equal(getOperatingScheduleStatus(Date.UTC(2026, 0, 1, 14, 0, 0)).isActive, false);  // 21:00 WIB

  let mockNow = Date.UTC(2026, 0, 1, 5, 30, 0); // 12:30 WIB (outside active hours)
  let downloadCalls = 0;
  const sentTexts = [];
  const router = createCommandRouter({
    now: () => mockNow,
    sender: {
      async sendText(_sock, jid, text) {
        sentTexts.push({ jid, text });
      },
    },
    downloadMedia: async () => {
      downloadCalls++;
      return Buffer.alloc(16);
    },
  });

  // 1. !menu outside active hours triggers 2 clean emoji-free messages:
  //    (1) Off-hours notice, (2) Sticko App alternative for Stiker Audio
  const res1 = await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '628777@s.whatsapp.net', id: 'OH1', fromMe: false }, message: { conversation: '!menu' } },
    replyJid: '628777@s.whatsapp.net',
    rawRemoteJid: '628777@s.whatsapp.net',
  });
  assert.equal(res1, false);
  assert.equal(sentTexts.length, 2);
  assert.ok(sentTexts[0].text.includes('DI LUAR JAM AKTIF'));
  assert.ok(sentTexts[0].text.includes('19:00 - 21:00 WIB (7 PM - 9 PM)'));
  assert.ok(sentTexts[0].text.includes('12:30 WIB'));
  assert.equal(/\p{Extended_Pictographic}/u.test(sentTexts[0].text), false);

  assert.ok(sentTexts[1].text.includes('APLIKASI STICKO'));
  assert.ok(sentTexts[1].text.includes('Stiker Audio'));
  assert.ok(sentTexts[1].text.includes('Kirim Stiker Bersuara via Bot WA'));
  assert.equal(/\p{Extended_Pictographic}/u.test(sentTexts[1].text), false);

  // 2. Immediate follow-up !sa inside cooldown is suppressed and NEVER downloads media
  const res2 = await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '628777@s.whatsapp.net', id: 'OH2', fromMe: false }, message: { videoMessage: { caption: '!sa', seconds: 3 } } },
    replyJid: '628777@s.whatsapp.net',
    rawRemoteJid: '628777@s.whatsapp.net',
  });
  assert.equal(res2, false);
  assert.equal(downloadCalls, 0);
  assert.equal(sentTexts.length, 2);

  // 3. After cooldown elapses (61s), both off-hours messages trigger again cleanly
  mockNow += 61_000;
  await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '628777@s.whatsapp.net', id: 'OH3', fromMe: false }, message: { conversation: '!status' } },
    replyJid: '628777@s.whatsapp.net',
    rawRemoteJid: '628777@s.whatsapp.net',
  });
  assert.equal(sentTexts.length, 4);

  // 4. Plain chat without `!` outside active hours is still ignored
  await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '628888@s.whatsapp.net', id: 'OH4', fromMe: false }, message: { conversation: 'halo' } },
    replyJid: '628888@s.whatsapp.net',
    rawRemoteJid: '628888@s.whatsapp.net',
  });
  assert.equal(sentTexts.length, 4);

  // Direct helper checks
  const sampleReply = buildOffHoursAutoReply(Date.UTC(2026, 0, 1, 14, 15, 0));
  assert.ok(sampleReply.includes('21:15 WIB'));
  assert.equal(/\p{Extended_Pictographic}/u.test(sampleReply), false);
  const sampleAppReply = buildOffHoursStickoAppReply();
  assert.ok(sampleAppReply.includes('APLIKASI STICKO'));
  assert.equal(/\p{Extended_Pictographic}/u.test(sampleAppReply), false);
});

test('wa-connection resolves freshest WA Web version with fallback & classifies all disconnect codes cleanly', async () => {
  // 1. Prefers live wa-web version and caches it
  const cache = {};
  let waWebCalls = 0;
  let baileysCalls = 0;
  const r1 = await resolveWhatsAppWebVersion({
    fetchWaWeb: async () => {
      waWebCalls++;
      return { version: [2, 3000, 1056685290], isLatest: true };
    },
    fetchBaileys: async () => {
      baileysCalls++;
      return { version: [2, 3000, 1056491763], isLatest: true };
    },
    cache,
  });
  assert.deepEqual(r1.version, [2, 3000, 1056685290]);
  assert.equal(r1.source, 'wa-web');
  assert.equal(waWebCalls, 1);
  assert.equal(baileysCalls, 0);

  // Cache hit avoids redundant HTTP calls on fast reconnect
  const r2 = await resolveWhatsAppWebVersion({
    fetchWaWeb: async () => {
      waWebCalls++;
      return { version: [2, 3000, 999], isLatest: true };
    },
    cache,
  });
  assert.deepEqual(r2.version, [2, 3000, 1056685290]);
  assert.equal(waWebCalls, 1);

  // Fallback to Baileys GitHub JSON when web.whatsapp.com fails
  const r3 = await resolveWhatsAppWebVersion({
    fetchWaWeb: async () => {
      throw new Error('EAI_AGAIN');
    },
    fetchBaileys: async () => ({ version: [2, 3000, 1056491763], isLatest: true }),
    forceRefresh: true,
    cache: {},
  });
  assert.deepEqual(r3.version, [2, 3000, 1056491763]);
  assert.equal(r3.source, 'baileys-github');

  // 2. Exponential backoff stays bounded
  assert.equal(computeReconnectDelayMs(1, 2000), 2000);
  assert.equal(computeReconnectDelayMs(2, 2000), 4000);
  assert.equal(computeReconnectDelayMs(10, 2000), 30_000);

  // 3. Disconnect classifications
  const d515 = classifyDisconnect({ error: { output: { statusCode: 515 } } }, { attempt: 1 });
  assert.equal(d515.shouldReconnect, true);
  assert.equal(d515.delayMs, 1000);

  const d401 = classifyDisconnect({ error: { output: { statusCode: 401 } } }, { attempt: 1 });
  assert.equal(d401.shouldReconnect, false);
  assert.ok(d401.hint.includes('reset-auth'));

  const d440 = classifyDisconnect({ error: { output: { statusCode: 440 } } }, { attempt: 1 });
  assert.equal(d440.shouldReconnect, false);
  assert.ok(d440.reasonLabel.includes('440'));

  const d405First = classifyDisconnect({ error: { output: { statusCode: 405 } } }, { attempt: 1, isRegistered: false });
  assert.equal(d405First.shouldReconnect, true);
  assert.equal(d405First.forceVersionRefresh, true);

  const d405Loop = classifyDisconnect({ error: { output: { statusCode: 405 } } }, { attempt: 4, isRegistered: false });
  assert.equal(d405Loop.shouldReconnect, false);
  assert.ok(d405Loop.hint.includes('reset-auth'));

  const d408 = classifyDisconnect({ error: { output: { statusCode: 408 }, message: 'Timed Out' } }, { attempt: 2 });
  assert.equal(d408.shouldReconnect, true);
  assert.equal(d408.errorMessage, 'Timed Out');
});

test('admin configured via env/options bypasses operating hours 24/7 while non-admins get off-hours reply & reactions adapt cleanly', async () => {
  const TEST_ADMIN = '6289900001111';
  assert.equal(normalizeAdminPhoneDigits('089900001111'), TEST_ADMIN);
  assert.equal(normalizeAdminPhoneDigits('+62 899-0000-1111'), TEST_ADMIN);
  assert.equal(normalizeAdminPhoneDigits(`${TEST_ADMIN}@s.whatsapp.net`), TEST_ADMIN);
  assert.equal(normalizeAdminPhoneDigits('120363000@g.us'), '');
  assert.equal(normalizeAdminPhoneDigits('236271033172081@lid'), '');
  // Default public source must NOT hardcode any personal admin phone number
  assert.equal(DEFAULT_ADMIN_NUMBERS.length, 0);

  // Verify BOT_ADMIN_NUMBERS env parsing works cleanly
  const prevEnv = process.env.BOT_ADMIN_NUMBERS;
  process.env.BOT_ADMIN_NUMBERS = `089900001111, +62 899-0000-2222`;
  try {
    const parsedFromEnv = parseAdminNumbers();
    assert.ok(parsedFromEnv.has('6289900001111'));
    assert.ok(parsedFromEnv.has('6289900002222'));
  } finally {
    if (prevEnv === undefined) delete process.env.BOT_ADMIN_NUMBERS;
    else process.env.BOT_ADMIN_NUMBERS = prevEnv;
  }

  const sentTexts = [];
  const sentReactions = [];
  const offHoursWib = Date.UTC(2026, 0, 1, 5, 15, 0); // 12:15 WIB (outside 19:00-21:00 WIB)

  const router = createCommandRouter({
    now: () => offHoursWib,
    adminNumbers: [TEST_ADMIN],
    sender: {
      async sendText(_sock, jid, text) {
        sentTexts.push({ jid, text });
      },
      async sendReaction(_sock, jid, msg, emoji) {
        sentReactions.push({ jid, msgId: msg.key.id, emoji });
      },
    },
    downloadMedia: async () => {
      throw new Error('simulated download error');
    },
  });

  // 1. Configured admin executes !menu outside active hours cleanly
  const adminOk = await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: `${TEST_ADMIN}@s.whatsapp.net`, id: 'ADM1', fromMe: false }, message: { conversation: '!menu' } },
    replyJid: `${TEST_ADMIN}@s.whatsapp.net`,
    rawRemoteJid: `${TEST_ADMIN}@s.whatsapp.net`,
  });
  assert.equal(adminOk, true);
  assert.ok(sentTexts[0].text.includes('!sa'));
  assert.deepEqual(
    sentReactions.filter((r) => r.msgId === 'ADM1').map((r) => r.emoji),
    ['⏳', '✅'],
  );

  // 2. Admin messaging via @lid with senderPn also bypasses operating hours
  const adminLidOk = await router.handleMessage({
    sock: {},
    msg: {
      key: { remoteJid: '9988776655@lid', senderPn: `${TEST_ADMIN}@s.whatsapp.net`, id: 'ADM2', fromMe: false },
      message: { conversation: '!status' },
    },
    replyJid: `${TEST_ADMIN}@s.whatsapp.net`,
    rawRemoteJid: '9988776655@lid',
  });
  assert.equal(adminLidOk, true);
  assert.deepEqual(
    sentReactions.filter((r) => r.msgId === 'ADM2').map((r) => r.emoji),
    ['⏳', '✅'],
  );

  // 3. Admin sending !sa without media gets ⏳ -> ⚠️ (warn outcome)
  await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: `${TEST_ADMIN}@s.whatsapp.net`, id: 'ADM3', fromMe: false }, message: { conversation: '!sa' } },
    replyJid: `${TEST_ADMIN}@s.whatsapp.net`,
    rawRemoteJid: `${TEST_ADMIN}@s.whatsapp.net`,
  });
  assert.deepEqual(
    sentReactions.filter((r) => r.msgId === 'ADM3').map((r) => r.emoji),
    ['⏳', '⚠️'],
  );

  // 4. Admin triggering download failure gets ⏳ -> ❌ (error outcome)
  await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: `${TEST_ADMIN}@s.whatsapp.net`, id: 'ADM4', fromMe: false }, message: { videoMessage: { caption: '!sa', seconds: 3 } } },
    replyJid: `${TEST_ADMIN}@s.whatsapp.net`,
    rawRemoteJid: `${TEST_ADMIN}@s.whatsapp.net`,
  });
  assert.deepEqual(
    sentReactions.filter((r) => r.msgId === 'ADM4').map((r) => r.emoji),
    ['⏳', '❌'],
  );

  // 5. Non-admin user outside active hours is blocked with ⏰ reaction + 2 off-hours messages
  const nonAdminRes = await router.handleMessage({
    sock: {},
    msg: { key: { remoteJid: '6281234567890@s.whatsapp.net', id: 'USR1', fromMe: false }, message: { conversation: '!menu' } },
    replyJid: '6281234567890@s.whatsapp.net',
    rawRemoteJid: '6281234567890@s.whatsapp.net',
  });
  assert.equal(nonAdminRes, false);
  assert.ok(sentTexts[sentTexts.length - 2].text.includes('DI LUAR JAM AKTIF'));
  assert.ok(sentTexts[sentTexts.length - 1].text.includes('APLIKASI STICKO'));
  assert.deepEqual(
    sentReactions.filter((r) => r.msgId === 'USR1').map((r) => r.emoji),
    ['⏰'],
  );

  // Sanity check isAdminSender in groups (only participant matching admin counts, never group JID)
  const adminSet = new Set(['6289900001111']);
  assert.equal(
    isAdminSender(
      {
        msg: { key: { remoteJid: '120363000@g.us', participant: '6289900001111@s.whatsapp.net' } },
        replyJid: '120363000@g.us',
        rawRemoteJid: '120363000@g.us',
      },
      adminSet,
    ),
    true,
  );
  assert.equal(
    isAdminSender(
      {
        msg: { key: { remoteJid: '120363000@g.us', participant: '628999999999@s.whatsapp.net' } },
        replyJid: '120363000@g.us',
        rawRemoteJid: '120363000@g.us',
      },
      adminSet,
    ),
    false,
  );
});

test('admin !setch and !postch upload plaintext newsletter media & dispatch valid @newsletter sound sticker stanza', async () => {
  ensureSoundStickerProtoPatch();

  // Parser checks
  assert.deepEqual(
    parseChannelReference('https://whatsapp.com/channel/0029VaStickoTest123/?ref=share'),
    { type: 'invite', value: '0029VaStickoTest123' },
  );
  assert.deepEqual(
    parseChannelReference('120363999888777666@newsletter'),
    { type: 'jid', value: '120363999888777666@newsletter' },
  );
  assert.deepEqual(
    parsePostChannelArgs('https://whatsapp.com/channel/0029VaStickoTest123 PaketCh|Admin'),
    {
      channelRef: { type: 'invite', value: '0029VaStickoTest123' },
      watermarkText: 'PaketCh|Admin',
    },
  );
  assert.deepEqual(parsePostChannelArgs('PaketCh|Admin'), {
    channelRef: null,
    watermarkText: 'PaketCh|Admin',
  });

  const workDir = await createTempWorkDir();
  try {
    const imgPath = await createSampleImage(workDir);
    const vidPath = await createSampleAvVideo(workDir);
    const imgBuf = await fs.promises.readFile(imgPath);
    const vidBuf = await fs.promises.readFile(vidPath);
    const cfgPath = path.join(workDir, 'channel_cfg.json');

    const uploadRequests = [];
    const sentNodes = [];
    const sentTexts = [];
    const sentReactions = [];
    let mockRole = 'ADMIN';

    const fakeSock = {
      user: { id: '6285165569106:1@s.whatsapp.net' },
      async refreshMediaConn() {
        return { auth: 'TEST_AUTH_TOKEN', hosts: [{ hostname: 'mmg.whatsapp.net' }] };
      },
      async newsletterMetadata(type, key) {
        if (type === 'invite' && key === '0029VaStickoTest123') {
          return {
            id: '120363999888777666@newsletter',
            name: 'Sticko Official Channel',
            viewer_metadata: { role: mockRole },
          };
        }
        return {
          id: key,
          name: 'Sticko Official Channel',
          viewer_metadata: { role: mockRole },
        };
      },
      async sendNode(stanza) {
        sentNodes.push(stanza);
      },
      async sendMessage(jid, content, opts = {}) {
        if (content.react) {
          sentReactions.push({ jid, msgId: content.react.key?.id, emoji: content.react.text });
          return { key: { remoteJid: jid, id: `RCT_${sentReactions.length}` } };
        }
        sentTexts.push({ jid, text: content.text, opts });
        return { key: { remoteJid: jid, id: opts.messageId || 'T1' }, message: { conversation: content.text } };
      },
    };

    const fakeFetch = async (url, init) => {
      uploadRequests.push({ url, method: init.method, headers: init.headers, body: init.body });
      const isAudio = url.includes('/newsletter/newsletter-audio/');
      return {
        ok: true,
        status: 200,
        async json() {
          return {
            url: `https://mmg.whatsapp.net/m1/v/t62.${isAudio ? 'audio' : 'sticker'}`,
            direct_path: `/m1/v/t62.${isAudio ? 'audio' : 'sticker'}`,
            handle: isAudio ? 'HANDLE_AUDIO_1' : 'HANDLE_STICKER_1',
          };
        },
      };
    };

    const TEST_CH_ADMIN = '6289900001111';
    const sender = createMediaSender({ rememberSentMessage: () => {} });
    const router = createCommandRouter({
      sender,
      adminNumbers: [TEST_CH_ADMIN],
      now: () => Date.UTC(2026, 0, 1, 5, 30, 0), // 12:30 WIB (outside active hours; admin still works 24/7!)
      channelConfigPath: cfgPath,
      newsletterFetch: fakeFetch,
      downloadMedia: async (targetMsg) => (targetMsg.key.id === 'CH_VID' ? vidBuf : imgBuf),
    });

    // Verify admin !menu stays <= 1024 chars and includes !postch & !setch (while non-admin hides them)
    const adminMenu = router.buildMenuText({ isAdmin: true });
    const userMenu = router.buildMenuText({ isAdmin: false });
    assert.ok(adminMenu.includes('!postch') && adminMenu.includes('!setch'));
    assert.ok(!userMenu.includes('!postch') && !userMenu.includes('!setch'));
    assert.ok(adminMenu.length <= 1024, `Admin menu exceeded 1024 chars: ${adminMenu.length}`);
    assert.equal(/\p{Extended_Pictographic}/u.test(adminMenu), false);

    // 1. Non-admin during active hours is rejected from !postch with ⛔
    const activeRouter = createCommandRouter({
      sender,
      adminNumbers: [TEST_CH_ADMIN],
      now: () => Date.UTC(2026, 0, 1, 13, 0, 0), // 20:00 WIB
      channelConfigPath: cfgPath,
      newsletterFetch: fakeFetch,
    });
    const nonAdminBlocked = await activeRouter.handleMessage({
      sock: fakeSock,
      msg: { key: { remoteJid: '628111222333@s.whatsapp.net', id: 'NA1', fromMe: false }, message: { conversation: '!setch https://whatsapp.com/channel/0029VaStickoTest123' } },
      replyJid: '628111222333@s.whatsapp.net',
      rawRemoteJid: '628111222333@s.whatsapp.net',
    });
    assert.equal(nonAdminBlocked, false);
    assert.deepEqual(
      sentReactions.filter((r) => r.msgId === 'NA1').map((r) => r.emoji),
      ['⛔'],
    );
    assert.equal(sentNodes.length, 0);

    // 2. Bot lacking admin role in channel fails clearly before any upload
    mockRole = 'SUBSCRIBER';
    await router.handleMessage({
      sock: fakeSock,
      msg: { key: { remoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`, id: 'SC_FAIL', fromMe: false }, message: { conversation: '!setch https://whatsapp.com/channel/0029VaStickoTest123' } },
      replyJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
      rawRemoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
    });
    assert.ok(sentTexts[sentTexts.length - 1].text.includes('Admin Saluran'));
    assert.deepEqual(
      sentReactions.filter((r) => r.msgId === 'SC_FAIL').map((r) => r.emoji),
      ['⏳', '❌'],
    );

    // 3. Admin configures default channel with !setch
    mockRole = 'ADMIN';
    await router.handleMessage({
      sock: fakeSock,
      msg: { key: { remoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`, id: 'SC_OK', fromMe: false }, message: { conversation: '!setch https://whatsapp.com/channel/0029VaStickoTest123' } },
      replyJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
      rawRemoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
    });
    assert.ok(sentTexts[sentTexts.length - 1].text.includes('SALURAN DEFAULT TERSIMPAN'));
    assert.deepEqual(
      sentReactions.filter((r) => r.msgId === 'SC_OK').map((r) => r.emoji),
      ['⏳', '✅'],
    );

    // 4. Admin sends video with !postch (using saved default channel) -> sound sticker to @newsletter
    await router.handleMessage({
      sock: fakeSock,
      msg: { key: { remoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`, id: 'CH_VID', fromMe: false }, message: { videoMessage: { caption: '!postch StickoCh|Admin', seconds: 2 } } },
      replyJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
      rawRemoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
    });

    assert.equal(uploadRequests.length, 2);
    assert.ok(uploadRequests[0].url.includes('/newsletter/newsletter-image/'));
    assert.ok(uploadRequests[1].url.includes('/newsletter/newsletter-audio/'));
    // Plaintext upload: raw WebP RIFF header & raw OggS header (NOT AES-encrypted ciphertext!)
    assert.equal(uploadRequests[0].body.subarray(0, 4).toString('ascii'), 'RIFF');
    assert.equal(uploadRequests[1].body.subarray(0, 4).toString('ascii'), 'OggS');

    assert.equal(sentNodes.length, 1);
    const stanza = sentNodes[0];
    assert.equal(stanza.tag, 'message');
    assert.equal(stanza.attrs.to, '120363999888777666@newsletter');
    assert.equal(stanza.attrs.type, 'media');
    assert.equal(stanza.attrs.media_id, 'HANDLE_STICKER_1');
    assert.equal(stanza.content[0].tag, 'plaintext');
    assert.equal(stanza.content[0].attrs.mediatype, 'sticker');

    // Verify encoded newsletter protobuf decodes cleanly without mediaKey & carries embedded audio
    const decodedMsg = proto.Message.decode(stanza.content[0].content);
    assert.ok(decodedMsg.stickerMessage);
    assert.equal(decodedMsg.stickerMessage.directPath, '/m1/v/t62.sticker');
    assert.equal(decodedMsg.stickerMessage.mediaKey?.length || 0, 0);
    assert.ok(stanza.content[0].content.includes(Buffer.from('/m1/v/t62.audio')));
    assert.deepEqual(
      sentReactions.filter((r) => r.msgId === 'CH_VID').map((r) => r.emoji),
      ['⏳', '📢'],
    );

    // 5. Admin sends photo with !postch -> static sticker to @newsletter
    await router.handleMessage({
      sock: fakeSock,
      msg: { key: { remoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`, id: 'CH_IMG', fromMe: false }, message: { imageMessage: { caption: '!postch' } } },
      replyJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
      rawRemoteJid: `${TEST_CH_ADMIN}@s.whatsapp.net`,
    });
    assert.equal(sentNodes.length, 2);
    assert.equal(sentNodes[1].attrs.to, '120363999888777666@newsletter');
    assert.deepEqual(
      sentReactions.filter((r) => r.msgId === 'CH_IMG').map((r) => r.emoji),
      ['⏳', '📢'],
    );

    // Ensure all text replies remain emoji-free
    const emojiRegex = /\p{Extended_Pictographic}/u;
    for (const { text } of sentTexts) {
      assert.equal(emojiRegex.test(text), false, `Found emoji in channel reply:\n${text}`);
    }
  } finally {
    await cleanupDir(workDir);
  }
});
