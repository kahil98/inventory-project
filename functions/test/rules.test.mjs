import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { collection, doc, getDoc, getDocs, setDoc, updateDoc, serverTimestamp } from 'firebase/firestore';

const rules = readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8');
const env = await initializeTestEnvironment({
  projectId: 'demo-inventory-erp',
  firestore: { rules },
});

try {
  // The emulator keeps documents between test runs. Start from a clean test project.
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), 'users', 'alice'), {
      email: 'alice@example.com', role: 'sales', active: true,
    });
    await setDoc(doc(context.firestore(), 'settings', 'business_profile'), {
      businessName: 'Test Company', defaultCurrency: 'USD',
    });
  });

  const alice = env.authenticatedContext('alice', { role: 'sales' }).firestore();
  const bob = env.authenticatedContext('bob', { role: 'sales' }).firestore();
  const admin = env.authenticatedContext('admin', { role: 'administrator' }).firestore();
  const manager = env.authenticatedContext('manager', { role: 'manager' }).firestore();
  const guest = env.unauthenticatedContext().firestore();

  await assertSucceeds(getDoc(doc(alice, 'users', 'alice')));
  await assertFails(getDoc(doc(bob, 'users', 'alice')));
  await assertFails(getDoc(doc(guest, 'users', 'alice')));
  await assertSucceeds(getDocs(collection(admin, 'users')));
  await assertFails(getDocs(collection(alice, 'users')));
  await assertFails(setDoc(doc(admin, 'users', 'bob'), { role: 'administrator' }));
  await assertFails(setDoc(doc(alice, 'products', 'product-1'), { stock: 999 }));
  await assertFails(getDoc(doc(guest, 'products', 'product-1')));
  await assertSucceeds(getDoc(doc(alice, 'settings', 'business_profile')));
  await assertSucceeds(setDoc(doc(manager, 'products', 'product-1'), {
    name: 'Cable', minimumStock: 2, maximumStock: 20,
    purchaseCostMinor: 350, sellingPriceMinor: 600,
    active: true, createdBy: 'manager', createdAt: serverTimestamp(),
    updatedBy: 'manager', updatedAt: serverTimestamp(),
  }));
  await assertSucceeds(getDoc(doc(alice, 'products', 'product-1')));
  await assertSucceeds(updateDoc(doc(manager, 'products', 'product-1'), {
    imagePath: 'products/product-1/1730000000000.webp',
    imagePaths: [
      'products/product-1/1730000000000.webp',
      'products/product-1/1730000000001.png',
    ],
    updatedBy: 'manager', updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(doc(manager, 'products', 'product-1'), {
    imagePath: 'https://example.invalid/product.webp',
    updatedBy: 'manager', updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(doc(alice, 'products', 'product-1'), { sellingPriceMinor: 1 }));
  await assertSucceeds(updateDoc(doc(manager, 'products', 'product-1'), {
    active: false, archivedAt: serverTimestamp(), updatedBy: 'manager',
    updatedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(manager, 'products', 'product-2'), {
    name: 'Unsupported product field', sku: 'legacy-code', minimumStock: 0, maximumStock: 0,
    purchaseCostMinor: 0, sellingPriceMinor: 0, active: true,
    createdBy: 'manager', createdAt: serverTimestamp(),
    updatedBy: 'manager', updatedAt: serverTimestamp(),
  }));
  await assertSucceeds(setDoc(doc(manager, 'suppliers', 'SUP-1'), {
    name: 'Test Supplier', active: true, createdBy: 'manager',
    createdAt: serverTimestamp(), updatedBy: 'manager',
    updatedAt: serverTimestamp(),
  }));
  await assertSucceeds(updateDoc(doc(manager, 'suppliers', 'SUP-1'), {
    attachmentPath: 'supplier_documents/SUP-1/1730000000000.pdf',
    attachmentName: 'quotation.pdf', updatedBy: 'manager',
    updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(doc(manager, 'suppliers', 'SUP-1'), {
    attachmentPath: 'customer_documents/SUP-1/quotation.pdf',
    attachmentName: 'quotation.pdf', updatedBy: 'manager',
    updatedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(alice, 'categories', 'restricted'), {
    name: 'Restricted', active: true, createdBy: 'alice',
    createdAt: serverTimestamp(), updatedBy: 'alice', updatedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(alice, 'inventory_balances', 'fake'), { onHand: 100 }));
  await assertFails(setDoc(doc(manager, 'purchase_orders', 'client-write'), { totalMinor: 1 }));
  await assertFails(setDoc(doc(manager, 'sales_invoices', 'client-write'), { totalMinor: 1 }));
  await assertFails(setDoc(doc(manager, 'supplier_refunds', 'client-write'), { amountMinor: 1 }));
  await assertFails(setDoc(doc(manager, 'expenses', 'client-write'), { amountMinor: 1 }));
  await assertFails(setDoc(doc(manager, 'settings', 'business_profile'), { businessName: 'No' }));
  await assertFails(setDoc(doc(manager, 'warehouses', 'client-write'), { name: 'No' }));
  await assertFails(setDoc(doc(manager, 'notifications', 'client-write'), { type: 'low_stock' }));
  await assertFails(getDocs(collection(admin, 'push_devices')));
  await assertFails(setDoc(doc(admin, 'push_devices', 'client-write'), {
    registrationId: 'forged', uid: 'admin', role: 'administrator', active: true,
  }));
  console.log('Firestore master data, transaction-write restrictions, and role rules passed.');
} finally {
  await env.cleanup();
}
