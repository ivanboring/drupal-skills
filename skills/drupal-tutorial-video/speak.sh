#!/usr/bin/env bash
# Generate narration for one beat, or list the voices. Run from the ddev project root with
# TUT_SLUG set. The provider comes from TUT_TTS (see lib.sh):
#   ./speak.sh voices                      # list voice ids for TUT_TTS_VOICE
#   ./speak.sh 03 "Open the Extend page."  # writes .tutorial-build/<slug>/audio/03.mp3
#   TUT_TTS_VOICE=af_bella ./speak.sh 03 "..."
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib.sh"
export LC_ALL=C LC_NUMERIC=C

# Built-in OpenAI voices; that API has no endpoint that lists them.
OPENAI_VOICES="alloy ash ballad coral echo fable nova onyx sage shimmer verse"

# Default voice for the openai provider when TUT_TTS_VOICE is unset.
default_voice() {
  case "$TTS_MODEL" in kokoro*) echo af_heart ;; *) echo alloy ;; esac
}

voices() {
  case "$TTS" in
    elevenlabs) awaz voices ;;
    openai)
      # Kokoro-FastAPI lists its voices; plain OpenAI does not, so fall back to the fixed list.
      if ! curl -fsS -H "Authorization: Bearer $TTS_KEY" "$TTS_URL/audio/voices" 2>/dev/null \
          | jq -r '.voices[] | if type == "string" then . else (.id // .name) end' 2>/dev/null; then
        printf '%s\n' $OPENAI_VOICES
      fi
      echo "(default: $(default_voice))" >&2
      ;;
    *) die "TUT_TTS must be 'elevenlabs' or 'openai'" ;;
  esac
}

speak() {
  local nn out text="$2"
  nn="$(printf '%02d' "$((10#$1))")"
  out="$HDIR/audio/$nn.mp3"
  mkdir -p "$HDIR/audio"
  rm -f "$out" "$HDIR/audio/$nn.orig.mp3"   # fresh audio, so fade-audio.sh re-derives its .orig
  case "$TTS" in
    elevenlabs)
      # awaz picks the account's first voice when --voice-id is omitted.
      awaz speak ${TTS_VOICE:+--voice-id "$TTS_VOICE"} --speed "$TTS_SPEED" --no-play -o "$out" "$text"
      ;;
    openai)
      jq -n --arg model "$TTS_MODEL" --arg voice "${TTS_VOICE:-$(default_voice)}" \
          --arg input "$text" --argjson speed "$TTS_SPEED" \
          '{model: $model, voice: $voice, input: $input, speed: $speed, response_format: "mp3"}' \
        | curl -fsS -X POST "$TTS_URL/audio/speech" \
            -H "Authorization: Bearer $TTS_KEY" -H "Content-Type: application/json" \
            --data-binary @- -o "$out" \
        || { rm -f "$out"; die "TTS request to $TTS_URL/audio/speech failed (is the server up, and is the voice valid? ./speak.sh voices)"; }
      ;;
    *) die "TUT_TTS must be 'elevenlabs' or 'openai'" ;;
  esac
  # A missing or non-audio file otherwise only surfaces later, at finish-beat.sh.
  [ -s "$out" ] && cduration "$CDIR/audio/$nn.mp3" >/dev/null 2>&1 \
    || die "$out is missing or not audio"
  echo "audio/$nn.mp3"
}

case "${1:?usage: speak.sh voices | speak.sh <NN> \"<sentence>\"}" in
  voices) voices ;;
  *) speak "$1" "${2:?narration sentence required}" ;;
esac
