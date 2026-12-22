# Single-command generator for ALL caption template videos directly from the 180 Social Studio app engine.
# Usage:
#   powershell -ExecutionPolicy Bypass -File scripts/generate-all-caption-videos.ps1
# Outputs:
#   - Individual MP4s (black 9:16 video + real spoken voice + app CaptionV2Renderer animation) for all V2 + classic styles
#   - Combined showcase MP4 reel (all rendered styles back-to-back)
#   - High-resolution visual contact sheet JPG (all rendered styles in one grid)

param(
  [string]$OutDir = "C:\Users\saavi\.gemini\antigravity\brain\a9b44c24-f3da-4c5f-b1e5-901db6b0ace0\caption_videos",
  [string]$ScriptText = "Great captions turn silent scrolling into real attention. Watch your brand grow with 180 Social Studio.",
  [int]$Width = 540,
  [int]$Height = 960,
  [int]$Fps = 24
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$FramesDir = Join-Path $OutDir "_frames"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
New-Item -ItemType Directory -Force -Path $FramesDir | Out-Null

$WavPath = Join-Path $OutDir "_voice.wav"
$WordsJsonPath = Join-Path $OutDir "_words.json"

Write-Host "=== [1/4] Synthesizing real spoken voice + exact word timestamps via Windows SAPI ==="
Add-Type -AssemblyName System.Speech
$synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
$synth.Rate = 1
$synth.Volume = 100
$words = New-Object System.Collections.Generic.List[object]

$seenCharPos = New-Object System.Collections.Generic.HashSet[int]
$handler = [System.EventHandler[System.Speech.Synthesis.SpeakProgressEventArgs]] {
  param($sender, $e)
  $ms = [int][math]::Round($e.AudioPosition.TotalMilliseconds)
  $txt = [string]$e.Text
  if (-not [string]::IsNullOrWhiteSpace($txt) -and $seenCharPos.Add([int]$e.CharacterPosition)) {
    $words.Add([pscustomobject]@{
      text = $txt.Trim()
      startMs = $ms
      endMs = $ms + 300
    })
  }
}
$synth.add_SpeakProgress($handler)
$synth.SetOutputToWaveFile($WavPath)
$synth.Speak($ScriptText)
$synth.SetOutputToNull()
$synth.remove_SpeakProgress($handler)
$synth.Dispose()

# Tighten word endMs monotonically using exact WAV duration (never invert startMs/endMs)
$probeDur = (& ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $WavPath).Trim()
$wavMs = [int][math]::Ceiling([double]$probeDur * 1000)
$lastStart = if ($words.Count -gt 0) { [int]$words[$words.Count - 1].startMs } else { 0 }
$totalMs = [math]::Max($wavMs, $lastStart + 500) + 350
for ($i = 0; $i -lt $words.Count; $i++) {
  $s = [int]$words[$i].startMs
  if ($i -lt ($words.Count - 1)) {
    $nextStart = [int]$words[$i + 1].startMs
    $words[$i].endMs = [math]::Max($s + 100, $nextStart - 15)
  } else {
    $words[$i].endMs = [math]::Max($s + 350, $totalMs - 150)
  }
}
$payload = [pscustomobject]@{
  text = $ScriptText
  durationMs = $totalMs
  words = $words
}
$payload | ConvertTo-Json -Depth 5 | Set-Content -Path $WordsJsonPath -Encoding UTF8
Write-Host ("Synthesized {0} words across {1} ms -> {2}" -f $words.Count, $totalMs, $WavPath)

Write-Host "=== [2/4] Rendering ALL caption style MP4s directly through Flutter CaptionV2Renderer ==="
$env:CAPTION_OUT_DIR = $OutDir
$env:CAPTION_WORDS_JSON = $WordsJsonPath
$env:CAPTION_WAV_PATH = $WavPath
$env:CAPTION_FRAMES_DIR = $FramesDir
$env:CAPTION_WIDTH = "$Width"
$env:CAPTION_HEIGHT = "$Height"
$env:CAPTION_FPS = "$Fps"

Push-Location (Join-Path $RepoRoot "apps/frontend")
try {
  flutter test --reporter expanded test/tools/render_all_caption_videos_test.dart
  if ($LASTEXITCODE -ne 0) {
    throw "Flutter caption video renderer failed with exit code $LASTEXITCODE"
  }
} finally {
  Pop-Location
}

Write-Host "=== [3/4] Concatenating showcase reel of ALL rendered caption styles ==="
$mp4s = Get-ChildItem -Path $OutDir -Filter "*.mp4" | Where-Object { $_.Name -notlike "all_*" } | Sort-Object Name
$TotalCount = $mp4s.Count
$concatList = Join-Path $OutDir "_concat.txt"
$mp4s | ForEach-Object { "file '$($_.FullName.Replace('\','/'))'" } | Set-Content -Path $concatList -Encoding ASCII
$ShowcaseMp4 = Join-Path $OutDir "all_${TotalCount}_caption_styles_showcase.mp4"
& ffmpeg -y -v error -f concat -safe 0 -i $concatList -c copy $ShowcaseMp4
if ($LASTEXITCODE -ne 0) { throw "ffmpeg concat failed" }

Write-Host "=== [4/4] Building high-res visual contact sheet JPG of ALL $TotalCount styles ==="
$SheetJpg = Join-Path $OutDir "all_${TotalCount}_caption_styles_sheet.jpg"
$sheetPy = @"
import glob, math, os
from PIL import Image, ImageDraw
frames_dir = r'''$FramesDir'''
out_path = r'''$SheetJpg'''
frames = sorted(glob.glob(os.path.join(frames_dir, '*.png')))
if not frames:
    raise SystemExit('No hero frames found')
tw, th = 270, 480
cols = 8
rows = math.ceil(len(frames) / cols)
sheet = Image.new('RGB', (cols * tw, rows * th), (10, 10, 12))
for i, fp in enumerate(frames):
    im = Image.open(fp).convert('RGB').resize((tw, th), Image.Resampling.LANCZOS)
    x = (i % cols) * tw
    y = (i // cols) * th
    sheet.paste(im, (x, y))
    d = ImageDraw.Draw(sheet)
    d.rectangle([x, y, x + tw - 1, y + th - 1], outline=(55, 55, 65), width=2)
sheet.save(out_path, 'JPEG', quality=92)
print('CONTACT_SHEET=' + str(len(frames)) + ' tiles -> ' + out_path)
"@
$sheetPyPath = Join-Path $OutDir "_make_sheet.py"
Set-Content -Path $sheetPyPath -Value $sheetPy -Encoding UTF8
python $sheetPyPath
if ($LASTEXITCODE -ne 0) { throw "contact sheet generation failed" }

Write-Host "=== DONE ==="
Write-Host ("Individual videos: {0}" -f $mp4s.Count)
Write-Host ("Showcase reel:     {0}" -f $ShowcaseMp4)
Write-Host ("Contact sheet:     {0}" -f $SheetJpg)
