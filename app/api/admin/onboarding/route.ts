import { getSessionUser, hasValidOrigin } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { onboardingOnlySchema } from "@/lib/validation";

// Správce nováčkovi otevře celou aplikaci (value=false) nebo ho vrátí jen na roadmapu.
export async function POST(request: Request) {
  const user = await getSessionUser();
  if (user?.role !== "admin") return Response.json({ error: "Přístup jen pro správce." }, { status: 403 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = onboardingOnlySchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: "Nastavení není správně zadané." }, { status: 400 });
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("reporting_admin_set_onboarding_only", { p_user_id: parsed.data.userId, p_value: parsed.data.value });
  if (error) return Response.json({ error: error.message || "Nastavení se nepodařilo uložit." }, { status: 400 });
  return Response.json({ ok: true });
}
