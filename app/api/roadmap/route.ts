import { getSessionUser, hasValidOrigin } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { roadmapProgressSchema } from "@/lib/validation";

// Postup v roadmapě patří k účtu a vidí ho jen jeho majitel (RLS user_id = auth.uid()).
export async function GET() {
  const user = await getSessionUser();
  if (!user) return Response.json({ error: "Nepřihlášený uživatel." }, { status: 401 });
  const supabase = await createSupabaseServerClient();
  const { data } = await supabase.from("reporting_roadmap_progress").select("ticks,bu").eq("user_id", user.id).maybeSingle();
  return Response.json({ ticks: data?.ticks ?? {}, bu: data?.bu ?? 0 });
}

export async function PUT(request: Request) {
  const user = await getSessionUser();
  if (!user) return Response.json({ error: "Nepřihlášený uživatel." }, { status: 401 });
  if (!hasValidOrigin(request)) return Response.json({ error: "Neplatný požadavek." }, { status: 403 });
  const parsed = roadmapProgressSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return Response.json({ error: "Postup se nepodařilo uložit." }, { status: 400 });
  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.from("reporting_roadmap_progress").upsert(
    { user_id: user.id, ticks: parsed.data.ticks, bu: parsed.data.bu, updated_at: new Date().toISOString() },
    { onConflict: "user_id" },
  );
  if (error) return Response.json({ error: "Postup se nepodařilo uložit." }, { status: 500 });
  return Response.json({ ok: true });
}
