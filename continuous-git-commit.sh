#!/usr/bin/env bash

set -e

# ======================================
# Usage:
#   ./continuous-git-commit.sh [llama|ollama]
#   ./continuous-git-commit.sh -b llama
#   ./continuous-git-commit.sh --backend ollama
#
# Default backend: llama (llama.cpp). Can also be set via BACKEND=ollama.
#
# llama.cpp binaries are auto-detected in PATH. Look-alike wrappers that don't
# understand llama.cpp flags are skipped. To force a specific binary:
#   LLAMA_COMPLETION_BIN=/path/to/llama-completion ./continuous-git-commit.sh
#   LLAMA_CLI_BIN=/path/to/llama-cli ./continuous-git-commit.sh
#
# MODEL must match the chosen backend:
#   llama.cpp -> Hugging Face reference, e.g. "Qwen/Qwen3-8B-GGUF:Q4_K_M"
#   ollama    -> Ollama tag,             e.g. "qwen3:8b"
# ======================================

# --- llama.cpp models ---
# MODEL="Qwen/Qwen2.5-Coder-7B-Instruct-GGUF:Q4_K_M"
# MODEL="Qwen/Qwen2.5-Coder-3B-Instruct-GGUF:Q4_K_M"
# MODEL="Qwen/Qwen2.5-3B-Instruct-GGUF:Q4_K_M"
# MODEL="Qwen/Qwen3-8B-GGUF:Q4_K_M"
# MODEL="Qwen/Qwen3-0.6B-GGUF:Q8_0"
MODEL="Qwen/Qwen3-4B-GGUF:Q4_K_M"

# --- Ollama models ---
# MODEL="qwen2.5-coder:7b-base-q4_K_M"
# MODEL="qwen2.5-coder:3b"
# MODEL="llama3.2:3b"
# MODEL="qwen3:8b"

BACKEND="${BACKEND:-llama}"

usage() {
    echo "Usage: $0 [llama|ollama] | [-b|--backend llama|ollama]"
}

while [ $# -gt 0 ]; do
    case "$1" in
        -b|--backend)
            if [ -z "${2:-}" ]; then
                echo "ERROR: $1 needs a value (llama or ollama)." >&2
                usage >&2
                exit 1
            fi
            BACKEND="$2"
            shift 2
            ;;
        llama|llama.cpp|llamacpp|ollama)
            BACKEND="$1"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: unknown argument '$1'." >&2
            usage >&2
            exit 1
            ;;
    esac
done

case "$BACKEND" in
    llama|llama.cpp|llamacpp) BACKEND="llama" ;;
    ollama) ;;
    *)
        echo "ERROR: invalid backend '$BACKEND' (use llama or ollama)." >&2
        usage >&2
        exit 1
        ;;
esac

# Find a REAL llama.cpp binary. Walks every match in PATH and keeps the first one
# whose --help mentions --hf-repo, so wrappers that just print "Usage: ..." are skipped.
find_llama_bin() {
    local name="$1" override="$2" cand
    if [ -n "$override" ]; then
        printf '%s' "$override"
        return 0
    fi
    while IFS= read -r cand; do
        if timeout 10 "$cand" --help </dev/null 2>&1 | grep -q -e '--hf-repo'; then
            printf '%s' "$cand"
            return 0
        fi
    done < <(type -ap "$name" 2>/dev/null)
    return 1
}

# Fail early if the chosen backend is not installed.
LLAMA_COMPLETION=""
LLAMA_CLI=""
if [ "$BACKEND" = "ollama" ]; then
    command -v ollama >/dev/null 2>&1 || { echo "ERROR: 'ollama' not found in PATH." >&2; exit 1; }
else
    LLAMA_COMPLETION=$(find_llama_bin llama-completion "${LLAMA_COMPLETION_BIN:-}") || LLAMA_COMPLETION=""
    LLAMA_CLI=$(find_llama_bin llama-cli "${LLAMA_CLI_BIN:-}") || LLAMA_CLI=""
    if [ -z "$LLAMA_COMPLETION" ] && [ -z "$LLAMA_CLI" ]; then
        echo "ERROR: no real llama.cpp binary found (llama-completion / llama-cli)." >&2
        echo "Wrappers in PATH that don't accept llama.cpp flags are ignored." >&2
        echo "Set LLAMA_COMPLETION_BIN=/path/to/llama-completion to point to it." >&2
        echo "Candidates in PATH: $(type -ap llama-completion llama-cli 2>/dev/null | paste -sd' ' -)" >&2
        exit 1
    fi
fi

RAW_FILE=/tmp/commit_raw.txt
ERR_FILE=/tmp/commit_err.txt
: > "$RAW_FILE"
: > "$ERR_FILE"

echo
echo "======================================"
echo " Git status before commit"
echo "======================================"

git --no-pager status
sleep 3

# Stage everything first so new (untracked) files also show up in the diff.
git add -A

echo
echo "======================================"
echo " Changes"
echo "======================================"

git --no-pager diff --cached

DIFF=$(git --no-pager diff --cached --no-color | head -n 150)

if [ -z "$DIFF" ]; then
    echo "No changes to commit."
    exit 0
fi

echo
echo "======================================"
echo " Generating commit message with $BACKEND ($MODEL)"
if [ "$BACKEND" = "llama" ]; then
    echo " Binary: ${LLAMA_COMPLETION:-$LLAMA_CLI}"
fi
echo "======================================"

START_HOUR=$(date +%H:%M:%S)

INSTRUCTIONS="Generate a git commit message for these changes.

Use this exact format:

<type>: <short summary>

<detailed description>

Rules:
- Use conventional commits format.
- Valid types: feat, fix, refactor, docs, chore, test, perf, build.
- The first line must be a concise summary.
- Then add a blank line.
- Then write a clear description explaining WHAT changed and WHY.
- Describe the actual content changed (for example, a comment or a function), not just the file name.
- Do NOT use markdown.
- Do NOT use quotes.
- Do NOT include labels such as 'Summary:' or 'Description:'.
- Return ONLY the commit message.

Changes:
$DIFF"

if [ "$BACKEND" = "ollama" ]; then
    # Ollama applies the model's chat template itself, so send plain instructions.
    # '|| true' keeps 'set -e' from aborting so the fallback can run.
    printf '%s\n' "$INSTRUCTIONS" | ollama run "$MODEL" \
        >"$RAW_FILE" 2>"$ERR_FILE" || true

    # ollama stop "$MODEL"   # uncomment to unload the model from memory afterwards
else
    # Qwen ChatML template (raw mode, so we apply it ourselves).
    # Only Qwen3 has a thinking mode: for it we pre-fill an empty <think> block to
    # disable reasoning. Other models (e.g. Qwen2.5-Coder) never saw that block in
    # training, so adding it there degrades the output.
    THINK_PREFILL=""
    MODEL_LC=$(printf '%s' "$MODEL" | tr '[:upper:]' '[:lower:]')
    case "$MODEL_LC" in
        *qwen3*)
            THINK_PREFILL="<think>

</think>

"
            ;;
    esac

    PROMPT="<|im_start|>system
You write concise, accurate git commit messages.<|im_end|>
<|im_start|>user
$INSTRUCTIONS<|im_end|>
<|im_start|>assistant
${THINK_PREFILL}"

    # -no-cnv: disable conversation/interactive mode.
    # </dev/null: if it ever asks for input, it gets EOF instead of hanging.
    if [ -n "$LLAMA_COMPLETION" ]; then
        "$LLAMA_COMPLETION" -hf "$MODEL" \
            -no-cnv \
            --prompt "$PROMPT" \
            --n-predict 512 \
            --ctx-size 4096 \
            --temp 0.2 \
            --no-display-prompt \
            --color off \
            </dev/null >"$RAW_FILE" 2>"$ERR_FILE" || true
    else
        "$LLAMA_CLI" -hf "$MODEL" \
            --prompt "$INSTRUCTIONS" \
            --n-predict 512 \
            --ctx-size 4096 \
            --temp 0.2 \
            --single-turn \
            --simple-io \
            --no-display-prompt \
            --no-show-timings \
            --color off \
            --log-disable \
            </dev/null >"$RAW_FILE" 2>"$ERR_FILE" || true
    fi
fi

# Tags to clean from the model output (edit these lists freely; extended regex,
# matched case-insensitively, attributes allowed, e.g. <a href="...">).
#
# FORMAT_TAGS: rich-text formatting tags (Telegram/Matrix/Viber-style HTML).
#              They are just removed; the text between them is kept.
FORMAT_TAGS='b|strong|i|em|u|ins|s|strike|del|a|code|pre|kbd|tt|mark|small|big|sub|sup|span|font|tg-spoiler|tg-emoji|blockquote|q|div|p|br|hr|h[1-6]|ul|ol|li|dl|dt|dd|table|thead|tbody|tr|td|th|section|article|details|summary|center|img'
# WRAPPER_TAGS: tags a model may wrap its answer in. The opening tag is removed,
#               and everything after the CLOSING tag is cut (the model is done).
WRAPPER_TAGS='commit[ _-]?message|commit|message|answer|response|output|result|think|thinking'

# Clean the raw output (works for both backends):
#  1. strip ANSI escape codes (ollama spinner/colors)
#  2. discard everything up to the last </think> or "...done thinking." marker
#  3. strip leading whitespace/backticks and opening tags at the start of a line
#  4. start at the first conventional-commit line
#  5. cut at the first closing wrapper tag (</commit message>...) or
#     special token (<|im_end|>...): everything after it is not commit text
#  6. remove remaining known tags, [end of text], backticks and surrounding quotes
COMMIT_MSG=$(sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$RAW_FILE" \
    | awk '{
        if (match($0, /<\/think>/)) {
            buf = ""
            rest = substr($0, RSTART + RLENGTH)
            if (rest != "") buf = rest "\n"
        } else if ($0 ~ /^\.\.\.done thinking\./) {
            buf = ""
        } else buf = buf $0 "\n"
    } END { printf "%s", buf }' \
    | sed -E "s/^[[:space:]\`]*//; s/^(<(${WRAPPER_TAGS}|${FORMAT_TAGS})([[:space:]][^<>]*)?\/?>[[:space:]]*)*//I" \
    | awk 'tolower($0) ~ /^(feat|fix|refactor|docs|chore|test|perf|build)(\([^)]+\))?!?: /{p=1} p' \
    | sed -E -e "/<\/(${WRAPPER_TAGS})[[:space:]]*>/I{s/[[:space:]]*<\/(${WRAPPER_TAGS})[[:space:]]*>.*\$//I;q}" \
             -e '/<\|[^>]*\|>/{s/[[:space:]]*<\|[^>]*\|>.*$//;q}' \
    | sed -E "s/<\/?(${WRAPPER_TAGS}|${FORMAT_TAGS})([[:space:]][^<>]*)?\/?>//Ig; s/[[:space:]]*\[end of text\].*\$//; /^> EOF/d; s/([^[:space:]])  +/\1 /g; s/[[:space:]]+\$//" \
    | sed 's/[`]//g; s/^["'\'']//; s/["'\'']$//')

if [ -z "$COMMIT_MSG" ]; then
    echo "WARNING: model output invalid, using fallback." >&2
    echo "----- stderr (last 15 lines) -----" >&2
    tail -n 15 "$ERR_FILE" >&2
    echo "----- raw output (first 30 lines) -----" >&2
    head -n 30 "$RAW_FILE" >&2
    COMMIT_MSG="chore: update $(git --no-pager diff --cached --name-only | paste -sd, -)

$(git --no-pager diff --cached --stat)"
fi

echo
echo "======================================"
echo " Commit message"
echo "======================================"

echo "$COMMIT_MSG"

echo
echo "======================================"
echo " Git commit"
echo "======================================"

git commit -F - <<< "$COMMIT_MSG"

echo
echo "======================================"
echo " Git push"
echo "======================================"

git push

echo
echo "Push completed. Waiting..."

sleep 3

echo
echo "======================================"
echo " Git status after push"
echo "======================================"

git --no-pager status

END_HOUR=$(date +%H:%M:%S)
echo
echo "$START_HOUR -> $END_HOUR"
echo
