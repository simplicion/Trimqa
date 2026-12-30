#!/usr/bin/env bash
# Shared headless CLI dispatcher for all 15 autonomous Trimqa providers.
# Used uniformly by run-job.sh (video), character-generator.ts, and carousel-worker.ts.
set +e

PROVIDER="${AGENT_PROVIDER:-}"
PROMPT_FILE=""
TRUST_DIR="/workspace/project"

while [ $# -gt 0 ]; do
  case "$1" in
    --provider) PROVIDER="$2"; shift 2 ;;
    --prompt-file) PROMPT_FILE="$2"; shift 2 ;;
    --trust-dir) TRUST_DIR="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [ -z "$PROMPT_FILE" ] || [ ! -s "$PROMPT_FILE" ]; then
  echo "ERROR: Missing or empty --prompt-file" >&2
  exit 2
fi

export CI=true
export NO_COLOR=1
export TERM=dumb

PROMPT_TEXT="$(cat "$PROMPT_FILE")"

case "$PROVIDER" in
  CLAUDE_CODE)
    if command -v claude >/dev/null 2>&1; then
      claude --dangerously-skip-permissions --add-dir /workspace --add-dir /opt -p "$PROMPT_TEXT" </dev/null
      exit $?
    elif [ -f /usr/local/lib/node_modules/@anthropic-ai/claude-code/cli-wrapper.cjs ]; then
      node /usr/local/lib/node_modules/@anthropic-ai/claude-code/cli-wrapper.cjs --dangerously-skip-permissions --add-dir /workspace --add-dir /opt -p "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: claude CLI is not installed in sandbox image." >&2; exit 127
    ;;
  ANTIGRAVITY)
    if command -v agy >/dev/null 2>&1; then
      agy --no-server --dangerously-skip-permissions -p "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: agy (Google Antigravity CLI) is not installed in sandbox image." >&2; exit 127
    ;;
  DEVIN)
    if command -v devin >/dev/null 2>&1; then
      devin --permission-mode dangerous --respect-workspace-trust false -p "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: devin CLI is not installed in sandbox image." >&2; exit 127
    ;;
  CODEX_CLI)
    if command -v codex >/dev/null 2>&1; then
      codex exec --dangerously-bypass-approvals-and-sandbox --skip-git-repo-check "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: codex CLI is not installed in sandbox image." >&2; exit 127
    ;;
  KIRO_CLI)
    if command -v kiro-cli >/dev/null 2>&1; then
      kiro-cli chat --no-interactive --trust-all-tools "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: kiro-cli is not installed in sandbox image." >&2; exit 127
    ;;
  CLINE_CLI)
    if command -v cline >/dev/null 2>&1; then
      cline --yolo --json "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: cline CLI is not installed in sandbox image." >&2; exit 127
    ;;
  GOOSE_CLI)
    if command -v goose >/dev/null 2>&1; then
      goose run --no-session -t "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: goose CLI is not installed in sandbox image." >&2; exit 127
    ;;
  KILO_CODE)
    if command -v kilo >/dev/null 2>&1; then
      if [ -n "${TRIMQA_AGENT_MODEL:-}" ]; then
        kilo run --auto --model "$TRIMQA_AGENT_MODEL" "$PROMPT_TEXT" </dev/null
      else
        kilo run --auto "$PROMPT_TEXT" </dev/null
      fi
      exit $?
    fi
    echo "ERROR: kilo CLI is not installed in sandbox image." >&2; exit 127
    ;;
  GITHUB_COPILOT)
    if command -v copilot >/dev/null 2>&1; then
      copilot -p "$PROMPT_TEXT" --allow-all --add-dir /workspace --add-dir /opt </dev/null
      exit $?
    fi
    echo "ERROR: copilot CLI is not installed in sandbox image." >&2; exit 127
    ;;
  GEMINI_CLI)
    if command -v gemini >/dev/null 2>&1; then
      mkdir -p "${HOME:-/home/renderuser}/.gemini"
      if [ ! -f "${HOME:-/home/renderuser}/.gemini/trustedFolders.json" ]; then
        printf '{"%s":"TRUST_FOLDER","/workspace":"TRUST_FOLDER","/opt":"TRUST_FOLDER"}\n' "$TRUST_DIR" > "${HOME:-/home/renderuser}/.gemini/trustedFolders.json"
      fi
      gemini -p "$PROMPT_TEXT" --approval-mode=yolo </dev/null
      exit $?
    fi
    echo "ERROR: gemini CLI is not installed in sandbox image." >&2; exit 127
    ;;
  OPENCODE)
    if command -v opencode >/dev/null 2>&1; then
      if [ -n "${TRIMQA_AGENT_MODEL:-}" ]; then
        opencode run --auto --model "$TRIMQA_AGENT_MODEL" "$PROMPT_TEXT" </dev/null
      else
        opencode run --auto "$PROMPT_TEXT" </dev/null
      fi
      exit $?
    fi
    echo "ERROR: opencode CLI is not installed in sandbox image." >&2; exit 127
    ;;
  QWEN_CODE)
    if command -v qwen >/dev/null 2>&1; then
      qwen --yolo -p "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: qwen CLI is not installed in sandbox image." >&2; exit 127
    ;;
  AIDER_CLI)
    if command -v aider >/dev/null 2>&1; then
      if [ -n "${TRIMQA_AGENT_MODEL:-}" ]; then
        aider --yes-always --no-git --model "$TRIMQA_AGENT_MODEL" --message-file "$PROMPT_FILE" </dev/null
      else
        aider --yes-always --no-git --message-file "$PROMPT_FILE" </dev/null
      fi
      exit $?
    fi
    echo "ERROR: aider CLI is not installed in sandbox image." >&2; exit 127
    ;;
  MISTRAL_VIBE)
    if command -v vibe >/dev/null 2>&1; then
      vibe --auto-approve --prompt-file "$PROMPT_FILE" </dev/null
      exit $?
    fi
    echo "ERROR: vibe CLI is not installed in sandbox image." >&2; exit 127
    ;;
  ROVO_DEV)
    if command -v acli >/dev/null 2>&1; then
      if [ -n "${TRIMQA_ROVO_EMAIL:-}" ] && [ -n "${ATLASSIAN_API_TOKEN:-}" ]; then
        printf '%s' "$ATLASSIAN_API_TOKEN" | acli rovodev auth login --email "$TRIMQA_ROVO_EMAIL" >/dev/null 2>&1 || true
      fi
      acli rovodev run --yolo "$PROMPT_TEXT" </dev/null
      exit $?
    fi
    echo "ERROR: acli (Atlassian Rovo Dev) is not installed in sandbox image." >&2; exit 127
    ;;
  *)
    echo "ERROR: Unsupported AGENT_PROVIDER=${PROVIDER:-unset}" >&2
    exit 2
    ;;
esac
