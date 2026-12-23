// Страница гостя: /play/<код игры>. Гость вводит имя и играет в «Блеф» в браузере, без приложения и без входа.
// Одна страница без внешних файлов, как и телевизор. Ключ гостя лежит в памяти его браузера.
import { readFileSync } from "node:fs";

export const PLAY_PAGE = readFileSync(new URL("./pages/play.html", import.meta.url), "utf8");
