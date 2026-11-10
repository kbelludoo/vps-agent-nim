import std/[tables, times, osproc, strutils, asyncdispatch]

type
  WatchdogController* = ref object
    cooldowns: Table[string, float]
    failureCounts: Table[string, int]
    lastProgressKills: Table[string, uint64]
    lastProgressTime: Table[string, float]
    cooldownSec: float
    maxConsecutiveFailures: int

proc newWatchdogController*(cooldownSec: float = 60.0, maxFailures: int = 3): WatchdogController =
  result = WatchdogController(
    cooldowns: initTable[string, float](),
    failureCounts: initTable[string, int](),
    lastProgressKills: initTable[string, uint64](),
    lastProgressTime: initTable[string, float](),
    cooldownSec: cooldownSec,
    maxConsecutiveFailures: maxFailures
  )

proc shouldRestart(w: WatchdogController, serviceName: string, isOnline: bool): bool =
  let now = epochTime()

  if isOnline:
    w.failureCounts[serviceName] = 0
    return false

  let count = w.failureCounts.getOrDefault(serviceName, 0) + 1
  w.failureCounts[serviceName] = count

  if count < w.maxConsecutiveFailures:
    echo "⚠️ [Watchdog] ", serviceName, " falhou ", count, "/", w.maxConsecutiveFailures, " vezes. Aguardando limite..."
    return false

  let lastRestart = w.cooldowns.getOrDefault(serviceName, 0.0)
  if (now - lastRestart) < w.cooldownSec:
    let rem = int(w.cooldownSec - (now - lastRestart))
    echo "⏳ [Watchdog] Cooldown ativo para ", serviceName, " (", rem, "s restantes)"
    return false

  w.cooldowns[serviceName] = now
  w.failureCounts[serviceName] = 0
  return true

proc restartService*(serviceName: string): bool =
  echo "🔄 [Watchdog] Disparando reinício do serviço: sudo systemctl restart ", serviceName
  when defined(posix):
    try:
      let p = startProcess("sudo", args = ["systemctl", "restart", serviceName], options = {poUsePath, poStdErrToStdOut})
      let exitCode = p.waitForExit(5000)
      p.close()
      return exitCode == 0
    except CatchableError as e:
      echo "❌ [Watchdog] Erro ao invocar systemctl: ", e.msg
      return false
  else:
    # Simulação local em Windows para testes
    echo "🖥️ [Watchdog Simulado] Reinício simulado de ", serviceName
    return true

proc checkAndRecover*(w: WatchdogController, serviceName: string, isOnline: bool): Future[string] {.async.} =
  if not w.shouldRestart(serviceName, isOnline):
    return ""

  let ok = restartService(serviceName)
  if ok:
    let msg = "♻️ *Watchdog Auto-Recovery*: Serviço `" & serviceName & "` reiniciado com sucesso na VPS."
    echo msg
    return msg
  else:
    echo "❌ [Watchdog] Falha ao reiniciar serviço: ", serviceName
    return ""

proc checkStallAnomaly*(w: WatchdogController, botId, serviceName: string, kills: uint64, isOnline: bool): Future[string] {.async.} =
  if not isOnline:
    return ""

  let now = epochTime()
  if not w.lastProgressKills.hasKey(botId):
    w.lastProgressKills[botId] = kills
    w.lastProgressTime[botId] = now
    return ""

  let prevKills = w.lastProgressKills[botId]
  if kills > prevKills:
    # Houve progresso normal
    w.lastProgressKills[botId] = kills
    w.lastProgressTime[botId] = now
    return ""

  # Delta = 0, checa quanto tempo está inativo
  let inactiveSec = now - w.lastProgressTime.getOrDefault(botId, now)
  if inactiveSec >= 600.0: # 10 minutos sem matar nenhum monstro
    let lastRestart = w.cooldowns.getOrDefault(serviceName, 0.0)
    if (now - lastRestart) >= w.cooldownSec * 2.0:
      echo "🚨 [Watchdog] Stall detectado no bot '", botId, "': Delta Kills = 0 por ", int(inactiveSec / 60.0), " minutos."
      w.cooldowns[serviceName] = now
      w.lastProgressTime[botId] = now # reseta contador
      if restartService(serviceName):
        return "🚨 *Watchdog Stall Sentinel*: Bot `" & botId & "` estava travado (Δ Kills = 0 por 10min). Reiniciado com sucesso!"

  return ""
