/**
 * Background Library Media Compressor Worker.
 *
 * Watches `StudioMediaAsset` rows in `compressionStatus = 'queued'`, downloads the uploaded
 * `rawR2Key` from Cloudflare R2, applies quality-preserving compression (FFmpeg H.264 CRF 20
 * faststart capped at 1080p for videos; AAC 128k for oversized audio; lossless-feel optimization
 * for images), uploads the final compressed master to `library-media/{userId}/{assetId}/...`,
 * deletes the raw uncompressed R2 file, and updates `fileSizeBytes` so user storage quota shrinks automatically.
 */
import { spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { deleteArtifactFromR2, downloadArtifactFromR2, uploadArtifactToR2 } from './r2-uploader';

const POLL_MS = Number(process.env.LIBRARY_COMPRESS_POLL_MS || 4000);
const STALE_COMPRESSING_MS = 20 * 60 * 1000;

function runCmd(bin: string, args: string[], timeoutMs = 15 * 60 * 1000): Promise<{ code: number; stderr: string }> {
    return new Promise((resolve) => {
        const proc = spawn(bin, args, { stdio: ['ignore', 'ignore', 'pipe'] });
        let stderr = '';
        proc.stderr?.on('data', (d) => {
            stderr = (stderr + d.toString()).slice(-2000);
        });
        const timer = setTimeout(() => {
            try {
                proc.kill('SIGKILL');
            } catch {
                // ignore
            }
            resolve({ code: 124, stderr: `${stderr}\n[timeout]` });
        }, timeoutMs);
        proc.on('close', (code) => {
            clearTimeout(timer);
            resolve({ code: code ?? 1, stderr });
        });
        proc.on('error', (err) => {
            clearTimeout(timer);
            resolve({ code: 1, stderr: err.message });
        });
    });
}

async function compressFileForLibrary(params: {
    inputPath: string;
    workDir: string;
    type: string;
    filename: string;
}): Promise<{ finalPath: string; finalExt: string; contentType: string; compressed: boolean }> {
    const ext = path.extname(params.filename).toLowerCase();
    const rawStat = await fs.promises.stat(params.inputPath);

    if (params.type === 'video') {
        const outPath = path.join(params.workDir, 'compressed.mp4');
        const res = await runCmd('ffmpeg', [
            '-y',
            '-i',
            params.inputPath,
            '-c:v',
            'libx264',
            '-crf',
            '20',
            '-preset',
            'medium',
            '-profile:v',
            'high',
            '-pix_fmt',
            'yuv420p',
            '-vf',
            "scale='min(1920,iw)':'min(1920,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",
            '-c:a',
            'aac',
            '-b:a',
            '128k',
            '-movflags',
            '+faststart',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            // Always replace videos > 25 MB (ensures normalized faststart MP4 bitrate for Chromium sandbox)
            if (outStat.size > 0 && (outStat.size < rawStat.size || rawStat.size > 25 * 1024 * 1024)) {
                return { finalPath: outPath, finalExt: '.mp4', contentType: 'video/mp4', compressed: true };
            }
        }
        return {
            finalPath: params.inputPath,
            finalExt: ext || '.mp4',
            contentType: ext === '.webm' ? 'video/webm' : 'video/mp4',
            compressed: false,
        };
    }

    if (params.type === 'audio' && rawStat.size > 256 * 1024) {
        const outPath = path.join(params.workDir, 'compressed.m4a');
        const res = await runCmd('ffmpeg', [
            '-y',
            '-i',
            params.inputPath,
            '-vn',
            '-c:a',
            'aac',
            '-b:a',
            '128k',
            '-movflags',
            '+faststart',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size * 0.96) {
                return { finalPath: outPath, finalExt: '.m4a', contentType: 'audio/mp4', compressed: true };
            }
        }
    }

    if (params.type === 'image' && ext !== '.svg' && ext !== '.gif' && rawStat.size > 150 * 1024) {
        const outPath = path.join(params.workDir, 'compressed.webp');
        const res = await runCmd('ffmpeg', [
            '-y',
            '-i',
            params.inputPath,
            '-vf',
            "scale='min(2048,iw)':'min(2048,ih)':force_original_aspect_ratio=decrease",
            '-quality',
            '86',
            outPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size * 0.95) {
                return { finalPath: outPath, finalExt: '.webp', contentType: 'image/webp', compressed: true };
            }
        }
    }

    if (params.type === 'document' && ext === '.pdf' && rawStat.size > 256 * 1024) {
        const outPath = path.join(params.workDir, 'compressed.pdf');
        const res = await runCmd('gs', [
            '-sDEVICE=pdfwrite',
            '-dCompatibilityLevel=1.4',
            '-dPDFSETTINGS=/ebook',
            '-dNOPAUSE',
            '-dQUIET',
            '-dBATCH',
            `-sOutputFile=${outPath}`,
            params.inputPath,
        ]);
        if (res.code === 0 && fs.existsSync(outPath)) {
            const outStat = await fs.promises.stat(outPath);
            if (outStat.size > 0 && outStat.size < rawStat.size * 0.95) {
                return { finalPath: outPath, finalExt: '.pdf', contentType: 'application/pdf', compressed: true };
            }
        }
    }

    const mimeByExt: Record<string, string> = {
        '.png': 'image/png',
        '.jpg': 'image/jpeg',
        '.jpeg': 'image/jpeg',
        '.webp': 'image/webp',
        '.svg': 'image/svg+xml',
        '.gif': 'image/gif',
        '.mp3': 'audio/mpeg',
        '.m4a': 'audio/mp4',
        '.wav': 'audio/wav',
        '.pdf': 'application/pdf',
    };
    return {
        finalPath: params.inputPath,
        finalExt: ext || '.bin',
        contentType: mimeByExt[ext] || 'application/octet-stream',
        compressed: false,
    };
}

export interface LibraryCompressorDeps {
    db: any;
    download?: (key: string, destPath: string) => Promise<void>;
    upload?: (filePath: string, key: string, contentType: string) => Promise<{ key: string; url: string; sizeBytes: number }>;
    del?: (key: string) => Promise<void>;
    compress?: typeof compressFileForLibrary;
}

export async function processNextLibraryCompressionJob(deps: LibraryCompressorDeps): Promise<boolean> {
    const db = deps.db;
    const downloadFn = deps.download ?? downloadArtifactFromR2;
    const uploadFn = deps.upload ?? uploadArtifactToR2;
    const delFn = deps.del ?? deleteArtifactFromR2;
    const compressFn = deps.compress ?? compressFileForLibrary;

    // Recover any stale compressing row older than 20 min
    const staleCutoff = new Date(Date.now() - STALE_COMPRESSING_MS);
    await db.studioMediaAsset
        .updateMany({
            where: { compressionStatus: 'compressing', updatedAt: { lt: staleCutoff }, deletedAt: null },
            data: { compressionStatus: 'queued' },
        })
        .catch(() => {});

    const candidate = await db.studioMediaAsset.findFirst({
        where: { compressionStatus: 'queued', deletedAt: null, rawR2Key: { not: null } },
        orderBy: { updatedAt: 'asc' },
    });
    if (!candidate) return false;

    const claimed = await db.studioMediaAsset.updateMany({
        where: { id: candidate.id, compressionStatus: 'queued' },
        data: { compressionStatus: 'compressing' },
    });
    if (!claimed.count) return true;

    const workDir = await fs.promises.mkdtemp(path.join(os.tmpdir(), 'trimqa-lib-comp-'));
    try {
        const rawKey = String(candidate.rawR2Key);
        const rawFilename = path.basename(rawKey) || `${candidate.id}.bin`;
        const localRaw = path.join(workDir, rawFilename);
        await downloadFn(rawKey, localRaw);

        const out = await compressFn({
            inputPath: localRaw,
            workDir,
            type: String(candidate.type || 'document'),
            filename: rawFilename,
        });

        const baseNoExt = rawFilename.replace(/\.[^.]+$/, '') || candidate.id;
        const destKey = `library-media/${candidate.userId}/${candidate.id}/${baseNoExt}${out.finalExt}`;
        const uploaded = await uploadFn(out.finalPath, destKey, out.contentType);

        // Delete raw uncompressed object once final master is safely stored in R2
        if (rawKey && rawKey !== uploaded.key) {
            await delFn(rawKey).catch((err) => {
                console.warn(`[library-compressor] Failed to delete raw R2 key ${rawKey}:`, err?.message || err);
            });
        }

        const rawBytes = Number(candidate.rawSizeBytes || candidate.fileSizeBytes || uploaded.sizeBytes || 0);
        await db.studioMediaAsset.update({
            where: { id: candidate.id },
            data: {
                r2Key: uploaded.key,
                r2Url: uploaded.url,
                rawR2Key: null,
                rawSizeBytes: BigInt(Math.max(0, rawBytes)),
                compressedSizeBytes: BigInt(uploaded.sizeBytes),
                fileSizeBytes: BigInt(uploaded.sizeBytes),
                mimeType: out.contentType,
                compressionStatus: 'ready',
                compressionError: null,
            },
        });
        console.log(
            `[library-compressor] Compressed ${candidate.id} (${candidate.type}): raw=${rawBytes} -> final=${uploaded.sizeBytes}`,
        );
    } catch (err: any) {
        const msg = String(err?.message || err).slice(0, 400);
        console.error(`[library-compressor] Failed for ${candidate.id}: ${msg}`);
        // Keep raw file usable under final master key if compression binary failed and purge raw pointer if duplicated
        const fallbackKey = candidate.r2Key ? String(candidate.r2Key) : null;
        if (candidate.rawR2Key && fallbackKey && String(candidate.rawR2Key) !== fallbackKey) {
            await delFn(String(candidate.rawR2Key)).catch(() => {});
        }
        await db.studioMediaAsset
            .update({
                where: { id: candidate.id },
                data: {
                    compressionStatus: 'ready',
                    compressionError: msg,
                    ...(candidate.rawR2Key && fallbackKey && String(candidate.rawR2Key) !== fallbackKey ? { rawR2Key: null } : {}),
                },
            })
            .catch(() => {});
    } finally {
        await fs.promises.rm(workDir, { recursive: true, force: true }).catch(() => {});
    }
    return true;
}

export function startLibraryCompressionWorker(db: any): NodeJS.Timeout {
    let busy = false;
    return setInterval(() => {
        if (busy) return;
        busy = true;
        void (async () => {
            try {
                while (await processNextLibraryCompressionJob({ db })) {
                    // Drain queued assets sequentially without starving CPU for active renders
                }
            } catch (err: any) {
                console.warn('[library-compressor] loop error:', err?.message || err);
            } finally {
                busy = false;
            }
        })();
    }, POLL_MS);
}
