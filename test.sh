#!/bin/bash
# test.sh [slow]: check what phonemic promises, without a phone.
#
# A copy of ./phonemic runs in a throwaway folder against stand-ins for adb, scrcpy, ffmpeg,
# ioreg, getconf and launchctl. The copy cannot start the real ones or touch your launch
# agent or your state: its PATH and HOME point into the throwaway folder. Of your system it
# only reads the process list, to look for its own stand-ins.
# "slow" adds the cases that sit out the 10 and 30 second waits (about 80 seconds more).
set -u
unset PHONEMIC_DEVICE PHONEMIC_SOURCE ADB_START_DELAY ADB_KILL_DELAY LEVEL_DELAY PLAYER_OPEN_DELAY   # yours stay out
SCRIPT="$(cd "$(dirname "$0")" && pwd)/phonemic"
SLOW="${1:-}"
# The folder's path ends up in patterns that pick out the stand-ins among all processes,
# so it must be absolute and free of spaces and of anything a pattern reads as a command.
D="${TMPDIR:-/tmp}"; D="${D%/}"
case "$D" in /*) ;; *) D="" ;; esac
case "$D" in ""|*[!A-Za-z0-9/._-]*)
  echo "test.sh: TMPDIR must be an absolute path of letters, digits and / . _ - only; set it to such a folder" >&2; exit 2 ;;
esac
T="$(mktemp -d "$D/phonemic-test.XXXXXX")" || exit 2
BIN="$T/bin"; SB="$T/sb"
ST="$SB/home/Library/Application Support/phonemic"   # where the copy keeps its state
OLD="$SB/tmp/phonemic.$(id -u)"                       # where versions before the move kept it
PLIST="$SB/home/Library/LaunchAgents/phonemic.watch.plist"
pass=0; fail=0; holder=""

# ---- stand-ins -------------------------------------------------------------------------
# phonemic recognises its scrcpy and ffmpeg in the process list by name. A link to bash
# under that name, used as the interpreter of the stand-in, gives a shell script that name.
mkdir -p "$BIN" "$T/libexec"; mkfifo "$T/idle"
ln -s /bin/bash "$T/libexec/scrcpy"; ln -s /bin/bash "$T/libexec/ffmpeg"
standin() {  # $1 = name, $2 = interpreter; the body comes on stdin
  { echo "#!$2"
    echo 'T="${0%/bin/*}"; idle() { exec 9<>"$T/idle" || exit 1; while :; do read -t 1 -u 9 _; done; }   # stay alive, do nothing'
    cat; } >"$BIN/$1"
  chmod +x "$BIN/$1"
}

standin scrcpy "$T/libexec/scrcpy" <<'EOF'
echo "scrcpy $*" >>"$SB/calls"
[ -n "${PHONEMIC_LOCKED:-}" ] && echo "LEAK into scrcpy" >>"$SB/calls"
[ "${1:-}" = --version ] && { echo "scrcpy 5.0.1 <https://github.com/Genymobile/scrcpy>"; exit 0; }
[ -e "$SB/scrcpy_fails" ] && { echo "ERROR: stand-in scrcpy failure"; exit 1; }
[ -e "$SB/scrcpy_dies_soon" ] && { sleep 0.3; echo "ERROR: late stand-in scrcpy failure"; exit 1; }
[ -e "$SB/scrcpy_slow_exit" ] && trap '' TERM    # has to be killed the hard way
idle
EOF

standin ffmpeg "$T/libexec/ffmpeg" <<'EOF'
# Three jobs, as phonemic uses ffmpeg: list the output devices, measure a level, play the pipe.
# The first two print what the real ffmpeg 9.0.2 prints, because phonemic picks its answers
# out of that text with sed.
echo "ffmpeg $*" >>"$SB/calls"
[ -n "${PHONEMIC_LOCKED:-}" ] && echo "LEAK into ffmpeg" >>"$SB/calls"
devices() { if [ -e "$SB/devices" ]; then cat "$SB/devices"; else printf '%s\n' "Speakers" "Camo Microphone" "BlackHole 2ch"; fi; }
arg_after() { local want="$1" prev="" x; shift; for x in "$@"; do [ "$prev" = "$want" ] && { echo "$x"; return; }; prev="$x"; done; }
case " $* " in
  *" -list_devices true "*)
    { echo "Input #0, lavfi, from 'anullsrc':"
      echo "  Stream #0:0: Audio: pcm_u8, 44100 Hz, stereo, u8, 705 kb/s"
      echo "[AudioToolbox @ 0x7fa1d2f04a80] CoreAudio devices:"
      i=0; devices | while IFS= read -r n; do
        printf '[AudioToolbox @ 0x7fa1d2f04a80] [%d] %30s, %s\n' "$i" "$n" "${n// /}_UID"; i=$((i+1)); done
      echo "[audiotoolbox @ 0x7fa1d2f04a80] Error: AudioObjecTGetPropertyData UID (560947818)"
      echo "Conversion failed!"
    } >&2; exit 234 ;;
  *" -af volumedetect "*)
    # Sound arrives at the named device only while a session plays into it, or something else feeds it.
    want="$(arg_after -i "$@")"; want="${want#:}"
    sleep "${LEVEL_DELAY:-0.1}"
    if [ -e "$SB/other_source_feeds" ]; then db=-30.4
    elif [ "$(cat "$SB/playing_into" 2>/dev/null)" = "$want" ] && /usr/bin/pgrep -f "$T/libexec/scrcpy .*--record=$SB/" >/dev/null; then db=-40.2
    else db=-91.0; fi
    { echo "[Parsed_volumedetect_0 @ 0x600001c04000] n_samples: 176400"
      echo "[Parsed_volumedetect_0 @ 0x600001c04000] mean_volume: $db dB"
      echo "[Parsed_volumedetect_0 @ 0x600001c04000] max_volume: -12.3 dB"
      echo "[Parsed_volumedetect_0 @ 0x600001c04000] histogram_12db: 4"
    } >&2; exit 0 ;;
  *)
    # The player is given a position in the list and plays into whatever sits there when it opens.
    idx="$(arg_after -audio_device_index "$@")"
    [ -e "$SB/devices_once_player_started" ] && cp "$SB/devices_once_player_started" "$SB/devices"
    sleep "${PLAYER_OPEN_DELAY:-0}"
    devices | sed -n "$((idx + 1))p" >"$SB/playing_into"
    idle ;;
esac
EOF

standin adb /bin/bash <<'EOF'
echo "adb $*" >>"$SB/calls"
[ -n "${PHONEMIC_LOCKED:-}" ] && echo "LEAK into adb" >>"$SB/calls"
case "$*" in
  start-server)   # the real one leaves a daemon behind, which keeps whatever files were open
    [ -e "$SB/devices_once_adb_started" ] && cp "$SB/devices_once_adb_started" "$SB/devices"
    [ -e "$SB/adb_running" ] || { : >"$SB/adb_running"; "$T/bin/adbd" "$SB" </dev/null >/dev/null 2>&1 & }
    sleep "${ADB_START_DELAY:-0}" ;;
  kill-server)    sleep "${ADB_KILL_DELAY:-0}"; rm -f "$SB/adb_running"; /usr/bin/pkill -f "$T/bin/adbd $SB" ;;
  "-d get-state") if [ -e "$SB/phone_present" ]; then echo device; else echo "error: no devices/emulators found"; exit 1; fi ;;
  "-d shell settings put global adb_enabled 0") [ -e "$SB/phone_present" ] && rm -f "$SB/phone_present" ;;
esac
EOF

standin adbd /bin/bash <<'EOF'
idle
EOF

standin getconf /bin/bash <<'EOF'
[ "${1:-}" = DARWIN_USER_TEMP_DIR ] && { echo "$SB/tmp/"; exit 0; }
exec /usr/bin/getconf "$@"
EOF

standin ioreg /bin/bash <<'EOF'
[ -e "$SB/phone_present" ] && echo '      "bInterfaceSubClass" = 66'
exit 0
EOF

standin pgrep /bin/bash <<'EOF'
case "$*" in
  "-x adb")   [ -e "$SB/adb_running" ] ;;        # is an adb server running? The sandbox knows.
  "-f $SB/"*) exec /usr/bin/pgrep "$@" ;;        # who runs on a path inside the sandbox? The real list knows.
  *)          echo "pgrep $*" >>"$T/unexpected"; exit 2 ;;
esac
EOF

standin launchctl /bin/bash <<'EOF'
echo "launchctl $*" >>"$SB/calls"
EOF

# ---- helpers ---------------------------------------------------------------------------
live() {   # "<scrcpy stand-ins>+<ffmpeg players>" that are alive
  echo "$(pgrep -f "$T/libexec/scrcpy .*--record=" | wc -l | tr -d ' ')+$(pgrep -f "$T/libexec/ffmpeg .*audio.fifo" | wc -l | tr -d ' ')"
}
reap() {   # copies of the script that are still running first, so that they start nothing new
  pkill -9 -f "$SB/phonemic" 2>/dev/null; pkill -9 -f "$T/libexec/" 2>/dev/null; pkill -9 -f "$T/bin/adbd" 2>/dev/null; sleep 0.2
}
trap 'exit 130' INT TERM HUP
trap 'reap; [ -n "$holder" ] && kill "$holder" 2>/dev/null; rm -rf "$T"' EXIT

fresh() {  # a new throwaway home, a fresh copy of the script, the phone plugged in
  reap; rm -rf "$SB" "$BIN/nohup"; mkdir -p "$SB/home" "$SB/tmp"; : >"$SB/calls"; touch "$SB/phone_present"
  sed 's|^PATH="/opt/homebrew/bin:/usr/local/bin:\$PATH"$|PATH="'"$BIN"':/usr/bin:/bin:/usr/sbin:/sbin"|' "$SCRIPT" >"$SB/phonemic"
  grep -q "^PATH=\"$BIN:/usr/bin:/bin:/usr/sbin:/sbin\"\$" "$SB/phonemic" || {
    echo "test.sh: the PATH line in phonemic has changed; refusing to run a copy that could reach the real tools" >&2; exit 2; }
  chmod +x "$SB/phonemic"
}
px() {  # run the copy; settings and stand-in delays are passed on when they are set
  env -i HOME="$SB/home" SB="$SB" PATH=/usr/bin:/bin \
    ${PHONEMIC_DEVICE:+PHONEMIC_DEVICE="$PHONEMIC_DEVICE"} ${PHONEMIC_SOURCE:+PHONEMIC_SOURCE="$PHONEMIC_SOURCE"} \
    ${ADB_START_DELAY:+ADB_START_DELAY="$ADB_START_DELAY"} ${ADB_KILL_DELAY:+ADB_KILL_DELAY="$ADB_KILL_DELAY"} \
    ${LEVEL_DELAY:+LEVEL_DELAY="$LEVEL_DELAY"} ${PLAYER_OPEN_DELAY:+PLAYER_OPEN_DELAY="$PLAYER_OPEN_DELAY"} \
    "$SB/phonemic" "$@"
}
agent() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null; }   # a value from the agent file
tick() {   # one autostart pass, started as launchd would: with nothing but what the agent file says
  local prog dev src
  prog="$(agent ProgramArguments:0)" || return 98
  dev="$(agent EnvironmentVariables:PHONEMIC_DEVICE)"; src="$(agent EnvironmentVariables:PHONEMIC_SOURCE)"
  env -i HOME="$SB/home" SB="$SB" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ${dev:+PHONEMIC_DEVICE="$dev"} ${src:+PHONEMIC_SOURCE="$src"} "$prog" watch >/dev/null 2>&1
}
empty_tmp() { rm -rf "$SB/tmp"; mkdir "$SB/tmp"; }   # what a restart, or a few idle days, does to the temp folder
no_lockf() { sed -i '' 's/command -v lockf/command -v lockf_absent/' "$SB/phonemic"; }   # a Mac without lockf
other() { PATH="$BIN:/usr/bin:/bin" SB="$SB" nohup "$@" >/dev/null 2>&1 & }   # a stand-in started by someone else
named() {   # wait until each of these has left its nohup moment and runs under its own name
  local p i
  for p in "$@"; do
    i=0
    until [[ "$(ps -p "$p" -o comm= 2>/dev/null)" == */libexec/* ]]; do
      [ $((i+=1)) -le 100 ] || { echo "test.sh: a stand-in did not come up within 5 seconds; nothing can be concluded" >&2; exit 2; }
      sleep 0.05
    done
  done
}
hold() { [ -e "$ST/hold" ] && echo hold || echo no-hold; }
adb_server() { [ -e "$SB/adb_running" ] && echo running || echo stopped; }
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok    $1"; else fail=$((fail+1)); echo "FAIL  $1   (want: $2, got: $3)"; fi; }
q() { "$@" >/dev/null 2>&1; }
calls() { grep -c -- "$1" "$SB/calls"; }
alive() { local p r=""; for p in "$@"; do kill -0 "$p" 2>/dev/null && r="$r alive" || r="$r gone"; done; echo "${r# }"; }

# ---- on, off, status -------------------------------------------------------------------
fresh
out="$(px on 2>&1)"; check "on starts one session"                           "1+1" "$(live)"
check "and reports the level that ffmpeg measured"                           "at -40 dB" "$(echo "$out" | grep -o 'at -[0-9]* dB')"
q px status; check "status reports on"                                       "0" "$?"
q px on;     check "a second on is refused"                                  "1" "$?"
check "and leaves the one session alone"                                     "1+1" "$(live)"
q px off; sleep 0.3; check "off stops it"                                    "0+0" "$(live)"
q px status; check "status then reports off"                                 "1" "$?"
q px off;    check "off with nothing running succeeds"                       "0" "$?"
q px on;     check "on works again after off"                                "1+1" "$(live)"
q px off

fresh   # scrcpy exits at once; an unknown audio device
: >"$SB/scrcpy_fails"; q px on; rc=$?; sleep 0.3
check "a scrcpy that exits at once makes on fail"                            "1" "$rc"
check "and nothing is left running or recorded"                              "0+0 0" "$(live) $(ls "$ST" 2>/dev/null | grep -c -E '^(pids|audio.fifo)$')"
rm -f "$SB/scrcpy_fails"; PHONEMIC_DEVICE="No Such Device" px on >/dev/null 2>&1
check "an unknown audio device makes on fail"                                "1 0+0" "$? $(live)"

# ---- off means off, whatever else is going on (AUDIT.md A-002, A-003) --------------------
fresh   # off is typed while a start is still waiting for adb
ADB_START_DELAY=1.5 px on >/dev/null 2>&1 & bg=$!
sleep 0.5; q px off; wait $bg; sleep 0.3
check "off, typed while a start is under way, leaves nothing live"           "0+0" "$(live)"

fresh   # two starts overlap (the autostart check and a manual on)
ADB_START_DELAY=1.0 px on >/dev/null 2>&1 & b1=$!
ADB_START_DELAY=1.3 px on >/dev/null 2>&1 & b2=$!
wait $b1 $b2; sleep 0.3
check "two overlapping starts give exactly one session"                      "1+1" "$(live)"
q px off; sleep 0.3
check "and off after that leaves nothing live"                               "0+0" "$(live)"

fresh   # off is typed while a start is already streaming and still checking its level
LEVEL_DELAY=2 px on >"$SB/on.out" 2>&1 & bg=$!
while [ ! -e "$ST/pids" ] && kill -0 $bg 2>/dev/null; do sleep 0.05; done
t0=$(date +%s); q px off; rc_off=$?; t1=$(date +%s); wait $bg; rc_on=$?; sleep 0.3
check "off during a start that is already streaming leaves nothing live"     "0 0+0" "$rc_off $(live)"
check "and that start gives up instead of reporting success"                 "1 1" "$rc_on $(grep -c "phonemic: stopped: 'phonemic off' was given" "$SB/on.out")"
check "and off does not wait long for it"                                    "fast" "$([ $((t1 - t0)) -le 6 ] && echo fast || echo "slow: $((t1 - t0)) s")"

fresh   # an off that could not wait its turn removed the record without finding anything to stop
LEVEL_DELAY=2 px on >/dev/null 2>&1 & bg=$!
while [ ! -e "$ST/pids" ] && kill -0 $bg 2>/dev/null; do sleep 0.05; done
: >"$ST/stop"; rm -f "$ST/pids"
wait $bg; rc_on=$?; sleep 0.3
check "a start whose record was removed under it still stops what it launched" "1 0+0" "$rc_on $(live)"

for mode in "" nolock; do   # an autostart pass lands while a manual off is still stopping a slow scrcpy
  fresh; : >"$SB/scrcpy_slow_exit"; [ -n "$mode" ] && no_lockf
  q px autostart on; q px on
  ADB_KILL_DELAY=1 px off >/dev/null 2>&1 & bg=$!
  sleep 0.4; tick; wait $bg; sleep 1.6
  check "an autostart pass during a manual off does not restart the mic${mode:+ (without lockf)}" "0+0" "$(live)"
done

fresh   # on, then off, typed while an autostart pass is in the middle of a start
q px autostart on
ADB_START_DELAY=3 px watch >/dev/null 2>&1 & w=$!
sleep 1; px on >/dev/null 2>&1 & o=$!
sleep 0.5; q px off
wait $w $o; sleep 0.3
check "on then off, typed during an autostart start, leaves nothing live"    "0+0" "$(live)"
tick; sleep 0.5
check "and the next autostart pass leaves the mic off"                       "0+0 hold" "$(live) $(hold)"
rm -f "$SB/phone_present"; tick; touch "$SB/phone_present"; tick; sleep 0.3
check "until the phone is unplugged and plugged in again"                    "1+1" "$(live)"
q px off

fresh   # nothing a start leaves behind (scrcpy, ffmpeg, the adb daemon) may keep the lock
q px on
check "the lock is free again once on has returned"                          "0" "$(/usr/bin/lockf -s -t 0 "$ST/lock" /usr/bin/true; echo $?)"
t0=$(date +%s); q px off; t1=$(date +%s)
check "so the next command does not have to wait"                            "fast" "$([ $((t1 - t0)) -le 5 ] && echo fast || echo "slow: $((t1 - t0)) s")"
check "and the lock flag was not handed on to scrcpy, ffmpeg or adb"         "0" "$(calls LEAK)"

fresh; no_lockf
q px on;  check "without lockf, on works"                                    "1+1" "$(live)"
q px off; sleep 0.3; check "without lockf, off works"                        "0+0" "$(live)"

# ---- the state survives what macOS does to temp folders (A-001, A-009) -------------------
fresh   # a manual off, then a restart with the phone still plugged in
q px autostart on; q px on; q px off; sleep 0.3
empty_tmp; tick; sleep 0.3
check "autostart still honours a manual off after the temp folder was emptied" "0+0" "$(live)"

fresh   # the temp folder is cleaned while the mic is on
q px on; empty_tmp
q px status; check "status still says on after the temp folder was emptied"  "0" "$?"
q px off; sleep 0.3
check "and off still stops the mic"                                          "0+0" "$(live)"

fresh   # after a restart the record is still there and its processes are not
q px on; reap; rm -f "$SB/adb_running"
q px status; check "a record whose processes are gone does not read as on"   "1" "$?"
q px on;     check "and on starts afresh"                                    "0 1+1" "$? $(live)"
q px off

fresh   # the recorded process ids now belong to somebody else's scrcpy and ffmpeg
other scrcpy --record=/elsewhere/screen.mkv; o1=$!
other ffmpeg -i /elsewhere/in.wav -f audiotoolbox -audio_device_index 0 -; o2=$!
named $o1 $o2; mkdir -p "$ST"; echo "$o1 $o2 0 Camo Microphone" >"$ST/pids"
q px status; check "another scrcpy and ffmpeg at the recorded ids do not read as on" "1" "$?"
q px off;    check "and off leaves them alone"                               "alive alive" "$(alive $o1 $o2)"

fresh   # a home folder with an accented letter in its name; launchd runs its checks with no language set
H="$SB/Zo$(printf '\303\251')"; mkdir -p "$H"
hx() { env -i HOME="$H" SB="$SB" PATH=/usr/bin:/bin "$SB/phonemic" "$@"; }
q hx on;     check "on works when the home folder's name has an accented letter" "0 1+1" "$? $(live)"
q hx status; check "status sees that session"                                "0" "$?"
q hx off; sleep 0.3; check "and off stops it"                                "0+0" "$(live)"

fresh   # the shell that types off spells the same home folder differently
q px on
q env -i HOME="$SB/home/" SB="$SB" PATH=/usr/bin:/bin "$SB/phonemic" off; sleep 0.3
check "off finds the session when HOME is spelled with a slash at the end"   "0+0" "$(live)"

fresh   # the adb server belongs to whoever started it
q px on;  check "on starts the adb server when none is running"              "running" "$(adb_server)"
q px off; check "and off stops the adb server that phonemic started"         "stopped" "$(adb_server)"
: >"$SB/adb_running"; q px on; q px off
check "an adb server that was already running is left running"               "running" "$(adb_server)"

# ---- updating from a version that kept its state in the temp folder (A-001) --------------
before_the_move() {  # a session as such a version left it: record and pipe in the temp folder; $1 = 1 if it started adb
  mkdir -p "$OLD"; mkfifo "$OLD/audio.fifo"
  other ffmpeg -hide_banner -nostdin -f wav -i "$OLD/audio.fifo" -f audiotoolbox -audio_device_index 1 -; lf=$!
  other scrcpy -d --no-video --no-window --record-format=wav --record="$OLD/audio.fifo"; ls=$!
  named $ls $lf; echo "$ls $lf ${1:-0} Camo Microphone" >"$OLD/pids"
}
fresh; before_the_move
out="$(px status 2>&1)"; sleep 0.3
check "a session from before the move is stopped by the first command after the update" "gone gone" "$(alive $ls $lf)"
check "and the command says so"                                              "1" "$(echo "$out" | grep -c 'stopped the session that an older version had started')"

fresh; before_the_move; rm -rf "$OLD"   # macOS cleaned the temp folder under that session: no record, no folder
q px status; sleep 0.3
check "it is stopped even when its record is gone"                           "gone gone" "$(alive $ls $lf)"

fresh; q px on   # an old record that names something other than an old session
read -r s f _ <"$ST/pids"; mkdir -p "$OLD"; echo "$s $f 0 Camo Microphone" >"$OLD/pids"
q px status; check "an old record that names the new session does not stop it" "0 1+1" "$? $(live)"
q px off
fresh
other scrcpy --record=/elsewhere/screen.mkv; o1=$!
other ffmpeg -i /elsewhere/in.wav -f audiotoolbox -audio_device_index 0 -; o2=$!
named $o1 $o2; mkdir -p "$OLD"; echo "$o1 $o2 0 Camo Microphone" >"$OLD/pids"
q px status; check "nor somebody else's scrcpy and ffmpeg"                   "alive alive" "$(alive $o1 $o2)"

fresh; q px autostart on; before_the_move
tick; sleep 0.3
check "with autostart on, the old session is replaced by one the new version knows" "gone gone 1+1" "$(alive $ls $lf) $(live)"
q px off; sleep 0.3
check "and off stops that one"                                               "0+0" "$(live)"

fresh; q px autostart on; mkdir -p "$OLD"; touch "$OLD/hold"
tick; sleep 0.3
check "a manual off from before the update still holds after it"             "0+0 hold" "$(live) $(hold)"

fresh; q px autostart on; before_the_move 1   # on, then off, typed while the old session's adb server is slow to stop
ADB_KILL_DELAY=2 px on >/dev/null 2>&1 & bg=$!
sleep 0.5; q px off; wait $bg; sleep 0.3; tick; sleep 0.3
check "on then off, typed while an old session is being stopped, ends with the mic off" "0+0 hold" "$(live) $(hold)"

# ---- autostart (A-007, A-013) --------------------------------------------------------------
fresh
q px autostart on
tick; sleep 0.3; check "autostart starts the mic when the phone is there"    "1+1" "$(live)"
q px off; sleep 0.3; tick; sleep 0.3
check "after a manual off it stays off"                                      "0+0" "$(live)"
rm -f "$SB/phone_present"; tick; touch "$SB/phone_present"; tick; sleep 0.3
check "unplugged and plugged in again, it starts again"                      "1+1" "$(live)"
reap; rm -f "$SB/phone_present"; tick; sleep 0.3      # the cable is pulled: the processes die
check "after the session died, the next pass cleans up the record"           "0" "$(ls "$ST" | grep -c -E '^(pids|audio.fifo)$')"
touch "$SB/phone_present"; tick; sleep 0.3
check "and the next plug-in starts it again"                                 "1+1" "$(live)"
q px off

fresh   # autostart must use the device and source that were set, as on does
PHONEMIC_DEVICE="BlackHole 2ch" PHONEMIC_SOURCE=mic px autostart on >/dev/null 2>&1
tick; sleep 0.3
check "autostart streams into the configured device"                         "BlackHole 2ch" "$(cut -d' ' -f4- "$ST/pids" 2>/dev/null)"
check "with the configured audio source"                                     "1" "$(calls 'audio-source=mic ')"
check "and never the default one"                                            "0" "$(calls 'audio-source=mic-voice-recognition')"
q px off

fresh   # odd characters in the device name
PHONEMIC_DEVICE='Tom & "Jerry" <2ch>' px autostart on >/dev/null 2>&1
check "the agent file is valid with & \" < > in the device name"             "0" "$(plutil -lint "$PLIST" >/dev/null 2>&1; echo $?)"
check "and carries the name unchanged"                                       'Tom & "Jerry" <2ch>' "$(agent EnvironmentVariables:PHONEMIC_DEVICE)"

fresh   # the script kept in a folder whose name has & and < in it
mkdir -p "$SB/R&D <lab>"; cp "$SB/phonemic" "$SB/R&D <lab>/phonemic"
q env -i HOME="$SB/home" SB="$SB" PATH=/usr/bin:/bin "$SB/R&D <lab>/phonemic" autostart on
check "the agent file is valid when the script's path has & or < in it"      "0" "$(plutil -lint "$PLIST" >/dev/null 2>&1; echo $?)"
check "and points at the script"                                             "$SB/R&D <lab>/phonemic" "$(agent ProgramArguments:0)"

# ---- off --debug-off (A-005) -----------------------------------------------------------------
fresh
q px on; px off --debug-of >/dev/null 2>&1; rc=$?; sleep 0.3
check "off with a mistyped option is reported as an error"                   "nonzero" "$([ $rc -ne 0 ] && echo nonzero || echo zero)"
check "the mic is stopped all the same"                                      "0+0" "$(live)"
check "and the phone's debugging setting was not touched"                    "0" "$(calls adb_enabled)"

fresh
q px on; px off --debug-off >/dev/null 2>&1; rc=$?
check "off --debug-off succeeds when the phone answers"                      "0" "$rc"
check "and it did send the setting"                                          "1" "$(calls adb_enabled)"

fresh
q px on; rm -f "$SB/phone_present"; px off --debug-off >/dev/null 2>&1; rc=$?; sleep 0.3
check "off --debug-off fails loudly when the phone cannot be reached"        "nonzero" "$([ $rc -ne 0 ] && echo nonzero || echo zero)"
check "and still stops the mic"                                              "0+0" "$(live)"

# ---- how the tools are driven (A-006, A-011, A-012, A-015, A-018) ---------------------------
fresh
q px on
check "ffmpeg plays with its progress output switched off"                   "1" "$(grep -- ' -i .*audio.fifo' "$SB/calls" | grep -c -- '-nostats')"
check "scrcpy runs with its control channel switched off"                    "1" "$(grep -- '--record=' "$SB/calls" | grep -c -- ' --no-control ')"
q px off

fresh   # for a moment after its launch, the new process is not yet called scrcpy
printf '#!/bin/bash\nsleep 0.3\nexec /usr/bin/nohup "$@"\n' >"$BIN/nohup"; chmod +x "$BIN/nohup"
# The real level check takes two seconds. The stand-in's must not be over before the late scrcpy is up.
LEVEL_DELAY=0.5 px on >/dev/null 2>&1; check "a start survives the moment before scrcpy has its name" "0" "$?"
sleep 0.5; check "and the session is there"                                  "1+1" "$(live)"
q px off

fresh   # the list of audio devices changes while the start waits for the phone
printf '%s\n' "Camo Microphone" "BlackHole 2ch" >"$SB/devices_once_adb_started"
q px on; check "a start survives a change in the device list while it waits for the phone" "0" "$?"
check "and the mic plays into the device that was asked for"                 "Camo Microphone" "$(cat "$SB/playing_into" 2>/dev/null)"
q px off

fresh   # the list changes after ffmpeg was given its position, while another app feeds the named device
: >"$SB/other_source_feeds"
printf '%s\n' "Camo Microphone" "BlackHole 2ch" >"$SB/devices_once_player_started"
PLAYER_OPEN_DELAY=0.3 LEVEL_DELAY=1 px on >/dev/null 2>&1; rc=$?; sleep 0.5
check "on does not report success after the device has moved in the list"    "1 0+0" "$rc $(live)"

fresh   # scrcpy gives up a moment after starting, while another app feeds the named device
: >"$SB/other_source_feeds"; : >"$SB/scrcpy_dies_soon"
LEVEL_DELAY=1 px on >/dev/null 2>&1; rc=$?; sleep 0.3
check "on does not call the mic live when scrcpy has already died"           "1 0+0" "$rc $(live)"

# ---- the waits of 10 and 30 seconds ------------------------------------------------------------
if [ "$SLOW" = slow ]; then
  fresh   # a start is stuck for longer than off is willing to wait, and wakes up afterwards
  ADB_START_DELAY=33 px on >/dev/null 2>&1 & bg=$!
  sleep 1; t0=$(date +%s); q px off; rc_off=$?; t1=$(date +%s)
  check "off gives its answer after about 10 seconds when a start is stuck"  "0 yes" "$rc_off $([ $((t1 - t0)) -ge 9 ] && [ $((t1 - t0)) -le 14 ] && echo yes || echo "no: $((t1 - t0)) s")"
  wait $bg; rc_on=$?; sleep 0.5
  check "and the stuck start does not go live when it wakes up"              "1 0+0" "$rc_on $(live)"

  fresh   # something holds the lock and never lets go
  q px autostart on; q px on
  /usr/bin/lockf -sk -t 0 "$ST/lock" /bin/sleep 120 & holder=$!
  sleep 0.3
  t0=$(date +%s); tick; rc=$?; t1=$(date +%s)
  check "an autostart pass that finds the lock taken returns at once"        "0 fast" "$rc $([ $((t1 - t0)) -le 3 ] && echo fast || echo slow)"
  q px off; sleep 0.3
  check "off stops the mic even when it cannot get the lock"                 "0+0" "$(live)"
  q px on; check "on refuses to start while it cannot get the lock"          "1 0+0" "$? $(live)"
  kill "$holder" 2>/dev/null; holder=""
fi

check "phonemic asked the system nothing that the stand-ins do not expect"   "0" "$(cat "$T/unexpected" 2>/dev/null | wc -l | tr -d ' ')"
echo "---- $pass passed, $fail failed"
[ "$fail" -eq 0 ]
