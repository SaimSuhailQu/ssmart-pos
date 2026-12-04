/**
 * Daily cloud backup of the shop SQLite database to the owner's Google
 * Drive — appDataFolder only.
 *
 * Why: Firebase sync copies every entry to the cloud the moment it is
 * written, but sync is a MIRROR, not a backup: a bad sync overwrote a
 * good record on 2026-11-30 (the Nayar incident) and the cloud copy
 * became wrong too. A versioned snapshot in Drive survives that — a
 * stale device can corrupt the live data, it cannot reach back into
 * yesterday's snapshot.
 *
 * How it works:
 * - The local daily backup (backup.ts) is uploaded to Drive's
 *   appDataFolder — a hidden folder only this app can see. It never
 *   touches the user's visible Drive files.
 * - Newest 30 snapshots are kept remotely; older ones are pruned.
 * - Uploads are best-effort and never throw: a failed upload logs,
 *   records the error in the status file, and retries on the next
 *   scheduler tick. Local backups always keep working without it.
 *
 * Gating (honest limits, v2.6.12):
 * - Needs a Desktop OAuth client ID baked into the build
 *   (VITE_GOOGLE_OAUTH_CLIENT_ID) — absent from shipped builds until
 *   the owner adds the secret. Without it, status is "not-configured".
 * - Needs one interactive Google sign-in AFTER the v2.6.12 scope
 *   change, because the Drive scope cannot be added to an old refresh
 *   token silently. Until then, status is "needs-resignin".
 * - Test-profile launches never upload (test data must not reach the
 *   owner's Drive).
 */
import fs from 'fs';
import path from 'path';
import { appDataDir, isTestProfile } from '../../db';
import {
  cachedGoogleEmail,
  driveScopeGranted,
  getDriveAccessToken,
  resolveGoogleClientId,
} from '../licensing/googleAuth';
import { backupsDir } from './backup';
import { checkSnapshotIntegrity } from './snapshotIntegrity';
import { selectFilesToDelete } from '../../core/cloudBackup';

const DRIVE_FILES_URL = 'https://www.googleapis.com/drive/v3/files';
const DRIVE_UPLOAD_URL =
  'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart';
const CLOUD_KEEP_COUNT = 30;
const BACKUP_NAME_PREFIX = 'mart-pos-';

export interface CloudBackupStatus {
  /** OAuth client ID present in this build. */
  configured: boolean;
  /** This laptop has ever signed in with Google (stored session exists). */
  signedIn: boolean;
  /** Drive scope confirmed granted / confirmed missing / unknown. */
  driveScope: boolean | null;
  /** Test-profile launch: uploads are disabled by design. */
  testMode: boolean;
  lastUploadAt: number | null;
  lastUploadName: string | null;
  lastAttemptAt: number | null;
  lastError: string | null;
}

interface StoredStatus {
  lastUploadAt?: number;
  lastUploadName?: string;
  lastAttemptAt?: number;
  lastError?: string | null;
}

function statusFile(): string {
  return path.join(appDataDir, 'cloud_backup_status.json');
}

function readStoredStatus(): StoredStatus {
  try {
    const raw = fs.readFileSync(statusFile(), 'utf8');
    const parsed = JSON.parse(raw) as StoredStatus;
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch {
    return {};
  }
}

function writeStoredStatus(patch: StoredStatus): void {
  try {
    fs.writeFileSync(statusFile(), JSON.stringify({ ...readStoredStatus(), ...patch }), 'utf8');
  } catch {
    /* status is advisory; never break the app for it */
  }
}

/** Current cloud-backup state for the UI. Does no network I/O. */
export function getCloudBackupStatus(): CloudBackupStatus {
  const stored = readStoredStatus();
  return {
    configured: resolveGoogleClientId() !== null,
    signedIn: cachedGoogleEmail() !== null,
    driveScope: driveScopeGranted(),
    testMode: isTestProfile,
    lastUploadAt: stored.lastUploadAt ?? null,
    lastUploadName: stored.lastUploadName ?? null,
    lastAttemptAt: stored.lastAttemptAt ?? null,
    lastError: stored.lastError ?? null,
  };
}

function newestLocalBackup(): { file: string; name: string; mtimeMs: number } | null {
  try {
    const dir = backupsDir();
    const files = fs
      .readdirSync(dir)
      .filter((f) => f.startsWith(BACKUP_NAME_PREFIX) && f.endsWith('.db'))
      .map((f) => {
        const file = path.join(dir, f);
        return { file, name: f, mtimeMs: fs.statSync(file).mtimeMs };
      })
      .sort((a, b) => b.mtimeMs - a.mtimeMs);
    return files[0] ?? null;
  } catch {
    return null;
  }
}

export type UploadResult = { ok: true; name: string } | { ok: false; error: string };

async function driveFetch(url: string, token: string, init: RequestInit): Promise<Response> {
  return fetch(url, {
    ...init,
    headers: { Authorization: `Bearer ${token}`, ...(init.headers ?? {}) },
  });
}

async function pruneRemoteBackups(token: string): Promise<void> {
  const params = new URLSearchParams({
    q: `'appDataFolder' in parents and name contains '${BACKUP_NAME_PREFIX}' and trashed = false`,
    fields: 'files(id,name,createdTime)',
    orderBy: 'createdTime desc',
    pageSize: '100',
    spaces: 'appDataFolder',
  });
  const res = await driveFetch(`${DRIVE_FILES_URL}?${params.toString()}`, token, { method: 'GET' });
  if (!res.ok) return; // prune failure never fails the backup
  const json = (await res.json()) as {
    files?: Array<{ id: string; name: string; createdTime: string }>;
  };
  const toDelete = selectFilesToDelete(json.files ?? [], CLOUD_KEEP_COUNT);
  for (const id of toDelete) {
    try {
      await driveFetch(`${DRIVE_FILES_URL}/${id}`, token, { method: 'DELETE' });
    } catch {
      /* best-effort */
    }
  }
}

/** Upload one local backup file to Drive appDataFolder. Never throws. */
export async function uploadBackupFile(filePath: string): Promise<UploadResult> {
  const name = path.basename(filePath);
  if (isTestProfile) return { ok: false, error: 'test-mode' };
  if (!resolveGoogleClientId()) return { ok: false, error: 'not-configured' };
  // Integrity gate, before any token fetch or network use: a snapshot
  // that cannot prove it is clean is never uploaded. The local file
  // is left alone — the next daily backup replaces it — and the
  // failure is recorded like any other upload failure.
  if (!checkSnapshotIntegrity(filePath)) {
    const error = 'integrity-check-failed';
    writeStoredStatus({ lastAttemptAt: Date.now(), lastError: error });
    console.warn(`[CloudBackup] Refusing to upload ${name}: integrity check failed`);
    return { ok: false, error };
  }
  const token = await getDriveAccessToken();
  if (!token) {
    const error = cachedGoogleEmail() ? 'needs-resignin' : 'not-signed-in';
    writeStoredStatus({ lastAttemptAt: Date.now(), lastError: error });
    return { ok: false, error };
  }
  try {
    const data = fs.readFileSync(filePath);
    const boundary = `sspos-${Date.now()}`;
    const metadata = JSON.stringify({
      name,
      parents: ['appDataFolder'],
      mimeType: 'application/octet-stream',
    });
    const head = Buffer.from(
      `--${boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n${metadata}\r\n--${boundary}\r\nContent-Type: application/octet-stream\r\n\r\n`,
      'utf8',
    );
    const tail = Buffer.from(`\r\n--${boundary}--\r\n`, 'utf8');
    const body = Buffer.concat([head, data, tail]);
    const res = await driveFetch(DRIVE_UPLOAD_URL, token, {
      method: 'POST',
      headers: { 'Content-Type': `multipart/related; boundary=${boundary}` },
      body: body as unknown as BodyInit,
    });
    if (!res.ok) {
      const error =
        res.status === 403
          ? 'needs-resignin'
          : res.status === 401
            ? 'not-signed-in'
            : `drive-${res.status}`;
      writeStoredStatus({ lastAttemptAt: Date.now(), lastError: error });
      console.warn(`[CloudBackup] Upload failed (${res.status}) for ${name}`);
      return { ok: false, error };
    }
    try {
      await pruneRemoteBackups(token);
    } catch (e) {
      console.warn('[CloudBackup] Remote prune failed:', e);
    }
    writeStoredStatus({
      lastUploadAt: Date.now(),
      lastUploadName: name,
      lastAttemptAt: Date.now(),
      lastError: null,
    });
    console.log(`[CloudBackup] Uploaded ${name} to Drive appDataFolder`);
    return { ok: true, name };
  } catch (e) {
    const error = 'upload-failed';
    writeStoredStatus({ lastAttemptAt: Date.now(), lastError: error });
    console.warn('[CloudBackup] Upload failed:', e);
    return { ok: false, error };
  }
}

/**
 * Upload the newest local backup, unless that exact file already uploaded
 * successfully. Called after the daily local backup runs and by the
 * manual "Back up now" action. Never throws.
 */
export async function uploadLatestLocalBackup(): Promise<UploadResult> {
  const newest = newestLocalBackup();
  if (!newest) return { ok: false, error: 'no-local-backup' };
  const stored = readStoredStatus();
  if (stored.lastUploadName === newest.name && !stored.lastError) {
    return { ok: true, name: newest.name };
  }
  return uploadBackupFile(newest.file);
}
