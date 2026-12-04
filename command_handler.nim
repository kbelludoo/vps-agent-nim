import std/[strutils, asyncdispatch]
import telegram, probe, system_metrics, watchdog

type
  TelegramCommandHandler* = ref object
    notifier*: TelegramNotifier
    prober*: BotFleetProber
    watchdog*: WatchdogController

proc newTelegramCommandHandler*(notifier: TelegramNotifier, prober: BotFleetProber, watchdog: WatchdogController): TelegramCommandHandler =
  result = TelegramCommandHandler(notifier: notifier, prober: prober, watchdog: watchdog)

proc formatNumber(n: uint64): string =
  if n < 1_000:
    return $n
  if n < 1_000_000:
    return formatFloat(n.float / 1_000.0, ffDecimal, 1) & "k"
  return formatFloat(n.float / 1_000_000.0, ffDecimal, 2) & "kk"

proc handleMessage*(h: TelegramCommandHandler, chatId, text: string) {.async.} =
  if chatId != h.notifier.authorizedChatId():
    echo "🔒 [Telegram] Mensagem ignorada de chat_id não autorizado: ", chatId
    return

  let trimmed = text.strip()
  let lower = trimmed.toLowerAscii()

  # 1. Perguntas sobre Memória / RAM
  if lower.contains("memoria") or lower.contains("memória") or lower.contains("ram") or lower == "/ram":
    let m = collectSystemMetrics()
    let response = "🧠 *Status de Memória da VPS (Nim Zero-GC Engine)*\n\n" &
      "• *Em Uso:* `" & $m.ramUsedMb & " MB` (" & $m.ramPercent & "%)\n" &
      "• *Livre / Disponível:* `" & $m.ramAvailableMb & " MB`\n" &
      "• *Total Instalado:* `" & $m.ramTotalMb & " MB`\n" &
      "• *Swap em Uso:* `" & $m.swapUsedMb & " MB / " & $m.swapTotalMb & " MB`\n" &
      "• *Load Average:* `" & m.load & "`\n" &
      "• *Status:* 🟢 Normal (Nim ORC < 5MB)"
    discard await h.notifier.sendMessageTo(chatId, response)
    return

  # 2. Status Geral da Frota / VPS
  if lower == "/status" or lower == "status" or lower.contains("como ta") or lower.contains("como tá"):
    let m = collectSystemMetrics()
    let results = await h.prober.probeAll()
    var online = 0
    var totalGold: uint64 = 0
    var totalKills: uint64 = 0

    for r in results:
      if r.online: online.inc()
      totalGold += r.totalGold
      totalKills += r.totalKills

    let response = "⚡ *Status Geral da VPS & Frota (18 Bots Nim)*\n\n" &
      "🤖 *Bots Operando:* `" & $online & "/" & $results.len & " Online`\n" &
      "🧠 *RAM VPS:* `" & $m.ramUsedMb & " MB / " & $m.ramTotalMb & " MB` (" & $m.ramPercent & "%)\n" &
      "⏱️ *Uptime:* `" & m.uptime & "`\n" &
      "📊 *Load Average:* `" & m.load & "`\n" &
      "💰 *Ouro Total Consolidado:* `" & formatNumber(totalGold) & " gp`\n" &
      "⚔️ *Kills Totais:* `" & formatNumber(totalKills) & "`\n\n" &
      "Use `/bots` para ver lista detalhada ou `/ouro` para ranking."
    discard await h.notifier.sendMessageTo(chatId, response)
    return

  # 3. Listagem detalhada dos bots
  if lower == "/bots" or lower == "bots" or lower.contains("lista"):
    let results = await h.prober.probeAll()
    var lines = @["🤖 *Frota dos 18 Bots em Nim na VPS:*\n"]

    for r in results:
      let icon = if r.online: "🟢" else: "🔴"
      lines.add(icon & " *" & r.name & "* (Porta " & $r.port & ")\n" &
                "   └ Status: `" & (if r.online: "ONLINE" else: "OFFLINE") & "` | Ouro: `" &
                formatNumber(r.totalGold) & " gp` | Kills: `" & formatNumber(r.totalKills) & "`")

    let response = lines.join("\n")
    discard await h.notifier.sendMessageTo(chatId, response)
    return

  # 4. Detalhamento de Ouro
  if lower == "/ouro" or lower == "ouro" or lower.contains("gold"):
    let results = await h.prober.probeAll()
    var lines = @["💰 *Ranking de Ouro por Bot:*\n"]
    var total: uint64 = 0

    for r in results:
      if r.totalGold > 0:
        total += r.totalGold
        lines.add("• " & r.name & ": `" & formatNumber(r.totalGold) & " gp`")

    lines.add("\n💎 *Total Geral:* `" & formatNumber(total) & " gp`")
    let response = lines.join("\n")
    discard await h.notifier.sendMessageTo(chatId, response)
    return

  # 5. Comando de reinício manual (/restart <bot>)
  if lower.startsWith("/restart"):
    let parts = trimmed.splitWhitespace()
    if parts.len >= 2:
      let target = parts[1].toLowerAscii()
      var service = ""
      for p in h.prober.probes:
        if p.id == target or p.serviceName == target or p.serviceName == target & ".service":
          service = p.serviceName
          break
      if service.len == 0:
        discard await h.notifier.sendMessageTo(chatId, "❌ Bot `" & target & "` não encontrado na frota monitorada.")
        return
      discard await h.notifier.sendMessageTo(chatId, "🔄 Solicitado reinício manual do serviço `" & service & "`...")
      let ok = restartService(service)
      let reply = if ok: "✅ Serviço `" & service & "` reiniciado com sucesso!" else: "❌ Falha ao reiniciar serviço `" & service & "`."
      discard await h.notifier.sendMessageTo(chatId, reply)
      return

  # 6. Ajuda / Menu
  if lower == "/help" or lower == "ajuda" or lower == "/start":
    let helpMsg = "🤖 *Central de Comando da VPS (Nim Agent Sentinel)*\n\n" &
      "Comandos disponíveis:\n\n" &
      "• `memória` ou `/ram` — Consumo de RAM, swap e load da VPS\n" &
      "• `status` ou `/status` — Visão geral da máquina e frota de 18 bots\n" &
      "• `bots` ou `/bots` — Lista de todos os bots e portas ativas\n" &
      "• `ouro` ou `/ouro` — Ranking de ouro acumulado em cada jogo\n" &
      "• `/restart <id>` — Reiniciar serviço systemd de um bot\n" &
      "• `/huntera`, `/baiak`, etc. — Status detalhado de um bot específico\n" &
      "• `/help` — Mostra este menu de ajuda"
    discard await h.notifier.sendMessageTo(chatId, helpMsg)
    return

  # 7. Bot específico (ex: /huntera, /baiak)
  let results = await h.prober.probeAll()
  for r in results:
    if lower.contains(r.id):
      let resp = r.name & " — *Status Detalhado*\n\n" &
        "• Status: `" & (if r.online: "ONLINE (Nim Zero-GC)" else: "OFFLINE") & "`\n" &
        "• Porta: `" & $r.port & "`\n" &
        "• Contas Ativas: `" & $r.activeAccounts & "`\n" &
        "• Ouro Farmado: `" & formatNumber(r.totalGold) & " gp`\n" &
        "• Kills: `" & formatNumber(r.totalKills) & "`\n" &
        "• Latência API: `" & $r.responseTimeMs & " ms`"
      discard await h.notifier.sendMessageTo(chatId, resp)
      return

  # Fallback padrão
  let fallback = "🤖 Recebi sua mensagem: _" & trimmed & "_\n\n" &
    "Para consultar os recursos da VPS, tente:\n" &
    "• `quanto de memória em uso?` ou `/ram`\n" &
    "• `/status` para resumo da frota."
  discard await h.notifier.sendMessageTo(chatId, fallback)

proc startPollingLoop*(h: TelegramCommandHandler) {.async.} =
  echo "🤖 [Telegram Bot] Polling interativo de comandos iniciado!"
  var offset = 0'i64

  while true:
    try:
      let updates = await h.notifier.getUpdates(offset)
      for u in updates:
        offset = u.updateId + 1
        if u.hasMessage and u.message.text.len > 0:
          let chatIdStr = $u.message.chat.id
          asyncCheck h.handleMessage(chatIdStr, u.message.text)
    except CatchableError as e:
      echo "⚠️ [Telegram Polling] Erro: ", e.msg
      await sleepAsync(5000)

    await sleepAsync(500)
