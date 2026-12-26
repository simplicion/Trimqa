import { spawn } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';
import { TAR_CREDENTIAL_EXCLUDES } from './tar-excludes';

export function extractHomeTarB64(prefix: string, b64: string, destDir: string): Promise<void> {
    return new Promise((resolve, reject) => {
        const tmpTar = path.join(os.tmpdir(), `${prefix}-restore-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
        fs.writeFileSync(tmpTar, Buffer.from(b64, 'base64'));
        const untar = spawn('tar', ['-xzf', tmpTar, '-C', destDir]);
        untar.on('close', (c) => {
            fs.rmSync(tmpTar, { force: true });
            c === 0 ? resolve() : reject(new Error(`tar extract failed (${c})`));
        });
        untar.on('error', (err) => {
            fs.rmSync(tmpTar, { force: true });
            reject(err);
        });
    });
}

export function packHomeTarB64(prefix: string, srcDir: string): Promise<string> {
    return new Promise((resolve, reject) => {
        const tmpTar = path.join(os.tmpdir(), `${prefix}-save-${Date.now()}-${Math.random().toString(36).slice(2)}.tar.gz`);
        const tar = spawn('tar', [
            '--ignore-failed-read',
            '--warning=no-file-changed',
            '-czf',
            tmpTar,
            ...TAR_CREDENTIAL_EXCLUDES,
            '-C',
            srcDir,
            '.',
        ]);
        tar.on('close', (c) => {
            try {
                if (c !== 0 && c !== 1) return reject(new Error(`tar pack failed (${c})`));
                resolve(fs.readFileSync(tmpTar).toString('base64'));
            } finally {
                fs.rmSync(tmpTar, { force: true });
            }
        });
        tar.on('error', reject);
    });
}
