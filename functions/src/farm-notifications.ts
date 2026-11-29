import { getMessaging, type Message } from 'firebase-admin/messaging';
import { getFirestore } from 'firebase-admin/firestore';
import { logger } from 'firebase-functions';
import { onDocumentCreated } from 'firebase-functions/v2/firestore';

/**
 * Arabic labels for the roles and activity types stored by the Flutter app.
 * Kept in the function so the push text never depends on client-controlled
 * strings beyond the member/creator names.
 */
const ROLE_LABELS: Record<string, string> = {
  owner: 'المالك',
  manager: 'المدير',
  engineer: 'المهندس',
  worker: 'العامل',
};

const ACTIVITY_LABELS: Record<string, string> = {
  irrigation: 'ري',
  fertilizing: 'تسميد',
  spraying: 'رش',
  inspection: 'فحص آفات وأمراض',
  pruning: 'تقليم',
  harvesting: 'حصاد',
};

const INVALID_TOKEN_CODES = new Set([
  'messaging/invalid-registration-token',
  'messaging/registration-token-not-registered',
]);

interface PushTarget {
  userId: string;
  token: string;
  path: string;
}

function readString(value: unknown): string {
  return typeof value === 'string' ? value.trim() : '';
}

function roleLabel(role: string): string {
  return ROLE_LABELS[role] ?? 'عضو';
}

function activityLabel(type: string): string {
  return ACTIVITY_LABELS[type] ?? 'عملية فنية';
}

/**
 * Collects the FCM tokens of the farm owner and managers. Tokens live in
 * `users/{uid}/farm_push_devices/{token}`, which only the signed-in owner of
 * that account can write; this function reads them with admin privileges.
 */
async function collectTargets(farmId: string, creatorId: string): Promise<PushTarget[]> {
  const db = getFirestore();
  const membership = await db
    .collection('farm_members')
    .where('farm_id', '==', farmId)
    .get();

  const recipients = membership.docs
    .map((document) => document.data())
    .filter((data) => data['active'] !== false)
    .filter((data) => data['role'] === 'owner' || data['role'] === 'manager')
    .map((data) => readString(data['user_id']))
    .filter((userId) => userId.length > 0 && userId !== creatorId);

  const uniqueRecipients = [...new Set(recipients)];
  const targets: PushTarget[] = [];
  for (const userId of uniqueRecipients) {
    const devices = await db
      .collection('users')
      .doc(userId)
      .collection('farm_push_devices')
      .limit(10)
      .get();
    for (const device of devices.docs) {
      const token = readString(device.data()['token']) || device.id;
      if (!token) continue;
      targets.push({ userId, token, path: device.ref.path });
    }
  }
  return targets;
}

/**
 * Sends an instant Arabic push notification to the farm owner and managers
 * whenever a member logs a new technical activity.
 */
export const onFarmActivityCreated = onDocumentCreated(
  {
    document: 'farm_activities/{activityId}',
    region: 'europe-west1',
    memory: '256MiB',
    maxInstances: 20,
  },
  async (event) => {
    const snapshot = event.data;
    if (!snapshot) return;

    const data = snapshot.data();
    const farmId = readString(data['farm_id']);
    const creatorId = readString(data['created_by_id']);
    if (!farmId || !creatorId) {
      logger.warn('Skipped a farm activity push: missing farm or creator id', {
        activityId: event.params.activityId,
      });
      return;
    }

    const creatorName = readString(data['creator_name']) || 'عضو من الفريق';
    const creatorRole = roleLabel(readString(data['creator_role']));
    const activityType = activityLabel(readString(data['activity_type']));

    let targets: PushTarget[];
    try {
      targets = await collectTargets(farmId, creatorId);
    } catch (error) {
      logger.error('Failed to load farm push targets', {
        farmId,
        error: error instanceof Error ? error.message : String(error),
      });
      return;
    }

    if (targets.length === 0) {
      logger.info('No farm owners/managers to notify', { farmId });
      return;
    }

    const message: Omit<Message, 'token'> = {
      notification: {
        title: 'عملية فنية جديدة في مزرعتك 🌱',
        body: `قام ${creatorName} (${creatorRole}) بتسجيل عملية ${activityType} - اضغط للتفاصيل والصور`,
      },
      data: {
        type: 'farm_activity',
        farmId,
        activityId: event.params.activityId,
      },
      android: {
        priority: 'high',
        notification: { channelId: 'farm_activity_alerts' },
      },
      apns: {
        payload: { aps: { sound: 'default' } },
      },
    };

    const db = getFirestore();
    let sent = 0;
    for (const target of targets) {
      try {
        await getMessaging().send({ ...message, token: target.token });
        sent += 1;
      } catch (error) {
        const code =
          typeof error === 'object' && error !== null && 'code' in error
            ? String((error as { code: unknown }).code)
            : '';
        if (INVALID_TOKEN_CODES.has(code)) {
          try {
            await db.doc(target.path).delete();
          } catch (deleteError) {
            logger.warn('Could not delete an invalid farm token', {
              path: target.path,
              error:
                deleteError instanceof Error
                  ? deleteError.message
                  : String(deleteError),
            });
          }
          continue;
        }
        logger.warn('Failed to send a farm activity push', { code });
      }
    }

    logger.info('Farm activity notification dispatched', {
      farmId,
      activityId: event.params.activityId,
      targets: targets.length,
      sent,
    });
  },
);
