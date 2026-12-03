const test = require('node:test');
const assert = require('node:assert/strict');
const {
  assertSucceeds,
  assertFails,
  initializeTestEnvironment,
} = require('@firebase/rules-unit-testing');
const {
  collection,
  doc,
  getDocs,
  setDoc,
  getDoc,
  updateDoc,
  writeBatch,
  deleteDoc,
  serverTimestamp,
  Timestamp,
} = require('firebase/firestore');
const fs = require('node:fs');

const PROJECT_ID = 'agri-rules-test';
let env;

const project = (owner_id) => ({
  owner_id,
  id: 'project-1',
  name_ar: 'مشروع اختبار',
  name_en: 'Test project',
});

async function seed(path, data) {
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), path), data);
  });
}

async function user(uid, extra = {}) {
  return env.authenticatedContext(uid, extra).firestore();
}

test.before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules: fs.readFileSync('../firebase/firestore.rules', 'utf8') },
  });
  await seed('users/u1/map_alerts/a1', {
    status: 'open', resolved: false, updated_at: new Date(),
  });
  await seed('users/u1/map_alerts/a1/inspection_notes/n1', {
    text: 'فحص سابق', created_at: new Date(),
  });
  await seed('irrigationDesignProjects/p1', project('u1'));
  await seed('irrigationDesignProjects/p1/versions/v1', { owner_id: 'u1', label: 'v1' });
  await seed('farmTasks/task-1', {
    owner_id: 'u1', title: 'ري الحقل', notes: 'قبل الغروب',
    due_at: '2026-12-03T16:00:00.000', repeat: 'none', done: false,
    reminder_enabled: true, plot_id: null, last_completed_at: null,
    created_at: '2026-12-01T10:00:00.000', member_uids: ['u1', 'u2'],
    assigned_to_uid: 'u2', assigned_to_name: 'عامل', assigned_by_uid: 'u1',
  });
});

test.after(async () => env.cleanup());

test('active landscape entitlement can read and update its map alert', async () => {
  await seed('service_entitlements/u1/services/irrigation_landscape_satellite', { status: 'active' });
  const db = await user('u1');
  await assertSucceeds(getDoc(doc(db, 'users/u1/map_alerts/a1')));
  await assertSucceeds(updateDoc(doc(db, 'users/u1/map_alerts/a1'), {
    status: 'inspected', resolved: false, updated_at: serverTimestamp(),
  }));
});

test('users cannot delete profile documents directly from the client', async () => {
  await seed('users/u4', {
    uid: 'u4', name: 'مستخدم اختبار', phone: '01012345678', createdAt: Timestamp.now(),
  });
  const db = await user('u4');
  await assertFails(deleteDoc(doc(db, 'users/u4')));
});

test('user without entitlement cannot read notes or alerts', async () => {
  const db = await user('u2');
  await assertFails(getDoc(doc(db, 'users/u1/map_alerts/a1')));
  await assertFails(getDoc(doc(db, 'users/u1/map_alerts/a1/inspection_notes/n1')));
});

test('a user cannot read another user project or add a child document to it', async () => {
  const db = await user('u2');
  await assertFails(getDoc(doc(db, 'irrigationDesignProjects/p1')));
  await assertFails(setDoc(doc(db, 'irrigationDesignProjects/p1/versions/evil'), {
    owner_id: 'u2', label: 'forbidden',
  }));
});

test('project owner can read and add only own child documents', async () => {
  const db = await user('u1');
  await assertSucceeds(getDoc(doc(db, 'irrigationDesignProjects/p1')));
  await assertSucceeds(setDoc(doc(db, 'irrigationDesignProjects/p1/versions/v2'), {
    owner_id: 'u1', label: 'v2',
  }));
});

test('admin can manage a project child document', async () => {
  await seed('admins/admin1', { role: 'admin' });
  const db = await user('admin1');
  await assertSucceeds(setDoc(doc(db, 'irrigationDesignProjects/p1/satelliteLinks/zone-1'), {
    owner_id: 'u1', zone_id: 'zone-1', field_id: 'field-1',
  }));
});

test('farm owner can create the farm and owner membership atomically', async () => {
  await seed('service_entitlements/u1/services/farm_workspace', {
    service: 'farm_workspace',
    status: 'active',
    months: 12,
    expires_at: Timestamp.fromDate(new Date(Date.now() + 86400000)),
  });
  const db = await user('u1');
  const batch = writeBatch(db);
  const farm = doc(db, 'farms/farm-1');
  const member = doc(db, 'farm_members/farm-1_u1');
  const createdAt = new Date().toISOString();
  batch.set(farm, {
    farm_id: 'farm-1', name: 'مزرعة اختبار', location: 'الدلتا',
    owner_id: 'u1', invite_code: 'ABCD23', created_at: createdAt,
  });
  batch.set(member, {
    member_id: 'farm-1_u1', farm_id: 'farm-1', user_id: 'u1',
    user_name: 'المالك', user_phone: '', role: 'owner',
    assigned_sector: '', joined_at: createdAt, active: true,
  });
  await assertSucceeds(batch.commit());
});

test('farm user cannot create a farm without an active entitlement', async () => {
  const db = await user('u2');
  await assertFails(setDoc(doc(db, 'farms/farm-no-subscription'), {
    farm_id: 'farm-no-subscription', name: 'بدون اشتراك', location: '',
    owner_id: 'u2', invite_code: 'EFGH45', created_at: new Date().toISOString(),
  }));
});

test('member can join only as worker and cannot delete the owner', async () => {
  await seed('farms/farm-2', {
    farm_id: 'farm-2', name: 'مزرعة 2', location: '', owner_id: 'u1',
    invite_code: 'JKLM67', created_at: new Date().toISOString(),
  });
  await seed('farm_members/farm-2_u1', {
    member_id: 'farm-2_u1', farm_id: 'farm-2', user_id: 'u1',
    user_name: 'المالك', user_phone: '', role: 'owner',
    assigned_sector: '', joined_at: new Date().toISOString(), active: true,
  });
  const db = await user('u2');
  const member = {
    member_id: 'farm-2_u2', farm_id: 'farm-2', user_id: 'u2',
    user_name: 'عامل', user_phone: '', role: 'worker',
    assigned_sector: '', joined_at: new Date().toISOString(), active: true,
  };
  await assertFails(setDoc(doc(db, 'farm_members/farm-2_u2'), member));
  await seed('farm_invites/JKLM67', {
    code: 'JKLM67', farm_id: 'farm-2', owner_id: 'u1',
    farm_name: 'مزرعة 2', location: '',
    farm_created_at: new Date().toISOString(), active: true,
    created_at: Timestamp.now(),
  });
  await assertFails(getDoc(doc(db, 'farms/farm-2')));
  await assertFails(getDocs(collection(db, 'farm_invites')));
  await assertSucceeds(setDoc(doc(db, 'farm_members/farm-2_u2'), {
    ...member, invite_code: 'JKLM67',
  }));
  await assertSucceeds(getDoc(doc(db, 'farms/farm-2')));
  await assertFails(setDoc(doc(db, 'farm_members/farm-2_u2-manager'), {
    ...member, member_id: 'farm-2_u2-manager', role: 'manager',
    invite_code: 'JKLM67',
  }));
  await assertFails(deleteDoc(doc(db, 'farm_members/farm-2_u1')));
});

test('legacy team membership requires an unexpired invite tied to the exact site and role', async () => {
  await seed('farmSites/legacy-site', {
    owner_id: 'u1', name: 'موقع قديم', governorate: 'أسوان', notes: '',
    created_at: new Date().toISOString(),
  });
  const db = await user('u2');
  const member = {
    site_id: 'legacy-site', owner_id: 'u1', member_uid: 'u2',
    member_name: 'عامل', phone: '', role: 'worker', parent_uid: 'u1',
    joined_at: new Date().toISOString(), active: true, invite_code: 'ABCD23',
  };
  await assertFails(setDoc(doc(db, 'farmMembers/legacy-site_u2'), member));
  await seed('farmInvites/ABCD23', {
    code: 'ABCD23', site_id: 'legacy-site', site_name: 'موقع قديم', owner_id: 'u1',
    role: 'worker', invited_by_uid: 'u1', invited_by_name: 'مالك', parent_uid: 'u1',
    created_at: new Date().toISOString(), expires_at: '2026-12-20T00:00:00.000Z',
    expires_at_timestamp: Timestamp.fromDate(new Date(Date.now() + 86400000)),
  });
  await assertSucceeds(setDoc(doc(db, 'farmMembers/legacy-site_u2'), member));
  await assertFails(setDoc(doc(db, 'farmMembers/another-site_u3'), {
    ...member, site_id: 'another-site', owner_id: 'u1', member_uid: 'u3',
  }));
  const ownerDb = await user('u1');
  const membership = doc(ownerDb, 'farmMembers/legacy-site_u2');
  await assertSucceeds(updateDoc(membership, { role: 'supervisor' }));
  await assertFails(updateDoc(membership, { active: false }));
  await assertFails(updateDoc(membership, { parent_uid: 'u2' }));
  await assertFails(updateDoc(membership, { role: 'owner' }));
});

test('existing farms and active memberships remain readable without invite migration', async () => {
  await seed('farms/farm-old-data', {
    farm_id: 'farm-old-data', name: 'مزرعة قائمة', location: 'أسوان',
    owner_id: 'u1', invite_code: 'NPQR23', created_at: new Date().toISOString(),
  });
  await seed('farm_members/farm-old-data_u1', {
    member_id: 'farm-old-data_u1', farm_id: 'farm-old-data', user_id: 'u1',
    user_name: 'المالك', user_phone: '', role: 'owner',
    assigned_sector: '', joined_at: new Date().toISOString(), active: true,
  });
  await seed('farm_members/farm-old-data_u3', {
    member_id: 'farm-old-data_u3', farm_id: 'farm-old-data', user_id: 'u3',
    user_name: 'عضو قديم', user_phone: '', role: 'worker',
    assigned_sector: 'القطاع الشرقي', joined_at: new Date().toISOString(), active: true,
  });
  await seed('farmSites/site-old-data', {
    owner_id: 'u1', name: 'موقع قديم', governorate: 'أسوان', notes: '',
    created_at: new Date().toISOString(),
  });
  await seed('farmMembers/site-old-data_u3', {
    site_id: 'site-old-data', owner_id: 'u1', member_uid: 'u3',
    member_name: 'عضو قديم', role: 'worker', parent_uid: 'u1',
    joined_at: new Date().toISOString(), active: true,
  });

  const db = await user('u3');
  await assertSucceeds(getDoc(doc(db, 'farms/farm-old-data')));
  await assertSucceeds(getDoc(doc(db, 'farm_members/farm-old-data_u3')));
  await assertSucceeds(getDoc(doc(db, 'farmMembers/site-old-data_u3')));
});

test('task members can update task progress but cannot add readers or modify protected fields', async () => {
  const db = await user('u2');
  const task = doc(db, 'farmTasks/task-1');
  await assertSucceeds(updateDoc(task, {
    done: true, last_completed_at: '2026-12-03T12:00:00.000',
  }));
  await assertSucceeds(updateDoc(task, {
    due_at: '2026-12-04T16:00:00.000', notes: 'تأجيل بسبب الطقس',
  }));
  await assertFails(updateDoc(task, { member_uids: ['u1', 'u2', 'u3'] }));
  await assertFails(updateDoc(task, { title: 'عنوان جديد' }));
  await assertFails(updateDoc(task, { assigned_to_uid: 'u3' }));
  await assertFails(updateDoc(task, { created_at: 'tampered' }));
  await assertFails(getDoc(doc(await user('u3'), 'farmTasks/task-1')));
});

test('task owner can change assignment while preserving task owner and creation time', async () => {
  const db = await user('u1');
  await assertSucceeds(updateDoc(doc(db, 'farmTasks/task-1'), {
    assigned_to_uid: 'u3', assigned_to_name: 'مشرف',
    assigned_by_uid: 'u1', member_uids: ['u1', 'u3'],
  }));
});

test('satellite owners cannot delete quota-managed fields or server-generated results directly', async () => {
  await seed('service_entitlements/u1/services/satellite_monitoring', { status: 'active' });
  await seed('users/u1/satellite_fields/field-1', { name: 'حقل', area_m2: 1000 });
  await seed('users/u1/satellite_fields/field-1/analysis_runs/run-1', { status: 'completed' });
  await seed('users/u1/satellite_fields/field-1/analysis_runs/run-1/observations/obs-1', { ndvi: 0.7 });
  const db = await user('u1');
  await assertSucceeds(getDoc(doc(db, 'users/u1/satellite_fields/field-1')));
  await assertFails(deleteDoc(doc(db, 'users/u1/satellite_fields/field-1')));
  await assertFails(deleteDoc(doc(db, 'users/u1/satellite_fields/field-1/analysis_runs/run-1')));
  await assertFails(deleteDoc(doc(db, 'users/u1/satellite_fields/field-1/analysis_runs/run-1/observations/obs-1')));
});

test('inactive member cannot create a farm activity', async () => {
  await seed('farm_members/farm-3_u3', {
    member_id: 'farm-3_u3', farm_id: 'farm-3', user_id: 'u3',
    user_name: 'عضو موقوف', user_phone: '', role: 'worker',
    assigned_sector: '', joined_at: new Date().toISOString(), active: false,
  });
  const db = await user('u3');
  await assertFails(setDoc(doc(db, 'farm_activities/activity-3'), {
    activity_id: 'activity-3', farm_id: 'farm-3', sector_name: '',
    created_by_id: 'u3', creator_name: 'عضو موقوف', creator_role: 'worker',
    activity_type: 'inspection', description: 'فحص', image_urls: [],
    status: 'pending_review', reviewed_by: null, engineer_notes: '',
    ai_diagnosis_hint: null, created_at: new Date().toISOString(),
    is_synced: true, pending_images: 0,
  }));
});
