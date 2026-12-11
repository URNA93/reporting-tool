import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");

test("nováčci bez účtu mají RLS podle stromu a zakládají je jen manažeři", () => {
  const sql = read("supabase/migrations/202612110001_newcomer_roadmap.sql");
  assert.match(sql, /alter table public\.reporting_newcomers enable row level security/);
  assert.match(sql, /reporting_can_access\(owner_id\)/);
  assert.match(sql, /owner_id = auth\.uid\(\) and public\.reporting_is_manager\(\)/);
  assert.match(sql, /reporting_link_newcomers\(new\.email\)/, "registrace spojí nováčka s účtem");
  assert.match(sql, /reporting_link_newcomers\(jwt_email\)/);
});

test("API nováčků i stránka roadmapy jsou jen pro manažery", () => {
  const api = read("app/api/newcomers/route.ts");
  assert.match(api, /canManageReports/);
  assert.equal((api.match(/hasValidOrigin/g) ?? []).length >= 4, true);
  const page = read("app/roadmap/page.tsx");
  assert.match(page, /if \(!user\.canManageReports\) redirect\("\/"\)/);
});

test("položky roadmapy se ověřují proti známým id", () => {
  const validation = read("lib/validation.ts");
  assert.match(validation, /ROADMAP_ITEM_IDS\.includes/);
  const roadmap = read("lib/roadmap.ts");
  for (const text of ["Trainee", "OK Akademie I", "OK Akademie II", "POVDOK", "Fin. Consultant", "400 BU výkon"]) assert.ok(roadmap.includes(text), text);
  assert.ok(!roadmap.includes("Výpisky") && !roadmap.includes("rychlost"));
});
