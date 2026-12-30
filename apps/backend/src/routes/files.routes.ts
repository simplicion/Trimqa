import { Router, Request, Response } from 'express';
import crypto from 'crypto';
import multer from 'multer';
import path from 'path';
import fs from 'fs';
import { protect, AuthenticatedRequest } from '../middleware/auth';
import { requireActiveSubscriptionOrPass } from '../middleware/creator-access-guard';

const router = Router();

const uploadsDir = path.resolve(process.cwd(), 'uploads');
if (!fs.existsSync(uploadsDir)) {
    fs.mkdirSync(uploadsDir, { recursive: true });
}

function getUploadSigningSecret(): string {
    const secret =
        process.env.FILES_UPLOAD_SIGNING_SECRET ||
        process.env.JWT_SECRET ||
        process.env.JWT_ACCESS_SECRET;
    if (secret && secret.trim().length > 0) return secret;
    if (process.env.NODE_ENV === 'production') {
        throw new Error('FILES_UPLOAD_SIGNING_SECRET or JWT_SECRET must be configured in production.');
    }
    return '180_social_studio_upload_dev_secret';
}

const BLOCKED_UPLOAD_EXTENSIONS = new Set([
    '.html', '.htm', '.xhtml', '.svg', '.js', '.mjs', '.cjs', '.php', '.asp', '.aspx', '.jsp', '.sh', '.bat', '.cmd', '.ps1', '.exe',
]);

function safeFilename(rawKey: string): string {
    const base = path.basename(String(rawKey || '')).replace(/[^a-zA-Z0-9._-]/g, '_');
    const clean = base.length > 0 ? base : `upload_${Date.now()}`;
    const ext = path.extname(clean).toLowerCase();
    if (BLOCKED_UPLOAD_EXTENSIONS.has(ext)) {
        return `${clean}.bin`;
    }
    return clean;
}

function signUploadKey(filename: string, expMs: number): string {
    return crypto
        .createHmac('sha256', getUploadSigningSecret())
        .update(`${filename}:${expMs}`)
        .digest('hex');
}

function verifyUploadSignature(filename: string, sig: string, expRaw: string): boolean {
    const expMs = Number(expRaw);
    if (!Number.isFinite(expMs) || expMs < Date.now() || !sig) return false;
    const expected = signUploadKey(filename, expMs);
    if (sig.length !== expected.length) return false;
    return crypto.timingSafeEqual(Buffer.from(sig, 'utf8'), Buffer.from(expected, 'utf8'));
}

const storage = multer.diskStorage({
    destination: (req, file, cb) => cb(null, uploadsDir),
    filename: (req, file, cb) => {
        const unique = `${Date.now()}-${Math.round(Math.random() * 1e9)}`;
        const rawExt = path.extname(file.originalname || '').toLowerCase();
        const ext = BLOCKED_UPLOAD_EXTENSIONS.has(rawExt) ? '.bin' : rawExt;
        cb(null, `${unique}${ext}`);
    },
});

const upload = multer({
    storage,
    limits: { fileSize: 500 * 1024 * 1024 }, // 500 MB max for 4K video exports
});

// GET /api/files/presigned-url
router.get('/presigned-url', protect, requireActiveSubscriptionOrPass, (req: AuthenticatedRequest, res: Response) => {
    try {
        const key = (req.query.key as string) || `uploads/${Date.now()}_media`;
        const filename = safeFilename(key);
        const expMs = Date.now() + 15 * 60 * 1000;
        const sig = signUploadKey(filename, expMs);
        const baseUrl = process.env.API_BASE_URL || `http://localhost:${process.env.PORT || 4007}`;
        const publicUrl = `${baseUrl}/uploads/${filename}`;
        const uploadUrl = `${baseUrl}/api/files/upload-direct?key=${encodeURIComponent(filename)}&exp=${expMs}&sig=${sig}`;

        return res.json({
            success: true,
            url: uploadUrl,
            publicUrl,
            key: filename,
        });
    } catch (err: any) {
        console.error('[FilesRoutes] presigned-url error:', err?.message || err);
        return res.status(500).json({ success: false, error: 'PRESIGNED_URL_FAILED' });
    }
});

// POST /api/files/upload
router.post('/upload', protect, requireActiveSubscriptionOrPass, upload.single('file'), (req: AuthenticatedRequest, res: Response) => {
    try {
        if (!req.file) {
            return res.status(400).json({ success: false, error: 'No file uploaded' });
        }

        const baseUrl = process.env.API_BASE_URL || `http://localhost:${process.env.PORT || 4007}`;
        const fileUrl = `${baseUrl}/uploads/${req.file.filename}`;

        return res.json({
            success: true,
            fileUrl,
            url: fileUrl,
            document: {
                id: req.file.filename,
                fileName: req.file.originalname,
                fileUrl,
                fileSize: req.file.size,
                mimeType: req.file.mimetype,
            },
        });
    } catch (err: any) {
        console.error('[FilesRoutes] upload error:', err?.message || err);
        return res.status(500).json({ success: false, error: 'UPLOAD_FAILED' });
    }
});

// Direct PUT stream upload for presigned fallback (requires signed HMAC token or Bearer auth)
const MAX_DIRECT_UPLOAD_BYTES = 300 * 1024 * 1024; // 300 MB hard cap

router.put('/upload-direct', async (req: Request, res: Response, next) => {
    const filename = safeFilename((req.query.key as string) || `upload_${Date.now()}`);
    const sig = String(req.query.sig || '');
    const exp = String(req.query.exp || '');
    if (verifyUploadSignature(filename, sig, exp)) {
        (req as any)._verifiedFilename = filename;
        return next();
    }
    return protect(req as AuthenticatedRequest, res, () => {
        (req as any)._verifiedFilename = filename;
        next();
    });
}, (req: Request, res: Response) => {
    try {
        const declaredLen = Number(req.headers['content-length'] || 0);
        if (Number.isFinite(declaredLen) && declaredLen > MAX_DIRECT_UPLOAD_BYTES) {
            return res.status(413).json({
                success: false,
                code: 'FILE_TOO_LARGE',
                error: 'Direct upload exceeds 300 MB limit.',
            });
        }

        const filename = (req as any)._verifiedFilename as string;
        const targetPath = path.join(uploadsDir, filename);
        const writeStream = fs.createWriteStream(targetPath);
        let received = 0;
        let aborted = false;

        const cleanupPartial = () => {
            try { writeStream.destroy(); } catch {}
            fs.unlink(targetPath, () => {});
        };

        req.on('data', (chunk: Buffer) => {
            if (aborted) return;
            received += chunk.length;
            if (received > MAX_DIRECT_UPLOAD_BYTES) {
                aborted = true;
                req.unpipe(writeStream);
                cleanupPartial();
                if (!res.headersSent) {
                    res.status(413).json({
                        success: false,
                        code: 'FILE_TOO_LARGE',
                        error: 'Direct upload exceeds 300 MB limit.',
                    });
                }
                req.destroy();
            }
        });

        req.on('aborted', () => {
            if (!aborted) {
                aborted = true;
                cleanupPartial();
            }
        });

        req.pipe(writeStream);

        writeStream.on('finish', () => {
            if (aborted) return;
            const baseUrl = process.env.API_BASE_URL || `http://localhost:${process.env.PORT || 4007}`;
            const fileUrl = `${baseUrl}/uploads/${filename}`;
            return res.status(200).json({ success: true, url: fileUrl, fileUrl });
        });

        writeStream.on('error', (err) => {
            if (aborted) return;
            aborted = true;
            cleanupPartial();
            console.error('[FilesRoutes] upload-direct stream error:', err?.message || err);
            if (!res.headersSent) {
                return res.status(500).json({ success: false, error: 'UPLOAD_FAILED' });
            }
        });
    } catch (err: any) {
        console.error('[FilesRoutes] upload-direct error:', err?.message || err);
        return res.status(500).json({ success: false, error: 'UPLOAD_FAILED' });
    }
});

export default router;
