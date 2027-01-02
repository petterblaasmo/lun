#!/usr/bin/env bash
# Builds Lun for Windows with a .NET SDK of its own, kept in ~/.cache/lun-windows
# and fetched the first time. Nothing is installed on the PC.
set -euo pipefail
cd "$(dirname "$0")"
sdk="$HOME/.cache/lun-windows/dotnet"
if [ ! -x "$sdk/dotnet.exe" ]; then
  mkdir -p "$sdk"
  curl -fsSL https://dot.net/v1/dotnet-install.ps1 -o "$sdk/../dotnet-install.ps1"
  powershell -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$sdk/../dotnet-install.ps1")" \
    -Channel 10.0 -InstallDir "$(cygpath -w "$sdk")" -NoPath
fi
export DOTNET_ROOT="$(cygpath -w "$sdk")" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
"$sdk/dotnet.exe" build app -c Release -p:Platform=x64 "$@"
