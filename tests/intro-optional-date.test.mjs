import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInThisContext } from "node:vm";
import ts from "typescript";
import * as positions from "../lib/positions.ts";

const source = readFileSync(new URL("../lib/validation.ts", import.meta.url), "utf8");
const { outputText } = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
});
const schemas = {};
const require = createRequire(import.meta.url);
runInThisContext(`(function(require, exports) { ${outputText}\n})`)(
  (id) => id === "@/lib/positions" ? positions : require(id), schemas,
);

test("úvodní rozhovor lze založit i upravit bez termínu", () => {
  const intro = { type: "intro", personName: "Klient", amount: null, unit: null,
    dueDate: null, dueTime: null, status: "scheduled" };
  assert.equal(schemas.reportItemSchema.safeParse(intro).success, true);
  assert.equal(schemas.reportItemSchema.safeParse({ ...intro, dueDate: "2026-12-22" }).success, true);
  assert.equal(schemas.reportItemSchema.safeParse({ ...intro, dueDate: "2026-12-22", dueTime: "10:00" }).success, true);
  assert.equal(schemas.updateReportItemSchema.safeParse({ ...intro, itemId: "11111111-1111-4111-8111-111111111111", status: "done" }).success, true);
  assert.equal(schemas.reportItemSchema.safeParse({ ...intro, personName: "" }).success, false);
  assert.equal(schemas.reportItemSchema.safeParse({ ...intro, dueTime: "25:00" }).success, false);
});
