import std/[asyncdispatch, os, strutils, times, exitprocs]
import system_metrics, scrub, telegram, probe, watchdog, command_handler, canary, server

proc main() =
  echo "================================================================================"
  echo "       ⚡ VPS-AGENT-NIM: WATCHDOG & FLEET SENTINEL ORCHESTRATOR ⚡              "
  echo "          Cluster de 18 Bots • Zero-GC ORC • Telegram Command Center            "
  echo "================================================================================"

  addExitProc(proc() =
    echo "\n🛑 [Shutdown] VPS-Agent-Nim finalizado de forma graciosa."
  )

  let notifier = newTelegramNotifier()
  let prober = newBotFleetProber()
  let watchdog = newWatchdogController(cooldownSec = 60.0, maxFailures = 3)
  let canary = newCanaryTracker(goPort = 8090, rustPort = 3001, nimPort = 3099)
  let scrubber = newDataScrubber()

  if notifier.isConfigured():
    echo "📢 [Telegram] Notificador configurado e ativo para chat_id: ", notifier.authorizedChatId()
    asyncCheck notifier.sendAlert("🚀 *VPS-Agent-Nim Iniciado*\nWatchdog, Sentinel de 18 Bots e Listener Interativo de Comandos ativos na VPS (Zero-GC ORC).")

    # Inicia a escuta ativa de mensagens e comandos interativos do Telegram
    let cmdHandler = newTelegramCommandHandler(notifier, prober, watchdog)
    asyncCheck cmdHandler.startPollingLoop()
  else:
    echo "⚠️ [Telegram] Telegram não configurado. Defina TELEGRAM_TOKEN e TELEGRAM_CHAT_ID (ou em .secrets.json) para alertas."

  # Inicia o Servidor HTTP / REST API do Agent
  let agentPortStr = getEnv("AGENT_PORT", "8095")
  let agentPort = try: parseInt(agentPortStr) except CatchableError: 8095
  asyncCheck runServer(prober, watchdog, scrubber, agentPort)

  # Loop de monitoramento autônomo
  proc supervisorLoop() {.async.} =
    var tick = 0'u64
    while true:
      await sleepAsync(10_000)
      tick.inc()

      # 1. Probar a frota dos 18 bots
      let results = await prober.probeAll()
      var onlineCount = 0

      for r in results:
        let serviceName = "bot-" & r.id & ".service"
        if r.online:
          onlineCount.inc()
          # Checa se o bot travou (Stall Anomaly: Delta kills = 0 por 10min)
          let stallMsg = await watchdog.checkStallAnomaly(r.id, serviceName, r.totalKills, true)
          if stallMsg.len > 0 and notifier.isConfigured():
            discard await notifier.sendAlert(stallMsg)
        else:
          # Bot offline -> tenta auto-recovery seguro via Watchdog
          let recoveryMsg = await watchdog.checkAndRecover(serviceName, false)
          if recoveryMsg.len > 0 and notifier.isConfigured():
            discard await notifier.sendAlert(recoveryMsg)

      # 2. Coletar métricas da VPS
      let metrics = collectSystemMetrics()

      # 3. Ticker no terminal a cada 30 segundos
      if tick mod 3 == 0:
        echo "[Fleet Ticker #", tick, "] Bots Online: ", onlineCount, "/", results.len,
             " | RAM VPS: ", metrics.ramUsedMb, "MB (", metrics.ramPercent, "%)",
             " | Load: ", metrics.load

      # 4. Relatório Canário a cada 5 minutos
      if tick mod 30 == 0:
        let canaryReport = await canary.evaluate()
        if canaryReport.goOnline or canaryReport.rustOnline or canaryReport.nimOnline:
          let md = formatMarkdown(canaryReport)
          echo "🐤 [Canary] ", md.replace("\n", " | ")
          if notifier.isConfigured():
            discard await notifier.sendAlert(md)

      # 5. Alerta de sobrecarga de memória na VPS (> 90%)
      if metrics.ramPercent > 90:
        echo "🚨 [VPS Alerta] Consumo de memória crítico: ", metrics.ramPercent, "%"
        if tick mod 60 == 0 and notifier.isConfigured():
          let alert = "🚨 *ALERTA VPS CRÍTICO*\nRAM acima de 90%: `" & $metrics.ramUsedMb & "MB / " &
                      $metrics.ramTotalMb & "MB`\nLoad: `" & metrics.load & "`"
          discard await notifier.sendAlert(alert)

  asyncCheck supervisorLoop()
  runForever()

when isMainModule:
  main()
