import std/[unittest, asyncdispatch, tables]
import ../probe, ../watchdog

proc mockRestarter(serviceName: string): bool =
  return isValidUnitName(serviceName)

suite "VPS-Agent-Nim Watchdog Sentinel — Anti-Spam & Contratos":
  test "Frota monitorada possui 16 portas reais e allowlist valida":
    let prober = newBotFleetProber()
    check prober.probes.len == 16
    check prober.isAllowedService("huntera-bot.service")
    check prober.isAllowedService("tibidle.service")
    check prober.isAllowedService("poketrue.service")
    check prober.isAllowedService("manafoot-bot.service")
    check not prober.isAllowedService("lichess-bot.service")
    check not prober.isAllowedService("bot-pokeidle.service")
    check not prober.isAllowedService("../../etc/passwd")

  test "isValidUnitName bloqueia path traversal e flags":
    check isValidUnitName("poketrue.service")
    check isValidUnitName("valor-idle-bot.service")
    check not isValidUnitName("-evil.service")
    check not isValidUnitName(".hidden.service")
    check not isValidUnitName("../etc.service")
    check not isValidUnitName("bad;rm.service")
    check not isValidUnitName("no_suffix")

  test "Bots não-RPG nunca disparam stall":
    let wd = newWatchdogController(cooldownSec = 60.0, maxFailures = 3, alertBaseSec = 3600.0, stallThresholdSec = 10.0, restarter = mockRestarter)
    let m1 = waitFor wd.checkStallAnomaly("manafoot", "manafoot-bot.service", 0, 0, 0, true, false, now = 1000.0)
    let m2 = waitFor wd.checkStallAnomaly("manafoot", "manafoot-bot.service", 0, 0, 0, true, false, now = 5000.0)
    check m1.len == 0
    check m2.len == 0

  test "Bot RPG em stall dispara alerta e respeita sequencia exata 1h -> 2h -> 4h -> 6h":
    let wd = newWatchdogController(cooldownSec = 300.0, maxFailures = 3, alertBaseSec = 3600.0, stallThresholdSec = 900.0, restarter = mockRestarter)
    # Baseline
    check (waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 500, 1000, true, true, now = 1000.0)) == ""
    # Antes de 15 min não alerta
    check (waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 500, 1000, true, true, now = 1500.0)) == ""
    # Após 15 min -> 1º alerta (t = 2000)
    let alert1 = waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 500, 1000, true, true, now = 2000.0)
    check alert1.len > 0
    # 50 min depois (t = 5000, delta = 3000 < 3600) -> suprimido pela janela base de 1h
    check (waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 500, 1000, true, true, now = 5000.0)) == ""
    # Após 1h exata (t = 6000, delta = 4000 >= 3600) -> 2º alerta permitido (1h base respeitada!)
    let alert2 = waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 500, 1000, true, true, now = 6000.0)
    check alert2.len > 0
    # 1h30 depois (t = 11400, delta = 5400 < 7200) -> suprimido pela janela de 2h
    check (waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 500, 1000, true, true, now = 11400.0)) == ""
    # Quando gold evolui, reseta estado de alerta
    check (waitFor wd.checkStallAnomaly("poketrue", "poketrue.service", 100, 600, 1000, true, true, now = 12000.0)) == ""
    check wd.consecutiveAlerts.getOrDefault("stall:poketrue", 0) == 0

  test "Bot offline exige 3 falhas e reseta backoff completamente ao recuperar":
    let wd = newWatchdogController(cooldownSec = 300.0, maxFailures = 3, alertBaseSec = 3600.0, restarter = mockRestarter)
    check (waitFor wd.checkAndRecover("tibidle.service", false, now = 1000.0)) == ""
    check (waitFor wd.checkAndRecover("tibidle.service", false, now = 1030.0)) == ""
    let alert1 = waitFor wd.checkAndRecover("tibidle.service", false, now = 1060.0)
    check alert1.len > 0
    check wd.consecutiveAlerts.getOrDefault("offline:tibidle.service", 0) == 1

    # Recupera online -> deve limpar contador e cooldown da chave "offline:tibidle.service"
    check (waitFor wd.checkAndRecover("tibidle.service", true, now = 1100.0)) == ""
    check wd.consecutiveAlerts.getOrDefault("offline:tibidle.service", 0) == 0
    check not wd.alertCooldowns.hasKey("offline:tibidle.service")

    # Se cair novamente após recuperar (após cooldown de restart), alerta imediatamente no 3º strike
    check (waitFor wd.checkAndRecover("tibidle.service", false, now = 1500.0)) == ""
    check (waitFor wd.checkAndRecover("tibidle.service", false, now = 1530.0)) == ""
    let alertAfterRecovery = waitFor wd.checkAndRecover("tibidle.service", false, now = 1560.0)
    check alertAfterRecovery.len > 0

  test "computeEffectiveAlertCooldown dobra ate o teto de 6 horas":
    check computeEffectiveAlertCooldown(3600.0, 0) == 3600.0
    check computeEffectiveAlertCooldown(3600.0, 1) == 7200.0
    check computeEffectiveAlertCooldown(3600.0, 2) == 14400.0
    check computeEffectiveAlertCooldown(3600.0, 3) == 21600.0
    check computeEffectiveAlertCooldown(3600.0, 10) == 21600.0
