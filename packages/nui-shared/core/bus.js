// Bus mellem NUI og klient (ADR-0031, nui-modulplan afsnit 4). Kun hensigter går ud. Tilstand kommer ind.
//
//   * Ind: window "message" med { type, v, seq?, data }. Kun typer med en registreret modtager bruges.
//   * Ud: fetch til https://<resource>/<navn> med { v, reqId, data }. Svaret er { v, reqId, ok, data?, err? }.
//   * Tidsfrist: et svar, der ikke er kommet inden for timeoutMs, giver { ok: false, err: { code: "timeout" } }.
//     Et sent svar ignoreres. Efter en ny fuld sync ignoreres svar fra før (syncNo).

let counter = 0;

/** Et reqId, der er unikt i denne side. */
export function newReqId() {
  counter += 1;
  return `nui-${Date.now().toString(36)}-${counter.toString(36)}`;
}

/**
 * @param {{ resource?: string, fetch?: Function, timeoutMs?: number, target?: EventTarget,
 *   transport?: (name: string, body: object) => Promise<object> }} [opts]
 */
export function createBus(opts = {}) {
  const handlers = new Map();
  const timeoutMs = opts.timeoutMs ?? 5000;
  let syncNo = 0;

  const transport =
    opts.transport ??
    (async (name, body) => {
      const res = await (opts.fetch ?? fetch)(`https://${opts.resource}/${name}`, {
        method: "POST",
        headers: { "Content-Type": "application/json; charset=UTF-8" },
        body: JSON.stringify(body),
      });
      return res.json();
    });

  const bus = {
    /** Registrerer en modtager for en besked fra klienten. */
    on(type, fn) {
      handlers.set(type, fn);
      return bus;
    },
    /** Leverer en besked (fra window "message" eller fra udviklingssiden). */
    deliver(msg) {
      if (!msg || typeof msg.type !== "string") return false;
      const fn = handlers.get(msg.type);
      if (!fn) return false;
      if (msg.type === "state:sync") syncNo += 1;
      fn(msg.data ?? {}, msg);
      return true;
    },
    /** Sender en hensigt. Løses altid med et svar (også ved fejl og timeout). */
    send(name, data = {}) {
      const reqId = newReqId();
      const mySync = syncNo;
      return new Promise((resolve) => {
        let done = false;
        const finish = (reply) => {
          if (done) return;
          done = true;
          resolve(reply);
        };
        const timer = setTimeout(
          () => finish({ v: 1, reqId, ok: false, err: { code: "timeout" } }),
          timeoutMs,
        );
        Promise.resolve()
          .then(() => transport(name, { v: 1, reqId, data }))
          .then((reply) => {
            clearTimeout(timer);
            if (mySync !== syncNo)
              return finish({ v: 1, reqId, ok: false, err: { code: "resynced" } });
            finish(
              reply && typeof reply === "object"
                ? reply
                : { v: 1, reqId, ok: false, err: { code: "invalid" } },
            );
          })
          .catch(() => {
            clearTimeout(timer);
            finish({ v: 1, reqId, ok: false, err: { code: "unavailable" } });
          });
      });
    },
    /** Antal fulde syncs (til test). */
    syncNo: () => syncNo,
  };

  if (opts.target) opts.target.addEventListener("message", (e) => bus.deliver(e.data));
  return bus;
}
