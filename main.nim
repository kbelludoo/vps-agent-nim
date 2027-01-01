import std/[asyncdispatch, os, strutils, times, exitprocs]
when defined(posix):
  import std/posix
import system_metrics, scrub, telegram, probe, watchdog, command_handler, canary, server, mini_ia

var gStopRequested {.volatile.} = false

proc requestShutdown() {.noconv.} =
  gStopRequested = true

when defined(posix):
  proc handlePosixSignal(sig: cint) {.noconv.} =
    discard sig
    gStopRequested = true

proc logFlush(msg: string) =
  echo msg
  try:
    stdout.flushFile()
  except CatchableError:
    discard

proc main() =
  setControlCHook(requestShutdown)
  when defined(posix):
    discard signal(SIGTERM, handlePosixSignal)
    discard signal(SIGINT, handlePosixSignal)

  logFlush("================================================================================")
  logFlush("       ⚡ VPS-AGENT-NIM: WATCHDOG & FLEET SENTINEL ORCHESTRATOR ⚡              ")
  logFlush("          Cluster de 16 Bots • Zero-GC ORC • Zero-Spam Watchdog                 ")
  logFlush("================================================================================")

  addExitProc(proc() =
    logFlush("🛑 [Shutdown] VPS-Agent-Nim finalizado de forma graciosa.")
  )

  let notifier = newTelegramNotifier()
  let prober = newBotFleetProber()
  let wd = newWatchdogController(cooldownSec = 300.0, maxFailures = 3)
  let canary = newCanaryTracker(goPort = 8090, rustPort = 3001, nimPort = 3099)
  let scrubber = newDataScrubber()

  if notifier.isConfigured():
    logFlush("📢 [Telegram] Notificador configurado para chat_id: " & notifier.authorizedChatId())
    # Polling de comandos só é ativado explicitamente via env var para evitar 409 Conflict com o Hermes Telegram Gateway
    if getEnv("ENABLE_TELEGRAM_POLLING", "0") == "1":
      let cmdHandler = newTelegramCommandHandler(notifier, prober, wd)
      asyncCheck cmdHandler.startPollingLoop()
    else:
      logFlush("ℹ️ [Telegram] Modo somente-alerta ativo (polling delegado ao Hermes Gateway para evitar 409 Conflict).")
  else:
    logFlush("⚠️ [Telegram] Telegram não configurado. Defina TELEGRAM_TOKEN e TELEGRAM_CHAT_ID (ou .secrets.json).")

  let agentPortStr = getEnv("AGENT_PORT", "8095")
  let agentPort = try: parseInt(agentPortStr) except CatchableError: 8095
  asyncCheck runServer(prober, wd, scrubber, agentPort)

  proc supervisorLoop() {.async.} =
    var tick = 0'u64
    var lastRamAlertTime = 0.0
    var intervaloChecagemSec = 30  # padrao atual; mini IA ajusta
    var iaVps = carregarMiniIaVps()
    while not gStopRequested:
      await sleepAsync(intervaloChecagemSec * 1000)
      if gStopRequested:
        break
      tick.inc()

      let results = await prober.probeAll()
      var onlineCount = 0
      var falhasWatchdog = 0

      for r in results:
        if r.online:
          onlineCount.inc()
          wd.resetAlertState(r.serviceName)
          let stallMsg = await wd.checkStallAnomaly(
            r.id,
            r.serviceName,
            r.totalKills,
            r.totalGold,
            r.totalExp,
            true,
            r.checkStall
          )
          if stallMsg.len > 0 and notifier.isConfigured():
            discard await notifier.sendAlert(stallMsg)
        else:
          let recoveryMsg = await wd.checkAndRecover(r.serviceName, false)
          if recoveryMsg.len > 0: falhasWatchdog.inc()
          if recoveryMsg.len > 0 and notifier.isConfigured():
            discard await notifier.sendAlert(recoveryMsg)

      let metrics = collectSystemMetrics()

      # Mini IA especialista ajusta o proximo intervalo dentro
      # de 15..60s; nao mexe em autenticacao/HTTPS nem no resto.
      let medidas = MedidasVps(
        botsOffline: results.len - onlineCount,
        totalBots: results.len,
        ramPercent: metrics.ramPercent.float,
        falhasWatchdog: falhasWatchdog)
      if metrics.ramValid:
        intervaloChecagemSec = iaVps.ajustar(medidas).intervaloChecagemSec
        # Não ajustar/aprender com RAM indisponível ou inventada.
        iaVps.aprender(medidas, saida = 0,
                       funcionou = onlineCount == results.len)

      # Ticker no journalctl a cada 5 minutos (10 ticks * 30s)
      if tick mod 10 == 0:
        logFlush("[Fleet Ticker #" & $tick & "] Bots Online: " & $onlineCount & "/" & $results.len &
                 " | RAM VPS: " & metrics.ramSummary() &
                 " | Load: " & metrics.load)

      # Relatório Canário apenas no log (sem spam no Telegram)
      if tick mod 20 == 0:
        let canaryReport = await canary.evaluate()
        if canaryReport.goOnline or canaryReport.rustOnline or canaryReport.nimOnline:
          let md = formatMarkdown(canaryReport)
          logFlush("🐤 [Canary] " & md.replace("\n", " | "))

      # Alerta crítico de memória VPS (> 92%, no máximo 1x por hora)
      let nowTs = epochTime()
      if metrics.ramValid and metrics.ramPercent > 92 and (nowTs - lastRamAlertTime) >= 3600.0:
        lastRamAlertTime = nowTs
        logFlush("🚨 [VPS Alerta] Consumo de memória crítico: " & $metrics.ramPercent & "%")
        if notifier.isConfigured():
          let alert = "🚨 *ALERTA VPS CRÍTICO*\nRAM acima de 92%: `" & $metrics.ramUsedMb & "MB / " &
                      $metrics.ramTotalMb & "MB`\nLoad: `" & metrics.load & "`"
          discard await notifier.sendAlert(alert)

  asyncCheck supervisorLoop()
  while not gStopRequested:
    poll(500)

when isMainModule:
  main()
