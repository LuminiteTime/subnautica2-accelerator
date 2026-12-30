#!/bin/zsh
# Subnautica 2 Accelerator: MetalFX upscaling and frame generation for the game in CrossOver.
#   ./accelerator.command [quiet|smooth|status|off]
# Changes are prepared and checked on copies first. If anything looks wrong, nothing is changed.
emulate zsh
set -u
setopt pipe_fail null_glob

BOTTLES=${CX_BOTTLE_PATH:-~/"Library/Application Support/CrossOver/Bottles"}
CONFIG_IN_BOTTLE="AppData/Local/Subnautica2/Saved/Config/Windows"
FILES=(cxbottle.conf GameUserSettings.ini Engine.ini)
NGX_KEY='HKLM\System\CurrentControlSet\Services\nvlddmkm\NGXCore'

BOTTLE_SECTION="EnvironmentVariables"
QUALITY_SECTION="ScalabilityGroups"
GAME_SECTION="/Script/Subnautica2.SN2SettingsLocal"
ENGINE_SECTION="SystemSettings"

# The same two variables as the DLSS switch in CrossOver.
BOTTLE_SETTINGS=(D3DM_ENABLE_METALFX 1  DXMT_ENABLE_NVEXT 1)

QUALITY_SETTINGS=()
for group in ViewDistance AntiAliasing Shadow GlobalIllumination Reflection PostProcess Texture Effects Foliage Shading Landscape Clouds; do
  QUALITY_SETTINGS+=(sg.${group}Quality 2)   # 2 is High
done

GAME_SETTINGS=(
  UpscalingMethod U_DLSS   DLSSQualityMode 5   ResolutionScaleDLSS 0.580000   # Balanced: 58% per axis
  bUseDynamicResolution False
  UpscalingFrameGenerationMode 1   NvidiaReflexMode 1
)

ENGINE_SETTINGS=(
  r.WarnOfBadDrivers 0                      # D3DMetal reports an old driver, the warning stops the start
  r.VolumetricCloud.ViewRaySampleMaxCount 64
  r.Shadow.Virtual.Clipmap.FirstLevel 9
  r.VolumetricFog.GridPixelSize 24
  r.Water.WaterMesh.TessFactorBias -1
  r.Lumen.Reflections.DownsampleFactor 2
)

step() { print -- "✓ $1" }
fail() { print -u2 -- "✗ $1"; exit 1 }

# --- INI files. A key belongs to its [section]; quotes and Windows line ends are kept. ---

INI_AWK='
  function trimmed(text) { gsub(/^[ \t"]+|[ \t"\r]+$/, "", text); return text }
  function name(text) { return index(text, "=") ? trimmed(substr(text, 1, index(text, "=") - 1)) : "" }
  function value(text) { return trimmed(substr(text, index(text, "=") + 1)) }
  /^\[/ { inside = (trimmed($0) == "[" section "]") }
  { mine = inside && name($0) == key; eol = /\r$/ ? "\r" : "" }'

ini() { awk -v section="$2" -v key="$3" -v line="${4:-}" "$INI_AWK $5" "$1" }
ini_has_section() { ini "$1" "$2" "" "" 'inside { found = 1 } END { exit !found }' }
ini_has() { ini "$1" "$2" "$3" "" 'mine { found = 1 } END { exit !found }' }
ini_value() { ini "$1" "$2" "$3" "" 'mine { print value($0); exit }' }
ini_line() { ini "$1" "$2" "$3" "" 'mine { sub(/\r$/, ""); print; exit }' }

ini_edit() { ini "$1" "$2" "$3" "$4" "$5" > "$1.edit" && cat "$1.edit" > "$1" && rm "$1.edit" }
ini_remove() { ini_edit "$1" "$2" "$3" "" '!mine' }

ini_put() {  # file section key line
  if ini_has "$1" "$2" "$3"; then
    ini_edit "$1" "$2" "$3" "$4" '{ print mine ? line eol : $0 }'
  else
    ini_has_section "$1" "$2" || print -- "\n[$2]" >> "$1"
    ini_edit "$1" "$2" "$3" "$4" '{ print } /^\[/ && inside { print line eol }'
  fi
}

# --- Finding things ---

find_crossover() {
  local app
  for app in ${CROSSOVER_APP:-} {,~}/Applications/CrossOver.app; do
    CROSSOVER=$app/Contents/SharedSupport/CrossOver
    [[ -x $CROSSOVER/bin/wine ]] && return
  done
  fail "CrossOver is not found in Applications."
}

find_bottle() {
  local found=("$BOTTLES"/${BOTTLE:-*}/drive_c/users/*/$CONFIG_IN_BOTTLE/GameUserSettings.ini)
  (( $#found )) || fail "Subnautica 2 is not found in CrossOver bottles. If it is installed, start it once, close it and run this again."
  (( $#found == 1 )) || fail "The game is in several bottles. Pick one: BOTTLE=\"name\" $0"
  CONFIG=${found[1]:h}
  BOTTLE=${${found[1]#$BOTTLES/}%%/*}
  BACKUP=~/"Library/Application Support/Subnautica 2 Accelerator/$BOTTLE"
}

path_of() {
  case $1 in
    cxbottle.conf) print -r -- "$BOTTLES/$BOTTLE/$1" ;;
    *) print -r -- "$CONFIG/$1" ;;
  esac
}

check_system() {
  [[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]] || fail "This needs a Mac with Apple Silicon."
  (( $(sw_vers -productVersion | cut -d. -f1) >= 26 )) || fail "Frame generation needs macOS 26 or newer."
  grep -q newFrameInterpolatorWithDevice "$CROSSOVER"/lib64/apple_gptk/external/D3DMetal.framework/Versions/A/D3DMetal 2>/dev/null \
    || fail "This CrossOver has no MetalFX frame generation. Update CrossOver to 26 or newer."
  local backend=$(ini_value "$(path_of cxbottle.conf)" $BOTTLE_SECTION CX_GRAPHICS_BACKEND)
  [[ -z $backend || $backend == d3dmetal ]] \
    || fail "The bottle $BOTTLE uses $backend graphics. Choose D3DMetal or Auto in CrossOver, then run this again."
}

check_game_closed() {
  ! pgrep -f 'Subnautica2-Win64-Shipping\.exe' >/dev/null || fail "Close Subnautica 2 first."
}

# --- Registry ---

bottle_reg() { "$CROSSOVER"/bin/wine --bottle "$BOTTLE" reg "$@" >/dev/null 2>&1 }
registry_ready() { bottle_reg query $NGX_KEY /v NGXPath }

# --- Preparing the change on copies ---

put_all() {  # file section key value ...
  local file=$1 section=$2 key value line; shift 2
  for key value in "$@"; do
    line="$key=$value"
    [[ $file == */cxbottle.conf ]] && line="\"$key\" = \"$value\""
    ini_put "$file" "$section" $key "$line"
    [[ $(ini_value "$file" "$section" $key) == "$value" ]] || fail "Cannot set $key in ${file:t}. Nothing was changed."
  done
}

check_known_format() {
  local key value
  ini_has_section "$STAGE/cxbottle.conf" $BOTTLE_SECTION || fail "Unexpected cxbottle.conf in the bottle $BOTTLE. Nothing was changed."
  for key value in $GAME_SETTINGS; do
    ini_has "$STAGE/GameUserSettings.ini" $GAME_SECTION $key \
      || fail "The game no longer has the setting $key, probably after an update. Nothing was changed."
  done
}

copy_current() {  # target folder
  local name file
  for name in $FILES; do
    file=$(path_of $name)
    [[ ! -e $file ]] || { cp "$file" "$1/$name" && chmod u+w "$1/$name" } || fail "Cannot read $file"
  done
}

prepare_on() {
  copy_current "$STAGE"
  [[ -e $STAGE/Engine.ini ]] || print -- "[$ENGINE_SECTION]" > "$STAGE/Engine.ini"
  check_known_format
  put_all "$STAGE/cxbottle.conf" $BOTTLE_SECTION $BOTTLE_SETTINGS
  put_all "$STAGE/GameUserSettings.ini" $QUALITY_SECTION $QUALITY_SETTINGS
  put_all "$STAGE/GameUserSettings.ini" $GAME_SECTION $GAME_SETTINGS FrameRateLimit $FRAME_LIMIT
  put_all "$STAGE/Engine.ini" $ENGINE_SECTION $ENGINE_SETTINGS
}

restore_all() {  # name section key value ...
  local file=$STAGE/$1 original=$BACKUP/$1 section=$2 key value line; shift 2
  [[ -e $file ]] || return 0
  for key value in "$@"; do
    line=""
    [[ ! -e $original ]] || line=$(ini_line "$original" "$section" $key)
    if [[ -n $line ]]; then ini_put "$file" "$section" $key "$line"; else ini_remove "$file" "$section" $key; fi
  done
}

prepare_off() {
  copy_current "$STAGE"
  restore_all cxbottle.conf $BOTTLE_SECTION $BOTTLE_SETTINGS
  restore_all GameUserSettings.ini $QUALITY_SECTION $QUALITY_SETTINGS
  restore_all GameUserSettings.ini $GAME_SECTION $GAME_SETTINGS FrameRateLimit -
  restore_all Engine.ini $ENGINE_SECTION $ENGINE_SETTINGS
  [[ -e $BACKUP/Engine.ini ]] || ! ini_is_empty "$STAGE/Engine.ini" || rm "$STAGE/Engine.ini"
}

ini_is_empty() { [[ -e $1 ]] && ! grep -q '=' "$1" }

# --- Applying it ---

unchanged() {
  local name
  for name in $FILES; do same_file "$STAGE/$name" "$(path_of $name)" || return 1; done
}

is_on() { unchanged && [[ ! -w $CONFIG/Engine.ini ]] && registry_ready }

# Steam passes its own environment to the game, so a running Steam would hide the new switch.
close_steam() {
  pgrep -f 'Steam\\steam\.exe' >/dev/null || return 0
  ! pgrep -f 'steamapps\\common\\' >/dev/null || fail "Another game is running. Close it and run this again. Nothing was changed."
  print "  Closing Steam in the bottle…"
  "$CROSSOVER"/bin/wine --bottle "$BOTTLE" --cx-app 'C:\Program Files (x86)\Steam\steam.exe' -shutdown >/dev/null 2>&1
  repeat 60; do pgrep -f 'Steam\\steam\.exe' >/dev/null || return 0; sleep 0.5; done
  fail "Steam did not close. Quit it and run this again. Nothing was changed."
}

same_file() { cmp -s "$1" "$2" || [[ ! -e $1 && ! -e $2 ]] }

put_next_to() {  # new file, target
  cp "$1" "$2.new" && { [[ ${2:t} != Engine.ini || $LOCK_ENGINE == no ]] || chmod 444 "$2.new" }
}

replace_files() {  # source folder. Nothing is replaced until every new file is written.
  local name target ready=yes
  for name in $FILES; do
    [[ ! -e $1/$name ]] || put_next_to "$1/$name" "$(path_of $name)" || ready=no
  done
  for name in $FILES; do
    target=$(path_of $name)
    if [[ $ready == no ]]; then rm -f "$target.new"
    elif [[ -e $1/$name ]]; then mv -f "$target.new" "$target" || return 1
    else rm -f "$target" || return 1
    fi
  done
  [[ $ready == yes ]]
}

nothing_replaced() {
  local name
  for name in $FILES; do same_file "$BEFORE/$name" "$(path_of $name)" || return 1; done
}

commit() {
  copy_current "$BEFORE"
  replace_files "$STAGE" 2>/dev/null && return
  nothing_replaced || replace_files "$BEFORE" || fail "Cannot write the settings or put them back. The copies are in $BACKUP"
  [[ $FIRST_INSTALL == no ]] || forget_install
  fail "Cannot write the settings. Everything is as it was."
}

forget_install() {
  [[ -e $BACKUP/had-ngx-path ]] || bottle_reg delete $NGX_KEY /v NGXPath /f
  rm -rf "$BACKUP"
}

remember_original() {
  [[ ! -d $BACKUP ]] || return 0
  FIRST_INSTALL=yes
  rm -rf "$BACKUP.new"
  mkdir -p "$BACKUP.new" && copy_current "$BACKUP.new" || fail "Cannot save a backup. Nothing was changed."
  registry_ready && touch "$BACKUP.new/had-ngx-path"
  mv "$BACKUP.new" "$BACKUP" || fail "Cannot save a backup. Nothing was changed."
}

turn_on() {
  LOCK_ENGINE=yes   # the game deletes a writable Engine.ini at every start
  prepare_on
  if is_on; then step "Already on, nothing to change."; return; fi
  cmp -s "$STAGE/cxbottle.conf" "$(path_of cxbottle.conf)" || close_steam
  remember_original
  registry_ready || bottle_reg add $NGX_KEY /v NGXPath /d 'C:\windows\system32' /f \
    || { [[ $FIRST_INSTALL == no ]] || forget_install; fail "Cannot write to the registry of the bottle. Nothing was changed." }
  commit
  step "Accelerator is on. Start the game the way you always do."
}

turn_off() {
  LOCK_ENGINE=no
  [[ -d $BACKUP ]] || fail "The accelerator is not installed in the bottle $BOTTLE."
  prepare_off
  cmp -s "$STAGE/cxbottle.conf" "$(path_of cxbottle.conf)" || close_steam
  commit
  forget_install
  step "Removed. The settings are as they were before."
}

show_status() {
  prepare_on
  is_on && { step "On ($1)."; return }
  print "– Not on, or something has reset the settings. Run: $0 $1"
}

current_mode() { [[ $(ini_value "$CONFIG/GameUserSettings.ini" $GAME_SECTION FrameRateLimit) == 0.* ]] && print smooth || print quiet }
frame_limit() { [[ $1 == smooth ]] && print 0.000000 || print 30.000000 }

main() {
  local mode=${1:-quiet}
  [[ $mode == (quiet|smooth|status|off) ]] || fail "Usage: $0 [quiet|smooth|status|off]"
  find_crossover
  find_bottle
  step "Subnautica 2 in the bottle $BOTTLE"
  if [[ $mode == status ]]; then
    mode=$(current_mode); FRAME_LIMIT=$(frame_limit $mode); show_status $mode
    return
  fi
  check_game_closed
  [[ $mode == off ]] && { turn_off; return }
  check_system
  FRAME_LIMIT=$(frame_limit $mode)
  turn_on
}

TEMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TEMP"' EXIT
FIRST_INSTALL=no STAGE=$TEMP/stage BEFORE=$TEMP/before
mkdir "$STAGE" "$BEFORE"
main "$@"
