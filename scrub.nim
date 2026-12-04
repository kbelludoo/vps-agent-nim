import std/[strutils, json]

type
  DataScrubber* = ref object
    nickPrefixes*: seq[string]
    ipPrefixes*: seq[string]

proc newDataScrubber*(): DataScrubber =
  result = DataScrubber(
    nickPrefixes: @[
      "lkbelludoo", "kbelludoo", "lohmoreira",
      "llrn", "lrn", "lmaumau", "maumau",
      "klord", "secondpally", "mojo"
    ],
    ipPrefixes: @[
      "129.153.", "141.148.", "193.122.", "147.15.", "163.176."
    ]
  )

func isWordChar(c: char): bool =
  c in {'a'..'z', 'A'..'Z', '0'..'9', '_'}

func isEmailChar(c: char): bool =
  c in {'a'..'z', 'A'..'Z', '0'..'9', '.', '_', '%', '+', '-'}

func isTokenChar(c: char): bool =
  c in {'a'..'z', 'A'..'Z', '0'..'9', '-', '_', '.'}

func scrubEmails(s: string): string =
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    if s[i] == '@' and result.len > 0 and isEmailChar(result[^1]):
      var start = result.len
      while start > 0 and isEmailChar(result[start - 1]):
        dec(start)
      var j = i + 1
      var hasDot = false
      while j < s.len and s[j] in {'a'..'z', 'A'..'Z', '0'..'9', '.', '-'}:
        if s[j] == '.': hasDot = true
        inc(j)
      if hasDot and j > i + 3:
        result.setLen(start)
        result.add("[EMAIL_PROTEGIDO]")
        i = j
        continue
    result.add(s[i])
    inc(i)

func scrubBearerTokens(s: string): string =
  result = newStringOfCap(s.len)
  var i = 0
  let lower = s.toLowerAscii()
  while i < s.len:
    if i + 7 <= s.len and lower[i ..< i + 7] == "bearer ":
      result.add(s[i ..< i + 7])
      i += 7
      while i < s.len and s[i] == ' ':
        result.add(s[i])
        inc(i)
      let tokStart = i
      while i < s.len and isTokenChar(s[i]):
        inc(i)
      if i > tokStart:
        result.add("[REDACTED_TOKEN]")
      continue
    result.add(s[i])
    inc(i)

func scrubIps(s: string, prefixes: seq[string]): string =
  result = newStringOfCap(s.len)
  var i = 0
  while i < s.len:
    var matched = false
    for pfx in prefixes:
      if i + pfx.len <= s.len and s[i ..< i + pfx.len] == pfx:
        var j = i + pfx.len
        var dots = 0
        while j < s.len and (s[j] in {'0'..'9'} or s[j] == '.'):
          if s[j] == '.': inc(dots)
          inc(j)
        if dots == 1:
          result.add("127.0.0.1")
          i = j
          matched = true
          break
    if not matched:
      result.add(s[i])
      inc(i)

func scrubNicks(s: string, prefixes: seq[string]): string =
  result = newStringOfCap(s.len)
  let lower = s.toLowerAscii()
  var i = 0
  while i < s.len:
    var matched = false
    let prevIsWord = (i > 0 and isWordChar(s[i - 1]))
    if not prevIsWord:
      for pfx in prefixes:
        if i + pfx.len <= lower.len and lower[i ..< i + pfx.len] == pfx:
          var j = i + pfx.len
          while j < s.len and isWordChar(s[j]):
            inc(j)
          result.add("anonimo")
          i = j
          matched = true
          break
    if not matched:
      result.add(s[i])
      inc(i)

proc scrubString*(s: DataScrubber, input: string): string =
  if input.startsWith("http://") or input.startsWith("https://"):
    return input
  var res = scrubEmails(input)
  res = scrubIps(res, s.ipPrefixes)
  res = scrubBearerTokens(res)
  res = scrubNicks(res, s.nickPrefixes)
  return res

proc deepScrub*(s: DataScrubber, node: JsonNode): JsonNode =
  if node.isNil:
    return newJNull()
  case node.kind
  of JString:
    return newJString(s.scrubString(node.getStr()))
  of JArray:
    var arr = newJArray()
    for item in node:
      arr.add(s.deepScrub(item))
    return arr
  of JObject:
    var obj = newJObject()
    for key, val in node.pairs:
      let cleanKey = if not key.startsWith("http"): scrubNicks(key, s.nickPrefixes) else: key
      obj[cleanKey] = s.deepScrub(val)
    return obj
  else:
    return node
