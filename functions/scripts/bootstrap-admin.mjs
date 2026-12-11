import { initializeApp, applicationDefault } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { FieldValue, getFirestore } from 'firebase-admin/firestore';

const email = process.argv[2];
if (!email || !process.env.GOOGLE_APPLICATION_CREDENTIALS) {
  console.error('Usage: set GOOGLE_APPLICATION_CREDENTIALS, then run node scripts/bootstrap-admin.mjs <existing-email>');
  process.exit(1);
}

initializeApp({ credential: applicationDefault() });
const auth = getAuth();
const user = await auth.getUserByEmail(email);
await auth.setCustomUserClaims(user.uid, { ...user.customClaims, role: 'administrator' });
await getFirestore().collection('users').doc(user.uid).set({
  email: user.email,
  displayName: user.displayName ?? null,
  role: 'administrator',
  active: !user.disabled,
  updatedAt: FieldValue.serverTimestamp(),
}, { merge: true });
await getFirestore().collection('audit_logs').add({
  action: 'user.bootstrap_admin',
  actorUid: 'bootstrap-script',
  targetUid: user.uid,
  at: FieldValue.serverTimestamp(),
});
console.log(`Administrator role assigned to ${email}. Sign out and back in to refresh the token.`);
