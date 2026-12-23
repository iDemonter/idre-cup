// Страница для телевизора: /tv/<код кубка>. Опрашивает /tv/<код>/state раз в секунду и показывает «Блеф» или викторину.
// Одна страница без внешних файлов: откроется в браузере любого Smart TV или на телефоне через AirPlay.
import { readFileSync } from "node:fs";

export const TV_PAGE = readFileSync(new URL("./pages/tv.html", import.meta.url), "utf8");
