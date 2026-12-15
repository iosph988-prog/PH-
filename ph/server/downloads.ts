import { desc, eq, sql } from "drizzle-orm";
import { downloads, users } from "../drizzle/schema";
import { getDb } from "./db";

export type DownloadStatus = "draft" | "published";

let tableReady = false;
async function ensureDownloadsTable() {
  if (tableReady) return;
  const db = await getDb();
  if (!db) throw new Error("Database unavailable");
  await db.execute(sql`CREATE TABLE IF NOT EXISTS downloads (
    id INT NOT NULL AUTO_INCREMENT,
    title VARCHAR(160) NOT NULL,
    url VARCHAR(2048) NOT NULL,
    status ENUM('draft','published') NOT NULL DEFAULT 'draft',
    createdBy INT NOT NULL,
    createdAt TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updatedAt TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    KEY downloads_status_idx (status),
    KEY downloads_updated_idx (updatedAt)
  )`);
  tableReady = true;
}

export async function listDownloads(includeDrafts = false) {
  await ensureDownloadsTable();
  const db = await getDb();
  if (!db) throw new Error("Database unavailable");
  const rows = await db
    .select({
      download: downloads,
      creatorName: users.name,
      creatorEmail: users.email,
    })
    .from(downloads)
    .leftJoin(users, eq(users.id, downloads.createdBy))
    .where(includeDrafts ? undefined : eq(downloads.status, "published"))
    .orderBy(desc(downloads.updatedAt));
  return rows.map(row => ({
    ...row.download,
    creatorName: row.creatorName,
    creatorEmail: row.creatorEmail,
  }));
}

export async function createDownload(input: {
  title: string;
  url: string;
  createdBy: number;
  status?: DownloadStatus;
}) {
  await ensureDownloadsTable();
  const db = await getDb();
  if (!db) throw new Error("Database unavailable");
  const result = await db.insert(downloads).values({
    title: input.title.trim(),
    url: input.url.trim(),
    status: input.status ?? "draft",
    createdBy: input.createdBy,
  });
  const id = Number((result as any)[0]?.insertId ?? 0);
  return { id, title: input.title.trim(), url: input.url.trim(), status: input.status ?? "draft" };
}

export async function updateDownload(input: {
  id: number;
  title?: string;
  url?: string;
}) {
  await ensureDownloadsTable();
  const db = await getDb();
  if (!db) throw new Error("Database unavailable");
  const values: Record<string, string> = {};
  if (input.title !== undefined) values.title = input.title.trim();
  if (input.url !== undefined) values.url = input.url.trim();
  if (Object.keys(values).length === 0) throw new Error("Nenhuma alteração informada");
  await db.update(downloads).set(values).where(eq(downloads.id, input.id));
  return { success: true };
}

export async function setDownloadStatus(input: { id: number; status: DownloadStatus }) {
  await ensureDownloadsTable();
  const db = await getDb();
  if (!db) throw new Error("Database unavailable");
  await db.update(downloads).set({ status: input.status }).where(eq(downloads.id, input.id));
  return { success: true, status: input.status };
}

export async function deleteDownload(id: number) {
  await ensureDownloadsTable();
  const db = await getDb();
  if (!db) throw new Error("Database unavailable");
  await db.delete(downloads).where(eq(downloads.id, id));
  return { success: true };
}
