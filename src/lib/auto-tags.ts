type InstrumentRule = {
  keywords: string[];
  tagParts: string[];
};

const INSTRUMENT_RULES: InstrumentRule[] = [
  {
    keywords: ["bajo", "bass", "contrabajo"],
    tagParts: ["bajo"],
  },
  {
    keywords: ["guitarra", "guitar", "gtr", "ag", "eg"],
    tagParts: ["guitarra"],
  },
  {
    keywords: ["piano", "teclado", "teclados", "keyboard", "keys", "synth"],
    tagParts: ["piano", "teclado"],
  },
  {
    keywords: ["flauta", "flute"],
    tagParts: ["flauta"],
  },
  {
    keywords: ["saxofon", "saxo", "saxophone", "sax"],
    tagParts: ["saxofon"],
  },
  {
    keywords: ["trompeta", "trumpet", "tpt"],
    tagParts: ["trompeta"],
  },
  {
    keywords: ["violin", "violines"],
    tagParts: ["violin"],
  },
];

function normalize(value: string): string {
  return value
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "");
}

function tokenize(value: string): string[] {
  return normalize(value)
    .split(/[^a-z0-9]+/)
    .filter(Boolean);
}

export function detectInstrumentTagIds(
  fileName: string,
  displayName: string,
  availableTags: Array<{ id: string | number; name: string }>,
): Array<string | number> {
  const tokens = new Set([
    ...tokenize(fileName),
    ...tokenize(displayName),
  ]);
  const normalizedTags = availableTags.map((tag) => ({
    id: tag.id,
    name: normalize(tag.name),
  }));

  const detected = new Set<string | number>();

  for (const rule of INSTRUMENT_RULES) {
    if (!rule.keywords.some((keyword) => tokens.has(keyword))) continue;

    for (const tag of normalizedTags) {
      if (rule.tagParts.some((part) => tag.name.includes(part))) {
        detected.add(tag.id);
      }
    }
  }

  return [...detected];
}
