// Часы репетиции. Подключается к серверу флагом --import (rehearsal-kit.js): код сервера при этом не меняется.
// Сдвигает Date и отдаёт сдвиг по HTTP на порту 9999: POST /?shift=<мс>. Сайты курортов и погоды не трогает:
// на любой внешний запрос отвечает отказом.
import { createServer } from "node:http";

const RealDate = Date;
let shift = Number(process.env.REHEARSAL_SHIFT ?? 0);

globalThis.Date = class extends RealDate {
  constructor(...args) {
    if (args.length === 0) super(RealDate.now() + shift);
    else super(...args);
  }
  static now() {
    return RealDate.now() + shift;
  }
};
globalThis.fetch = async () => new Response("репетиция: внешних сайтов нет", { status: 503 });

createServer((req, res) => {
  shift = Number(new URL(req.url, "http://clock").searchParams.get("shift"));
  res.end("ok");
}).listen(9999).unref();
