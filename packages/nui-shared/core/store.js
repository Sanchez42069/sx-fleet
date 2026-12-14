// Tilstandsbutik (nui-modulplan afsnit 6-7): udsnit med versionsnummer. Komponenter abonnerer pr. udsnit og
// tegnes kun om, når deres udsnit er ændret. NUI ændrer aldrig fælles tilstand selv: alt kommer fra klienten.

/** @param {Record<string, any>} [initial] */
export function createStore(initial = {}) {
  const slices = new Map();
  const listeners = new Map();
  for (const [k, v] of Object.entries(initial)) slices.set(k, { value: v, version: 0 });

  const notify = (name) => {
    for (const fn of listeners.get(name) ?? []) fn(slices.get(name).value, name);
    for (const fn of listeners.get("*") ?? []) fn(slices.get(name).value, name);
  };

  return {
    get(name) {
      return slices.get(name)?.value;
    },
    version(name) {
      return slices.get(name)?.version ?? -1;
    },
    /** Erstatter et udsnit. Kun ved en reel ændring øges versionen, og abonnenter kaldes. */
    set(name, value) {
      const cur = slices.get(name);
      if (cur && JSON.stringify(cur.value) === JSON.stringify(value)) return false;
      slices.set(name, { value, version: (cur?.version ?? -1) + 1 });
      notify(name);
      return true;
    },
    /** Fletter felter ind i et objekt-udsnit. */
    patch(name, changes) {
      const cur = slices.get(name)?.value ?? {};
      return this.set(name, { ...cur, ...changes });
    },
    subscribe(name, fn) {
      if (!listeners.has(name)) listeners.set(name, new Set());
      listeners.get(name).add(fn);
      return () => listeners.get(name).delete(fn);
    },
  };
}
