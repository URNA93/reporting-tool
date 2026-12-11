import { redirect } from "next/navigation";
import AppHeader from "@/components/AppHeader";
import RoadmapApp from "@/components/RoadmapApp";
import { getSessionUser } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export default async function RoadmapPage() {
  const user = await getSessionUser();
  if (!user) redirect("/login");
  const supabase = await createSupabaseServerClient();
  const { data } = await supabase.from("reporting_roadmap_progress").select("ticks,bu").eq("user_id", user.id).maybeSingle();
  const ticks = (data?.ticks ?? {}) as Record<string, true>;
  return <><AppHeader user={user} /><RoadmapApp initialTicks={ticks} initialBu={data?.bu ?? 0} firstName={user.name.split(" ")[0] ?? ""} /></>;
}
