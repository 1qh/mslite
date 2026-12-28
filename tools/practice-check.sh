#!/bin/sh
# Prove the practice video: a test copy exports a score with `--view-mode practice` as 3840x2160 HEVC tagged hvc1 with AAC
# sound, the count-in clicking from the start and the song sounding after it. The test copy's own settings domain gets 1
# remembered pick per slot, the metronome's included, since the app plays no default sound.
# usage: practice-check.sh <test copy's mscore binary> <score> <folder>
set -eu
[ "$#" -eq 3 ] || {
  echo "usage: practice-check.sh <test copy's mscore binary> <score> <folder>" >&2
  exit 2
}
BINARY=${1:?missing binary}
SCORE=${2:?missing score}
OUT=${3:?missing out}
export PATH="/opt/homebrew/bin:${PATH}"
script_dir=$(dirname -- "$0")
HERE=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
sh "${HERE}/tools/test-app.sh" "${BINARY}" "${SCORE}"
mkdir -p "${OUT}"
OUT=$(CDPATH='' cd -- "${OUT}" && pwd)
FRESH=$(mktemp -d)
. "${HERE}/tools/quit-on-exit.sh"
check_home=${FRESH}
mkdir -p "${FRESH}/mslite"
cp -R "${HOME}/mslite/SoundFonts" "${FRESH}/mslite/"
pick() {
  preset=${1:?missing preset}
  bank=${2:?missing bank}
  program=${3:?missing program}
  font=${4:?missing soundfont}
  printf '{"resourceMeta":{"attributes":{"playbackSetupData":"last.last.last","presetBank":"%s","presetName":"%s","presetProgram":"%s","soundFontName":"%s"},"hasNativeEditorSupport":false,"id":"%s\\\\%s\\\\%s","type":"fluid_soundfont","vendor":"Fluid"},"unitConfiguration":{}}' "${bank}" "${preset}" "${program}" "${font}" "${font}" "${bank}" "${program}"
}
chords=$(pick DynamicFullPad 22 8 PianoLayer)
metronome=$(pick WoodblockRound 21 52 Percussion)
staff=$(pick OrchestraRound 22 28 PianoLayer)
picks="{\"chords\":${chords},\"metronome\":${metronome},\"position/1\":${staff},\"position/2\":${staff}}"
defaults write org.musescore.MuseScoreLite.test playback.mixer.rememberedTrackInputs -string "${picks}"
VIDEO="${OUT}/practice.mp4"
ffmpeg -v error -f lavfi -i 'sine=f=997:r=48000:d=1' -f lavfi -i 'sine=f=1733:r=48000:d=1' \
  -filter_complex 'concat=n=2:v=0:a=1,adelay=4000' -c:a pcm_s16le "${FRESH}/vocal.wav"
python3 - "${VIDEO}" "${FRESH}/vocal.wav" "${FRESH}/vocal.json" << 'PY'
import json
import pathlib
import sys
video, vocal, output = sys.argv[1:]
pathlib.Path(output).write_text(json.dumps({video: {'file': vocal, 'gain_db': 0}}))
PY
HOME="${FRESH}" TMPDIR="${FRESH}" MUSE_VOCAL_MIXES="${FRESH}/vocal.json" "${BINARY}" --view-mode practice -o "${VIDEO}" "${SCORE}" < /dev/null > "${OUT}/app.log" 2>&1 &
PID=$!
wait "${PID}" || {
  echo "the practice export failed; its log: ${OUT}/app.log" >&2
  exit 1
}
PID=''
grep -q 'Vocal mixed:' "${OUT}/app.log" || {
  echo "the practice export did not mix its vocal fixture: ${OUT}/app.log" >&2
  exit 1
}
ffmpeg -v error -t 20 -i "${VIDEO}" -vn -ac 1 -ar 8000 -f s16le "${FRESH}/voice.raw"
python3 - "${FRESH}/voice.raw" << 'PY'
import array
import cmath
import pathlib
import sys

_, recording = sys.argv
samples = array.array('h', pathlib.Path(recording).read_bytes())
size = 2000
def levels(hz):
    wave = [cmath.exp(-2j * cmath.pi * hz * n / 8000) for n in range(size)]
    return [abs(sum(x * y for x, y in zip(samples[i:i+size], wave))) * 2 / size
            for i in range(0, len(samples) - size + 1, size)]

first, second = levels(997), levels(1733)
for start in range(16, len(first) - 6):
    if all(first[i] > max(500, 4 * first[i+4]) and second[i+4] > max(500, 4 * second[i])
           for i in range(start, start + 3)):
        print(f'vocal tones 997 and 1733 Hz at {start / 4:g} s')
        break
else:
    sys.exit('the practice audio lacks the vocal fixture tones')
PY
ffprobe -v error -show_entries stream=codec_name,codec_tag_string,width,height -of csv=p=0 "${VIDEO}" > "${OUT}/streams.txt"
streams=$(tr '\n' ' ' < "${OUT}/streams.txt")
case "${streams}" in
  *"hevc,hvc1,3840,2160"*"aac,mp4a"*) ;;
  *)
    echo "the practice video is not 3840x2160 HEVC hvc1 with AAC: ${streams}" >&2
    exit 1
    ;;
esac
ffmpeg -hide_banner -ss 20 -t 10 -i "${VIDEO}" -vn -af volumedetect -f null - > "${OUT}/volume.txt" 2>&1
song=$(sed -n 's/.*mean_volume: \([-0-9.]*\) dB.*/\1/p' "${OUT}/volume.txt")
awk -v v="${song}" 'BEGIN { exit !(v != "" && v > -60) }' || {
  echo "the practice video is silent after the count-in (${song} dB)" >&2
  exit 1
}
ffmpeg -v error -t 3 -i "${VIDEO}" -vn -ac 1 -ar 8000 -f s16le "${OUT}/count-in.raw"
od -An -v -td2 "${OUT}/count-in.raw" > "${OUT}/count-in.words"
words=$(tr -s ' ' '\n' < "${OUT}/count-in.words")
printf '%s\n' "${words}" | sed '/^$/d' > "${OUT}/count-in.txt"
clicks=$(awk '{ v = $1 < 0 ? -$1 : $1; w = int((NR - 1) / 400); if (v > m[w]) m[w] = v } END { for (i in m) if (m[i] > 2000) n++; print n + 0 }' "${OUT}/count-in.txt")
[ "${clicks}" -ge 2 ] || {
  echo "the count-in has no clicks: ${clicks} loud 50 ms windows in its first 3 s" >&2
  exit 1
}
echo "ok (practice video 3840x2160 HEVC with sound at ${song} dB; ${clicks} click windows in the count-in)"
