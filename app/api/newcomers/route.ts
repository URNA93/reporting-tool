import { getSessionUser, hasValidOrigin } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { createNewcomerSchema, deleteNewcomerSchema, updateNewcomerSchema } from "@/lib/validation";

// Rozsah týmu a práva nováčka k vlastní roadmapě hlídá databáze.
async function requireReporting() {
  const user = await getSessionUser();
  return user && !user.onboardingOnly ? user : null;
}
const columns = "id,name,email,ticks,bu,claimed_user_id,owner_id,created_at";

export async function GET() {
  if (!(await requireReporting())) return Response.json({ error: "Přístup zamítnut." }, { status: 403 });
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.from("reporting_newcomers").select(columns).order("created_at", { ascending: false });
  if (error) return Response.json({ error: "Nováčky se nepodařilo načíst." }, { status: 500 });
  return Response.json({ newcomers: data ?? [] });
}

export async function POST(request: Request) {
  const user = await requireReporting();
  if (!user) return Response.json({ error: "Přístup zamítnut." }, { status: 403 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = createNewcomerSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: parsed.error.issues[0]?.message || "Doplň jméno nováčka." }, { status: 400 });
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.from("reporting_newcomers")
    .insert({ owner_id: parsed.data.ownerId ?? user.id, name: parsed.data.name, email: parsed.data.email ?? null }).select(columns).single();
  if (error) return Response.json({ error: error.code === "23505" ? "Nováček s tímhle e-mailem už existuje." : "Nováčka se nepodařilo přidat." }, { status: 400 });
  return Response.json({ newcomer: data });
}

export async function PATCH(request: Request) {
  if (!(await getSessionUser())) return Response.json({ error: "Přístup zamítnut." }, { status: 403 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = updateNewcomerSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: parsed.error.issues[0]?.message || "Změnu se nepodařilo uložit." }, { status: 400 });
  const { id, ...changes } = parsed.data;
  const patch: Record<string, unknown> = { updated_at: new Date().toISOString() };
  if (changes.name !== undefined) patch.name = changes.name;
  if (changes.email !== undefined) patch.email = changes.email;
  if (changes.ticks !== undefined) patch.ticks = changes.ticks;
  if (changes.bu !== undefined) patch.bu = changes.bu;
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.rpc("reporting_update_newcomer", { p_id: id, p_patch: patch });
  if (error) return Response.json({ error: error.code === "23505" ? "Nováček s tímhle e-mailem už existuje." : "Změnu se nepodařilo uložit." }, { status: 400 });
  if (!data) return Response.json({ error: "Nováčka nejde změnit." }, { status: 404 });
  return Response.json({ newcomer: data });
}

export async function DELETE(request: Request) {
  if (!(await getSessionUser())) return Response.json({ error: "Přístup zamítnut." }, { status: 403 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = deleteNewcomerSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: "Nováčka nejde smazat." }, { status: 400 });
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.from("reporting_newcomers").delete().eq("id", parsed.data.id).select("id");
  if (error || !data?.length) return Response.json({ error: "Nováčka nejde smazat." }, { status: 400 });
  return Response.json({ ok: true });
}
