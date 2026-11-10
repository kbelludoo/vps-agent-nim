import std/[os, asyncdispatch, httpclient, json, strutils]

type
  TelegramUser* = object
    id*: int64
    firstName*: string
    username*: string

  TelegramChat* = object
    id*: int64
    chatType*: string

  TelegramMessage* = object
    messageId*: int64
    fromUser*: TelegramUser
    chat*: TelegramChat
    text*: string

  TelegramUpdate* = object
    updateId*: int64
    message*: TelegramMessage
    hasMessage*: bool

  TelegramNotifier* = ref object
    token*: string
    chatId*: string

proc loadConfig(): tuple[token, chatId: string] =
  let envToken = getEnv("TELEGRAM_TOKEN", "")
  let envChat = getEnv("TELEGRAM_CHAT_ID", "")
  if envToken.len > 0 and envChat.len > 0:
    return (envToken, envChat)

  let candidates = [
    ".secrets.json",
    "../bot-template-go/.secrets.json",
    "C:/Users/kbell/Downloads/bot-template-go/.secrets.json",
    "/home/ubuntu/.secrets.json"
  ]

  for path in candidates:
    if fileExists(path):
      try:
        let content = readFile(path)
        let j = parseJson(content)
        let t = j{"telegramToken"}.getStr(j{"telegram_token"}.getStr(""))
        let c = j{"telegramChatId"}.getStr(j{"telegram_chat_id"}.getStr(""))
        if t.len > 0 and c.len > 0:
          return (t, c)
      except CatchableError:
        discard

  return ("", "")

proc newTelegramNotifier*(): TelegramNotifier =
  let (t, c) = loadConfig()
  result = TelegramNotifier(token: t, chatId: c)

proc isConfigured*(n: TelegramNotifier): bool =
  return n.token.len > 0 and n.chatId.len > 0

proc authorizedChatId*(n: TelegramNotifier): string =
  return n.chatId

proc sendMessageTo*(n: TelegramNotifier, targetChatId, text: string): Future[bool] {.async.} =
  if not n.isConfigured():
    return false

  var client = newAsyncHttpClient()
  defer: client.close()
  client.timeout = 10_000

  let url = "https://api.telegram.org/bot" & n.token & "/sendMessage"
  let payload = %*{
    "chat_id": targetChatId,
    "text": text,
    "parse_mode": "Markdown",
    "disable_web_page_preview": true
  }

  try:
    client.headers = newHttpHeaders([("Content-Type", "application/json")])
    let resp = await client.post(url, $payload)
    return resp.status.startsWith("200")
  except CatchableError as e:
    echo "⚠️ [Telegram] Erro ao enviar mensagem: ", e.msg
    return false

proc sendAlert*(n: TelegramNotifier, text: string): Future[bool] {.async.} =
  return await n.sendMessageTo(n.chatId, text)

proc getUpdates*(n: TelegramNotifier, offset: int64): Future[seq[TelegramUpdate]] {.async.} =
  result = @[]
  if not n.isConfigured():
    return

  var client = newAsyncHttpClient()
  defer: client.close()
  client.timeout = 15_000

  let url = "https://api.telegram.org/bot" & n.token & "/getUpdates?offset=" & $offset & "&timeout=10"
  try:
    let body = await client.getContent(url)
    let j = parseJson(body)
    if j{"ok"}.getBool(false) and j.hasKey("result"):
      for u in j["result"]:
        var up: TelegramUpdate
        up.updateId = u{"update_id"}.getBiggestInt()
        if u.hasKey("message"):
          let m = u["message"]
          up.hasMessage = true
          up.message.messageId = m{"message_id"}.getBiggestInt()
          up.message.text = m{"text"}.getStr("")
          if m.hasKey("chat"):
            up.message.chat.id = m["chat"]{"id"}.getBiggestInt()
            up.message.chat.chatType = m["chat"]{"type"}.getStr("")
        result.add(up)
  except CatchableError:
    discard
