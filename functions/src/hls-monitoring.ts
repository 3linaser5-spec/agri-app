import { FieldValue, getFirestore } from 'firebase-admin/firestore';
import { defineSecret } from 'firebase-functions/params';
import { HttpsError, onCall } from 'firebase-functions/v2/https';
import {
  aggregateHlsSamples,
  parseHlsSamples,
  sampleHlsPoints,
  validateHlsPolygon,
  type HlsObservation,
  type HlsPoint,
} from './hls-analysis';
import {
  aggregateSentinel2Samples,
  fetchSentinel2PointSamples,
  type Sentinel2Observation,
} from './sentinel2-monitoring';
import {
  areaFeddanFromSquareMeters, auditEntry, internalProvenance, publicSourceRefs,
  readAreaAccount, releaseArea, reserveArea,
} from './domain';

const NASA_EARTHDATA_USERNAME = defineSecret('NASA_EARTHDATA_USERNAME');
const NASA_EARTHDATA_PASSWORD = defineSecret('NASA_EARTHDATA_PASSWORD');
const CDSE_OAUTH_CLIENT_ID = defineSecret('CDSE_OAUTH_CLIENT_ID');
const CDSE_OAUTH_CLIENT_SECRET = defineSecret('CDSE_OAUTH_CLIENT_SECRET');
const APPEEARS_BASE_URL = 'https://appeears.earthdatacloud.nasa.gov/api';
const MAX_RANGE_DAYS = 366;
const MAX_BUNDLE_FILES = 20;
const MAX_CSV_BYTES_PER_FILE = 5 * 1024 * 1024;
const MAX_TOTAL_CSV_BYTES = 20 * 1024 * 1024;
const NASA_TIMEOUT_MS = 30_000;
const NASA_BUNDLE_TIMEOUT_MS = 20_000;
const INDEX_METRICS = new Set([
  'EVI', 'MSAVI', 'NBR', 'NBR2', 'NDMI', 'NDVI', 'NDRE', 'NDWI', 'SAVI', 'TVI',
  'EVI_10M', 'MSAVI2_10M', 'NDVI_10M', 'NDWI_MCF_10M', 'SAVI_10M',
]);
const EARTHDATA_SETUP_ERROR =
  'لم تُضبط أسرار NASA Earthdata. يُرجى من مالك التطبيق إعداد NASA_EARTHDATA_USERNAME وNASA_EARTHDATA_PASSWORD قبل استخدام التحليل.';
const SAFE_FAILURE_ARABIC =
  'تعذر إكمال تحليل صور الأقمار الصناعية حاليًا. حاول مرة أخرى لاحقًا.';

const PRODUCTS_AND_LAYERS: ReadonlyArray<{ product: string; layers: readonly string[] }> = [
  {
    product: 'HLSL30.020',
    layers: ['B01', 'B02', 'B03', 'B04', 'B05', 'B06', 'B07', 'B09', 'B10', 'B11', 'Fmask', 'SAA', 'SZA', 'VAA', 'VZA'],
  },
  {
    product: 'HLSS30.020',
    layers: ['B01', 'B02', 'B03', 'B04', 'B05', 'B06', 'B07', 'B08', 'B8A', 'B09', 'B10', 'B11', 'B12', 'Fmask', 'SAA', 'SZA', 'VAA', 'VZA'],
  },
  {
    product: 'HLSL30_VI.020',
    layers: ['EVI', 'MSAVI', 'NBR', 'NBR2', 'NDMI', 'NDVI', 'NDWI', 'SAVI', 'TVI'],
  },
  {
    product: 'HLSS30_VI.020',
    layers: ['EVI', 'MSAVI', 'NBR', 'NBR2', 'NDMI', 'NDVI', 'NDWI', 'SAVI', 'TVI'],
  },
];

interface TokenCache {
  token: string;
  safeExpiresAt: number;
}

interface InternalJob {
  uid: string;
  fieldId: string;
  runId: string;
  samplePoints: HlsPoint[];
  nasaTaskId?: string;
  status?: string;
  lockUntil?: number;
}

let earthdataTokenCache: TokenCache | null = null;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function safeFieldId(value: unknown): value is string {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value);
}

function safeRunId(value: unknown): value is string {
  return typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value);
}

function parseIsoDate(value: unknown): Date | null {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(`${value}T00:00:00.000Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value
    ? date
    : null;
}

function appeearsDate(date: Date): string {
  const month = String(date.getUTCMonth() + 1).padStart(2, '0');
  const day = String(date.getUTCDate()).padStart(2, '0');
  return `${month}-${day}-${date.getUTCFullYear()}`;
}

function getFieldPolygon(data: Record<string, unknown>): unknown {
  const candidate = data['polygon'] ?? data['fieldPolygon'] ?? data['boundary'] ?? data['coordinates'];
  if (candidate !== undefined) return candidate;
  const geometry = data['geometry'];
  if (!isRecord(geometry) || !Array.isArray(geometry['coordinates'])) return undefined;
  const ring = geometry['coordinates'][0];
  if (!Array.isArray(ring)) return undefined;
  // GeoJSON stores coordinates as [longitude, latitude]; the helper accepts [latitude, longitude].
  return ring.map((position: unknown) => {
    if (!Array.isArray(position) || position.length < 2) return position;
    return { latitude: position[1], longitude: position[0] };
  });
}

function validateSecrets(): { username: string; password: string } {
  let username = '';
  let password = '';
  try {
    username = NASA_EARTHDATA_USERNAME.value().trim();
    password = NASA_EARTHDATA_PASSWORD.value();
  } catch {
    throw new HttpsError('failed-precondition', EARTHDATA_SETUP_ERROR);
  }
  if (!username || !password) {
    throw new HttpsError('failed-precondition', EARTHDATA_SETUP_ERROR);
  }
  return { username, password };
}

async function requireSatelliteAccess(uid: string): Promise<void> {
  const entitlement = await getFirestore()
    .collection('service_entitlements')
    .doc(uid)
    .collection('services')
    .doc('satellite_monitoring')
    .get();
  if (!entitlement.exists || entitlement.get('status') !== 'active') {
    throw new HttpsError(
      'permission-denied',
      'خدمة مراقبة الأقمار غير مفعّلة لحسابك. أرسل طلبًا إلى الأدمن لتفعيلها.',
    );
  }
}

function validateSatelliteFieldInput(field: Record<string, unknown>): void {
  const name = field['name'];
  const crop = field['crop'];
  if (typeof name !== 'string' || name.trim().length < 1 || name.trim().length > 100) {
    throw new HttpsError('invalid-argument', 'اسم الحقل غير صالح.');
  }
  if (typeof crop !== 'string' || crop.trim().length < 1 || crop.trim().length > 100) {
    throw new HttpsError('invalid-argument', 'نوع المحصول غير صالح.');
  }
  const plantingDate = field['planting_date'];
  if (plantingDate !== undefined && plantingDate !== null &&
      !(typeof plantingDate === 'string' && parseIsoDate(plantingDate))) {
    throw new HttpsError('invalid-argument', 'تاريخ الزراعة غير صالح.');
  }
}

function polygonAreaM2(polygon: unknown): number {
  const points = validateHlsPolygon(polygon);
  const meanLatitude = points.reduce((sum, point) => sum + point.latitude, 0) / points.length;
  const ring = [...points, points[0]!];
  const shoelace = ring.slice(0, -1).reduce((sum, point, index) => {
    const next = ring[index + 1]!;
    return sum + point.longitude * next.latitude - next.longitude * point.latitude;
  }, 0);
  return Math.abs(shoelace) / 2 * 111_320 ** 2 * Math.max(0, Math.cos(meanLatitude * Math.PI / 180));
}

export const saveSatelliteField = onCall(
  { region: 'europe-west1', enforceAppCheck: true },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid || !isRecord(request.data)) throw new HttpsError('unauthenticated', 'سجّل الدخول أولًا.');
    await requireSatelliteAccess(uid);
    const fieldId = request.data['fieldId']; const field = request.data['field'];
    if (!safeFieldId(fieldId) || !isRecord(field)) throw new HttpsError('invalid-argument', 'بيانات الحقل غير صالحة.');
    validateSatelliteFieldInput(field);
    let areaM2: number;
    try { areaM2 = polygonAreaM2(getFieldPolygon(field)); } catch { throw new HttpsError('invalid-argument', 'حدود الحقل غير صالحة.'); }
    const db = getFirestore(); const userRef = db.collection('users').doc(uid); const fieldRef = userRef.collection('satellite_fields').doc(fieldId);
    await db.runTransaction(async (transaction) => {
      const userSnapshot = await transaction.get(userRef); const oldField = await transaction.get(fieldRef);
      if (oldField.get('deletion_state') === 'deleting') {
        throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه، ولا يمكن تعديله الآن.');
      }
      const account = readAreaAccount(userSnapshot.data() ?? {});
      const oldArea = oldField.exists && typeof oldField.get('area_m2') === 'number' ? areaFeddanFromSquareMeters(oldField.get('area_m2')) : 0;
      let decision;
      try { decision = reserveArea({ ...account, usedAreaFeddan: releaseArea(account, oldArea) }, areaFeddanFromSquareMeters(areaM2)); }
      catch (error) { if (error instanceof Error && error.message === 'AREA_LIMIT_EXCEEDED') throw new HttpsError('resource-exhausted', 'تجاوز الحقل الحد المتاح لمساحة الحساب.'); throw new HttpsError('invalid-argument', 'مساحة الحقل غير صالحة.'); }
      transaction.set(fieldRef, { name: typeof field['name'] === 'string' ? field['name'].trim() : '', crop: typeof field['crop'] === 'string' ? field['crop'].trim() : '', linked_program_id: field['linked_program_id'] ?? null, planting_date: typeof field['planting_date'] === 'string' ? new Date(field['planting_date']) : field['planting_date'] ?? FieldValue.serverTimestamp(), polygon: getFieldPolygon(field), area_m2: areaM2, created_at: oldField.exists ? oldField.get('created_at') : FieldValue.serverTimestamp(), updated_at: FieldValue.serverTimestamp() });
      transaction.set(userRef, { max_area_feddan: account.maxAreaFeddan, used_area_feddan: decision.nextUsedAreaFeddan, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
      transaction.create(db.collection('admin_audit_logs').doc(), { ...auditEntry(oldField.exists ? 'satellite_field_updated' : 'satellite_field_created', uid, fieldId, { area_feddan: areaFeddanFromSquareMeters(areaM2), used_area_feddan: decision.nextUsedAreaFeddan }), createdAt: FieldValue.serverTimestamp() });
    });
    return { saved: true, area_m2: areaM2, area_feddan: areaFeddanFromSquareMeters(areaM2) };
  },
);

async function deleteRefsInBatches(
  refs: FirebaseFirestore.DocumentReference[],
): Promise<void> {
  for (let offset = 0; offset < refs.length; offset += 400) {
    const batch = getFirestore().batch();
    for (const ref of refs.slice(offset, offset + 400)) batch.delete(ref);
    await batch.commit();
  }
}

export const deleteSatelliteField = onCall(
  { region: 'europe-west1', enforceAppCheck: true, timeoutSeconds: 540 },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'سجّل الدخول أولًا.');
    if (!isRecord(request.data) || !safeFieldId(request.data['fieldId'])) {
      throw new HttpsError('invalid-argument', 'معرّف الحقل غير صالح.');
    }

    const db = getFirestore();
    const fieldId = request.data['fieldId'];
    const userRef = db.collection('users').doc(uid);
    const fieldRef = userRef.collection('satellite_fields').doc(fieldId);
    await db.runTransaction(async (transaction) => {
      const userSnapshot = await transaction.get(userRef);
      const fieldSnapshot = await transaction.get(fieldRef);
      if (!fieldSnapshot.exists || fieldSnapshot.get('deletion_state') === 'deleting') return;

      const areaM2 = fieldSnapshot.get('area_m2');
      if (typeof areaM2 !== 'number' || !Number.isFinite(areaM2) || areaM2 < 0) {
        throw new HttpsError('failed-precondition', 'تعذر تسوية مساحة الحقل بأمان. تواصل مع الأدمن.');
      }
      let nextUsedArea: number;
      try {
        const account = readAreaAccount(userSnapshot.data() ?? {});
        nextUsedArea = releaseArea(account, areaFeddanFromSquareMeters(areaM2));
      } catch {
        throw new HttpsError('failed-precondition', 'تعذر تسوية حصة المساحة بأمان. تواصل مع الأدمن.');
      }

      transaction.update(fieldRef, {
        deletion_state: 'deleting',
        deletion_started_at: FieldValue.serverTimestamp(),
      });
      if (userSnapshot.exists) {
        transaction.set(userRef, {
          used_area_feddan: nextUsedArea,
          updatedAt: FieldValue.serverTimestamp(),
        }, { merge: true });
      }
      transaction.create(db.collection('admin_audit_logs').doc(), {
        ...auditEntry('satellite_field_deleted', uid, fieldId, {
          area_feddan: areaFeddanFromSquareMeters(areaM2),
          used_area_feddan: nextUsedArea,
        }),
        createdAt: FieldValue.serverTimestamp(),
      });
    });

    // The marker blocks new analyses and is checked transactionally by result writers.
    // recursiveDelete removes notes, runs, observations, and every nested subcollection.
    await db.recursiveDelete(fieldRef);

    const alertSnapshot = await userRef.collection('map_alerts')
      .where('field_id', '==', fieldId).get();
    await deleteRefsInBatches(alertSnapshot.docs.map((document) => document.ref));

    // Jobs are keyed globally by runId, so remove this user's jobs and their private provenance.
    const jobs = await db.collection('hls_analysis_jobs').where('uid', '==', uid).get();
    const fieldJobs = jobs.docs.filter((job) => job.get('fieldId') === fieldId);
    const refsByPath = new Map<string, FirebaseFirestore.DocumentReference>();
    for (const job of fieldJobs) {
      refsByPath.set(job.ref.path, job.ref);
      const provenanceRef = db.collection('admin_analysis_provenance').doc(job.id);
      refsByPath.set(provenanceRef.path, provenanceRef);
    }
    const provenance = await db.collection('admin_analysis_provenance')
      .where('uid', '==', uid).get();
    for (const document of provenance.docs) {
      if (document.get('fieldId') === fieldId) refsByPath.set(document.ref.path, document.ref);
    }
    await deleteRefsInBatches([...refsByPath.values()]);
    return { deleted: true, fieldId };
  },
);

export const setSatelliteSubscriberQuota = onCall(
  { region: 'europe-west1', enforceAppCheck: true },
  async (request) => {
    const adminUid = request.auth?.uid;
    if (!adminUid || !isRecord(request.data)) {
      throw new HttpsError('unauthenticated', 'سجّل الدخول بحساب الأدمن.');
    }
    const db = getFirestore();
    const adminSnapshot = await db.collection('admins').doc(adminUid).get();
    if (!adminSnapshot.exists) throw new HttpsError('permission-denied', 'هذه العملية متاحة للأدمن فقط.');
    const uid = request.data['uid'];
    const maxAreaFeddan = request.data['maxAreaFeddan'];
    if (typeof uid !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(uid) ||
        typeof maxAreaFeddan !== 'number' || !Number.isFinite(maxAreaFeddan) ||
        maxAreaFeddan <= 0 || maxAreaFeddan > 1_000_000) {
      throw new HttpsError('invalid-argument', 'حد المساحة بالفدان غير صالح.');
    }
    const userRef = db.collection('users').doc(uid);
    const entitlementRef = db.collection('service_entitlements').doc(uid)
      .collection('services').doc('satellite_monitoring');
    await db.runTransaction(async (transaction) => {
      const userSnapshot = await transaction.get(userRef);
      const used = readAreaAccount(userSnapshot.data() ?? {}).usedAreaFeddan;
      if (maxAreaFeddan + 1e-9 < used) {
        throw new HttpsError('failed-precondition', 'الحد الجديد أقل من المساحة المستخدمة حاليًا.');
      }
      transaction.set(userRef, {
        max_area_feddan: maxAreaFeddan,
        used_area_feddan: used,
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
      transaction.set(entitlementRef, {
        max_area_feddan: maxAreaFeddan,
        updated_at: FieldValue.serverTimestamp(),
      }, { merge: true });
      transaction.create(db.collection('admin_audit_logs').doc(), {
        ...auditEntry('satellite_quota_updated', adminUid, uid, {
          max_area_feddan: maxAreaFeddan,
          used_area_feddan: used,
        }),
        createdAt: FieldValue.serverTimestamp(),
      });
    });
    return { updated: true, uid, maxAreaFeddan };
  },
);

async function getEarthdataToken(username: string, password: string): Promise<string> {
  const now = Date.now();
  if (earthdataTokenCache && earthdataTokenCache.safeExpiresAt > now) {
    return earthdataTokenCache.token;
  }

  const response = await fetch(`${APPEEARS_BASE_URL}/login`, {
    method: 'POST',
    headers: {
      Authorization: `Basic ${Buffer.from(`${username}:${password}`).toString('base64')}`,
      Accept: 'application/json',
    },
    signal: AbortSignal.timeout(NASA_TIMEOUT_MS),
  });
  if (!response.ok) throw new Error('Earthdata login failed');
  const payload: unknown = await response.json();
  if (!isRecord(payload) || typeof payload['token'] !== 'string' || payload['token'].length === 0) {
    throw new Error('Earthdata login response was invalid');
  }
  const token = payload['token'];
  const expirationValue = payload['expiration'] ?? payload['expires'] ?? payload['expires_at'];
  const providerExpiration = typeof expirationValue === 'string'
    ? Date.parse(expirationValue)
    : typeof expirationValue === 'number'
      ? (expirationValue < 10_000_000_000 ? expirationValue * 1000 : expirationValue)
      : Number.NaN;
  // If the service omits an explicit expiry, keep the usual short-lived token for at most 55 minutes.
  const safeExpiresAt = Number.isFinite(providerExpiration)
    ? providerExpiration - 5 * 60 * 1000
    : now + 55 * 60 * 1000;
  earthdataTokenCache = { token, safeExpiresAt };
  return token;
}

async function requestJson(
  path: string,
  token: string,
  init: RequestInit = {},
): Promise<unknown> {
  const response = await fetch(`${APPEEARS_BASE_URL}${path}`, {
    ...init,
    headers: {
      Accept: 'application/json',
      Authorization: `Bearer ${token}`,
      ...(init.body === undefined ? {} : { 'Content-Type': 'application/json' }),
      ...init.headers,
    },
    signal: init.signal ?? AbortSignal.timeout(NASA_TIMEOUT_MS),
  });
  if (!response.ok) throw new Error(`AppEEARS returned HTTP ${response.status}`);
  return response.json() as Promise<unknown>;
}

function getTaskId(payload: unknown): string | null {
  if (!isRecord(payload)) return null;
  const value = payload['task_id'] ?? payload['taskId'] ?? payload['id'];
  return typeof value === 'string' || typeof value === 'number'
    ? String(value)
    : null;
}

function getRemoteStatus(payload: unknown): string {
  if (typeof payload === 'string') return payload.trim().slice(0, 40) || 'unknown';
  if (!isRecord(payload)) return 'unknown';
  const value = payload['status'] ?? payload['task_status'] ?? payload['state'];
  if (typeof value !== 'string') return 'unknown';
  const status = value.trim().slice(0, 40);
  return /^[A-Za-z0-9 _-]+$/.test(status) ? status : 'unknown';
}

function isRemoteDone(status: string): boolean {
  return ['done', 'complete', 'completed', 'finished', 'succeeded', 'success'].includes(
    status.toLowerCase(),
  );
}

function isRemoteFailure(status: string): boolean {
  return ['failed', 'error', 'canceled', 'cancelled', 'deleted'].includes(status.toLowerCase());
}

function bundleFiles(payload: unknown): Array<{ id: string; name: string; size: number | null }> {
  const entries = Array.isArray(payload)
    ? payload
    : isRecord(payload) && Array.isArray(payload['files'])
      ? payload['files']
      : [];
  if (entries.length > MAX_BUNDLE_FILES) throw new Error('AppEEARS bundle exceeded file limit');
  const files: Array<{ id: string; name: string; size: number | null }> = [];
  for (const entry of entries) {
    if (!isRecord(entry)) continue;
    const idValue = entry['file_id'] ?? entry['fileId'] ?? entry['id'];
    const nameValue = entry['file_name'] ?? entry['fileName'] ?? entry['name'] ?? '';
    const sizeValue = entry['file_size'] ?? entry['fileSize'] ?? entry['size'];
    if (typeof idValue !== 'string' && typeof idValue !== 'number') continue;
    const name = typeof nameValue === 'string' ? nameValue : '';
    if (!/\.csv(?:\.gz)?$/i.test(name) && !String(entry['file_type'] ?? '').toLowerCase().includes('csv')) {
      continue;
    }
    const size = typeof sizeValue === 'number' && Number.isFinite(sizeValue) ? sizeValue : null;
    if (size !== null && size > MAX_CSV_BYTES_PER_FILE) {
      throw new Error('AppEEARS CSV file exceeded size limit');
    }
    files.push({ id: String(idValue), name, size });
  }
  return files;
}

async function downloadCsvBundle(bundleId: string, token: string): Promise<string[]> {
  const bundle = await requestJson(`/bundle/${encodeURIComponent(bundleId)}`, token);
  const files = bundleFiles(bundle);
  if (files.length === 0) throw new Error('AppEEARS bundle contained no CSV files');
  const texts: string[] = [];
  let totalBytes = 0;
  for (const file of files) {
    const response = await fetch(
      `${APPEEARS_BASE_URL}/bundle/${encodeURIComponent(bundleId)}/${encodeURIComponent(file.id)}`,
      {
        headers: { Authorization: `Bearer ${token}`, Accept: 'text/csv, application/octet-stream' },
        signal: AbortSignal.timeout(NASA_BUNDLE_TIMEOUT_MS),
      },
    );
    if (!response.ok) throw new Error(`AppEEARS bundle file returned HTTP ${response.status}`);
    const advertisedLength = Number(response.headers.get('content-length'));
    if (Number.isFinite(advertisedLength) && advertisedLength > MAX_CSV_BYTES_PER_FILE) {
      throw new Error('AppEEARS CSV file exceeded size limit');
    }
    const text = await response.text();
    const bytes = Buffer.byteLength(text, 'utf8');
    if (bytes > MAX_CSV_BYTES_PER_FILE || totalBytes + bytes > MAX_TOTAL_CSV_BYTES) {
      throw new Error('AppEEARS bundle exceeded size limit');
    }
    totalBytes += bytes;
    if (/\.gz$/i.test(file.name)) throw new Error('Compressed AppEEARS CSV is unsupported');
    texts.push(text);
  }
  return texts;
}

function safeRunStatus(value: unknown): string {
  if (typeof value !== 'string') return 'pending';
  return /^[A-Za-z0-9 _-]{1,40}$/.test(value) ? value : 'pending';
}

async function markRunFailed(
  uid: string,
  fieldId: string,
  runId: string,
  message: string = SAFE_FAILURE_ARABIC,
): Promise<void> {
  const db = getFirestore();
  const fieldRef = db.collection('users').doc(uid)
    .collection('satellite_fields').doc(fieldId);
  const runRef = db.collection('users').doc(uid)
    .collection('satellite_fields').doc(fieldId)
    .collection('analysis_runs').doc(runId);
  try {
    await db.runTransaction(async (transaction) => {
      const fieldSnapshot = await transaction.get(fieldRef);
      if (!fieldSnapshot.exists || fieldSnapshot.get('deletion_state') === 'deleting') return;
      transaction.set(runRef, {
        status: 'failed',
        errorArabic: message,
        error_message: message,
        updatedAt: FieldValue.serverTimestamp(),
        updated_at: FieldValue.serverTimestamp(),
      }, { merge: true });
      transaction.set(db.collection('hls_analysis_jobs').doc(runId), {
        status: 'failed',
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
    });
  } catch {
    // A concurrent deletion must never be undone by a late worker failure callback.
  }
}

async function claimJob(
  jobRef: FirebaseFirestore.DocumentReference,
  fieldRef: FirebaseFirestore.DocumentReference,
): Promise<boolean> {
  const db = getFirestore();
  return db.runTransaction(async (transaction) => {
    const fieldSnapshot = await transaction.get(fieldRef);
    if (!fieldSnapshot.exists || fieldSnapshot.get('deletion_state') === 'deleting') {
      throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه؛ لا يمكن متابعة التحليل.');
    }
    const snapshot = await transaction.get(jobRef);
    if (!snapshot.exists) return false;
    const data = snapshot.data() ?? {};
    if (data['status'] === 'completed' || data['status'] === 'failed') return false;
    const lockUntil = typeof data['lockUntil'] === 'number' ? data['lockUntil'] : 0;
    if (data['status'] === 'processing' && lockUntil > Date.now()) return false;
    transaction.set(jobRef, {
      status: 'processing',
      lockUntil: Date.now() + 10 * 60 * 1000,
      updatedAt: FieldValue.serverTimestamp(),
    }, { merge: true });
    return true;
  });
}

function readInternalJob(value: unknown): InternalJob | null {
  if (!isRecord(value)) return null;
  const { uid, fieldId, runId, samplePoints, nasaTaskId, status, lockUntil } = value;
  if (
    typeof uid !== 'string' || !safeFieldId(fieldId) || !safeRunId(runId) ||
    !Array.isArray(samplePoints) || samplePoints.length < 1 || samplePoints.length > 9 ||
    !samplePoints.every((point) => isRecord(point) &&
      typeof point['id'] === 'string' && typeof point['latitude'] === 'number' &&
      typeof point['longitude'] === 'number')
  ) return null;
  return {
    uid,
    fieldId,
    runId,
    samplePoints: samplePoints as HlsPoint[],
    ...(typeof nasaTaskId === 'string' ? { nasaTaskId } : {}),
    ...(typeof status === 'string' ? { status } : {}),
    ...(typeof lockUntil === 'number' ? { lockUntil } : {}),
  };
}

function buildTaskPayload(taskName: string, startDate: Date, endDate: Date, points: HlsPoint[]) {
  return {
    task_type: 'point',
    task_name: taskName,
    params: {
      dates: [{ startDate: appeearsDate(startDate), endDate: appeearsDate(endDate) }],
      layers: PRODUCTS_AND_LAYERS.flatMap(({ product, layers }) =>
        layers.map((layer) => ({ product, layer })),
      ),
      coordinates: points.map(({ latitude, longitude, id, category }) => ({
        latitude,
        longitude,
        id,
        category,
      })),
    },
  };
}

async function writeCompletedObservations(
  uid: string,
  fieldId: string,
  runId: string,
  observations: HlsObservation[],
  sentinel2Observations: Sentinel2Observation[],
): Promise<void> {
  const db = getFirestore();
  const observationsRef = db.collection('users').doc(uid)
    .collection('satellite_fields').doc(fieldId)
    .collection('analysis_runs').doc(runId).collection('observations');
  const hlsByDate = new Map(observations.map((observation) => [observation.date, observation]));
  const sentinel2ByDate = new Map(sentinel2Observations.map((observation) => [observation.date, observation]));
  const dates = [...new Set([...hlsByDate.keys(), ...sentinel2ByDate.keys()])].sort();
  const merged = dates.map((date) => {
    const hls = hlsByDate.get(date);
    const sentinel2 = sentinel2ByDate.get(date);
    const pointMap = new Map<string, {
      id: string;
      latitude: number | null;
      longitude: number | null;
      metrics: Record<string, number>;
      qa: Record<string, unknown>;
    }>();
    for (const point of hls?.points ?? []) {
      pointMap.set(point.id, {
        id: point.id,
        latitude: point.latitude,
        longitude: point.longitude,
        metrics: { ...point.metrics },
        qa: { ...point.qa },
      });
    }
    for (const point of sentinel2?.points ?? []) {
      const existing = pointMap.get(point.id);
      pointMap.set(point.id, {
        id: point.id,
        latitude: point.latitude,
        longitude: point.longitude,
        metrics: { ...(existing?.metrics ?? {}), ...point.indices, ...point.bands },
        qa: existing?.qa ?? {},
      });
    }
    const qa = hls?.qa ?? {
      clearPointCount: 0,
      flaggedPointCount: 0,
      cirrusPointCount: 0,
      cloudPointCount: 0,
      adjacentPointCount: 0,
      shadowPointCount: 0,
      snowIcePointCount: 0,
      waterPointCount: 0,
      aerosolPointCount: 0,
    };
    const sources = [
      ...(hls ? ['NASA HLS/AppEEARS'] : []),
      ...(sentinel2 ? ['Sentinel-2 L2A · 10 m'] : []),
    ];
    return {
      date,
      metrics: { ...(hls?.metrics ?? {}), ...(sentinel2?.metrics ?? {}) },
      points: [...pointMap.values()],
      qa,
      alerts: hls?.alerts.map((alert) => alert.message) ?? [],
      alertDetails: hls?.alerts ?? [],
      validPointCount: [...pointMap.values()].filter((point) => Object.keys(point.metrics).length > 0).length,
      totalPointCount: Math.max(hls?.totalPointCount ?? 0, sentinel2?.totalPointCount ?? 0),
      sentinel2ClearPointCount: sentinel2?.validPointCount ?? 0,
      sentinel2TotalPointCount: sentinel2?.totalPointCount ?? 0,
      sources: publicSourceRefs(Boolean(hls), Boolean(sentinel2)).map((source) => source.key),
      sourceResolutionsM: Object.fromEntries(publicSourceRefs(Boolean(hls), Boolean(sentinel2)).map((source) => [source.key, source.resolutionM])),
    };
  });

  const fieldRef = db.collection('users').doc(uid)
    .collection('satellite_fields').doc(fieldId);
  const writes: Array<{
    ref: FirebaseFirestore.DocumentReference;
    data: FirebaseFirestore.DocumentData;
    merge: boolean;
  }> = [];
  for (const observation of merged) {
      const { date } = observation;
      const metrics: Record<string, number> = {};
      const bands: Record<string, number> = {};
      const medianMetrics: Record<string, number> = {};
      for (const [name, summary] of Object.entries(observation.metrics)) {
        if (INDEX_METRICS.has(name)) metrics[name] = summary.mean;
        else bands[name] = summary.mean;
        medianMetrics[name] = summary.median;
      }
      const samples = observation.points.map((point) => {
        const indices: Record<string, number> = {};
        const pointBands: Record<string, number> = {};
        for (const [name, value] of Object.entries(point.metrics)) {
          if (INDEX_METRICS.has(name)) indices[name] = value;
          else pointBands[name] = value;
        }
        const hlsQa = point.qa as Record<string, { raw?: number }>;
        const fmask = hlsQa['HLSS30']?.raw ?? hlsQa['HLSL30']?.raw;
        return {
          id: point.id,
          latitude: point.latitude,
          longitude: point.longitude,
          indices,
          bands: pointBands,
          qa: point.qa,
          ...(fmask === undefined ? {} : { fmask }),
        };
      });
      writes.push({ ref: observationsRef.doc(date), data: {
        date,
        metrics,
        bands,
        samples,
        metric_summaries: observation.metrics,
        median_metrics: medianMetrics,
        valid_sample_count: observation.validPointCount,
        total_sample_count: observation.totalPointCount,
        validSampleCount: observation.validPointCount,
        totalSampleCount: observation.totalPointCount,
        sources: observation.sources,
        source_resolutions_m: observation.sourceResolutionsM,
        source_resolutions: observation.sourceResolutionsM,
        quality: {
          ...observation.qa,
          sentinel2_10m_clear_point_count: observation.sentinel2ClearPointCount,
          sentinel2_10m_total_point_count: observation.sentinel2TotalPointCount,
        },
        alerts: observation.alerts,
        alert_details: observation.alertDetails,
        // Retain explicit camelCase aliases for the public callable/schema contract.
        validPointCount: observation.validPointCount,
        totalPointCount: observation.totalPointCount,
        metricSummaries: observation.metrics,
        createdAt: FieldValue.serverTimestamp(),
        created_at: FieldValue.serverTimestamp(),
      }, merge: false });
      for (const alert of observation.alertDetails) {
        if (alert.latitude === null || alert.longitude === null) continue;
        const alertId = `${runId}_${date}_${alert.code}`.replace(/[^A-Za-z0-9_-]/g, '_');
        writes.push({ ref: db.collection('users').doc(uid).collection('map_alerts').doc(alertId), data: {
          field_id: fieldId,
          run_id: runId,
          date,
          title: 'منطقة تستحق الفحص الميداني',
          message: alert.message,
          reason: alert.reason,
          field_check: alert.fieldCheck,
          latitude: alert.latitude,
          longitude: alert.longitude,
          severity: alert.severity,
          resolved: false,
          created_at: FieldValue.serverTimestamp(),
          updated_at: FieldValue.serverTimestamp(),
        }, merge: true });
      }
  }

  for (let offset = 0; offset < writes.length; offset += 350) {
    const chunk = writes.slice(offset, offset + 350);
    await db.runTransaction(async (transaction) => {
      const fieldSnapshot = await transaction.get(fieldRef);
      if (!fieldSnapshot.exists || fieldSnapshot.get('deletion_state') === 'deleting') {
        throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه؛ تم إيقاف حفظ النتائج.');
      }
      for (const write of chunk) {
        if (write.merge) transaction.set(write.ref, write.data, { merge: true });
        else transaction.set(write.ref, write.data);
      }
    });
  }
}

async function finishTask(
  uid: string,
  fieldId: string,
  runId: string,
  samplePoints: HlsPoint[],
  taskId: string,
  token: string,
  startDate: Date,
  endDate: Date,
): Promise<{ runId: string; status: string; sentinel2Status?: string }> {
  const db = getFirestore();
  const jobRef = db.collection('hls_analysis_jobs').doc(runId);
  const runRef = db.collection('users').doc(uid)
    .collection('satellite_fields').doc(fieldId)
    .collection('analysis_runs').doc(runId);
  const fieldRef = db.collection('users').doc(uid)
    .collection('satellite_fields').doc(fieldId);
  const claim = await claimJob(jobRef, fieldRef);
  if (!claim) {
    const latest = await runRef.get();
    const latestStatus = safeRunStatus(latest.get('status'));
    return {
      runId,
      status: latestStatus === 'completed' || latestStatus === 'failed'
        ? latestStatus
        : 'pending',
      sentinel2Status: typeof latest.get('sentinel2_10m_status') === 'string'
        ? latest.get('sentinel2_10m_status') as string
        : undefined,
    };
  }

  try {
    const task = await requestJson(`/task/${encodeURIComponent(taskId)}`, token);
    const remoteStatus = getRemoteStatus(task);
    if (isRemoteFailure(remoteStatus)) {
      await markRunFailed(uid, fieldId, runId);
      throw new HttpsError('failed-precondition', SAFE_FAILURE_ARABIC);
    }
    if (!isRemoteDone(remoteStatus)) {
      await db.runTransaction(async (transaction) => {
        const fieldSnapshot = await transaction.get(fieldRef);
        if (!fieldSnapshot.exists || fieldSnapshot.get('deletion_state') === 'deleting') {
          throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه؛ تم إيقاف التحليل.');
        }
        transaction.set(runRef, { status: remoteStatus, updatedAt: FieldValue.serverTimestamp() }, { merge: true });
        transaction.set(jobRef, {
          status: 'pending',
          lockUntil: 0,
          updatedAt: FieldValue.serverTimestamp(),
        }, { merge: true });
      });
      return { runId, status: 'pending' };
    }

    const bundleId = getTaskId(task) ?? taskId;
    const csvFiles = await downloadCsvBundle(bundleId, token);
    const samples = csvFiles.flatMap((csv) => parseHlsSamples(csv));
    const observations = aggregateHlsSamples(samples, samplePoints);
    let sentinel2Observations: Sentinel2Observation[] = [];
    let sentinel2Status = 'not_configured';
    let sentinel2ErrorArabic = 'لم تُضبط بيانات ربط مصدر 10م بعد.';
    try {
      const clientId = CDSE_OAUTH_CLIENT_ID.value().trim();
      const clientSecret = CDSE_OAUTH_CLIENT_SECRET.value();
      if (clientId && clientSecret) {
        const sentinel2Samples = await fetchSentinel2PointSamples(
          samplePoints,
          startDate,
          endDate,
          clientId,
          clientSecret,
        );
        sentinel2Observations = aggregateSentinel2Samples(sentinel2Samples, samplePoints);
        sentinel2Status = sentinel2Observations.length > 0
          ? 'completed'
          : 'no_clear_observations';
        sentinel2ErrorArabic = sentinel2Status === 'no_clear_observations'
          ? 'لم تتوفر نقاط صافية بدقة 10م ضمن الفترة المختارة.'
          : '';
      }
    } catch {
      sentinel2Status = 'unavailable';
      sentinel2ErrorArabic = 'تعذر جلب قراءات الدقة 10م الآن؛ حُفظت نتائج التحليل الأخرى ويمكن إعادة المحاولة لاحقًا.';
    }
    await writeCompletedObservations(
      uid,
      fieldId,
      runId,
      observations,
      sentinel2Observations,
    );
    const alertCount = observations.reduce((sum, observation) => sum + observation.alerts.length, 0);
    const mergedDates = [...new Set([
      ...observations.map((observation) => observation.date),
      ...sentinel2Observations.map((observation) => observation.date),
    ])].sort();
    const hlsByDate = new Map(observations.map((observation) => [observation.date, observation]));
    const sentinel2ByDate = new Map(sentinel2Observations.map((observation) => [observation.date, observation]));
    const mergedValidPointCount = mergedDates.reduce((sum, date) => {
      const validIds = new Set<string>();
      for (const point of hlsByDate.get(date)?.points ?? []) {
        if (Object.keys(point.metrics).length > 0) validIds.add(point.id);
      }
      for (const point of sentinel2ByDate.get(date)?.points ?? []) {
        if (Object.keys(point.indices).length > 0) validIds.add(point.id);
      }
      return sum + validIds.size;
    }, 0);
    await db.runTransaction(async (transaction) => {
      const fieldSnapshot = await transaction.get(fieldRef);
      if (!fieldSnapshot.exists || fieldSnapshot.get('deletion_state') === 'deleting') {
        throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه؛ تم إيقاف حفظ النتائج.');
      }
      transaction.set(runRef, {
        status: 'completed',
        sentinel2_10m_status: sentinel2Status,
        sentinel2_10m_error_message: sentinel2ErrorArabic,
        summary: {
          observationCount: mergedDates.length,
          validPointCount: mergedValidPointCount,
          latestObservationDate: mergedDates.at(-1) ?? null,
          alertCount,
        },
        observation_count: mergedDates.length,
        sources: publicSourceRefs(true, sentinel2Observations.length > 0).map((source) => source.key),
        source_resolutions_m: {
          hls: 30,
          ...(sentinel2Observations.length > 0 ? { sentinel2: 10 } : {}),
        },
        completedAt: FieldValue.serverTimestamp(),
        completed_at: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
        updated_at: FieldValue.serverTimestamp(),
      }, { merge: true });
      transaction.set(db.collection('admin_analysis_provenance').doc(runId), {
        uid, fieldId, runId,
        providers: internalProvenance(true, sentinel2Observations.length > 0),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
      transaction.set(jobRef, {
        status: 'completed',
        lockUntil: 0,
        completedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
    });
    return { runId, status: 'completed', sentinel2Status };
  } catch (error) {
    await markRunFailed(uid, fieldId, runId);
    if (error instanceof HttpsError) throw error;
    throw new HttpsError('unavailable', SAFE_FAILURE_ARABIC);
  }
}

export const requestHlsCropAnalysis = onCall(
  {
    region: 'europe-west1',
    enforceAppCheck: true,
    timeoutSeconds: 540,
    secrets: [
      NASA_EARTHDATA_USERNAME,
      NASA_EARTHDATA_PASSWORD,
      CDSE_OAUTH_CLIENT_ID,
      CDSE_OAUTH_CLIENT_SECRET,
    ],
  },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'سجّل الدخول أولًا.');
    await requireSatelliteAccess(uid);
    const usernameAndPassword = validateSecrets();
    if (!isRecord(request.data)) {
      throw new HttpsError('invalid-argument', 'بيانات طلب التحليل غير صالحة.');
    }
    const fieldId = request.data['fieldId'];
    const startDate = parseIsoDate(request.data['startDate']);
    const endDate = parseIsoDate(request.data['endDate']);
    if (!safeFieldId(fieldId)) {
      throw new HttpsError('invalid-argument', 'معرّف الحقل غير صالح.');
    }
    if (!startDate || !endDate || endDate.getTime() < startDate.getTime()) {
      throw new HttpsError('invalid-argument', 'تاريخا بداية التحليل ونهايته غير صالحين.');
    }
    const spanDays = Math.floor((endDate.getTime() - startDate.getTime()) / 86_400_000) + 1;
    if (spanDays > MAX_RANGE_DAYS) {
      throw new HttpsError('invalid-argument', 'الفترة المطلوبة يجب ألا تتجاوز 366 يومًا.');
    }

    const db = getFirestore();
    const fieldRef = db.collection('users').doc(uid)
      .collection('satellite_fields').doc(fieldId);
    const fieldSnapshot = await fieldRef.get();
    if (!fieldSnapshot.exists) throw new HttpsError('not-found', 'الحقل المطلوب غير موجود.');
    if (fieldSnapshot.get('deletion_state') === 'deleting') {
      throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه.');
    }
    let samplePoints: HlsPoint[];
    try {
      samplePoints = sampleHlsPoints(getFieldPolygon(fieldSnapshot.data() ?? {}));
    } catch {
      throw new HttpsError('invalid-argument', 'حدود الحقل غير صالحة للتحليل الفضائي.');
    }
    if (samplePoints.length > 9) {
      throw new HttpsError('invalid-argument', 'تعذر تحديد نقاط عينة مناسبة داخل الحقل.');
    }

    const runId = db.collection('hls_analysis_jobs').doc().id;
    const runRef = fieldRef.collection('analysis_runs').doc(runId);
    const jobRef = db.collection('hls_analysis_jobs').doc(runId);
    await db.runTransaction(async (transaction) => {
      const currentField = await transaction.get(fieldRef);
      if (!currentField.exists || currentField.get('deletion_state') === 'deleting') {
        throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه؛ لم يتم إنشاء طلب التحليل.');
      }
      transaction.create(runRef, {
        status: 'pending',
        sentinel2_10m_status: 'pending',
        requestedStartDate: request.data['startDate'],
        requestedEndDate: request.data['endDate'],
        samplePointCount: samplePoints.length,
        createdAt: FieldValue.serverTimestamp(),
        source: 'hls',
        requested_at: FieldValue.serverTimestamp(),
        start_date: request.data['startDate'],
        end_date: request.data['endDate'],
        sample_point_count: samplePoints.length,
        sources: ['hls', 'sentinel2'],
        created_at: FieldValue.serverTimestamp(),
      });
      transaction.create(jobRef, {
        uid,
        fieldId,
        runId,
        samplePoints,
        status: 'starting',
        createdAt: FieldValue.serverTimestamp(),
      });
    });

    try {
      const token = await getEarthdataToken(
        usernameAndPassword.username,
        usernameAndPassword.password,
      );
      const payload = buildTaskPayload(`hls-${runId}`, startDate, endDate, samplePoints);
      const task = await requestJson('/task', token, {
        method: 'POST',
        body: JSON.stringify(payload),
      });
      const nasaTaskId = getTaskId(task);
      if (!nasaTaskId || nasaTaskId.length > 256) throw new Error('Invalid AppEEARS task response');
      await db.runTransaction(async (transaction) => {
        const currentField = await transaction.get(fieldRef);
        if (!currentField.exists || currentField.get('deletion_state') === 'deleting') {
          throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه؛ لم يتم حفظ طلب المصدر.');
        }
        transaction.set(jobRef, {
          nasaTaskId,
          status: 'pending',
          startedAt: FieldValue.serverTimestamp(),
        }, { merge: true });
      });
      return { runId, status: 'pending', samplePointCount: samplePoints.length };
    } catch (error) {
      await markRunFailed(uid, fieldId, runId);
      if (error instanceof HttpsError) throw error;
      throw new HttpsError('unavailable', SAFE_FAILURE_ARABIC);
    }
  },
);

export const getHlsCropAnalysisStatus = onCall(
  {
    region: 'europe-west1',
    enforceAppCheck: true,
    timeoutSeconds: 540,
    secrets: [
      NASA_EARTHDATA_USERNAME,
      NASA_EARTHDATA_PASSWORD,
      CDSE_OAUTH_CLIENT_ID,
      CDSE_OAUTH_CLIENT_SECRET,
    ],
  },
  async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', 'سجّل الدخول أولًا.');
    await requireSatelliteAccess(uid);
    if (!isRecord(request.data)) {
      throw new HttpsError('invalid-argument', 'بيانات الاستعلام عن التحليل غير صالحة.');
    }
    const fieldId = request.data['fieldId'];
    const runId = request.data['runId'];
    if (!safeFieldId(fieldId) || !safeRunId(runId)) {
      throw new HttpsError('invalid-argument', 'معرّف الحقل أو التحليل غير صالح.');
    }

    const db = getFirestore();
    const fieldRef = db.collection('users').doc(uid)
      .collection('satellite_fields').doc(fieldId);
    const fieldSnapshot = await fieldRef.get();
    if (!fieldSnapshot.exists) throw new HttpsError('not-found', 'الحقل المطلوب غير موجود.');
    if (fieldSnapshot.get('deletion_state') === 'deleting') {
      throw new HttpsError('failed-precondition', 'الحقل جارٍ حذفه.');
    }
    const runRef = fieldRef.collection('analysis_runs').doc(runId);
    const runSnapshot = await runRef.get();
    if (!runSnapshot.exists) throw new HttpsError('not-found', 'طلب التحليل غير موجود.');
    const visibleStatus = safeRunStatus(runSnapshot.get('status'));
    if (visibleStatus === 'completed' || visibleStatus === 'failed') {
      return {
        runId,
        status: visibleStatus,
        sentinel2Status: safeRunStatus(runSnapshot.get('sentinel2_10m_status')),
      };
    }

    const jobRef = db.collection('hls_analysis_jobs').doc(runId);
    const jobSnapshot = await jobRef.get();
    const job = readInternalJob(jobSnapshot.data());
    if (!job || job.uid !== uid || job.fieldId !== fieldId || job.runId !== runId || !job.nasaTaskId) {
      throw new HttpsError('permission-denied', 'لا تملك صلاحية الوصول إلى طلب التحليل هذا.');
    }
    const credentials = validateSecrets();
    let token: string;
    try {
      token = await getEarthdataToken(credentials.username, credentials.password);
    } catch {
      await markRunFailed(uid, fieldId, runId);
      throw new HttpsError('unavailable', SAFE_FAILURE_ARABIC);
    }
    const startDate = parseIsoDate(
      runSnapshot.get('requestedStartDate') ?? runSnapshot.get('start_date'),
    );
    const endDate = parseIsoDate(
      runSnapshot.get('requestedEndDate') ?? runSnapshot.get('end_date'),
    );
    if (!startDate || !endDate) {
      throw new HttpsError('failed-precondition', 'نطاق تواريخ التحليل المخزن غير صالح.');
    }
    return finishTask(
      uid,
      fieldId,
      runId,
      job.samplePoints,
      job.nasaTaskId,
      token,
      startDate,
      endDate,
    );
  },
);
