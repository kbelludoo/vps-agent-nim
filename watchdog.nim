import std/[tables, times, strutils, asyncdispatch]
when defined(posix):
  import std/[os, osproc]

const
  BaseAlertCooldownSec* = 3600.0  # 1 hora base entre alertas do mesmo bot
  MaxAlertCooldownSec* = 21600.0  # teto de 6 horas em backoff exponencial
  DefaultStallThresholdSec* = 900.0 # 15 minutos sem alteração de métricas RPG

type
  ProgressSnapshot* = object
    kills*: uint64
    gold*: uint64
    exp*: uint64
    lastChangeTime*: float

  RestarterProc* = proc(serviceName: string): bool

  WatchdogController* = ref object
    cooldowns*: Table[string, float]
    alertCooldowns*: Table[string, float]
    consecutiveAlerts*: Table[string, int]
    failureCounts*: Table[string, int]
    lastProgress*: Table[string, ProgressSnapshot]
    cooldownSec*: float
    alertBaseSec*: float
    stallThresholdSec*: float
    maxConsecutiveFailures*: int
    restarter*: RestarterProc

proc restartService*(serviceName: string): bool

proc newWatchdogController*(
  cooldownSec: float = 300.0,
  maxFailures: int = 3,
  alertBaseSec: float = BaseAlertCooldownSec,
  stallThresholdSec: float = DefaultStallThresholdSec,
  restarter: RestarterProc = nil
): WatchdogController =
  result = WatchdogController(
    cooldowns: initTable[string, float](),
    alertCooldowns: initTable[string, float](),
    consecutiveAlerts: initTable[string, int](),
    failureCounts: initTable[string, int](),
    lastProgress: initTable[string, ProgressSnapshot](),
    cooldownSec: cooldownSec,
    alertBaseSec: alertBaseSec,
    stallThresholdSec: stallThresholdSec,
    maxConsecutiveFailures: maxFailures,
    restarter: restarter
  )

func computeEffectiveAlertCooldown*(baseSec: float, consecutiveAlerts: int): float =
  let shift = min(max(consecutiveAlerts, 0), 3)
  let mult = float(1 shl shift)
  result = min(baseSec * mult, MaxAlertCooldownSec)

func isValidUnitName*(serviceName: string): bool =
  if serviceName.len == 0 or not serviceName.endsWith(".service"):
    return false
  if serviceName[0] == '-' or serviceName[0] == '.':
    return false
  if ".." in serviceName:
    return false
  for ch in serviceName:
    if ch notin {'A'..'Z', 'a'..'z', '0'..'9', '_', '.', '@', '-'}:
      return false
  return true

proc systemdUnitExists*(serviceName: string): bool =
  if not isValidUnitName(serviceName):
    return false
  when defined(posix):
    return fileExists("/etc/systemd/system/" & serviceName) or
           fileExists("/lib/systemd/system/" & serviceName)
  else:
    return true

proc canEmitAlert(w: WatchdogController, key: string, now: float): bool =
  let count = w.consecutiveAlerts.getOrDefault(key, 0)
  let tier = max(count - 1, 0)
  let needed = computeEffectiveAlertCooldown(w.alertBaseSec, tier)
  let lastAlert = w.alertCooldowns.getOrDefault(key, 0.0)
  if lastAlert > 0.0 and (now - lastAlert) < needed:
    return false
  w.alertCooldowns[key] = now
  w.consecutiveAlerts[key] = count + 1
  return true

proc resetAlertState*(w: WatchdogController, serviceName: string) =
  let offlineKey = "offline:" & serviceName
  w.consecutiveAlerts[offlineKey] = 0
  w.alertCooldowns.del(offlineKey)
  w.failureCounts[serviceName] = 0

proc shouldRestart*(w: WatchdogController, serviceName: string, isOnline: bool, now: float = epochTime()): bool =
  if isOnline:
    w.failureCounts[serviceName] = 0
    return false

  let count = w.failureCounts.getOrDefault(serviceName, 0) + 1
  w.failureCounts[serviceName] = count

  if count < w.maxConsecutiveFailures:
    echo "⚠️ [Watchdog] ", serviceName, " falhou ", count, "/", w.maxConsecutiveFailures, " vezes. Aguardando limite..."
    return false

  let lastRestart = w.cooldowns.getOrDefault(serviceName, 0.0)
  if lastRestart > 0.0 and (now - lastRestart) < w.cooldownSec:
    return false

  w.cooldowns[serviceName] = now
  w.failureCounts[serviceName] = 0
  return true

proc restartService*(serviceName: string): bool =
  if not systemdUnitExists(serviceName):
    echo "⚠️ [Watchdog] Unidade systemd inexistente ignorada: ", serviceName
    return false
  echo "🔄 [Watchdog] Disparando reinício do serviço: sudo systemctl restart -- ", serviceName
  when defined(posix):
    try:
      let p = startProcess("sudo", args = ["systemctl", "restart", "--", serviceName], options = {poUsePath, poStdErrToStdOut})
      try:
        let exitCode = p.waitForExit(8000)
        return exitCode == 0
      finally:
        p.close()
    except CatchableError as e:
      echo "❌ [Watchdog] Erro ao invocar systemctl: ", e.msg
      return false
  else:
    echo "🖥️ [Watchdog Simulado] Reinício simulado de ", serviceName
    return true

proc invokeRestart(w: WatchdogController, serviceName: string): bool =
  if w.restarter != nil:
    return w.restarter(serviceName)
  return restartService(serviceName)

proc checkAndRecover*(w: WatchdogController, serviceName: string, isOnline: bool, now: float = epochTime()): Future[string] {.async.} =
  if isOnline:
    w.resetAlertState(serviceName)
    return ""

  if not w.shouldRestart(serviceName, isOnline, now):
    return ""

  let ok = w.invokeRestart(serviceName)
  if not w.canEmitAlert("offline:" & serviceName, now):
    return ""

  if ok:
    let msg = "♻️ *Watchdog Auto-Recovery*: Serviço `" & serviceName & "` ficou offline e foi reiniciado com sucesso na VPS."
    echo msg
    return msg
  else:
    echo "❌ [Watchdog] Falha ao reiniciar serviço: ", serviceName
    return "🚨 *Watchdog Alerta*: Serviço `" & serviceName & "` está offline e o reinício automático falhou."

proc checkStallAnomaly*(
  w: WatchdogController,
  botId, serviceName: string,
  kills, gold, exp: uint64,
  isOnline, checkStall: bool,
  now: float = epochTime()
): Future[string] {.async.} =
  if not isOnline or not checkStall:
    return ""

  if not w.lastProgress.hasKey(botId):
    w.lastProgress[botId] = ProgressSnapshot(
      kills: kills,
      gold: gold,
      exp: exp,
      lastChangeTime: now
    )
    return ""

  let prev = w.lastProgress[botId]
  let progressed = (kills != prev.kills) or (gold != prev.gold) or (exp != prev.exp)
  if progressed:
    w.lastProgress[botId] = ProgressSnapshot(
      kills: kills,
      gold: gold,
      exp: exp,
      lastChangeTime: now
    )
    w.consecutiveAlerts["stall:" & botId] = 0
    return ""

  # Se todas as métricas são zero desde o início, não disparamos falso stall
  if kills == 0 and gold == 0 and exp == 0:
    return ""

  let inactiveSec = now - prev.lastChangeTime
  if inactiveSec >= w.stallThresholdSec:
    let lastRestart = w.cooldowns.getOrDefault(serviceName, 0.0)
    if lastRestart == 0.0 or (now - lastRestart) >= w.cooldownSec:
      echo "🚨 [Watchdog] Stall detectado no bot '", botId, "': sem progresso por ", int(inactiveSec / 60.0), " min."
      w.cooldowns[serviceName] = now
      w.lastProgress[botId] = ProgressSnapshot(
        kills: kills,
        gold: gold,
        exp: exp,
        lastChangeTime: now
      )
      let ok = w.invokeRestart(serviceName)
      if w.canEmitAlert("stall:" & botId, now):
        if ok:
          return "🚨 *Watchdog Stall Sentinel*: Bot `" & botId & "` (`" & serviceName & "`) ficou sem progresso por " & $int(inactiveSec / 60.0) & " min e foi reiniciado."
        else:
          return "🚨 *Watchdog Stall Sentinel*: Bot `" & botId & "` (`" & serviceName & "`) ficou sem progresso por " & $int(inactiveSec / 60.0) & " min (falha ao reiniciar)."

  return ""
