import std/[unittest, os, json, strutils, tempfiles]
import ../[host_observer, system_metrics]

let dir = createTempDir("vps-host-observe-", "")
let log = dir / HostObservationLog
let procRoot = dir / "fixture"
createDir(procRoot)

proc rows(path: string): seq[JsonNode] =
  if fileExists(path):
    for line in lines(path): result.add(parseJson(line))

suite "host observation at supervisor entry point":
  test "actual numeric readings only and zero swap valid":
    writeFile(procRoot / "meminfo", "MemTotal: 1024000 kB\nMemAvailable: 256000 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\nPrivateLabel: private-data\n")
    writeFile(procRoot / "loadavg", "0.12 0.23 0.34 1/100 42\n")
    let m = collectObservedSystemMetrics(log, procRoot)
    check m.ramValid and m.swapValid and m.loadValid
    let data = rows(log)
    require data.len == 1
    check data[0]["ram_percent"].getInt == 75
    check data[0]["ram_available_mb"].getInt == 250
    check data[0]["ram_total_mb"].getInt == 1000
    check data[0]["swap_total_mb"].getInt == 0
    check data[0]["load"][2].getFloat == 0.34
    check data[0]["action_applied"].getBool == false
    check data[0]["reward"].kind == JNull
    check "private-data" notin readFile(log)

  test "new sample retains previous history, absent metrics are null":
    removeFile(procRoot / "meminfo")
    removeFile(procRoot / "loadavg")
    let m = collectObservedSystemMetrics(log, procRoot)
    check not m.ramValid and not m.swapValid and not m.loadValid
    let data = rows(log)
    require data.len == 2
    for k in ["ram_percent","ram_available_mb","ram_total_mb","swap_total_mb","swap_used_mb","load","reward"]:
      check data[1][k].kind == JNull

  test "real local proc is measured, not the VPS":
    when defined(linux):
      let path = dir / "local.jsonl"
      let m = collectObservedSystemMetrics(path)
      let data = rows(path)
      require data.len == 1
      check m.ramValid and m.ramTotalMb > 0
      check data[0]["ram_total_mb"].getInt == m.ramTotalMb.int
      check data[0]["reward"].kind == JNull

  test "full log not truncated; observation returns metrics":
    let path = dir / "full"
    writeFile(path, repeat("x", HostObservationLimit))
    discard collectObservedSystemMetrics(path, procRoot)
    check getFileSize(path) == HostObservationLimit

  test "unavailable log does not interfere with reading":
    let path = dir / "folder"
    createDir(path)
    discard collectObservedSystemMetrics(path, procRoot)
    check dirExists(path)

  test "existing symlink not followed":
    when defined(posix):
      let target = dir / "target"
      let path = dir / "link"
      writeFile(target, "unchanged")
      createSymlink(target, path)
      discard collectObservedSystemMetrics(path, procRoot)
      check readFile(target) == "unchanged"

removeDir(dir)
