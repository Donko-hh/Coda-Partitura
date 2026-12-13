import { readFileSync } from "node:fs";

const file = ".secrets";
let text;

try {
  text = readFileSync(file, "utf8");
} catch {
  console.error(`No encuentro ${file}. Crea el archivo con SUPABASE_URL, SUPABASE_ANON_KEY y SUPABASE_SERVICE_ROLE_KEY.`);
  process.exit(1);
}

const values = new Map();

for (const rawLine of text.split(/\r?\n/)) {
  const line = rawLine.trim();
  if (!line || line.startsWith("#")) continue;

  const match = line.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/);
  if (!match) {
    console.error(`Línea inválida en ${file}. Usa el formato CLAVE=valor.`);
    process.exit(1);
  }

  let value = match[2].trim();
  if (
    (value.startsWith('"') && value.endsWith('"')) ||
    (value.startsWith("'") && value.endsWith("'"))
  ) {
    value = value.slice(1, -1);
  }

  values.set(match[1], value);
}

const url = values.get("SUPABASE_URL") ?? "";
const anonKey = values.get("SUPABASE_ANON_KEY") ?? "";
const serviceKey = values.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const errors = [];

if (!url) {
  errors.push("Falta SUPABASE_URL.");
} else {
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== "https:") {
      errors.push("SUPABASE_URL debe empezar por https://");
    }
  } catch {
    errors.push("SUPABASE_URL no es una URL válida.");
  }

  if (url.includes("TU-PROYECTO") || url.includes("TU_PROYECTO")) {
    errors.push("SUPABASE_URL sigue siendo el valor de ejemplo.");
  }
}

if (!anonKey) {
  errors.push("Falta SUPABASE_ANON_KEY.");
} else if (anonKey === "TU_ANON_KEY" || anonKey.length < 20) {
  errors.push("SUPABASE_ANON_KEY sigue siendo el valor de ejemplo o es demasiado corta.");
}

if (!serviceKey) {
  errors.push("Falta SUPABASE_SERVICE_ROLE_KEY (necesaria para invitaciones).");
} else if (
  serviceKey === "TU_SERVICE_ROLE_KEY" ||
  serviceKey === "YOUR_SERVICE_ROLE_KEY" ||
  serviceKey.length < 20
) {
  errors.push("SUPABASE_SERVICE_ROLE_KEY sigue siendo el valor de ejemplo o es demasiado corta.");
}

if (errors.length > 0) {
  console.error(`No puedo desplegar porque ${file} está incompleto:`);
  for (const error of errors) console.error(`- ${error}`);
  console.error("Edita .secrets con la URL y las claves reales de Supabase.");
  process.exit(1);
}

console.log("Secretos de despliegue validados.");
