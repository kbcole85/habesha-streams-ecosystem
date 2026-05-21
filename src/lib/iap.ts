import { Capacitor } from "@capacitor/core";
import { Purchases, LOG_LEVEL, type CustomerInfo, type PurchasesPackage } from "@revenuecat/purchases-capacitor";

const RC_IOS_PUBLIC_KEY = import.meta.env.VITE_REVENUECAT_IOS_KEY as string | undefined;
const ENTITLEMENT_ID = "premium";
const OFFERING_ID = "default";
const MONTHLY_PRODUCT_ID = "com.habeshastreams.app.monthly";

export function isIAPPlatform(): boolean {
  return Capacitor.isNativePlatform() && Capacitor.getPlatform() === "ios";
}

let configured = false;

export async function initIAP(): Promise<void> {
  if (!isIAPPlatform()) return;
  if (configured) return;
  if (!RC_IOS_PUBLIC_KEY) {
    console.warn("[IAP] VITE_REVENUECAT_IOS_KEY not set — RevenueCat will not initialize");
    return;
  }
  await Purchases.setLogLevel({ level: LOG_LEVEL.WARN });
  await Purchases.configure({ apiKey: RC_IOS_PUBLIC_KEY });
  configured = true;
}

export async function loginIAP(userId: string): Promise<void> {
  if (!isIAPPlatform() || !configured) return;
  await Purchases.logIn({ appUserID: userId });
}

export async function logoutIAP(): Promise<void> {
  if (!isIAPPlatform() || !configured) return;
  try {
    await Purchases.logOut();
  } catch {
    // logOut throws if already anonymous — safe to ignore
  }
}

export async function getMonthlyPackage(): Promise<PurchasesPackage | null> {
  if (!isIAPPlatform() || !configured) return null;
  const { offerings } = await Purchases.getOfferings();
  const offering = offerings.all[OFFERING_ID] ?? offerings.current;
  if (!offering) return null;
  return (
    offering.monthly ??
    offering.availablePackages.find((p) => p.product.identifier === MONTHLY_PRODUCT_ID) ??
    null
  );
}

export async function purchaseMonthly(): Promise<{ customerInfo: CustomerInfo; isActive: boolean }> {
  if (!isIAPPlatform()) throw new Error("IAP is only available on iOS");
  if (!configured) throw new Error("RevenueCat not configured");
  const pkg = await getMonthlyPackage();
  if (!pkg) throw new Error("Subscription product not available. Try again later.");
  const { customerInfo } = await Purchases.purchasePackage({ aPackage: pkg });
  return { customerInfo, isActive: hasActiveEntitlement(customerInfo) };
}

export async function restorePurchases(): Promise<{ customerInfo: CustomerInfo; isActive: boolean }> {
  if (!isIAPPlatform()) throw new Error("Restore is only available on iOS");
  if (!configured) throw new Error("RevenueCat not configured");
  const { customerInfo } = await Purchases.restorePurchases();
  return { customerInfo, isActive: hasActiveEntitlement(customerInfo) };
}

export async function getIAPSubscriptionStatus(): Promise<{ isActive: boolean; expiresAt: string | null }> {
  if (!isIAPPlatform() || !configured) return { isActive: false, expiresAt: null };
  const { customerInfo } = await Purchases.getCustomerInfo();
  return {
    isActive: hasActiveEntitlement(customerInfo),
    expiresAt: customerInfo.entitlements.active[ENTITLEMENT_ID]?.expirationDate ?? null,
  };
}

function hasActiveEntitlement(info: CustomerInfo): boolean {
  return info.entitlements.active[ENTITLEMENT_ID] !== undefined;
}

export function isUserCancelledError(err: unknown): boolean {
  const e = err as { userCancelled?: boolean; code?: string | number; message?: string };
  if (e?.userCancelled) return true;
  if (typeof e?.message === "string" && /cancel/i.test(e.message)) return true;
  return false;
}
