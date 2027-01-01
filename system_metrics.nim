import std/[json, os, strutils, math]

type
  SystemMetrics* = object
    uptime*: string
    load*: string
    ramTotalMb*: uint64
    ramUsedMb*: uint64
    ramAvailableMb*: uint64
    ramPercent*: int
    swapTotalMb*: uint64
    swapUsedMb*: uint64
    ramValid*, swapValid*, loadValid*, uptimeValid*: bool

proc defaultSystemMetrics*(): SystemMetrics =
  # Missing telemetry is not a synthetic VPS.
  result.uptime = "desconhecido"
  result.load = "desconhecido"

proc fieldKb(content, key: string): tuple[valid: bool, value: uint64] =
  var seen = false
  for line in content.splitLines():
    let parts = line.splitWhitespace()
    if parts.len == 0 or parts[0] != key: continue
    # Require a unique, well-formed Linux meminfo field in kB.
    if seen or parts.len != 3 or parts[2] != "kB":
      return (false, 0'u64)
    seen = true
    for c in parts[1]:
      if c notin '0'..'9': return (false, 0'u64)
    try:
      result = (true, parseBiggestUInt(parts[1]).uint64)
    except CatchableError:
      return (false, 0'u64)

proc readMetric(path: string): string =
  try: result = readFile(path)
  except CatchableError: discard

proc validNonnegative(n: float): bool =
  # Comparisons reject NaN; explicitly reject positive infinity.
  n >= 0.0 and n != Inf

proc collectSystemMetricsFrom*(procRoot: string): SystemMetrics =
  ## Path injection permits deterministic tests without touching the real VPS.
  result = defaultSystemMetrics()
  let mem = readMetric(procRoot / "meminfo")
  let total = fieldKb(mem, "MemTotal:")
  let avail = fieldKb(mem, "MemAvailable:")
  let swapTotal = fieldKb(mem, "SwapTotal:")
  let swapFree = fieldKb(mem, "SwapFree:")
  if total.valid and avail.valid and total.value > 0 and avail.value <= total.value:
    let used = total.value - avail.value
    result.ramTotalMb = total.value div 1024
    result.ramAvailableMb = avail.value div 1024
    result.ramUsedMb = used div 1024
    result.ramPercent = int((used.float / total.value.float) * 100.0)
    result.ramValid = true
  if swapTotal.valid and swapFree.valid and swapFree.value <= swapTotal.value:
    result.swapTotalMb = swapTotal.value div 1024
    result.swapUsedMb = (swapTotal.value - swapFree.value) div 1024
    result.swapValid = true

  let load = readMetric(procRoot / "loadavg").splitWhitespace()
  if load.len >= 3:
    try:
      if validNonnegative(parseFloat(load[0])) and
          validNonnegative(parseFloat(load[1])) and
          validNonnegative(parseFloat(load[2])):
        result.load = load[0] & ", " & load[1] & ", " & load[2]
        result.loadValid = true
    except CatchableError: discard

  let uptime = readMetric(procRoot / "uptime").splitWhitespace()
  if uptime.len >= 1:
    try:
      let seconds = parseFloat(uptime[0])
      if validNonnegative(seconds) and seconds < high(int64).float:
        let totalSec = int64(seconds)
        result.uptime = $(totalSec div 3600) & "h " & $((totalSec mod 3600) div 60) & "m"
        result.uptimeValid = true
    except CatchableError: discard

proc collectSystemMetrics*(): SystemMetrics =
  when defined(linux):
    result = collectSystemMetricsFrom("/proc")
  else:
    result = defaultSystemMetrics()

proc ramSummary*(m: SystemMetrics): string =
  if m.ramValid:
    $m.ramUsedMb & " MB / " & $m.ramTotalMb & " MB (" & $m.ramPercent & "%)"
  else:
    "desconhecido"

proc swapSummary*(m: SystemMetrics): string =
  if m.swapValid:
    $m.swapUsedMb & " MB / " & $m.swapTotalMb & " MB"
  else:
    "desconhecido"

proc toJson*(m: SystemMetrics): JsonNode =
  ## Preserve existing JSON keys; numeric zero is a placeholder only when
  ## the associated validity flag is false.
  result = %*{
    "uptime": m.uptime,
    "load": m.load,
    "ram_total_mb": m.ramTotalMb,
    "ram_used_mb": m.ramUsedMb,
    "ram_available_mb": m.ramAvailableMb,
    "ram_percent": m.ramPercent,
    "swap_total_mb": m.swapTotalMb,
    "swap_used_mb": m.swapUsedMb,
    "ram_valid": m.ramValid,
    "swap_valid": m.swapValid,
    "load_valid": m.loadValid,
    "uptime_valid": m.uptimeValid
  }
