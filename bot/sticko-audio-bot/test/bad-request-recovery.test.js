import test from 'node:test';
import assert from 'node:assert/strict';
import { proto, USyncDeviceProtocol, USyncQuery } from '@whiskeysockets/baileys';
import {
  createMediaSender,
  ensureBaileysBadRequestGuards,
  ensureSoundStickerProtoPatch,
  isBadRequestError,
  normalizeGroupMetadataForSend,
} from '../lib/wa-media.js';

function makeBadRequestError() {
  const err = new Error('bad-request');
  err.data = 400;
  err.output = { statusCode: 500 };
  return err;
}

test('ensureBaileysBadRequestGuards skips per-user USync 400 errors and strips hosted devices', () => {
  ensureBaileysBadRequestGuards();

  const query = new USyncQuery().withDeviceProtocol();
  const fakeResult = {
    tag: 'iq',
    attrs: { type: 'result' },
    content: [
      {
        tag: 'usync',
        attrs: {},
        content: [
          {
            tag: 'list',
            attrs: {},
            content: [
              {
                tag: 'user',
                attrs: { jid: '111222333@lid' },
                content: [
                  {
                    tag: 'devices',
                    attrs: {},
                    content: [{ tag: 'error', attrs: { code: '400', text: 'bad-request' } }],
                  },
                ],
              },
              {
                tag: 'user',
                attrs: { jid: '6281234567890@s.whatsapp.net' },
                content: [
                  {
                    tag: 'devices',
                    attrs: {},
                    content: [
                      {
                        tag: 'device-list',
                        attrs: {},
                        content: [
                          { tag: 'device', attrs: { id: '0' } },
                          { tag: 'device', attrs: { id: '2', 'key-index': '4' } },
                          { tag: 'device', attrs: { id: '99', 'key-index': '7', is_hosted: 'true' } },
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    ],
  };

  const parsed = query.parseUSyncQueryResult(fakeResult);
  assert.equal(parsed.list.length, 2);
  assert.deepEqual(parsed.list[0].devices.deviceList, []);
  assert.deepEqual(
    parsed.list[1].devices.deviceList.map((d) => d.id),
    [0, 2],
    'hosted device 99 must be stripped while real devices remain',
  );

  // Direct prototype call sanity check
  const direct = new USyncDeviceProtocol().parser({
    tag: 'devices',
    attrs: {},
    content: [{ tag: 'error', attrs: { code: '400', text: 'bad-request' } }],
  });
  assert.deepEqual(direct, { deviceList: [], keyIndex: undefined });
});

test('normalizeGroupMetadataForSend enforces consistent addressingMode & participant domains', () => {
  const recorded = [];
  const lidToPnMap = new Map([['999888777@lid', '628999888777@s.whatsapp.net']]);
  const pnToLidMap = new Map([['628111222333@s.whatsapp.net', '111222333@lid']]);

  // Missing addressingMode on a LID-majority group with mixed participants
  const lidGroup = normalizeGroupMetadataForSend(
    {
      id: '120363000000001@g.us',
      addressingMode: undefined,
      participants: [
        { id: '100000001@lid', jid: '628100000001@s.whatsapp.net', lid: '100000001@lid' },
        { id: '100000002:1@lid', jid: '628100000002@s.whatsapp.net', lid: '100000002@lid' },
        { id: '100000003@lid', lid: '100000003@lid' },
        { id: '628111222333@s.whatsapp.net', jid: '628111222333@s.whatsapp.net' },
        { id: '628555000000@s.whatsapp.net', jid: '628555000000@s.whatsapp.net' }, // unresolvable to LID
      ],
    },
    {
      recordMapping: (lid, pn) => recorded.push([lid, pn]),
      lidToPnMap,
      pnToLidMap,
    },
  );

  assert.equal(lidGroup.addressingMode, 'lid');
  assert.deepEqual(
    lidGroup.participants.map((p) => p.id),
    ['100000001@lid', '100000002@lid', '100000003@lid', '111222333@lid'],
  );
  assert.equal(recorded.length, 2);

  // Explicit PN group containing a stray @lid participant resolved via lidToPnMap
  const pnGroup = normalizeGroupMetadataForSend(
    {
      id: '120363000000002@g.us',
      addressingMode: 'pn',
      participants: [
        { id: '628200000001:3@s.whatsapp.net', jid: '628200000001@s.whatsapp.net' },
        { id: '999888777@lid', lid: '999888777@lid' },
      ],
    },
    { lidToPnMap, pnToLidMap },
  );

  assert.equal(pnGroup.addressingMode, 'pn');
  assert.deepEqual(
    pnGroup.participants.map((p) => p.id),
    ['628200000001@s.whatsapp.net', '628999888777@s.whatsapp.net'],
  );
});

test('createMediaSender recovers sendText from @lid bad-request by falling back to PN without quote', async () => {
  const calls = [];
  const events = [];
  const sender = createMediaSender({
    rememberSentMessage: () => {},
    resolveFallbackJid: (jid) =>
      jid === '236271033172081@lid' ? '6283875674383@s.whatsapp.net' : null,
    onBadRequest: async (ev) => {
      events.push(ev.stage);
      return true;
    },
  });

  const sock = {
    user: { id: '6285165569106:1@s.whatsapp.net' },
    sendMessage: async (jid, content, opts) => {
      calls.push({ jid, hasQuoted: Boolean(opts?.quoted) });
      if (jid.endsWith('@lid')) {
        throw makeBadRequestError();
      }
      return { key: { id: opts.messageId, remoteJid: jid }, message: { conversation: content.text } };
    },
  };

  const quotedMsg = {
    key: { id: 'Q1', remoteJid: '236271033172081@lid' },
    message: { conversation: '!menu' },
  };
  const sent = await sender.sendText(sock, '236271033172081@lid', 'Halo', { quoted: quotedMsg });

  assert.equal(sent.key.remoteJid, '6283875674383@s.whatsapp.net');
  assert.deepEqual(calls, [
    { jid: '236271033172081@lid', hasQuoted: true },
    { jid: '6283875674383@s.whatsapp.net', hasQuoted: false },
  ]);
  assert.deepEqual(events, ['switch-jid']);
});

test('createMediaSender recovers pure @lid and @g.us bad-request via same-JID retry & preserves sound sticker audio', async () => {
  ensureSoundStickerProtoPatch();
  const relayed = [];
  const stages = [];

  const sender = createMediaSender({
    rememberSentMessage: () => {},
    resolveFallbackJid: () => null,
    onBadRequest: async (ev) => {
      stages.push({ stage: ev.stage, jid: ev.jid });
      return true;
    },
  });

  let attempts = 0;
  const sock = {
    user: { id: '6285165569106:1@s.whatsapp.net' },
    waUploadToServer: async () => ({
      directPath: '/v/t62.15575-24/mock',
      mediaUrl: 'https://mmg.whatsapp.net/v/t62.15575-24/mock',
    }),
    relayMessage: async (jid, payload) => {
      attempts += 1;
      const encoded = proto.Message.encode(payload).finish();
      relayed.push({
        jid,
        hasContextInfo: Boolean(payload.stickerMessage?.contextInfo),
        encodedLen: encoded.byteLength,
      });
      if (attempts === 1) {
        throw makeBadRequestError();
      }
    },
  };

  const quotedMsg = {
    key: { id: 'G1', remoteJid: '120363999@g.us', participant: '100001@lid' },
    message: { conversation: '!sa' },
  };

  await sender.sendSoundSticker(sock, '120363999@g.us', {
    webpBuffer: Buffer.from('RIFF0000WEBP'),
    opusBuffer: Buffer.from('OggS0000OPUS'),
    durationSeconds: 3,
    quoted: quotedMsg,
  });

  assert.equal(attempts, 2);
  assert.equal(relayed[0].hasContextInfo, true);
  assert.equal(relayed[1].hasContextInfo, false);
  // Encoded payload must still include embedded AudioMessage (field 26), not just a bare sticker
  assert.ok(relayed[1].encodedLen > 120);
  assert.deepEqual(stages, [{ stage: 'retry-same-jid', jid: '120363999@g.us' }]);

  // Non-bad-request errors must propagate immediately without retrying
  assert.equal(isBadRequestError(new Error('rate-overlimit')), false);
  let failAttempts = 0;
  await assert.rejects(
    () =>
      sender.sendText(
        {
          user: { id: '6285165569106:1@s.whatsapp.net' },
          sendMessage: async () => {
            failAttempts += 1;
            throw new Error('rate-overlimit');
          },
        },
        '6281234567890@s.whatsapp.net',
        'test',
      ),
    /rate-overlimit/,
  );
  assert.equal(failAttempts, 1);
});
