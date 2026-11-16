import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import test from "node:test";

const read = (path) => readFile(new URL(`../${path}`, import.meta.url), "utf8");

test("migrace stromu týmů: viditelnost je za přepínačem a pravidla stojí na databázi", async () => {
  const sql = await read("supabase/migrations/202611160001_team_tree.sql");
  assert.match(sql, /insert into public\.reporting_settings \(key, value\) values \('tree_visibility', 'off'\)/, "po migraci se nic nemění, strom je vypnutý");
  assert.match(sql, /reporting_position_rank\(boss\.position\) <= public\.reporting_position_rank\(member\.position\)/, "nadřízený musí mít vyšší pozici");
  assert.match(sql, /create policy reporting_projects_select[\s\S]*owner_id in \(select public\.reporting_visible_owner_ids\(\)\)/);
  assert.doesNotMatch(sql.split("-- Funkce níže")[1], /reporting_is_manager\(\)/, "funkce už nespoléhají na plošné manager vidí všechny");
});

test("Správa: přiřazení nadřízeného a přepínač viditelnosti jsou jen pro správce", async () => {
  for (const path of ["app/api/admin/team/route.ts", "app/api/admin/team/visibility/route.ts"]) {
    const source = await read(path);
    assert.match(source, /user\?\.role !== "admin"/, path);
    assert.match(source, /hasValidOrigin/, path);
  }
  const panel = await read("components/AdminPanel.tsx");
  assert.match(panel, /Viditelnost podle týmů/);
  assert.match(panel, /Bez nadřízeného/);
});

// Test pravidel proti skutečnému Postgresu. Spustí se jen když je k dispozici
// databáze s aplikovanými migracemi: TEAM_TREE_PSQL="psql -h /tmp -p 5544 -U pgt rt".
test("pravidla viditelnosti podle stromu proti skutečnému Postgresu", { skip: !process.env.TEAM_TREE_PSQL }, () => {
  const [command, ...args] = process.env.TEAM_TREE_PSQL.split(" ");
  const output = execFileSync(command, [...args, "-q", "-f", new URL("./sql/team-tree.sql", import.meta.url).pathname], { encoding: "utf8" });
  assert.match(output, /OK: pravidla viditelnosti/);
});
