import { redirect } from "next/navigation";
import AppHeader from "@/components/AppHeader";
import RoadmapApp, { type Newcomer } from "@/components/RoadmapApp";
import { getSessionUser } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export default async function RoadmapPage() {
  const user = await getSessionUser();
  if (!user) redirect("/login");
  const supabase = await createSupabaseServerClient();
  await supabase.rpc("reporting_link_my_newcomer");
  const { data: line } = await supabase.rpc("reporting_my_line_ids");
  const { data: owners } = user.onboardingOnly ? { data: [] } : await supabase.from("reporting_profiles")
    .select("id,name").eq("status", "active").in("id", (line as string[] | null) ?? [user.id]).order("name");
  const { data, error } = await supabase.from("reporting_newcomers").select("id,name,email,ticks,bu,claimed_user_id,owner_id,created_at").order("created_at", { ascending: false });
  return <><AppHeader user={user} /><RoadmapApp initialNewcomers={(data ?? []) as Newcomer[]} currentUserId={user.id} owners={owners ?? []} canCreate={!user.onboardingOnly} loadError={Boolean(error)} /></>;
}
