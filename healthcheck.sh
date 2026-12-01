#!/usr/bin/env bash
# Read-only health check for this Brev launchable. It never installs, changes or stops anything.
#   healthcheck.sh preflight   machine facts + warnings, printed at the start of setup
#   healthcheck.sh selfcheck   what attendees will touch; ends with one READY / NOT READY line
# Run it any time on a node:  ~/healthcheck.sh
set -u
MODE=${1:-selfcheck}
FAILS=(); WARNS=()
ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf '  WARN  %s\n' "$*"; WARNS+=("$*"); }
bad()  { printf '  FAIL  %s\n' "$*"; FAILS+=("$*"); }
have() { command -v "$1" >/dev/null 2>&1; }
http() { curl -s -m 5 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null; }
dk()   { docker "$@" 2>/dev/null || sudo -n docker "$@" 2>/dev/null; }   # docker group may not apply to this shell yet
gpu_mib() { nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null | head -1; }

preflight_common() {  # $1 = min GPU MiB (warn below), $2 = min free GB on / (warn below), $3 = 1 if a desktop is needed
  echo "== preflight: $KIT  $(date -u +%FT%TZ)"
  echo "  machine   $(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo '?') / $(cat /sys/class/dmi/id/product_name 2>/dev/null || echo '?') / host $(hostname) / user $(id -un)"
  echo "  os        $( (. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}") ) / kernel $(uname -r)"
  echo "  cpu, ram  $(nproc) cores / $(free -g | awk '/Mem:/{print $2}') GiB"
  local free_gb; free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
  echo "  disk      ${free_gb} GB free on / ($(df -h --output=size / | tail -1 | tr -d ' ') total)"
  [ "${free_gb:-0}" -lt "$2" ] && warn "only ${free_gb} GB free on /; this kit wants about $2 GB"
  if have nvidia-smi && nvidia-smi >/dev/null 2>&1; then
    local n name mib drv cuda owner
    n=$(nvidia-smi --query-gpu=name --format=csv,noheader | wc -l); name=$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)
    mib=$(gpu_mib); drv=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)
    cuda=$(nvidia-smi | grep -oE 'CUDA Version: [0-9.]+' | grep -oE '[0-9.]+$')
    owner=$(dpkg -S "$(readlink -f "$(command -v nvidia-smi)")" 2>/dev/null | head -1 | cut -d: -f1)
    echo "  gpu       ${n} x ${name}, ${mib} MiB"
    echo "  driver    ${drv} (CUDA ${cuda:-?}), installed from: ${owner:-NVIDIA .run installer / not an apt package}"
    [ "${mib:-0}" -lt "$1" ] && warn "GPU has ${mib} MiB; this kit was verified with at least $1 MiB"
  else
    warn "nvidia-smi is missing or not working: no usable GPU driver"
  fi
  if have docker; then
    echo "  docker    $(dk version --format '{{.Server.Version}}' || echo '?'), nvidia runtime: $(dk info 2>/dev/null | grep -q 'Runtimes:.*nvidia' && echo yes || echo NOT REPORTED)"
  else echo "  docker    not installed"; fi
  echo "  toolchain gcc: $(have gcc && gcc -dumpversion || echo missing) | Xorg: $(have Xorg && echo present || echo missing) | NVIDIA X driver: $(ls /usr/lib/x86_64-linux-gnu/nvidia/xorg/nvidia_drv.so /usr/lib/xorg/modules/drivers/nvidia_drv.so 2>/dev/null | head -1 | grep -q . && echo present || echo missing) | python3: $(python3 -V 2>&1 | cut -d' ' -f2) | uv: $(have uv && uv --version | cut -d' ' -f2 || ls "$HOME/.local/bin/uv" >/dev/null 2>&1 && echo present || echo missing)"
  if [ "$3" = 1 ]; then have Xorg || echo "  note      no X server yet; setup installs it for the browser desktop"; fi
  local c; c=$(curl -s -m 8 -o /dev/null -w '%{http_code}' https://huggingface.co 2>/dev/null); echo "  network   huggingface.co http ${c:-none} | github.com http $(curl -s -m 8 -o /dev/null -w '%{http_code}' https://github.com 2>/dev/null)"
  [ ${#WARNS[@]} -eq 0 ] && echo "  preflight: no warnings" || echo "  preflight: ${#WARNS[@]} warning(s) above (setup continues)"
}
check_desktop() {  # noVNC + GPU rendering on :0
  [ "$(http http://localhost:6080/vnc.html)" = 200 ] && ok "browser desktop answers on port 6080" || bad "browser desktop (noVNC, port 6080) is not answering; try ~/start-desktop.sh, see journalctl -u gpu-desktop"
  local r; r=$(DISPLAY=:0 glxinfo -B 2>/dev/null | grep -i 'OpenGL renderer' | cut -d: -f2-)
  case "$r" in *NVIDIA*) ok "desktop renders on the GPU:$r" ;; "") bad "no X display on :0 (Xorg not running)" ;; *) bad "desktop is NOT rendering on the NVIDIA GPU:$r" ;; esac
}
verdict() {
  echo
  if [ ${#FAILS[@]} -eq 0 ]; then
    [ ${#WARNS[@]} -eq 0 ] && echo "READY: $KIT (all checks passed)" || { echo "READY: $KIT, with ${#WARNS[@]} warning(s):"; printf '   - %s\n' "${WARNS[@]}"; }
    return 0
  fi
  echo "NOT READY: $KIT, ${#FAILS[@]} problem(s):"; printf '   - %s\n' "${FAILS[@]}"
  [ ${#WARNS[@]} -gt 0 ] && { echo "  and ${#WARNS[@]} warning(s):"; printf '   - %s\n' "${WARNS[@]}"; }
  return 1
}
KIT="IsaacLab-Arena workshop"
if [ "$MODE" = preflight ]; then preflight_common 40000 150 1; exit 0; fi
echo "== self-check: $KIT  $(date -u +%FT%TZ)"
nvidia-smi >/dev/null 2>&1 && ok "GPU driver works ($(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader | head -1))" || bad "nvidia-smi does not work"
check_desktop
[ -d "$HOME/IsaacLab-Arena/.git" ] && ok "IsaacLab-Arena checkout present ($(git -C "$HOME/IsaacLab-Arena" rev-parse --abbrev-ref HEAD 2>/dev/null))" || bad "~/IsaacLab-Arena is missing"
if [ -n "$(dk images -q isaaclab_arena:latest)" ]; then
  out=$(dk run --rm --entrypoint /isaac-sim/python.sh isaaclab_arena:latest -c "import torch, torchvision, pandas, isaaclab_arena; print('torch', torch.__version__)" 2>&1 | tail -1)
  case "$out" in torch*) ok "Arena image imports torch, torchvision, pandas, isaaclab_arena ($out)" ;; *) bad "Arena image fails its import check: ${out:0:120}" ;; esac
  dk run --rm --gpus all --entrypoint nvidia-smi isaaclab_arena:latest -L >/dev/null 2>&1 && ok "containers can see the GPU" || bad "containers cannot see the GPU (nvidia container runtime)"
else
  warn "Arena image isaaclab_arena:latest is not built yet; the first ./docker/run_docker.sh will build it (30-60 min)"
fi
D=$HOME/datasets/isaaclab_arena/static_apple_tutorial; M=$HOME/models/isaaclab_arena/static_apple_tutorial/gn1x_tuned_static_apple
if [ -f "$HOME/demo_apple.sh" ] || [ -d "$D" ]; then   # G1 workflow staged
  ls "$D"/*.hdf5 >/dev/null 2>&1 && ok "G1 dataset present ($(du -sh "$D" 2>/dev/null | cut -f1))" || bad "G1 dataset missing under ~/datasets/isaaclab_arena/static_apple_tutorial"
  [ -n "$(ls -A "$M" 2>/dev/null)" ] && ok "pre-trained checkpoint present ($(du -sh "$M" 2>/dev/null | cut -f1))" || bad "pre-trained checkpoint missing: $M"
  ls -d "$HOME"/Isaac-GR00T/.venv/lib/python*/site-packages/torch >/dev/null 2>&1 && ok "Isaac-GR00T environment has torch" || bad "Isaac-GR00T environment is incomplete (~/Isaac-GR00T/.venv has no torch); the policy server cannot start"
  for f in demo_apple.sh run_gr00t_server.sh run_g1_apple_client.sh; do [ -x "$HOME/$f" ] || bad "helper ~/$f is missing"; done
  ls -d "$HOME"/.cache/huggingface/hub/models--nvidia--GR00T-N1.7-3B/snapshots/* >/dev/null 2>&1 && ok "GR00T N1.7 base model cached" || warn "GR00T N1.7 base model is not cached; the first server start downloads ~7 GB"
  ls -d "$HOME"/.cache/huggingface/hub/models--nvidia--Cosmos-Reason2-2B/snapshots/* >/dev/null 2>&1 && ok "gated backbone Cosmos-Reason2-2B cached" || warn "gated backbone Cosmos-Reason2-2B is not cached (no HF_TOKEN at launch, or licence not accepted); the policy server needs it"
  if ss -tln 2>/dev/null | grep -q ":5557 "; then pgrep -f run_gr00t_server.py >/dev/null && ok "GR00T server already running on 5557" || bad "port 5557 is taken by something that is not the GR00T server"; else ok "GR00T port 5557 is free"; fi
fi
fg=$(df -BG --output=avail / | tail -1 | tr -dc 0-9); [ "${fg:-0}" -ge 20 ] && ok "${fg} GB free on /" || warn "only ${fg} GB free on /"
verdict
