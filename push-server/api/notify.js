const admin = require('firebase-admin');

function initFirebaseAdmin() {
  if (admin.apps.length > 0) return admin.app();

  const rawJson = process.env.FIREBASE_SERVICE_ACCOUNT_JSON;
  if (!rawJson) {
    throw new Error('Missing FIREBASE_SERVICE_ACCOUNT_JSON environment variable');
  }

  let serviceAccount;
  try {
    serviceAccount = JSON.parse(rawJson);
  } catch (_) {
    // Support base64-encoded service account JSON as well
    const decoded = Buffer.from(rawJson, 'base64').toString('utf8');
    serviceAccount = JSON.parse(decoded);
  }

  return admin.initializeApp({
    credential: admin.credential.cert(serviceAccount),
  });
}

function resolveChannelId(type) {
  switch (type) {
    case 'moment':
    case 'moment_comment':
    case 'comment_reply':
      return 'rayna_moments';
    case 'mood':
    case 'mood_response':
      return 'rayna_moods';
    case 'message':
    case 'chat':
      return 'rayna_messages';
    case 'connection_request':
    case 'pairing_request':
    case 'request_accepted':
      return 'rayna_pairing';
    case 'moment_reaction':
    case 'reaction':
      return 'rayna_reactions';
    case 'speed_alert':
    case 'speed_alert_response':
      return 'rayna_speed_alerts';
    default:
      return 'rayna_general';
  }
}

function isAllowedByPrefs(prefs, type) {
  if (!prefs || prefs.allEnabled === false) return false;
  switch (type) {
    case 'moment':
    case 'moment_comment':
    case 'comment_reply':
      return prefs.moments !== false;
    case 'mood':
    case 'mood_response':
      return prefs.moods !== false;
    case 'message':
    case 'chat':
      return prefs.messages !== false;
    case 'connection_request':
    case 'pairing_request':
    case 'request_accepted':
      return prefs.pairing !== false;
    case 'moment_reaction':
    case 'reaction':
      return prefs.reactions !== false;
    case 'speed_alert':
    case 'speed_alert_response':
      return prefs.speedAlerts !== false;
    default:
      return true;
  }
}

module.exports = async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({ ok: true, service: 'rayna-push-server' });
  }
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method not allowed' });
  }

  try {
    initFirebaseAdmin();
    const db = admin.firestore();

    // 1. Verify caller Firebase Auth ID token
    const authHeader = req.headers.authorization || '';
    const match = authHeader.match(/^Bearer\s+(.+)$/i);
    if (!match) {
      return res.status(401).json({ error: 'Missing Authorization Bearer token' });
    }
    const decoded = await admin.auth().verifyIdToken(match[1]);
    const senderUid = decoded.uid;

    const payload = typeof req.body === 'string' ? JSON.parse(req.body) : (req.body || {});
    const type = String(payload.type || 'general').trim();
    const pairId = String(payload.pairId || '').trim();
    const explicitTargetUid = String(payload.targetUid || '').trim();
    const title = String(payload.title || 'Rayna').trim().slice(0, 120);
    const rawBody = String(payload.body || 'New update from your partner').trim().slice(0, 240);
    const eventId = String(payload.eventId || `${type}_${Date.now()}`).trim();
    const momentId = String(payload.momentId || '').trim();
    const moodHistoryId = String(payload.moodHistoryId || '').trim();
    const speedAlertId = String(payload.speedAlertId || '').trim();
    const imageUrl = String(payload.imageUrl || '').trim();

    // 2. Resolve & authorize recipient UID
    let recipientUid = '';
    if (pairId) {
      const pairSnap = await db.collection('pairs').doc(pairId).get();
      if (!pairSnap.exists) {
        return res.status(404).json({ error: 'Pair not found' });
      }
      const memberUids = Array.isArray(pairSnap.data().memberUids)
        ? pairSnap.data().memberUids
        : [];
      if (!memberUids.includes(senderUid)) {
        return res.status(403).json({ error: 'Caller is not a member of this pair' });
      }
      recipientUid = memberUids.find((uid) => uid !== senderUid) || '';
    } else if (explicitTargetUid && explicitTargetUid !== senderUid) {
      // Used for connection_request before a pair exists
      recipientUid = explicitTargetUid;
    }

    if (!recipientUid || recipientUid === senderUid) {
      return res.status(200).json({ ok: true, sent: 0, reason: 'no_recipient' });
    }

    // 3. Respect recipient notification preferences & lock-screen privacy
    const userSnap = await db.collection('users').doc(recipientUid).get();
    const prefs = userSnap.data()?.notificationSettings || {};
    if (!isAllowedByPrefs(prefs, type)) {
      return res.status(200).json({ ok: true, sent: 0, reason: 'disabled_by_user' });
    }

    const body = prefs.hideContentOnLockScreen === true
      ? 'Buka Rayna untuk melihat pesan privat dari pasanganmu.'
      : rawBody;

    // 4. Collect recipient FCM device tokens
    const devicesSnap = await db
      .collection('users')
      .doc(recipientUid)
      .collection('devices')
      .get();

    const tokens = [];
    const tokenDocRefs = new Map();
    for (const doc of devicesSnap.docs) {
      const data = doc.data() || {};
      const token = data.fcmToken || data.token;
      if (typeof token === 'string' && token.trim().length > 0) {
        tokens.push(token.trim());
        tokenDocRefs.set(token.trim(), doc.ref);
      }
    }

    if (tokens.length === 0) {
      return res.status(200).json({ ok: true, sent: 0, reason: 'no_tokens' });
    }

    const channelId = resolveChannelId(type);
    const dataPayload = {
      type,
      eventId,
      pairId,
      senderUid,
      title,
      body,
      ...(momentId ? { momentId } : {}),
      ...(moodHistoryId ? { moodHistoryId } : {}),
      ...(speedAlertId ? { speedAlertId } : {}),
      ...(imageUrl && imageUrl.startsWith('http') ? { imageUrl } : {}),
    };

    // 5. Send high-priority FCM with BOTH notification + data so Android delivers
    // immediately even when the app is completely closed / killed / screen locked.
    const response = await admin.messaging().sendEachForMulticast({
      tokens,
      notification: {
        title,
        body,
        ...(imageUrl && imageUrl.startsWith('http') && prefs.hideContentOnLockScreen !== true
          ? { imageUrl }
          : {}),
      },
      data: dataPayload,
      android: {
        priority: 'high',
        notification: {
          channelId,
          sound: 'default',
          clickAction: 'FLUTTER_NOTIFICATION_CLICK',
          ...(type === 'speed_alert' ? { priority: 'max' } : { priority: 'high' }),
        },
      },
    });

    // Clean up invalid / unregistered tokens automatically
    const cleanup = [];
    response.responses.forEach((r, idx) => {
      if (!r.success) {
        const code = r.error?.code || '';
        if (
          code === 'messaging/registration-token-not-registered' ||
          code === 'messaging/invalid-registration-token'
        ) {
          const ref = tokenDocRefs.get(tokens[idx]);
          if (ref) cleanup.push(ref.delete().catch(() => {}));
        }
      }
    });
    if (cleanup.length > 0) await Promise.all(cleanup);

    return res.status(200).json({
      ok: true,
      sent: response.successCount,
      failed: response.failureCount,
    });
  } catch (err) {
    console.error('Rayna push relay error:', err);
    return res.status(500).json({ error: err.message || 'Internal error' });
  }
};
