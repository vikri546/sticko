import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import {
  encodeBase64EncodedStringForUpload,
  generateMessageIDV2,
  getBinaryNodeChild,
  getContentType,
  getMediaKeys,
  jidNormalizedUser,
  MEDIA_PATH_MAP,
  normalizeMessageContent,
  proto,
  USyncDeviceProtocol,
} from '@whiskeysockets/baileys';

export const NEWSLETTER_MEDIA_PATH_MAP = Object.freeze({
  image: '/newsletter/newsletter-image',
  sticker: '/newsletter/newsletter-image',
  video: '/newsletter/newsletter-video',
  audio: '/newsletter/newsletter-audio',
  ptt: '/newsletter/newsletter-audio',
  document: '/newsletter/newsletter-document',
});
import { sysLog } from './logger.js';
import {
  cleanupDir,
  createTempWorkDir,
  MAX_AUDIO_STICKER_DURATION_SECONDS,
} from './media.js';
import { isAnimatedWebp } from './webp-exif.js';

const SOUND_AUDIO_SYM = Symbol.for('sticko.soundStickerAudioMessage');
const USE_ENVELOPE_SYM = Symbol.for('sticko.useAudioStickerEnvelope');

// Patch WAProto once so StickerMessage encodes embedded AudioMessage at field 26
// (wire tag = (26 << 3) | 2 = 210) and optional FutureProofMessage audioStickerMessage = 134 (tag = 1074).
let protoPatched = false;
export function ensureSoundStickerProtoPatch() {
  if (protoPatched) return;
  protoPatched = true;

  const origStickerEncode = proto.Message.StickerMessage.encode.bind(
    proto.Message.StickerMessage,
  );
  proto.Message.StickerMessage.encode = function patchedStickerEncode(message, writer) {
    const attachedAudio = message?.[SOUND_AUDIO_SYM];
    if (attachedAudio && 'audioMessage' in message) {
      delete message.audioMessage;
    }
    const w = origStickerEncode(message, writer);
    if (attachedAudio) {
      proto.Message.AudioMessage.encode(attachedAudio, w.uint32(210).fork()).ldelim();
    }
    return w;
  };

  const origMessageEncode = proto.Message.encode.bind(proto.Message);
  proto.Message.encode = function patchedMessageEncode(message, writer) {
    if ((message?.[USE_ENVELOPE_SYM] || message?.stickerMessage?.[USE_ENVELOPE_SYM]) && message.stickerMessage) {
      const innerMsg = { stickerMessage: message.stickerMessage };
      const rest = { ...message };
      delete rest.stickerMessage;
      const w = origMessageEncode(rest, writer);
      const envWriter = w.uint32(1074).fork();
      origMessageEncode(innerMsg, envWriter.uint32(10).fork()).ldelim();
      envWriter.ldelim();
      return w;
    }
    return origMessageEncode(message, writer);
  };
}

// Guard Baileys 6.7.x USync device parsing against two known `400 bad-request` triggers:
// 1. Per-user `<devices><error code="400" text="bad-request"/></devices>` aborts the entire send.
// 2. Hosted companion devices (`is_hosted="true"`, e.g. device 99) lack `@hosted` routing in 6.7.x,
//    causing `assertSessions` to query invalid `:99@s.whatsapp.net` / `:99@lid` JIDs -> `400 bad-request`.
let badRequestGuardsPatched = false;
export function ensureBaileysBadRequestGuards() {
  if (badRequestGuardsPatched) return;
  badRequestGuardsPatched = true;

  if (typeof USyncDeviceProtocol?.prototype?.parser === 'function') {
    const origParser = USyncDeviceProtocol.prototype.parser;
    USyncDeviceProtocol.prototype.parser = function patchedDeviceParser(node) {
      if (node?.tag === 'devices' && getBinaryNodeChild(node, 'error')) {
        return { deviceList: [], keyIndex: undefined };
      }
      const parsed = origParser.call(this, node);
      if (Array.isArray(parsed?.deviceList) && parsed.deviceList.some((d) => d?.isHosted)) {
        return {
          ...parsed,
          deviceList: parsed.deviceList.filter((d) => !d?.isHosted),
        };
      }
      return parsed;
    };
  }
}

export function isBadRequestError(err) {
  if (!err) return false;
  const msg = String(err?.message || '').toLowerCase();
  const statusCode = Number(err?.output?.statusCode ?? err?.statusCode ?? err?.data);
  return msg.includes('bad-request') || statusCode === 400;
}

// Normalizes group metadata so `addressingMode` and every participant's `id` share the same
// JID domain (`@lid` vs `@s.whatsapp.net`), preventing Baileys `messages-send.js:366` from
// encoding mismatched JIDs and triggering `assertSessions` `400 bad-request`.
export function normalizeGroupMetadataForSend(
  groupData,
  { recordMapping, lidToPnMap, pnToLidMap } = {},
) {
  if (!groupData || !Array.isArray(groupData.participants)) return groupData;

  let lidCount = 0;
  let pnCount = 0;
  for (const p of groupData.participants) {
    if (!p) continue;
    const rawId = typeof p.id === 'string' ? p.id : '';
    const rawLid = typeof p.lid === 'string' && p.lid.endsWith('@lid') ? p.lid : rawId.endsWith('@lid') ? rawId : '';
    const rawPn =
      typeof p.jid === 'string' && p.jid.endsWith('@s.whatsapp.net')
        ? p.jid
        : rawId.endsWith('@s.whatsapp.net')
          ? rawId
          : '';
    if (rawLid && rawPn && typeof recordMapping === 'function') {
      recordMapping(rawLid, rawPn);
    }
    if (rawId.endsWith('@lid')) lidCount += 1;
    else if (rawId.endsWith('@s.whatsapp.net')) pnCount += 1;
  }

  const addressingMode =
    groupData.addressingMode === 'lid' || groupData.addressingMode === 'pn'
      ? groupData.addressingMode
      : lidCount > pnCount
        ? 'lid'
        : 'pn';

  const seen = new Set();
  const normalizedParticipants = [];
  for (const p of groupData.participants) {
    if (!p) continue;
    const rawId = typeof p.id === 'string' ? p.id : '';
    const rawLid = typeof p.lid === 'string' && p.lid.endsWith('@lid') ? p.lid : '';
    const rawPn = typeof p.jid === 'string' && p.jid.endsWith('@s.whatsapp.net') ? p.jid : '';

    let resolvedId = '';
    if (addressingMode === 'lid') {
      if (rawId.endsWith('@lid')) {
        resolvedId = jidNormalizedUser(rawId);
      } else if (rawLid) {
        resolvedId = jidNormalizedUser(rawLid);
      } else {
        const lookupPn = rawId.endsWith('@s.whatsapp.net') ? jidNormalizedUser(rawId) : rawPn ? jidNormalizedUser(rawPn) : '';
        resolvedId = (lookupPn && pnToLidMap?.get(lookupPn)) || '';
      }
    } else {
      if (rawId.endsWith('@s.whatsapp.net')) {
        resolvedId = jidNormalizedUser(rawId);
      } else if (rawPn) {
        resolvedId = jidNormalizedUser(rawPn);
      } else {
        const lookupLid = rawId.endsWith('@lid') ? jidNormalizedUser(rawId) : rawLid ? jidNormalizedUser(rawLid) : '';
        resolvedId = (lookupLid && lidToPnMap?.get(lookupLid)) || '';
      }
    }

    if (!resolvedId || seen.has(resolvedId)) continue;
    seen.add(resolvedId);
    normalizedParticipants.push({ ...p, id: resolvedId });
  }

  if (normalizedParticipants.length === 0) {
    return { ...groupData, addressingMode };
  }
  return {
    ...groupData,
    addressingMode,
    participants: normalizedParticipants,
  };
}

function stripPayloadContextInfo(messagePayload) {
  if (!messagePayload || typeof messagePayload !== 'object') return false;
  let stripped = false;
  for (const key of Object.keys(messagePayload)) {
    const inner = messagePayload[key];
    if (inner && typeof inner === 'object' && inner.contextInfo) {
      delete inner.contextInfo;
      stripped = true;
    }
  }
  return stripped;
}

function hasPayloadContextInfo(messagePayload) {
  if (!messagePayload || typeof messagePayload !== 'object') return false;
  return Object.keys(messagePayload).some((key) => {
    const inner = messagePayload[key];
    return Boolean(inner && typeof inner === 'object' && inner.contextInfo);
  });
}

// In-memory AES-256-CBC + 10-byte HMAC-SHA256 encryption & atomic file write BEFORE upload.
// Fixes Baileys 6.7.x `encryptedStream` (`messages-media.js:346-347`) where `encFileWriteStream.end()`
// is not awaited before uploading — preventing truncated media/MAC errors on Android Termux flash storage.
export async function encryptMediaBufferForWhatsApp(plainBuffer, mediaType) {
  const mediaKey = crypto.randomBytes(32);
  const { cipherKey, iv, macKey } = await getMediaKeys(mediaKey, mediaType);

  const aes = crypto.createCipheriv('aes-256-cbc', cipherKey, iv);
  const encBody = Buffer.concat([aes.update(plainBuffer), aes.final()]);

  const mac = crypto
    .createHmac('sha256', macKey)
    .update(iv)
    .update(encBody)
    .digest()
    .subarray(0, 10);

  const fullEncBuffer = Buffer.concat([encBody, mac]);
  const fileSha256 = crypto.createHash('sha256').update(plainBuffer).digest();
  const fileEncSha256 = crypto.createHash('sha256').update(fullEncBuffer).digest();

  return {
    mediaKey,
    fullEncBuffer,
    fileSha256,
    fileEncSha256,
    fileLength: plainBuffer.byteLength,
  };
}

export async function uploadEncryptedMediaAtomic(sock, plainBuffer, mediaType) {
  // Baileys `MEDIA_PATH_MAP` uses 'audio' for both regular audio and PTT voice notes (no 'ptt' route exists).
  const uploadMediaType = mediaType === 'ptt' ? 'audio' : mediaType;
  if (!MEDIA_PATH_MAP[uploadMediaType]) {
    throw new Error(`Tipe media upload tidak valid untuk Baileys: ${mediaType}`);
  }

  const encrypted = await encryptMediaBufferForWhatsApp(plainBuffer, uploadMediaType);
  const workDir = await createTempWorkDir();
  const encFilePath = path.join(workDir, `${uploadMediaType}_${Date.now()}.enc`);

  try {
    const fh = await fs.promises.open(encFilePath, 'w');
    try {
      await fh.writeFile(encrypted.fullEncBuffer);
      await fh.sync();
    } finally {
      await fh.close();
    }

    const stat = await fs.promises.stat(encFilePath);
    if (stat.size !== encrypted.fullEncBuffer.byteLength) {
      throw new Error(
        `Ukuran file enkripsi ${uploadMediaType} tidak utuh (${stat.size}/${encrypted.fullEncBuffer.byteLength}).`,
      );
    }

    const fileEncSha256B64 = encrypted.fileEncSha256.toString('base64');
    const uploaded = await sock.waUploadToServer(encFilePath, {
      mediaType: uploadMediaType,
      fileEncSha256B64,
      timeoutMs: 45_000,
    });

    const directPath = uploaded?.directPath || uploaded?.direct_path || '';
    const mediaUrl =
      uploaded?.mediaUrl ||
      uploaded?.url ||
      (directPath ? `https://mmg.whatsapp.net${directPath}` : '');

    if (!directPath && !mediaUrl) {
      throw new Error(`Upload media ${uploadMediaType} ke server WhatsApp tidak mengembalikan URL.`);
    }

    return {
      url: mediaUrl,
      directPath,
      mediaKey: encrypted.mediaKey,
      fileEncSha256: encrypted.fileEncSha256,
      fileSha256: encrypted.fileSha256,
      fileLength: encrypted.fileLength,
      mediaKeyTimestamp: Math.floor(Date.now() / 1000),
    };
  } finally {
    await cleanupDir(workDir);
  }
}

// Plaintext (unencrypted) media upload required by WhatsApp Channels (@newsletter),
// matching whatsmeow `UploadNewsletter` & Baileys newsletter media routing.
export async function uploadNewsletterMediaAtomic(
  sock,
  plainBuffer,
  mediaType,
  { fetchFn = globalThis.fetch, timeoutMs = 45_000 } = {},
) {
  const routePath = NEWSLETTER_MEDIA_PATH_MAP[mediaType];
  if (!routePath) {
    throw new Error(`Tipe media saluran tidak didukung: ${mediaType}`);
  }
  if (typeof sock?.refreshMediaConn !== 'function') {
    throw new Error('Koneksi media WhatsApp (refreshMediaConn) tidak tersedia.');
  }
  if (typeof fetchFn !== 'function') {
    throw new Error('HTTP client fetch tidak tersedia pada runtime Node.js.');
  }

  const fileSha256 = crypto.createHash('sha256').update(plainBuffer).digest();
  const token = encodeBase64EncodedStringForUpload(fileSha256.toString('base64'));

  let uploadInfo = await sock.refreshMediaConn(false);
  let lastError = null;

  for (let round = 0; round < 2; round++) {
    const hosts = uploadInfo?.hosts || [];
    const auth = encodeURIComponent(uploadInfo?.auth || '');

    for (const { hostname } of hosts) {
      if (!hostname) continue;
      const uploadUrl = `https://${hostname}${routePath}/${token}?auth=${auth}&token=${token}`;
      try {
        const res = await fetchFn(uploadUrl, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/octet-stream',
            Origin: 'https://web.whatsapp.com',
            Referer: 'https://web.whatsapp.com/',
          },
          body: plainBuffer,
          signal: AbortSignal.timeout(timeoutMs),
        });
        if (!res.ok) {
          const errText = await res.text().catch(() => '');
          throw new Error(`HTTP ${res.status}${errText ? `: ${errText.slice(0, 140)}` : ''}`);
        }
        const data = await res.json();
        const directPath = data?.direct_path || data?.directPath || '';
        const mediaUrl =
          data?.url ||
          data?.mediaUrl ||
          (directPath ? `https://mmg.whatsapp.net${directPath}` : '');
        const handle = String(data?.handle || data?.media_id || '');
        if (!directPath && !mediaUrl) {
          throw new Error(`Respon upload saluran tidak valid: ${JSON.stringify(data)}`);
        }
        return {
          url: mediaUrl,
          directPath,
          handle,
          fileSha256,
          fileLength: plainBuffer.byteLength,
        };
      } catch (err) {
        lastError = err;
      }
    }

    if (round === 0) {
      try {
        uploadInfo = await sock.refreshMediaConn(true);
      } catch (err) {
        lastError = err;
        break;
      }
    }
  }

  throw new Error(
    `Gagal mengunggah media saluran (${mediaType}): ${lastError?.message || 'semua host gagal'}`,
  );
}

// Mirrors Baileys' `generateWAMessageFromContent` quote builder without mutating the original message.
// Only attaches quote when target JID matches the source chat JID (avoids @lid <-> @s.whatsapp.net mismatch).
export function buildQuoteContextInfo(targetJid, quoted) {
  if (!quoted?.key?.id || !quoted?.message) return undefined;
  if (
    targetJid &&
    quoted.key.remoteJid &&
    jidNormalizedUser(targetJid) !== jidNormalizedUser(quoted.key.remoteJid)
  ) {
    return undefined;
  }
  const normalized = normalizeMessageContent(quoted.message);
  if (!normalized) return undefined;
  const msgType = getContentType(normalized);
  if (!msgType) return undefined;

  const innerCopy =
    normalized[msgType] && typeof normalized[msgType] === 'object'
      ? { ...normalized[msgType] }
      : normalized[msgType];
  if (innerCopy && typeof innerCopy === 'object' && 'contextInfo' in innerCopy) {
    delete innerCopy.contextInfo;
  }

  const rawParticipant = quoted.participant || quoted.key.participant || quoted.key.remoteJid;
  return {
    stanzaId: quoted.key.id,
    participant: rawParticipant ? jidNormalizedUser(rawParticipant) : undefined,
    quotedMessage: proto.Message.fromObject({ [msgType]: innerCopy }),
  };
}

function nextMessageId(sock, prefix) {
  return typeof generateMessageIDV2 === 'function'
    ? generateMessageIDV2(sock.user?.id)
    : `${prefix}${Date.now()}${Math.floor(Math.random() * 10000)}`;
}

export function createMediaSender({
  rememberSentMessage,
  resolveFallbackJid,
  onBadRequest,
} = {}) {
  const safeRemember = typeof rememberSentMessage === 'function' ? rememberSentMessage : () => {};

  async function executeWithBadRequestRecovery({ sock, jid, hasQuote, sendFn }) {
    try {
      return await sendFn(jid, { stripQuote: false });
    } catch (firstErr) {
      if (!isBadRequestError(firstErr)) throw firstErr;

      const normJid = jidNormalizedUser(jid) || jid;
      const rawAlt = typeof resolveFallbackJid === 'function' ? resolveFallbackJid(jid, sock) : null;
      const altJid =
        rawAlt && (jidNormalizedUser(rawAlt) || rawAlt) !== normJid ? rawAlt : null;

      let lastErr = firstErr;

      // When an `@lid` send fails with `bad-request` and we know its `@s.whatsapp.net` PN,
      // switch immediately to PN (avoids mixed PN+LID USync/encrypt rejections in Baileys 6.7.x).
      if (normJid.endsWith('@lid') && altJid?.endsWith('@s.whatsapp.net')) {
        await onBadRequest?.({ sock, jid, nextJid: altJid, stage: 'switch-jid', err: lastErr });
        try {
          const res = await sendFn(altJid, { stripQuote: true });
          sysLog.warn(
            `Pulih dari bad-request (${normJid.split('@')[0]} -> ${altJid.split('@')[0]})`,
          );
          return res;
        } catch (altErr) {
          if (!isBadRequestError(altErr)) throw altErr;
          lastErr = altErr;
          const preparedAlt = await onBadRequest?.({
            sock,
            jid: altJid,
            nextJid: altJid,
            stage: 'retry-same-jid',
            err: lastErr,
          });
          if (preparedAlt) {
            const res = await sendFn(altJid, { stripQuote: true });
            sysLog.warn(
              `Pulih dari bad-request via retry (${altJid.split('@')[0]})`,
            );
            return res;
          }
          throw lastErr;
        }
      }

      // Otherwise try repairing the same JID (refresh group metadata / bypass bad USync / drop quote)
      const preparedSame = await onBadRequest?.({
        sock,
        jid,
        nextJid: jid,
        stage: 'retry-same-jid',
        err: lastErr,
      });
      if (preparedSame || hasQuote) {
        try {
          const res = await sendFn(jid, { stripQuote: true });
          sysLog.warn(`Pulih dari bad-request via retry (${normJid.split('@')[0]})`);
          return res;
        } catch (sameErr) {
          if (!isBadRequestError(sameErr)) throw sameErr;
          lastErr = sameErr;
        }
      }

      // Final fallback: try alternate JID (e.g., PN -> LID) if available
      if (altJid) {
        await onBadRequest?.({ sock, jid, nextJid: altJid, stage: 'switch-jid', err: lastErr });
        const res = await sendFn(altJid, { stripQuote: true });
        sysLog.warn(
          `Pulih dari bad-request (${normJid.split('@')[0]} -> ${altJid.split('@')[0]})`,
        );
        return res;
      }

      throw lastErr;
    }
  }

  async function relayTracked(sock, jid, messagePayload, idPrefix) {
    return executeWithBadRequestRecovery({
      sock,
      jid,
      hasQuote: hasPayloadContextInfo(messagePayload),
      sendFn: async (targetJid, { stripQuote }) => {
        if (stripQuote) {
          stripPayloadContextInfo(messagePayload);
        }
        const msgId = nextMessageId(sock, idPrefix);
        // Pre-register BEFORE relay so immediate E2EE retry receipts always hit cache
        safeRemember(targetJid, msgId, messagePayload);
        await sock.relayMessage(targetJid, messagePayload, { messageId: msgId });
        return msgId;
      },
    });
  }

  async function sendText(sock, jid, text, { quoted } = {}) {
    const initialContextInfo = buildQuoteContextInfo(jid, quoted);
    return executeWithBadRequestRecovery({
      sock,
      jid,
      hasQuote: Boolean(initialContextInfo),
      sendFn: async (targetJid, { stripQuote }) => {
        const msgId = nextMessageId(sock, 'TXT');
        const contextInfo = stripQuote ? undefined : buildQuoteContextInfo(targetJid, quoted);
        const fallbackPayload = contextInfo
          ? { extendedTextMessage: { text, contextInfo } }
          : { conversation: text };
        safeRemember(targetJid, msgId, fallbackPayload);
        const sendOpts = contextInfo ? { messageId: msgId, quoted } : { messageId: msgId };
        const sent = await sock.sendMessage(targetJid, { text }, sendOpts);
        if (sent?.key?.id && sent.message) {
          safeRemember(sent.key.remoteJid || targetJid, sent.key.id, sent.message);
        }
        return sent;
      },
    });
  }

  async function sendSticker(sock, jid, webpBuffer, { isAnimated, quoted } = {}) {
    const upload = await uploadEncryptedMediaAtomic(sock, webpBuffer, 'sticker');
    const animated = typeof isAnimated === 'boolean' ? isAnimated : isAnimatedWebp(webpBuffer);
    const contextInfo = buildQuoteContextInfo(jid, quoted);
    const stickerProto = proto.Message.StickerMessage.fromObject({
      ...upload,
      mimetype: 'image/webp',
      isAnimated: animated,
      width: 512,
      height: 512,
      ...(contextInfo ? { contextInfo } : {}),
    });
    return relayTracked(sock, jid, { stickerMessage: stickerProto }, 'STK');
  }

  async function sendSoundSticker(sock, jid, {
    webpBuffer,
    opusBuffer,
    durationSeconds = 5,
    useEnvelope = false,
    quoted,
  }) {
    // Upload sequentially so `refreshMediaConn` & Termux disk/network streams never race
    const stickerUpload = await uploadEncryptedMediaAtomic(sock, webpBuffer, 'sticker');
    const audioUpload = await uploadEncryptedMediaAtomic(sock, opusBuffer, 'audio');
    const safeSeconds = Math.min(
      Math.max(Math.ceil(durationSeconds), 1),
      MAX_AUDIO_STICKER_DURATION_SECONDS,
    );
    const contextInfo = buildQuoteContextInfo(jid, quoted);

    const stickerProto = proto.Message.StickerMessage.fromObject({
      ...stickerUpload,
      mimetype: 'image/webp',
      isAnimated: true,
      width: 512,
      height: 512,
      ...(contextInfo ? { contextInfo } : {}),
    });

    const audioProto = proto.Message.AudioMessage.fromObject({
      ...audioUpload,
      mimetype: 'audio/ogg; codecs=opus',
      ptt: false,
      seconds: safeSeconds,
    });

    Object.defineProperty(stickerProto, SOUND_AUDIO_SYM, {
      value: audioProto,
      enumerable: false,
    });

    const messagePayload = { stickerMessage: stickerProto };
    if (useEnvelope) {
      Object.defineProperty(stickerProto, USE_ENVELOPE_SYM, { value: true, enumerable: false });
      Object.defineProperty(messagePayload, USE_ENVELOPE_SYM, { value: true, enumerable: false });
    }

    sysLog.info(
      `Upload stiker audio selesai (webp=${webpBuffer.byteLength}B, opus=${opusBuffer.byteLength}B, durasi=${safeSeconds}s)`,
    );
    return relayTracked(sock, jid, messagePayload, 'SND');
  }

  async function sendImage(sock, jid, {
    buffer,
    mimetype = 'image/png',
    width = 512,
    height = 512,
    jpegThumbnail,
    caption,
    quoted,
  }) {
    const upload = await uploadEncryptedMediaAtomic(sock, buffer, 'image');
    const contextInfo = buildQuoteContextInfo(jid, quoted);
    const imageProto = proto.Message.ImageMessage.fromObject({
      ...upload,
      mimetype,
      width,
      height,
      ...(jpegThumbnail ? { jpegThumbnail } : {}),
      ...(caption ? { caption } : {}),
      ...(contextInfo ? { contextInfo } : {}),
    });
    return relayTracked(sock, jid, { imageMessage: imageProto }, 'IMG');
  }

  async function sendVideo(sock, jid, {
    buffer,
    mimetype = 'video/mp4',
    seconds = 2,
    width = 512,
    height = 512,
    jpegThumbnail,
    gifPlayback = false,
    caption,
    quoted,
  }) {
    const upload = await uploadEncryptedMediaAtomic(sock, buffer, 'video');
    const contextInfo = buildQuoteContextInfo(jid, quoted);
    const videoProto = proto.Message.VideoMessage.fromObject({
      ...upload,
      mimetype,
      seconds: Math.max(Math.ceil(seconds), 1),
      width,
      height,
      gifPlayback: Boolean(gifPlayback),
      ...(jpegThumbnail ? { jpegThumbnail } : {}),
      ...(caption ? { caption } : {}),
      ...(contextInfo ? { contextInfo } : {}),
    });
    return relayTracked(sock, jid, { videoMessage: videoProto }, 'VID');
  }

  async function sendAudio(sock, jid, {
    buffer,
    mimetype = 'audio/mpeg',
    seconds = 5,
    ptt = false,
    waveform,
    quoted,
  }) {
    const upload = await uploadEncryptedMediaAtomic(sock, buffer, 'audio');
    const contextInfo = buildQuoteContextInfo(jid, quoted);
    const audioProto = proto.Message.AudioMessage.fromObject({
      ...upload,
      mimetype,
      ptt: Boolean(ptt),
      seconds: Math.max(Math.ceil(seconds), 1),
      ...(waveform ? { waveform } : {}),
      ...(contextInfo ? { contextInfo } : {}),
    });
    return relayTracked(sock, jid, { audioMessage: audioProto }, ptt ? 'PTT' : 'AUD');
  }

  async function sendNewsletterStanza(sock, newsletterJid, messagePayload, { mediaType, mediaHandle, idPrefix }) {
    if (!String(newsletterJid || '').endsWith('@newsletter')) {
      throw new Error('JID saluran tidak valid (harus berakhiran @newsletter).');
    }
    if (typeof sock?.sendNode !== 'function') {
      throw new Error('Fungsi sock.sendNode tidak tersedia untuk mengirim pesan ke saluran.');
    }
    const msgId = nextMessageId(sock, idPrefix);
    const encodedBytes = Buffer.from(proto.Message.encode(messagePayload).finish());
    const stanza = {
      tag: 'message',
      attrs: {
        to: newsletterJid,
        id: msgId,
        type: mediaType ? 'media' : 'text',
        ...(mediaHandle ? { media_id: mediaHandle } : {}),
      },
      content: [
        {
          tag: 'plaintext',
          attrs: mediaType ? { mediatype: mediaType } : {},
          content: encodedBytes,
        },
      ],
    };
    await sock.sendNode(stanza);
    return msgId;
  }

  async function sendStickerToNewsletter(sock, newsletterJid, webpBuffer, { isAnimated, fetchFn } = {}) {
    const upload = await uploadNewsletterMediaAtomic(sock, webpBuffer, 'sticker', { fetchFn });
    const animated = typeof isAnimated === 'boolean' ? isAnimated : isAnimatedWebp(webpBuffer);
    const stickerProto = proto.Message.StickerMessage.fromObject({
      url: upload.url,
      directPath: upload.directPath,
      fileSha256: upload.fileSha256,
      fileLength: upload.fileLength,
      mimetype: 'image/webp',
      isAnimated: animated,
      width: 512,
      height: 512,
    });
    return sendNewsletterStanza(
      sock,
      newsletterJid,
      { stickerMessage: stickerProto },
      { mediaType: 'sticker', mediaHandle: upload.handle, idPrefix: 'NSTK' },
    );
  }

  async function sendSoundStickerToNewsletter(
    sock,
    newsletterJid,
    { webpBuffer, opusBuffer, durationSeconds = 5, useEnvelope = false, fetchFn } = {},
  ) {
    const stickerUpload = await uploadNewsletterMediaAtomic(sock, webpBuffer, 'sticker', { fetchFn });
    const audioUpload = await uploadNewsletterMediaAtomic(sock, opusBuffer, 'audio', { fetchFn });
    const safeSeconds = Math.min(
      Math.max(Math.ceil(durationSeconds), 1),
      MAX_AUDIO_STICKER_DURATION_SECONDS,
    );

    const stickerProto = proto.Message.StickerMessage.fromObject({
      url: stickerUpload.url,
      directPath: stickerUpload.directPath,
      fileSha256: stickerUpload.fileSha256,
      fileLength: stickerUpload.fileLength,
      mimetype: 'image/webp',
      isAnimated: true,
      width: 512,
      height: 512,
    });

    const audioProto = proto.Message.AudioMessage.fromObject({
      url: audioUpload.url,
      directPath: audioUpload.directPath,
      fileSha256: audioUpload.fileSha256,
      fileLength: audioUpload.fileLength,
      mimetype: 'audio/ogg; codecs=opus',
      ptt: false,
      seconds: safeSeconds,
    });

    Object.defineProperty(stickerProto, SOUND_AUDIO_SYM, {
      value: audioProto,
      enumerable: false,
    });

    const messagePayload = { stickerMessage: stickerProto };
    if (useEnvelope) {
      Object.defineProperty(stickerProto, USE_ENVELOPE_SYM, { value: true, enumerable: false });
      Object.defineProperty(messagePayload, USE_ENVELOPE_SYM, { value: true, enumerable: false });
    }

    sysLog.info(
      `Upload stiker audio saluran selesai (webp=${webpBuffer.byteLength}B, opus=${opusBuffer.byteLength}B, durasi=${safeSeconds}s, handle=${stickerUpload.handle ? 'ok' : 'none'})`,
    );
    return sendNewsletterStanza(sock, newsletterJid, messagePayload, {
      mediaType: 'sticker',
      mediaHandle: stickerUpload.handle,
      idPrefix: 'NSND',
    });
  }

  async function sendReaction(sock, jid, msg, emoji) {
    if (!msg?.key?.id || typeof sock?.sendMessage !== 'function') return null;
    const targetJid = msg.key.remoteJid || jid;
    if (!targetJid) return null;
    const reactKey = {
      remoteJid: targetJid,
      fromMe: Boolean(msg.key.fromMe),
      id: msg.key.id,
      ...(msg.key.participant ? { participant: msg.key.participant } : {}),
    };
    try {
      return await sock.sendMessage(targetJid, {
        react: { text: String(emoji || ''), key: reactKey },
      });
    } catch (err) {
      sysLog.warn(`Reaksi dilewati: ${err?.message || err}`);
      return null;
    }
  }

  return {
    sendText,
    sendSticker,
    sendSoundSticker,
    sendStickerToNewsletter,
    sendSoundStickerToNewsletter,
    sendImage,
    sendVideo,
    sendAudio,
    sendReaction,
  };
}
