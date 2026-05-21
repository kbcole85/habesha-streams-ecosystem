import { serve } from "https://deno.land/std@0.190.0/http/server.ts";
import { createClient } from "npm:@supabase/supabase-js@2.57.2";

// RevenueCat webhook: docs https://www.revenuecat.com/docs/integrations/webhooks
// Set REVENUECAT_WEBHOOK_AUTH in Supabase secrets; configure the same value in the
// RevenueCat dashboard (Project Settings → Integrations → Webhooks → Authorization header).

const logStep = (step: string, details?: unknown) => {
  const d = details ? ` - ${JSON.stringify(details)}` : "";
  console.log(`[REVENUECAT-WEBHOOK] ${step}${d}`);
};

interface RCEvent {
  type: string;
  id: string;
  app_user_id: string;
  original_app_user_id?: string;
  expiration_at_ms?: number | null;
  purchased_at_ms?: number | null;
  product_id?: string;
  entitlement_ids?: string[] | null;
  store?: string;
  environment?: "PRODUCTION" | "SANDBOX";
}

const ACTIVE_TYPES = new Set([
  "INITIAL_PURCHASE",
  "RENEWAL",
  "UNCANCELLATION",
  "PRODUCT_CHANGE",
  "TEMPORARY_ENTITLEMENT_GRANT",
]);

const INACTIVE_TYPES = new Set([
  "EXPIRATION",
  "SUBSCRIPTION_PAUSED",
  "BILLING_ISSUE",
  // Note: CANCELLATION fires when a user cancels auto-renew but still has access until expiration_at.
  // We intentionally do NOT mark inactive on CANCELLATION — the EXPIRATION event handles that.
]);

serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });

  // Authorization header check — RevenueCat sends whatever string you configure.
  const expected = Deno.env.get("REVENUECAT_WEBHOOK_AUTH");
  if (!expected) {
    logStep("REVENUECAT_WEBHOOK_AUTH not set");
    return new Response("Webhook auth not configured", { status: 500 });
  }
  const authHeader = req.headers.get("authorization") ?? "";
  if (authHeader !== expected) {
    logStep("Unauthorized webhook call", { received: authHeader.slice(0, 12) });
    return new Response("Unauthorized", { status: 401 });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    { auth: { persistSession: false } }
  );

  let payload: { event?: RCEvent };
  try {
    payload = await req.json();
  } catch (err) {
    return new Response(`Bad JSON: ${err instanceof Error ? err.message : String(err)}`, { status: 400 });
  }

  const event = payload.event;
  if (!event) {
    logStep("Payload missing event object");
    return new Response("Missing event", { status: 400 });
  }

  logStep("Event received", {
    type: event.type,
    id: event.id,
    userId: event.app_user_id,
    store: event.store,
    env: event.environment,
  });

  // app_user_id is the user UUID we set via Purchases.logIn in the client.
  // For users who purchased before logging in, RevenueCat assigns an anonymous ID;
  // we ignore those (no DB user to update).
  const userId = event.app_user_id;
  if (!userId || !isUUID(userId)) {
    logStep("Skipping event with non-UUID app_user_id", { app_user_id: userId });
    return new Response(JSON.stringify({ received: true, skipped: "anonymous" }), {
      headers: { "Content-Type": "application/json" },
      status: 200,
    });
  }

  // Verify the user exists in our DB before writing
  const { data: profile, error: profileErr } = await supabase
    .from("profiles")
    .select("id")
    .eq("id", userId)
    .maybeSingle();

  if (profileErr || !profile) {
    logStep("No matching profile, skipping", { userId, error: profileErr?.message });
    return new Response(JSON.stringify({ received: true, skipped: "no_profile" }), {
      headers: { "Content-Type": "application/json" },
      status: 200,
    });
  }

  const expirationIso = event.expiration_at_ms
    ? new Date(event.expiration_at_ms).toISOString()
    : null;

  if (ACTIVE_TYPES.has(event.type)) {
    await supabase.from("profiles").update({
      is_subscribed: true,
      subscription_period_end: expirationIso,
    }).eq("id", userId);

    const periodStartIso = event.purchased_at_ms
      ? new Date(event.purchased_at_ms).toISOString()
      : new Date().toISOString();

    await supabase.from("subscriptions").upsert({
      user_id: userId,
      plan: "monthly",
      billing_cycle: "monthly",
      status: "active",
      stripe_customer_id: `revenuecat:${userId}`,
      stripe_subscription_id: `revenuecat:${event.product_id ?? "monthly"}`,
      current_period_start: periodStartIso,
      current_period_end: expirationIso,
    }, { onConflict: "user_id" });

    logStep("Marked subscribed", { userId, expirationIso });
  } else if (INACTIVE_TYPES.has(event.type)) {
    await supabase.from("profiles").update({
      is_subscribed: false,
    }).eq("id", userId);

    await supabase.from("subscriptions").update({
      status: "inactive",
    }).eq("user_id", userId);

    logStep("Marked unsubscribed", { userId, type: event.type });
  } else {
    logStep("Ignoring event type", { type: event.type });
  }

  return new Response(JSON.stringify({ received: true }), {
    headers: { "Content-Type": "application/json" },
    status: 200,
  });
});

function isUUID(s: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
}
