#!/usr/bin/env bash
# Preflight: check and set up everything the drupal-tutorial-video skill needs.
# Run from the ddev project root with TUT_SLUG set.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib.sh"

ok()   { echo "  ok   $*"; }
info() { echo "  ..   $*"; }
warn() { echo "  WARN $*"; }

echo "== drupal-tutorial-video preflight (slug: $TUT_SLUG) =="

# 1. ddev must be installed and the project running.
command -v ddev >/dev/null || die "ddev is not installed"
ddev describe >/dev/null 2>&1 || die "no ddev project here, or it is not running (try: ddev start)"
ok "ddev project is running"

# 2. Build directory.
mkdir -p "$HDIR"/{beats,audio,cards,final,assets,slides}
# Copy the container-side helpers into the shared mount so `ddev exec bash $CDIR/<name>` can run
# them. hands.sh does the typing; deadair/fade-audio/audit loop over 90+ files in one script (an
# inline `ddev exec bash -lc` loop breaks: the host shell expands $vars before the container).
for h in hands.sh deadair.sh fade-audio.sh audit.sh; do
  cp "$HERE/$h" "$HDIR/$h"
  chmod +x "$HDIR/$h"
done
ok "build dir $HDIR ready (container helpers copied)"

# 3. Container packages + exposed CDP port, via a ddev config drop-in.
CONF=".ddev/config.tutorial-video.yaml"
NEED_RESTART=0
if [ ! -f "$CONF" ]; then
  cat > "$CONF" <<YAML
# Added by the drupal-tutorial-video skill.
# fonts-noto-cjk so non-Latin target languages (Japanese/Chinese/Korean) render, not tofu.
# The post-start hook installs agent-browser (npm) in the container; CDP only works from
# inside the container, so agent-browser has to live there. npm-global installs do not
# persist across rebuilds, so the hook re-installs it if missing on every start.
webimage_extra_packages:
  - ffmpeg
  - xvfb
  - xdotool
  - chromium
  - x11-utils
  - fonts-dejavu-core
  - fonts-noto-cjk
hooks:
  post-start:
    - exec: "command -v agent-browser >/dev/null 2>&1 || npm install -g agent-browser"
YAML
  ok "wrote $CONF"
  NEED_RESTART=1
else
  ok "$CONF already present"
fi

# Do the container packages exist yet?
if ! cexec "command -v ffmpeg && command -v Xvfb && command -v xdotool && command -v chromium" >/dev/null 2>&1; then
  NEED_RESTART=1
fi
if [ "$NEED_RESTART" = 1 ]; then
  info "ddev restart (builds container packages, runs the agent-browser hook)"
  ddev restart
fi
cexec "command -v ffmpeg >/dev/null"  || die "ffmpeg missing in web container after restart"
cexec "command -v Xvfb >/dev/null"    || die "Xvfb missing in web container after restart"
cexec "command -v xdotool >/dev/null" || die "xdotool missing in web container after restart"
cexec "command -v chromium >/dev/null" || die "chromium missing in web container after restart"
ok "container has ffmpeg, Xvfb, xdotool, chromium"

# 4. agent-browser must live in the container (CDP only works from localhost inside it).
if ! cexec "command -v agent-browser >/dev/null 2>&1" >/dev/null 2>&1; then
  info "installing agent-browser in the web container (npm install -g agent-browser)"
  ddev exec npm install -g agent-browser
fi
cexec "command -v agent-browser >/dev/null 2>&1" >/dev/null 2>&1 \
  || die "agent-browser missing in the web container (needs Node/npm there)"
ok "agent-browser present in the container"

case "$TTS" in
  elevenlabs)
    if ! command -v awaz >/dev/null; then
      if command -v npm >/dev/null; then
        info "installing awaz (npm i -g awaz)"
        npm i -g awaz
      else
        die "awaz not found and npm (Node.js) is not installed. Install Node.js (https://nodejs.org) then: npm i -g awaz"
      fi
    fi
    ok "awaz present"
    if [ -z "${ELEVENLABS_API_KEY:-}" ]; then
      KEYFILE="${ELEVENLABS_KEY_FILE:-$HOME/.config/elevenlabs/key}"
      if [ -f "$KEYFILE" ]; then
        warn "ELEVENLABS_API_KEY is not set, but a key file exists at $KEYFILE. Export it before recording: export ELEVENLABS_API_KEY=\"\$(cat $KEYFILE)\""
      else
        warn "ELEVENLABS_API_KEY is not set. awaz reads it at narration time (step 8), so export it before recording or you get all the way there and fail. A standard spot is ~/.config/elevenlabs/key, then: export ELEVENLABS_API_KEY=\"\$(cat ~/.config/elevenlabs/key)\". The key needs the Text to Speech and Voices (read) permissions, or awaz fails with missing_permissions."
      fi
    fi
    ;;
  openai)
    for t in curl jq; do
      command -v "$t" >/dev/null || die "$t is required on the host for TUT_TTS=openai"
    done
    # Kokoro-FastAPI answers /audio/voices; OpenAI answers /models.
    if curl -fsS -m 5 -H "Authorization: Bearer $TTS_KEY" "$TTS_URL/audio/voices" >/dev/null 2>&1 \
       || curl -fsS -m 5 -H "Authorization: Bearer $TTS_KEY" "$TTS_URL/models" >/dev/null 2>&1; then
      ok "TTS server reachable at $TTS_URL (model $TTS_MODEL)"
    else
      die "no OpenAI-compatible TTS server at $TTS_URL. Start Kokoro-FastAPI (docker run -d -p 8880:8880 ghcr.io/remsky/kokoro-fastapi-cpu:latest), or set TUT_TTS_URL (it must end in /v1) and TUT_TTS_KEY"
    fi
    ;;
  *) die "TUT_TTS must be 'elevenlabs' or 'openai'" ;;
esac

# 5. Montserrat font (variable font from Google Fonts; drawtext renders the default instance).
if [ ! -f "$HDIR/assets/Montserrat-Regular.ttf" ]; then
  info "downloading Montserrat (Google Fonts) to /tmp"
  curl -fsSL -o /tmp/Montserrat.ttf \
    "https://github.com/google/fonts/raw/main/ofl/montserrat/Montserrat%5Bwght%5D.ttf"
  cp /tmp/Montserrat.ttf "$HDIR/assets/Montserrat-Regular.ttf"
fi
ok "Montserrat font in $HDIR/assets"

echo "== preflight complete =="
