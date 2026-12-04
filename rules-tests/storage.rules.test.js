const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');
const { ref, uploadBytes, getBytes, deleteObject } = require('firebase/storage');

const PROJECT_ID = 'demo-agri-scouting';
let env;

const rules = fs.readFileSync('../firebase/storage.rules', 'utf8');
const firestoreRules = `
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /{document=**} { allow read, write: if false; }
  }
}`;

async function seedField(uid, fieldId) {
  await env.withSecurityRulesDisabled(async (context) => {
    const { doc, setDoc } = require('firebase/firestore');
    await setDoc(
      doc(context.firestore(), `users/${uid}/satellite_fields/${fieldId}`),
      { name: 'حقل اختبار', crop: 'قمح' },
    );
  });
}

const photoPath = (uid, fieldId, routeId = 'route-1', sampleId = 'sample-1') =>
  `users/${uid}/satellite_fields/${fieldId}/scouting_routes/${routeId}/checkpoints/${sampleId}/photo.jpg`;

const jpegBytes = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);

test.before(async () => {
  env = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules: firestoreRules },
    storage: { rules },
  });
  await seedField('owner-1', 'field-1');
});

test.after(async () => env.cleanup());

test('field owner can upload, read and delete a scouting photo', async () => {
  const storage = env.authenticatedContext('owner-1').storage();
  const path = photoPath('owner-1', 'field-1');
  const imageRef = ref(storage, path);

  await assertSucceeds(uploadBytes(imageRef, jpegBytes, { contentType: 'image/jpeg' }));
  await assertSucceeds(getBytes(imageRef));
  await assertSucceeds(deleteObject(imageRef));
});

test('another user cannot read, upload or delete photos in the owner field path', async () => {
  const ownerStorage = env.authenticatedContext('owner-1').storage();
  const path = photoPath('owner-1', 'field-1', 'route-evil', 'sample-evil');
  const ownerRef = ref(ownerStorage, path);
  await assertSucceeds(uploadBytes(ownerRef, jpegBytes, { contentType: 'image/jpeg' }));

  const storage = env.authenticatedContext('intruder').storage();
  const imageRef = ref(storage, path);

  await assertFails(uploadBytes(imageRef, jpegBytes, { contentType: 'image/jpeg' }));
  await assertFails(getBytes(imageRef));
  await assertFails(deleteObject(imageRef));
  await assertSucceeds(deleteObject(ownerRef));
});

test('owner cannot upload a scouting photo when the satellite field does not exist', async () => {
  const storage = env.authenticatedContext('owner-1').storage();
  const imageRef = ref(storage, photoPath('owner-1', 'missing-field'));

  await assertFails(uploadBytes(imageRef, jpegBytes, { contentType: 'image/jpeg' }));
});

test('scouting photos must be JPEG and within the 5 MiB limit', async () => {
  const storage = env.authenticatedContext('owner-1').storage();
  const wrongTypeRef = ref(
    storage,
    photoPath('owner-1', 'field-1', 'route-wrong-type', 'sample-1'),
  );
  await assertFails(
    uploadBytes(wrongTypeRef, new Uint8Array([1, 2, 3]), {
      contentType: 'text/plain',
    }),
  );

  const oversizedRef = ref(
    storage,
    photoPath('owner-1', 'field-1', 'route-too-large', 'sample-1'),
  );
  await assertFails(
    uploadBytes(oversizedRef, new Uint8Array(5 * 1024 * 1024 + 1), {
      contentType: 'image/jpeg',
    }),
  );
});
