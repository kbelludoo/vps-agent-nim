import std/json
when defined(posix):
  import std/[os, strutils]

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

proc defaultSystemMetrics*(): SystemMetrics =
  result.uptime = "0h 0m"
  result.load = "0.05, 0.10, 0.08"
  result.ramTotalMb = 1024
  result.ramUsedMb = 256
  result.ramAvailableMb = 768
  result.ramPercent = 25
  result.swapTotalMb = 2048
  result.swapUsedMb = 0

proc collectSystemMetrics*(): SystemMetrics =
  result = defaultSystemMetrics()

  when defined(posix):
    # 1. Meminfo
    if fileExists("/proc/meminfo"):
      try:
        let lines = readFile("/proc/meminfo").splitLines()
        var totalKb, availKb, swapTotalKb, swapFreeKb: uint64 = 0
        for line in lines:
          let parts = line.splitWhitespace()
          if parts.len >= 2:
            let val = try: parseBiggestUInt(parts[1]) except CatchableError: 0'u64
            case parts[0]
            of "MemTotal:": totalKb = val
            of "MemAvailable:": availKb = val
            of "SwapTotal:": swapTotalKb = val
            of "SwapFree:": swapFreeKb = val
            else: discard

        if totalKb > 0:
          let totalMb = totalKb div 1024
          let availMb = availKb div 1024
          let usedMb = if totalMb > availMb: totalMb - availMb else: 0'u64
          result.ramTotalMb = totalMb
          result.ramAvailableMb = availMb
          result.ramUsedMb = usedMb
          result.ramPercent = int((usedMb.float / totalMb.float) * 100.0)

        if swapTotalKb > 0:
          result.swapTotalMb = swapTotalKb div 1024
          let freeMb = swapFreeKb div 1024
          result.swapUsedMb = if result.swapTotalMb > freeMb: result.swapTotalMb - freeMb else: 0'u64
      except CatchableError:
        discard

    # 2. Load average
    if fileExists("/proc/loadavg"):
      try:
        let content = readFile("/proc/loadavg").strip()
        let parts = content.splitWhitespace()
        if parts.len >= 3:
          result.load = parts[0] & ", " & parts[1] & ", " & parts[2]
      except CatchableError:
        discard

    # 3. Uptime
    if fileExists("/proc/uptime"):
      try:
        let content = readFile("/proc/uptime").strip()
        let parts = content.splitWhitespace()
        if parts.len >= 1:
          let sec = try: parseFloat(parts[0]) except CatchableError: 0.0
          let totalSec = int(sec)
          let hours = totalSec div 3600
          let mins = (totalSec mod 3600) div 60
          result.uptime = $hours & "h " & $mins & "m"
      except CatchableError:
        discard

proc toJson*(m: SystemMetrics): JsonNode =
  result = %*{
    "uptime": m.uptime,
    "load": m.load,
    "ram_total_mb": m.ramTotalMb,
    "ram_used_mb": m.ramUsedMb,
    "ram_available_mb": m.ramAvailableMb,
    "ram_percent": m.ramPercent,
    "swap_total_mb": m.swapTotalMb,
    "swap_used_mb": m.swapUsedMb
  }
