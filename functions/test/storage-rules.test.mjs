import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { deleteObject, getBytes, ref, uploadBytes } from 'firebase/storage';

const rules = readFileSync(new URL('../../storage.rules', import.meta.url), 'utf8');
const env = await initializeTestEnvironment({
  projectId: 'demo-inventory-erp',
  storage: { rules },
});

try {
  const managerStorage = env.authenticatedContext('manager', { role: 'manager' }).storage();
  const salesStorage = env.authenticatedContext('sales', { role: 'sales' }).storage();
  const guestStorage = env.unauthenticatedContext().storage();

  const productImage = ref(managerStorage, 'products/product-1/photo.jpg');
  await assertSucceeds(uploadBytes(productImage, new Uint8Array([1, 2, 3]), {
    contentType: 'image/jpeg',
  }));
  await assertFails(uploadBytes(
    ref(managerStorage, 'products/product-1/document.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  await assertFails(getBytes(ref(guestStorage, 'products/product-1/photo.jpg')));

  await assertSucceeds(uploadBytes(
    ref(salesStorage, 'customer_documents/CUSTOMER-1/receipt.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  await assertSucceeds(uploadBytes(
    ref(managerStorage, 'purchase_documents/ORDER-1/invoice.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  await assertSucceeds(uploadBytes(
    ref(salesStorage, 'invoice_documents/INVOICE-1/scan.png'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'image/png' },
  ));
  await assertSucceeds(uploadBytes(
    ref(salesStorage, 'customer_payment_documents/PAYMENT-1/proof.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  await assertSucceeds(uploadBytes(
    ref(managerStorage, 'supplier_payment_documents/PAYMENT-1/proof.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  await assertSucceeds(uploadBytes(
    ref(managerStorage, 'goods_receipt_documents/RECEIPT-1/photo.jpg'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'image/jpeg' },
  ));
  await assertSucceeds(uploadBytes(
    ref(managerStorage, 'expense_documents/EXPENSE-1/receipt.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  await assertFails(uploadBytes(
    ref(salesStorage, 'supplier_documents/SUPPLIER-1/quotation.pdf'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'application/pdf' },
  ));
  const adminStorage = env.authenticatedContext('admin', { role: 'administrator' }).storage();
  await assertSucceeds(uploadBytes(
    ref(adminStorage, 'business_assets/logo.png'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'image/png' },
  ));
  await assertFails(uploadBytes(
    ref(managerStorage, 'business_assets/unauthorized.png'),
    new Uint8Array([1, 2, 3]),
    { contentType: 'image/png' },
  ));
  await assertSucceeds(deleteObject(productImage));
  console.log('Storage role, MIME type, read, upload, and delete rules passed.');
} finally {
  await env.cleanup();
}
