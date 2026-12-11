// Obsah roadmapy nováčka (podle papírové osnovy). Id položek se ukládají k účtu,
// proto je neměň; text a pořadí upravovat lze.
export type RoadmapItem = { id: string; label: string; emphasis?: boolean };
export type RoadmapStage = { id: string; name: string; ratePerBu?: number; note?: string; items: RoadmapItem[] };
export type RoadmapStep = { id: string; label: string; milestone?: boolean };

export const ROADMAP_STAGES: RoadmapStage[] = [
  {
    id: "trainee", name: "Trainee", ratePerBu: 50,
    items: [
      { id: "trainee-info", label: "Info" },
      { id: "trainee-kurz1", label: "Kurz 1" },
      { id: "trainee-kurz2", label: "Kurz 2" },
      { id: "trainee-kurz3", label: "Kurz 3" },
      { id: "trainee-registrace", label: "Registrace" },
      { id: "trainee-trello", label: "Trello" },
    ],
  },
  {
    id: "ok1", name: "OK Akademie I", note: "1,5× – rychlost",
    items: [
      { id: "ok1-zivot", label: "Život" },
      { id: "ok1-corad", label: "Corad" },
      { id: "ok1-nezivot", label: "Neživot" },
      { id: "ok1-carkulka", label: "CARkulka / CHAloupka" },
      { id: "ok1-investice", label: "Investice" },
      { id: "ok1-uvery", label: "Úvěry" },
    ],
  },
  {
    id: "ok2", name: "OK Akademie II", note: "Výpisky 45",
    items: [
      { id: "ok2-zivot", label: "Život" },
      { id: "ok2-nezivot", label: "Neživot" },
      { id: "ok2-investice", label: "Investice" },
      { id: "ok2-uvery", label: "Úvěry" },
    ],
  },
  {
    id: "povdok", name: "POVDOK",
    items: [
      { id: "povdok-zivot", label: "Život" },
      { id: "povdok-majetek", label: "Majetek / vozidla" },
      { id: "povdok-investice", label: "Investice" },
      { id: "povdok-penze", label: "Penze" },
      { id: "povdok-uvery", label: "Úvěry" },
    ],
  },
  {
    id: "fc", name: "Fin. Consultant", ratePerBu: 80,
    items: [
      { id: "fc-akreditace", label: "Akreditace" },
      { id: "fc-akademie", label: "GFS Akademie", emphasis: true },
      { id: "fc-callparty", label: "4× na call party" },
      { id: "fc-trenink", label: "4× na tréninkové skupině" },
    ],
  },
];

export const ROADMAP_STEPS: RoadmapStep[] = [
  { id: "step-skoleni", label: "Pracovní a produktové školení" },
  { id: "step-ok3", label: "OK Akademie III" },
  { id: "step-400bu", label: "400 BU výkon", milestone: true },
  { id: "step-3plus1", label: "3 + 1" },
  { id: "step-2mesice", label: "2 měsíce" },
];

export const ROADMAP_BU_TARGET = 400;
export const ROADMAP_BU_MAX = 100000;
export const ROADMAP_ITEM_IDS: string[] = [
  ...ROADMAP_STAGES.flatMap((stage) => stage.items.map((item) => item.id)),
  ...ROADMAP_STEPS.map((step) => step.id),
];
