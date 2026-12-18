#!/usr/bin/env bash
# Check that a controller-only library (cargo feature `host` off) carries no host code.
#
# Usage: check_controller_symbols.sh <controller library> [full library]
#
# The controller build connects to and controls other devices only, so nothing that accepts
# incoming sessions, captures this screen or injects input on this machine may be compiled in.
# Pass the full library as well to confirm the pattern still finds that code where it belongs:
# a renamed module would otherwise make this check pass without checking anything.
set -euo pipefail

controller=${1:?usage: $0 <controller library> [full library]}
full=${2:-}

host_code='librustdesk::(server::(video_service|input_service|connection|display_service|clipboard_service|terminal_service|portable_service|printer_service|uinput|wayland|rdp_input)|lan_server::LanServer|ui_cm_interface|web_gateway|whiteboard|host_permissions|privacy_mode::|virtual_display_manager|lan_protocol::server_handshake|lan_mdns::start_publisher)'
# The client side the controller does ship; if these vanish the library is stripped or broken.
client_code='librustdesk::(client::|ui_session_interface::)'

symbols() {
  nm -C --defined-only "$1" 2>/dev/null || nm -C "$1"
}

count() {
  symbols "$1" | grep -Ec "$2" || true
}

if [ "$(count "$controller" "$client_code")" -eq 0 ]; then
  echo "error: no client symbols in $controller; was it stripped?" >&2
  exit 1
fi

leaked=$(count "$controller" "$host_code")
if [ "$leaked" -ne 0 ]; then
  echo "error: $controller carries $leaked host symbols, for example:" >&2
  symbols "$controller" | grep -E "$host_code" | head -20 >&2
  exit 1
fi

if [ -n "$full" ]; then
  present=$(count "$full" "$host_code")
  if [ "$present" -eq 0 ]; then
    echo "error: the host pattern matches nothing in $full either; update it" >&2
    exit 1
  fi
  echo "full library: $present host symbols"
fi
echo "controller library: no host symbols"
