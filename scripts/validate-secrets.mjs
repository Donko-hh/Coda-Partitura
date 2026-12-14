import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

const sourceFile = ".secrets";
const devVarsFile = ".dev.vars";
const outputFile = ".secrets.deploy.json";

function fail(message) {
  console.error(message);
  process.exit(1);
}

function parseDotenv(text, file) {
  const values = new Map();

  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#")) continue;

    const match = line.match(
      /^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/,
    );
    if (!match) {
      fail(`Línea inválida en ${file}. Usa el formato CLAVE=valor.`);
    }

    let value = match[2].trim();
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1);
    } else {
      const comment = value.search(/\s+#/);
      if (comment !== -1) value = value.slice(0, comment).trim();
    }

    values.set(match[1], value);
  }

  return values;
}

function readEnvFile(file) {
  try {
    return parseDotenv(readFileSync(file, "utf8"), file);
  } catch (error) {
    if (error?.code === "ENOENT") return null;
    throw error;
  }
}

function findValue(values, names) {
  for (const name of names) {
    const value = values.get(name)?.trim();
    if (value) return { name, value };
  }
  return null;
}

function normalizeUrl(value) {
  const trimmed = value?.trim() ?? "";
  if (!trimmed) return "";

  const start = trimmed.indexOf("https://");
  const normalized = start > 0 ? trimmed.slice(start) : trimmed;

  return normalized.replace(/\/+$/, "");
}

function keyKind(value) {
  if (value.startsWith("sb_publishable_")) return "publishable";
  if (value.startsWith("sb_secret_")) return "secret";
  if (value.startsWith("sb_temp_")) return "temporary";
  if (value.startsWith("eyJ")) return "legacy-jwt";
  return "unknown";
}

const values = readEnvFile(sourceFile);

if (!values) {
  fail(
    `No encuentro ${sourceFile}. Crea el archivo con SUPABASE_URL y las claves de Supabase (SUPABASE_ANON_KEY/SUPABASE_PUBLISHABLE_KEY y SUPABASE_SERVICE_ROLE_KEY/SUPABASE_SECRET_KEY).`,
  );
}

const urlEntry = findValue(values, ["SUPABASE_URL", "PUBLIC_SUPABASE_URL"]);
const publishableEntry = findValue(values, [
  "SUPABASE_ANON_KEY",
  "SUPABASE_PUBLISHABLE_KEY",
  "PUBLIC_SUPABASE_ANON_KEY",
  "PUBLIC_SUPABASE_PUBLISHABLE_KEY",
]);
const secretEntry = findValue(values, [
  "SUPABASE_SERVICE_ROLE_KEY",
  "SUPABASE_SECRET_KEY",
]);

const errors = [];
const warnings = [];

const url = normalizeUrl(urlEntry?.value);

if (!urlEntry) {
  errors.push("Falta SUPABASE_URL.");
} else if (!url) {
  errors.push("SUPABASE_URL está vacía.");
} else {
  if (url !== urlEntry.value.trim()) {
    warnings.push(
      "SUPABASE_URL tenía un prefijo inválido (por ejemplo https:https://); se normalizará para el despliegue.",
    );
  }

  try {
    const parsed = new URL(url);
    if (parsed.protocol !== "https:") {
      errors.push("SUPABASE_URL debe empezar por https://");
    }
    if (!parsed.hostname) {
      errors.push("SUPABASE_URL no incluye un host válido.");
    }
  } catch {
    errors.push("SUPABASE_URL no es una URL válida.");
  }

  if (url.includes("TU-PROYECTO") || url.includes("TU_PROYECTO")) {
    errors.push("SUPABASE_URL sigue siendo el valor de ejemplo.");
  }
}

if (!publishableEntry) {
  errors.push(
    "Falta SUPABASE_ANON_KEY o SUPABASE_PUBLISHABLE_KEY (clave pública).",
  );
} else {
  const key = publishableEntry.value;
  const kind = keyKind(key);

  if (kind === "secret") {
    errors.push(
      `${publishableEntry.name} parece una clave secreta (sb_secret_). Usa la clave pública (sb_publishable_ o anon).`,
    );
  } else if (kind === "temporary") {
    errors.push(
      `${publishableEntry.name} es una clave temporal (sb_temp_); usa la clave pública permanente.`,
    );
  } else if (kind === "legacy-jwt") {
    warnings.push(
      `${publishableEntry.name} usa el formato legacy JWT. Si el proyecto tiene desactivadas las Legacy API keys, cambia a sb_publishable_.`,
    );
  } else if (kind === "unknown") {
    warnings.push(
      `${publishableEntry.name} no tiene un formato de clave Supabase reconocido.`,
    );
  }

  if (key === "TU_ANON_KEY" || key === "YOUR_ANON_KEY" || key.length < 20) {
    errors.push(
      `${publishableEntry.name} sigue siendo el valor de ejemplo o es demasiado corta.`,
    );
  }
}

if (!secretEntry) {
  errors.push(
    "Falta SUPABASE_SERVICE_ROLE_KEY o SUPABASE_SECRET_KEY (clave secreta; necesaria para invitaciones y Storage).",
  );
} else {
  const key = secretEntry.value;
  const kind = keyKind(key);

  if (kind === "publishable") {
    errors.push(
      `${secretEntry.name} parece una clave pública (sb_publishable_). Usa la clave secreta (sb_secret_ o service_role).`,
    );
  } else if (kind === "temporary") {
    errors.push(
      `${secretEntry.name} es una clave temporal (sb_temp_); usa la clave secreta permanente.`,
    );
  } else if (kind === "legacy-jwt") {
    warnings.push(
      `${secretEntry.name} usa el formato legacy JWT. Si el proyecto tiene desactivadas las Legacy API keys, cambia a sb_secret_.`,
    );
  } else if (kind === "unknown") {
    warnings.push(
      `${secretEntry.name} no tiene un formato de clave Supabase reconocido.`,
    );
  }

  if (
    key === "TU_SERVICE_ROLE_KEY" ||
    key === "YOUR_SERVICE_ROLE_KEY" ||
    key.length < 20
  ) {
    errors.push(
      `${secretEntry.name} sigue siendo el valor de ejemplo o es demasiado corta.`,
    );
  }
}

const devVars = readEnvFile(devVarsFile);

if (!devVars) {
  warnings.push(
    `No existe ${devVarsFile}; el desarrollo local no tendrá acceso a Supabase.`,
  );
} else {
  const missing = [
    ["SUPABASE_URL", ["SUPABASE_URL", "PUBLIC_SUPABASE_URL"]],
    [
      "clave pública",
      [
        "SUPABASE_ANON_KEY",
        "SUPABASE_PUBLISHABLE_KEY",
        "PUBLIC_SUPABASE_ANON_KEY",
        "PUBLIC_SUPABASE_PUBLISHABLE_KEY",
      ],
    ],
    [
      "clave secreta",
      ["SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_SECRET_KEY"],
    ],
  ].filter(([, names]) => !findValue(devVars, names));

  for (const [label] of missing) {
    warnings.push(`${devVarsFile} no define ${label}.`);
  }

  const devUrlEntry = findValue(devVars, ["SUPABASE_URL", "PUBLIC_SUPABASE_URL"]);
  if (url && devUrlEntry) {
    try {
      const prodHost = new URL(url).hostname;
      const devHost = new URL(normalizeUrl(devUrlEntry.value)).hostname;
      if (prodHost !== devHost) {
        warnings.push(
          `${devVarsFile} apunta a otro proyecto Supabase que ${sourceFile}.`,
        );
      }
    } catch {
      warnings.push(`No pude comparar la URL de ${devVarsFile}.`);
    }
  }
}

for (const warning of warnings) console.warn(`Aviso: ${warning}`);

if (errors.length > 0) {
  console.error(`No puedo desplegar porque ${sourceFile} está incompleto:`);
  for (const error of errors) console.error(`- ${error}`);
  console.error(
    "Edita .secrets con la URL y las claves reales de Supabase (nuevas sb_publishable_ / sb_secret_ o legacy).",
  );
  process.exit(1);
}

const deploySecrets = {
  SUPABASE_URL: url,
  SUPABASE_ANON_KEY: publishableEntry.value.trim(),
  SUPABASE_SERVICE_ROLE_KEY: secretEntry.value.trim(),
};

mkdirSync(dirname(outputFile), { recursive: true });
writeFileSync(outputFile, `${JSON.stringify(deploySecrets, null, 2)}\n`, {
  encoding: "utf8",
  mode: 0o600,
});

console.log("Secretos de despliegue validados.");
console.log(`cf deploy usará ${outputFile}.`);
