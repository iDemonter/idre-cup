// Телефон и сервер разбирают трек одинаково? Один и тот же выдуманный день проходит через
// TrackAnalyzer.swift (собранный swiftc) и server/src/analyzer.js, результаты сверяются.
//   node tools/check-analyzer/compare.mjs <собранная программа>

import { execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { analyze } from "../../server/src/analyzer.js";
import { Phone, drive, loadHill, ski } from "../../server/test/day-sim.js";

const hill = loadHill();
const center = [-1239, -389];
const road = [[-5500, -3000], [-4200, -2400], [-3000, -1500], [-1800, -900], center];
const file = join(mkdtempSync(join(tmpdir(), "day-")), "day.csv");
let failed = 0;

for (const seed of [11, 12, 13]) {
  const phone = new Phone(hill, { seed });
  phone.place = road[0];
  drive(phone, road);
  phone.wait(600);
  ski(phone, 8);
  phone.travel([phone.place, center], 3);
  phone.wait(1500, { indoor: true });
  phone.wait(30, { indoor: true, altitude: 0 });
  phone.hole(400);
  ski(phone, 8);
  drive(phone, [phone.place, ...[...road].reverse()]);

  // Как в файле телефона: те же знаки после запятой, иначе разойдутся сами точки.
  const lines = phone.points.map((p) => [p.t.toFixed(3), p.lat.toFixed(6), p.lon.toFixed(6), p.alt.toFixed(1), p.speed.toFixed(2), p.acc.toFixed(1)].join(","));
  writeFileSync(file, lines.join("\n"));
  const points = lines.map((line) => {
    const [t, lat, lon, alt, speed] = line.split(",").map(Number);
    return { t, lat, lon, alt, speed };
  });
  const stats = analyze(points);
  const server = [
    ["total", stats.runs, stats.vertical, stats.topSpeed, stats.totalDistance, stats.movingTime],
    ...stats.segments.map((s) => [s.kind, s.start, s.end, s.vertical, s.distance, s.topSpeed]),
  ];
  const app = execFileSync(process.argv[2], [file], { encoding: "utf8" }).trim().split("\n").map((line) => line.split(",").map((value, index) => (index ? Number(value) : value)));
  const same = app.length === server.length && app.every((row, i) => row.every((value, j) => (j ? Math.abs(value - server[i][j]) < 0.1 : value === server[i][j])));
  console.log(`зерно ${seed}: точек ${points.length}, участков ${stats.segments.length}, спусков ${stats.runs} — ${same ? "совпало" : "РАСХОДИТСЯ"}`);
  if (!same) {
    failed += 1;
    console.log("приложение:", app.slice(0, 40), "\nсервер:", server.slice(0, 40));
  }
}
process.exit(failed ? 1 : 0);
