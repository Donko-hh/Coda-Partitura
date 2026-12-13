import { createServiceRoleClient } from "@/lib/invitations";
import { logSupabaseError } from "@/lib/supabase";

export const STORAGE_BUCKET = "partituras";
export const MAX_PDF_BYTES = 25 * 1024 * 1024;

export type PdfUpload = {
  bytes: Uint8Array;
  sha256: string;
  size: number;
  originalFilename: string;
};

export async function readPdfFile(file: File): Promise<PdfUpload> {
  if (file.size === 0) {
    throw new Error("El archivo está vacío.");
  }

  if (file.size > MAX_PDF_BYTES) {
    throw new Error("El archivo supera el límite de 25 MB.");
  }

  const buffer = await file.arrayBuffer();
  const bytes = new Uint8Array(buffer);
  const signature = new TextDecoder().decode(bytes.slice(0, 5));

  if (signature !== "%PDF-") {
    throw new Error("El archivo no es un PDF válido.");
  }

  const digest = await crypto.subtle.digest("SHA-256", buffer);
  const sha256 = [...new Uint8Array(digest)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");

  const originalFilename =
    (file.name || "partitura.pdf").replace(/^.*[\\/]/, "").slice(0, 255) ||
    "partitura.pdf";

  return { bytes, sha256, size: file.size, originalFilename };
}

export async function uploadPdfToStorage(
  key: string,
  bytes: Uint8Array,
): Promise<void> {
  const storage = createServiceRoleClient();
  const { error } = await storage.storage.from(STORAGE_BUCKET).upload(key, bytes, {
    contentType: "application/pdf",
    cacheControl: "private, max-age=0",
    upsert: false,
  });

  if (error) throw error;
}

export async function removePdfFromStorage(key: string): Promise<void> {
  try {
    const storage = createServiceRoleClient();
    const { error } = await storage.storage.from(STORAGE_BUCKET).remove([key]);

    if (error) {
      logSupabaseError("No se pudo borrar el PDF de Storage", error);
    }
  } catch (error) {
    logSupabaseError("No se pudo borrar el PDF de Storage", error);
  }
}
