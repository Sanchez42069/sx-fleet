// Indstillinger pr. nøgle (fase 2.1b): én anmodning ad gangen pr. nøgle. Hurtige klik samles, og den seneste
// ønskede værdi sendes, når svaret på den forrige er kommet. Løbenummeret tager højde for svar, der kommer før
// serverens delta (seqHint), så hurtige klik ikke afvises som "stale". Serveren afgør stadig alt.

/**
 * @param {{ send: (data: { key: string, value: string, seq: number }) => Promise<object>,
 *   keySeq: (key: string) => number }} opts
 */
export function createControls(opts) {
  const seqHint = {};
  const wanted = {};
  const busy = {};

  const nextSeq = (key) => Math.max(opts.keySeq(key) ?? 0, seqHint[key] ?? 0) + 1;

  return {
    /** Den værdi, næste klik skal regne fra: den seneste ønskede, ellers den, der sendes nu, ellers serverens. */
    pending(key, current) {
      return wanted[key]?.value ?? busy[key] ?? current;
    },
    /** Glemmer ventende værdier og løbenumre (ny fuld sync). */
    reset() {
      for (const k of Object.keys(seqHint)) delete seqHint[k];
    },
    async set(key, value, extra) {
      wanted[key] = { value, extra, retried: false };
      if (busy[key] !== undefined && busy[key] !== null) return;
      while (wanted[key]) {
        const job = wanted[key];
        wanted[key] = null;
        busy[key] = job.value;
        const reply = await opts.send({ key, value: job.value, seq: nextSeq(key) }, job.extra);
        const seq = reply.ok ? reply.data?.seq : reply.err?.details?.seq;
        if (Number.isInteger(seq)) seqHint[key] = Math.max(seqHint[key] ?? 0, seq);
        // Var en anden hurtigere (stale), prøves den seneste værdi én gang til med serverens løbenummer.
        if (!reply.ok && reply.err?.code === "stale" && !job.retried && !wanted[key]) {
          wanted[key] = { ...job, retried: true };
        }
      }
      busy[key] = null;
    },
  };
}
