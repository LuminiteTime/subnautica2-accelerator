#!/bin/zsh
# Runs the accelerator against a fake CrossOver bottle in a temporary folder. Real bottles are not touched.
emulate zsh; setopt null_glob
SCRIPT=${0:a:h:h}/accelerator.command
ROOT=$(mktemp -d); trap 'chmod -R u+w $ROOT; rm -rf $ROOT' EXIT
export HOME=$ROOT/home CROSSOVER_APP=$ROOT/CrossOver.app REGISTRY=$ROOT/registry PATH=$ROOT/bin:$PATH
unset BOTTLE CX_BOTTLE_PATH
SUPPORT="$HOME/Library/Application Support"
BOTTLE_DIR="$SUPPORT/CrossOver/Bottles/My Games"
CONFIG="$BOTTLE_DIR/drive_c/users/crossover/AppData/Local/Subnautica2/Saved/Config/Windows"
failures=0

stub() { mkdir -p ${1:h}; print -r -- "#!/bin/zsh
$2" > $1; chmod +x $1 }

new_bottle() {
  [[ ! -d $ROOT/home ]] || chmod -R u+w $ROOT/home
  rm -rf $ROOT/home $REGISTRY $ROOT/running $ROOT/log; mkdir -p $CONFIG
  print '[Bottle]\n"Name" = "x"\n\n[EnvironmentVariables]\n;;"PROMPT" = "$p$g"\n"WINEMSYNC" = "1"\n"CX_GRAPHICS_BACKEND" = ""\n"D3DM_ENABLE_METALFX" = "0"' > $BOTTLE_DIR/cxbottle.conf
  print '[ScalabilityGroups]\r\nsg.ResolutionQuality=0\r\n\r\n[/Script/Subnautica2.SN2SettingsLocal]\r\nUpscalingMethod=U_TSR\r\nDLSSQualityMode=-1\r\nResolutionScaleDLSS=0.800000\r\nbUseDynamicResolution=True\r\nUpscalingFrameGenerationMode=0\r\nNvidiaReflexMode=0\r\nFrameRateLimit=0.000000\r\nGammaValue=2.300000\r\n\r\n[UWE.PersistentInfo]\r\nRunNumber=16\r' > $CONFIG/GameUserSettings.ini
}
snapshot() { rm -rf $ROOT/$1; mkdir $ROOT/$1; cp $BOTTLE_DIR/cxbottle.conf $CONFIG/*.ini $ROOT/$1/ }
same_as() { snapshot now; diff -r $ROOT/$1 $ROOT/now >/dev/null }
run() { $SCRIPT "$@" > $ROOT/out 2>&1 }
has() { grep -q -- "$2" "$1" }
check() { local title=$1; shift; if "$@"; then print "ok    $title"; else print "FAIL  $title"; sed 's/^/      /' $ROOT/out; (( failures++ )); fi }
refuses() { ! run "${@:2}" && has $ROOT/out "$1" && same_as original }

D3DMETAL=$CROSSOVER_APP/Contents/SharedSupport/CrossOver/lib64/apple_gptk/external/D3DMetal.framework/Versions/A/D3DMetal
stub $D3DMETAL newFrameInterpolatorWithDevice
stub $CROSSOVER_APP/Contents/SharedSupport/CrossOver/bin/wine 'print -r -- "$*" >> '$ROOT'/log
case "$*" in
  *"reg query"*) [[ -f $REGISTRY ]] ;;
  *"reg add"*) touch $REGISTRY ;;
  *"reg delete"*) rm $REGISTRY ;;
  *-shutdown*) rm -f '$ROOT'/running ;;
esac'
stub $ROOT/bin/pgrep '[[ -f '$ROOT'/running ]] && grep -qE -- "$2" '$ROOT/running
stub $ROOT/bin/sysctl 'print 1'
stub $ROOT/bin/sw_vers 'print ${FAKE_MACOS:-26.6}'

new_bottle; snapshot original
check "turns on" run
check "sets the bottle switch" has $BOTTLE_DIR/cxbottle.conf '^"D3DM_ENABLE_METALFX" = "1"$'
check "adds a missing bottle variable" has $BOTTLE_DIR/cxbottle.conf '^"DXMT_ENABLE_NVEXT" = "1"$'
check "keeps Windows line ends" has $CONFIG/GameUserSettings.ini $'^UpscalingMethod=U_DLSS\r$'
check "adds quality in its own section" eval '[[ $(sed -n 2p $CONFIG/GameUserSettings.ini) == sg.*=2$'"'\r'"' ]]'
check "limits frames in quiet mode" has $CONFIG/GameUserSettings.ini 'FrameRateLimit=30'
check "keeps other game settings" has $CONFIG/GameUserSettings.ini 'GammaValue=2.3'
check "locks Engine.ini" eval '[[ -f $CONFIG/Engine.ini && ! -w $CONFIG/Engine.ini ]]'
check "writes the registry value" test -f $REGISTRY
check "reports status" eval 'run status && has $ROOT/out "On (quiet)"'

snapshot applied; run
check "second run changes nothing" eval 'same_as applied && has $ROOT/out "Already on"'
run smooth
check "switches to smooth" eval 'has $CONFIG/GameUserSettings.ini "FrameRateLimit=0.0" && run status && has $ROOT/out "On (smooth)"'

sed -i '' 's/U_DLSS/U_TSR/; s/RunNumber=16/RunNumber=17/' $CONFIG/GameUserSettings.ini; rm -f $CONFIG/Engine.ini
check "status notices a reset" eval 'run status; has $ROOT/out "Not on"'
check "repairs settings after a reset" eval 'run && has $CONFIG/GameUserSettings.ini U_DLSS && [[ -f $CONFIG/Engine.ini ]] && has $CONFIG/GameUserSettings.ini RunNumber=17'
sed -i '' 's/RunNumber=17/RunNumber=16/' $CONFIG/GameUserSettings.ini
check "turns off" run off
check "restores every file byte for byte" same_as original
check "removes the registry value and the backup" eval '[[ ! -f $REGISTRY && ! -d "$SUPPORT/Subnautica 2 Accelerator/My Games" ]]'
check "refuses to turn off twice" refuses "not installed" off

new_bottle; print '[SystemSettings]\nr.Custom=1\nr.VolumetricFog.GridPixelSize=16' > $CONFIG/Engine.ini; touch $REGISTRY; snapshot original
run; check "merges into an existing Engine.ini" eval 'has $CONFIG/Engine.ini r.Custom=1 && has $CONFIG/Engine.ini GridPixelSize=24'
run off; check "restores the existing Engine.ini and registry value" eval 'same_as original && [[ -f $REGISTRY ]]'

new_bottle; sed -i '' '/^UpscalingMethod/d' $CONFIG/GameUserSettings.ini; snapshot original
check "stops if an update removed a setting" refuses "no longer has the setting UpscalingMethod"
new_bottle; sed -i '' 's/BACKEND" = ""/BACKEND" = "dxvk"/' $BOTTLE_DIR/cxbottle.conf; snapshot original
check "stops on another graphics backend" refuses "uses dxvk"
new_bottle; snapshot original; print 'T:\\x\\Subnautica2-Win64-Shipping.exe' > $ROOT/running
check "stops while the game runs" refuses "Close Subnautica 2"
print 'C:\\Steam\\steam.exe\nT:\\steamapps\\common\\Other\\other.exe' > $ROOT/running
check "stops while another game runs" refuses "Another game is running"
print 'C:\\Steam\\steam.exe' > $ROOT/running
check "closes Steam before the change" eval 'run && has $ROOT/log "-shutdown"'
new_bottle; snapshot original
FAKE_MACOS=15.5 check "stops on old macOS" refuses "macOS 26"
chmod 555 $CONFIG
check "puts everything back if writing fails" refuses "Everything is as it was"
chmod 755 $CONFIG
check "leaves no traces of a failed install" eval '[[ ! -f $REGISTRY && ! -d "$SUPPORT/Subnautica 2 Accelerator/My Games" && -z $(find $ROOT/home -name "*.new") ]]'
cp -R $BOTTLE_DIR "${BOTTLE_DIR:h}/Second"
check "asks to pick one of several bottles" refuses "several bottles"
BOTTLE="My Games" check "accepts the picked bottle" run
rm -rf ${BOTTLE_DIR:h}/*(/); run; check "explains a missing game" has $ROOT/out "is not found in CrossOver bottles"

(( failures == 0 )) && print "\nAll passed." || { print "\nFailed: $failures"; exit 1 }
