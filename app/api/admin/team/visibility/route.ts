import { getSessionUser, hasValidOrigin } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { treeVisibilitySchema } from "@/lib/validation";

// Zapnutí / vypnutí viditelnosti podle týmů. Vypnout jde kdykoli (návrat ke
// starému pravidlu "manažer vidí všechny").
export async function POST(request: Request) {
  const user = await getSessionUser();
  if (user?.role !== "admin") return Response.json({ error: "Přístup jen pro správce." }, { status: 403 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = treeVisibilitySchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: "Neplatná volba." }, { status: 400 });
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("reporting_admin_set_tree_visibility", { p_enabled: parsed.data.enabled });
  if (error) return Response.json({ error: "Nastavení se nepodařilo uložit." }, { status: 400 });
  return Response.json({ ok: true, enabled: parsed.data.enabled });
}
