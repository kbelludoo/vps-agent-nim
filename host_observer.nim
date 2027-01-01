## Local, host-only measurements. No fleet data, actions, or reward.
import std/[json, os, strutils, times]
import system_metrics

const HostObservationLog* = "mini_ia.observations.jsonl"
const HostObservationLimit* = 16 * 1024 * 1024

proc observation*(m: SystemMetrics): JsonNode =
  var load = newJNull()
  if m.loadValid:
    let values = m.load.split(", ")
    if values.len == 3:
      try:
        let parsed = [parseFloat(values[0]), parseFloat(values[1]), parseFloat(values[2])]
        load = %parsed
      except ValueError:
        discard
  %*{
    "schema": 1, "project": "vps-agent-nim", "event": "host_observation",
    "ts": epochTime(), "ram_percent": (if m.ramValid: %m.ramPercent else: newJNull()),
    "ram_available_mb": (if m.ramValid: %m.ramAvailableMb else: newJNull()),
    "ram_total_mb": (if m.ramValid: %m.ramTotalMb else: newJNull()),
    "swap_total_mb": (if m.swapValid: %m.swapTotalMb else: newJNull()),
    "swap_used_mb": (if m.swapValid: %m.swapUsedMb else: newJNull()),
    "load": load, "action_applied": false, "reward": newJNull()
  }

proc recordHostObservation*(m: SystemMetrics, path = HostObservationLog) =
  if path.len == 0: return
  let line = $observation(m) & "\n"
  try:
    if symlinkExists(path) or dirExists(path): return
    let size = if fileExists(path): getFileSize(path) else: 0
    if size > HostObservationLimit - line.len: return
    var f: File
    if open(f, path, fmAppend):
      defer: f.close()
      f.write(line)
  except IOError, OSError:
    discard

proc collectObservedSystemMetrics*(logPath = HostObservationLog,
                                  procRoot = ""): SystemMetrics =
  ## Same entry point in the supervisor and isolated tests. A missing
  ## reading remains null, never converted into a successful sample.
  result = if procRoot.len > 0: collectSystemMetricsFrom(procRoot)
           else: collectSystemMetrics()
  recordHostObservation(result, logPath)
