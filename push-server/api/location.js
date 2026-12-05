const crypto = require('crypto');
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
    const decoded = Buffer.from(rawJson, 'base64').toString('utf8');
    serviceAccount = JSON.parse(decoded);
  }

  return admin.initializeApp({
    credential: admin.credential.cert(serviceAccount),
  });
}

function getSigningSecret() {
  const raw = process.env.LOCATION_SYNC_SECRET || process.env.FIREBASE_SERVICE_ACCOUNT_JSON || '';
  return crypto.createHash('sha256').update(`rayna_bg_loc_v1:${raw}`).digest();
}

function signSyncToken(payloadObj) {
  const body = Buffer.from(JSON.stringify(payloadObj)).toString('base64url');
  const sig = crypto
    .createHmac('sha256', getSigningSecret())
    .update(body)
    .digest('base64url');
  return `${body}.${sig}`;
}

function verifySyncToken(token) {
  if (typeof token !== 'string' || !token.includes('.')) return null;
  const [body, sig] = token.split('.');
  if (!body || !sig) return null;
  const expected = crypto
    .createHmac('sha256', getSigningSecret())
    .update(body)
    .digest('base64url');
  const sigBuf = Buffer.from(sig);
  const expBuf = Buffer.from(expected);
  if (sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) {
    return null;
  }
  try {
    const parsed = JSON.parse(Buffer.from(body, 'base64url').toString('utf8'));
    if (!parsed || typeof parsed.exp !== 'number' || Date.now() > parsed.exp) {
      return null;
    }
    return parsed;
  } catch (_) {
    return null;
  }
}

module.exports = async function handler(req, res) {
  if (req.method === 'GET') {
    return res.status(200).json({ ok: true, service: 'rayna-background-location' });
  }
  if (req.method !== 'POST') {
    return res.status(405).json({ error: 'Method not allowed' });
  }

  try {
    initFirebaseAdmin();
    const db = admin.firestore();

    const authHeader = req.headers.authorization || '';
    const match = authHeader.match(/^Bearer\s+(.+)$/i);
    if (!match) {
      return res.status(401).json({ error: 'Missing Authorization Bearer token' });
    }
    const bearerToken = match[1].trim();
    const payload = typeof req.body === 'string' ? JSON.parse(req.body) : (req.body || {});
    const action = String(payload.action || 'update').trim();

    // 1. Issue a 30-day scoped background-location sync token after verifying Firebase Auth
    if (action === 'issue_token') {
      const decoded = await admin.auth().verifyIdToken(bearerToken);
      const uid = decoded.uid;
      const pairId = String(payload.pairId || '').trim();
      if (!pairId) {
        return res.status(400).json({ error: 'pairId is required' });
      }
      const pairSnap = await db.collection('pairs').doc(pairId).get();
      if (!pairSnap.exists) {
        return res.status(404).json({ error: 'Pair not found' });
      }
      const memberUids = Array.isArray(pairSnap.data().memberUids)
        ? pairSnap.data().memberUids
        : [];
      if (!memberUids.includes(uid)) {
        return res.status(403).json({ error: 'Caller is not a member of this pair' });
      }

      const syncToken = signSyncToken({
        uid,
        pairId,
        exp: Date.now() + 30 * 24 * 60 * 60 * 1000, // 30 days
      });
      return res.status(200).json({ ok: true, syncToken });
    }

    // 2. Accept background location update from native Android receiver
    const claims = verifySyncToken(bearerToken);
    if (!claims || !claims.uid || !claims.pairId) {
      return res.status(401).json({ error: 'Invalid or expired sync token' });
    }

    const lat = Number(payload.latitude);
    const lng = Number(payload.longitude);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
      return res.status(400).json({ error: 'Invalid coordinates' });
    }

    const accuracy = Number.isFinite(Number(payload.accuracy)) ? Number(payload.accuracy) : 25;
    const speedMs = Number.isFinite(Number(payload.speed)) && Number(payload.speed) >= 0
      ? Number(payload.speed)
      : 0;
    const speedKmh = Number((speedMs * 3.6).toFixed(1));
    const heading = Number.isFinite(Number(payload.heading)) ? Number(payload.heading) : 0;

    // Respect explicit Pause Sharing in Firestore so background updates never override Pause
    const locRef = db
      .collection('pairs')
      .doc(claims.pairId)
      .collection('locations')
      .doc(claims.uid);

    const existing = await locRef.get();
    if (existing.exists && existing.data()?.isSharing === false) {
      return res.status(200).json({ ok: true, skipped: 'sharing_paused' });
    }

    await locRef.set(
      {
        latitude: lat,
        longitude: lng,
        accuracy,
        speed: speedMs,
        speedKmh,
        heading,
        isSharing: true,
        source: 'android_background',
        timestamp: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true },
    );

    return res.status(200).json({ ok: true });
  } catch (err) {
    console.error('Rayna background location error:', err);
    return res.status(500).json({ error: err.message || 'Internal error' });
  }
};
