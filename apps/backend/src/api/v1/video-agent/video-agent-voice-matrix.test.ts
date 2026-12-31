import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { test } from 'node:test';
import { VOICE_CATALOG } from './video-agent-guard';

function extractTtsDecisionModule(): string {
    const candidates = [
        path.resolve(process.cwd(), '../../services/render-worker/sandbox/tts-generate.sh'),
        path.resolve(process.cwd(), 'services/render-worker/sandbox/tts-generate.sh'),
    ];
    const ttsPath = candidates.find((p) => fs.existsSync(p));
    assert.ok(ttsPath, 'tts-generate.sh must exist on disk');
    const raw = fs.readFileSync(ttsPath, 'utf8');
    const pyStart = raw.indexOf("<<'PY'");
    const cutIdx = raw.indexOf('def try_gemini(');
    assert.ok(pyStart > 0 && cutIdx > pyStart, 'Expected embedded Python analyzer inside tts-generate.sh');
    let body = raw.slice(pyStart + 6, cutIdx);
    const pickIdx = raw.indexOf('def pick_edge_voice(');
    const edgeIdx = raw.indexOf('def try_edge_tts(');
    assert.ok(pickIdx > cutIdx && edgeIdx > pickIdx, 'Expected pick_edge_voice helper inside tts-generate.sh');
    const pickFn = raw.slice(pickIdx, edgeIdx);
    return `${body}\n${pickFn}\n`;
}

function evalTtsMatrix(
    pyHeader: string,
    cases: Array<{ voice: string; text: string; style?: string }>
) {
    const runner = [
        'import json, os, sys',
        `PY_HEADER = ${JSON.stringify(pyHeader)}`,
        `CASES = json.loads(${JSON.stringify(JSON.stringify(cases))})`,
        'out_rows = []',
        'for idx, c in enumerate(CASES):',
        '    env = {"REQUESTED_VOICE": c["voice"], "REQUESTED_STYLE": c.get("style", ""), "INPUT_TEXT": c["text"], "OUT_WAV": "/tmp/test_voice.wav"}',
        '    old_env = dict(os.environ)',
        '    os.environ.update(env)',
        '    ns = {}',
        '    import io, contextlib',
        '    buf = io.StringIO()',
        '    with contextlib.redirect_stdout(buf):',
        '        exec(PY_HEADER, ns)',
        '    logs = buf.getvalue().strip()',
        '    os.environ.clear()',
        '    os.environ.update(old_env)',
        '    out_rows.append({"lang": ns["lang_kind"], "regional": ns["regional_info"][0] if ns["regional_info"] else None, "norm": ns["text"], "gemini": ns["gemini_speaker"], "edge": ns["pick_edge_voice"](), "style": ns["effective_style"], "logs": logs})',
        'print(json.dumps(out_rows))',
    ].join('\n');
    const res = spawnSync('python', ['-c', runner], { encoding: 'utf8' });
    assert.equal(res.status, 0, `Python matrix evaluation failed: ${res.stderr}`);
    const lastLine = res.stdout.trim().split(/\r?\n/).pop() || '[]';
    return JSON.parse(lastLine) as Array<{
        lang: string;
        regional: string | null;
        norm: string;
        gemini: string | null;
        edge: string;
        style: string;
        logs: string;
    }>;
}

test('all 21 VOICE_CATALOG voices route cleanly across English, Indian EN, Hinglish, Devanagari, and Indic regional scripts', () => {
    const pyHeader = extractTtsDecisionModule();

    const samples = {
        english: 'Build a clean 2D SaaS explainer video with bold typographic hooks.',
        indian_en: 'Save ₹1,499 monthly and boost clinic retention by 85% across India.',
        hinglish: 'Aaj hum dekhenge ki aapka clinic kaise ROI badha sakta hai aur naye patients laa sakta hai.',
        devanagari: 'आज हम देखेंगे कि एआई वीडियो से आपका काम कैसे आसान होता है।',
        tamil: 'இன்று நாம் புதிய தொழில்நுட்பத்தைப் பற்றி பார்ப்போம்.',
        telugu: 'ఈరోజు మనం కొత్త వీడియో ఆటోమేషన్ గురించి తెలుసుకుందాం.',
        bengali: 'আজ আমরা ভিডিও অটোমেশন সম্পর্কে জানব।',
        gujarati: 'આજે આપણે નવી વિડિયો ટેક્નોલોજી વિશે જાણીશું.',
    };

    const cases: Array<{ tag: string; voice: string; text: string }> = [];
    for (const v of VOICE_CATALOG) {
        cases.push({ tag: `en:${v.id}`, voice: v.id, text: samples.english });
        cases.push({ tag: `hg:${v.id}`, voice: v.id, text: samples.hinglish });
        cases.push({ tag: `hi:${v.id}`, voice: v.id, text: samples.devanagari });
    }
    cases.push({ tag: 'in_en:auto', voice: 'auto', text: samples.indian_en });
    cases.push({ tag: 'ta:auto', voice: 'auto', text: samples.tamil });
    cases.push({ tag: 'te:gemini_in_ananya', voice: 'gemini_in_ananya', text: samples.telugu });
    cases.push({ tag: 'bn:auto', voice: 'auto', text: samples.bengali });
    cases.push({ tag: 'gu:auto', voice: 'auto', text: samples.gujarati });
    cases.push({ tag: 'edge_prabhat', voice: 'edge_in_prabhat', text: samples.indian_en });
    cases.push({ tag: 'edge_neerja', voice: 'edge_in_neerja', text: samples.indian_en });
    cases.push({ tag: 'edge_madhur', voice: 'edge_in_madhur', text: samples.devanagari });
    cases.push({ tag: 'edge_swara', voice: 'edge_in_swara', text: samples.devanagari });
    cases.push({ tag: 'rohan_tamil', voice: 'rohan', text: samples.tamil });

    const results = evalTtsMatrix(
        pyHeader,
        cases.map(({ voice, text }) => ({ voice, text }))
    );
    const byTag = new Map(cases.map((c, idx) => [c.tag, results[idx]]));

    // 1. Every single catalog voice runs cleanly on EN, Hinglish, Devanagari
    for (const v of VOICE_CATALOG) {
        const enOut = byTag.get(`en:${v.id}`)!;
        assert.equal(enOut.lang, 'english');
        assert.ok(enOut.edge.length > 0);

        const hgOut = byTag.get(`hg:${v.id}`)!;
        assert.equal(hgOut.lang, 'hinglish');
        if (!v.id.startsWith('edge_')) {
            assert.ok(hgOut.gemini, `Voice ${v.id} must route Hinglish to Gemini neural TTS`);
        }

        const hiOut = byTag.get(`hi:${v.id}`)!;
        assert.equal(hiOut.lang, 'devanagari');
    }

    // 2. Smart currency + percent normalization for natural Indian English speech
    const inEn = byTag.get('in_en:auto')!;
    assert.equal(inEn.lang, 'indian_en');
    assert.equal(inEn.norm.includes('1,499 rupees'), true);
    assert.equal(inEn.norm.includes('85 percent'), true);
    assert.ok(inEn.edge.startsWith('en-IN-'));

    // 3. Incompatible US Piper override on Hinglish -> Indian multilingual TTS
    for (const usVoice of ['ryan', 'amy', 'lessac']) {
        const ov = byTag.get(`hg:${usVoice}`)!;
        assert.ok(ov.gemini, `${usVoice} on Hinglish must override to Gemini TTS`);
        assert.equal(ov.edge.startsWith('en-IN-'), true);
    }

    // 4. Devanagari-only Piper on pure English, Hinglish, & regional Indic -> overridden cleanly
    for (const hiVoice of ['rohan', 'pratham', 'priyamvada']) {
        const enOv = byTag.get(`en:${hiVoice}`)!;
        assert.ok(enOv.gemini, `${hiVoice} on pure English must override to English Gemini voice`);
        const hgOv = byTag.get(`hg:${hiVoice}`)!;
        assert.ok(hgOv.gemini, `${hiVoice} on Romanized Hinglish must upgrade to Hinglish Gemini voice`);
    }
    assert.ok(byTag.get('rohan_tamil')!.gemini, 'Hindi Piper on Tamil must upgrade to Indic Gemini neural TTS');

    // 5. Regional Indic scripts match exact Microsoft Neural Edge fallback voices
    assert.equal(byTag.get('ta:auto')!.edge, 'ta-IN-ValluvarNeural');
    assert.equal(byTag.get('te:gemini_in_ananya')!.edge, 'te-IN-ShrutiNeural');
    assert.equal(byTag.get('bn:auto')!.edge, 'bn-IN-BashkarNeural');
    assert.equal(byTag.get('gu:auto')!.edge, 'gu-IN-NiranjanNeural');

    // 6. Explicit Edge IN voices stay bound to exact neural voices
    assert.equal(byTag.get('edge_prabhat')!.edge, 'en-IN-PrabhatNeural');
    assert.equal(byTag.get('edge_neerja')!.edge, 'en-IN-NeerjaExpressiveNeural');
    assert.equal(byTag.get('edge_madhur')!.edge, 'hi-IN-MadhurNeural');
    assert.equal(byTag.get('edge_swara')!.edge, 'hi-IN-SwaraNeural');

    // 7. Default Hinglish style demands crisp ~155 WPM energetic creator delivery & tts-generate enforces DSP rate floor
    const hgAuto = byTag.get('hg:auto')!;
    assert.ok(hgAuto.style.includes('155 WPM') && hgAuto.style.includes('energetic'));

    // Short real Hinglish hook with few long markers must still route to hinglish (never en-US-AndrewNeural)
    const [shortHg] = evalTtsMatrix(pyHeader, [
        { voice: 'auto', text: 'Google ne fir se saari AI companies ki neend uda di hai ye 15 naye free AI tools launch karke!' },
    ]);
    assert.equal(shortHg.lang, 'hinglish');
    assert.equal(shortHg.edge.startsWith('en-IN-'), true);

    // 8. Urdu Arabic script & explicit Urdu voices route cleanly to ur-PK neural speakers
    const [urAuto, urFemale, urExplicit] = evalTtsMatrix(pyHeader, [
        { voice: 'auto', text: 'سلام دنیا! آج ہم تھری ڈی ماڈلنگ دیکھیں گے۔' },
        { voice: 'gemini_aoede', text: 'سلام دنیا! آج ہم تھری ڈی ماڈلنگ دیکھیں گے۔' },
        { voice: 'edge_ur_asad', text: 'Aaj hum 3D cutaway mechanism samjhenge.' },
    ]);
    assert.equal(urAuto.regional, 'urdu');
    assert.equal(urAuto.edge, 'ur-PK-AsadNeural');
    assert.ok(urAuto.style.includes('Urdu'));
    assert.equal(urFemale.edge, 'ur-PK-UzmaNeural');
    assert.equal(urExplicit.edge, 'ur-PK-AsadNeural');

    const rawTtsPath = [
        path.resolve(process.cwd(), '../../services/render-worker/sandbox/tts-generate.sh'),
        path.resolve(process.cwd(), 'services/render-worker/sandbox/tts-generate.sh'),
    ].find((p) => fs.existsSync(p))!;
    const rawTts = fs.readFileSync(rawTtsPath, 'utf8');
    assert.ok(rawTts.includes('"+14%"') || rawTts.includes('+14%'));
    assert.ok(rawTts.includes('finalize_wav_pacing'));
    assert.ok(rawTts.includes('silenceremove='));
});
