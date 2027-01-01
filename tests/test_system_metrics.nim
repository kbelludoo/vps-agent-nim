import std/[unittest, os, tempfiles, json]
import ../system_metrics

proc fixture(meminfo = "", loadavg = "", uptime = ""): SystemMetrics =
  let dir = createTempDir("vps-metrics-", "")
  defer: removeDir(dir)
  if meminfo.len > 0: writeFile(dir / "meminfo", meminfo)
  if loadavg.len > 0: writeFile(dir / "loadavg", loadavg)
  if uptime.len > 0: writeFile(dir / "uptime", uptime)
  collectSystemMetricsFrom(dir)

suite "Métricas reais de /proc":
  test "swap desabilitado e válido não inventa 2GB":
    let m = fixture("MemTotal: 1024000 kB\nMemAvailable: 512000 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n")
    check m.ramTotalMb == 1000
    check m.ramPercent == 50
    check m.swapTotalMb == 0
    check m.swapUsedMb == 0

  test "ausência de MemAvailable não é RAM lotada":
    let m = fixture("MemTotal: 1024000 kB\n")
    check m.ramPercent == 0
    check m.ramTotalMb == 0

  test "arquivos ausentes não inventam valores":
    let m = fixture()
    check m.ramTotalMb == 0
    check m.swapTotalMb == 0
    check m.load == "desconhecido"
    check m.uptime == "desconhecido"

  test "valores inválidos não viram amostras normais":
    let m = fixture("MemTotal: 1024000 kB\nMemAvailable: ERR kB\nSwapTotal: 4096 kB\nSwapFree: 8192 kB\n", "-1 0 1 0/0 1", "-45.5 0")
    check m.ramPercent == 0
    check m.swapTotalMb == 0
    check m.load == "desconhecido"
    check m.uptime == "desconhecido"

  test "sub-MiB de RAM usa razão em KiB sem dividir por zero":
    let m = fixture("MemTotal: 999 kB\nMemAvailable: 499 kB\n")
    check m.ramPercent == 50

  test "amostra normal, uptime e carga":
    let m = fixture("MemTotal: 1048576 kB\nMemAvailable: 524288 kB\nSwapTotal: 2048 kB\nSwapFree: 1024 kB\n", "0.10 0.20 0.30 1/25 1", "7325.5 10")
    check m.ramTotalMb == 1024
    check m.ramAvailableMb == 512
    check m.ramUsedMb == 512
    check m.ramPercent == 50
    check m.swapTotalMb == 2
    check m.swapUsedMb == 1
    check m.load == "0.10, 0.20, 0.30"
    check m.uptime == "2h 2m"

suite "Disponibilidade e JSON":
  test "valores válidos zero e ausentes são distintos":
    let m = fixture("MemTotal: 1024 kB\nMemAvailable: 0 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n")
    check m.ramValid
    check m.swapValid
    check not m.loadValid
    check not m.uptimeValid
    check m.ramPercent == 100
    check m.toJson()["ram_valid"].getBool()
    check m.toJson()["swap_valid"].getBool()
    check not fixture().toJson()["ram_valid"].getBool()
    check fixture().ramSummary() == "desconhecido"
    check m.swapSummary() == "0 MB / 0 MB"

  test "unidade incorreta e amostras conflitantes":
    let m = fixture("MemTotal: 1024 bytes\nMemAvailable: 1 kB\nSwapTotal: 2 kB\nSwapFree: 1 kB\nSwapFree: 0 kB\n")
    check not m.ramValid
    check not m.swapValid

  test "amostras reais identificadas se /proc existe":
    when defined(linux):
      let m = collectSystemMetrics()
      check m.ramValid
      check m.ramTotalMb > 0
      check m.ramPercent in 0..100
      check m.swapValid
      check m.loadValid
      check m.uptimeValid
