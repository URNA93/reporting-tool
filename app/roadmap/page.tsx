import { redirect } from "next/navigation";
import AppHeader from "@/components/AppHeader";
import RoadmapApp, { type Newcomer } from "@/components/RoadmapApp";
import { getSessionUser } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

export default async function RoadmapPage() {
  const user = await getSessionUser();
  if (!user) redirect("/login");
  if (!user.canManageReports) redirect("/");
  const supabase = await createSupabaseServerClient();
  const { data } = await supabase.from("reporting_newcomers").select("id,name,email,ticks,bu,claimed_user_id,owner_id,created_at").order("created_at", { ascending: false });
  return <><AppHeader user={user} /><RoadmapApp initialNewcomers={(data ?? []) as Newcomer[]} currentUserId={user.id} /></>;
}
