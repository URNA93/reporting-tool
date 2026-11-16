import { getSessionUser, hasValidOrigin } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { assignManagerSchema } from "@/lib/validation";

// Přiřazení nadřízeného. Pravidla (jen správce, vyšší pozice, role manažer)
// hlídá databázová funkce, aplikace jen předá volbu.
export async function POST(request: Request) {
  const user = await getSessionUser();
  if (user?.role !== "admin") return Response.json({ error: "Přístup jen pro správce." }, { status: 403 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = assignManagerSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: "Nadřízený není správně zadaný." }, { status: 400 });
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("reporting_admin_set_manager", {
    p_user_id: parsed.data.userId,
    p_manager_id: parsed.data.managerId,
  });
  if (error) return Response.json({ error: error.message || "Nadřízeného se nepodařilo uložit." }, { status: 400 });
  return Response.json({ ok: true });
}
