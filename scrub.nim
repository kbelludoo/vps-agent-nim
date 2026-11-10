import std/[nre, strutils, json]

type
  DataScrubber* = ref object
    nickRegex: Regex
    emailRegex: Regex
    ipRegex: Regex
    tokenRegex: Regex

proc newDataScrubber*(): DataScrubber =
  result = DataScrubber(
    nickRegex: re"(?i)(l?kbelludoo\w*|lohmoreira|l?lrn\b|l?maumau\w*|klord\w*|secondpally\w*|mojo\b)",
    emailRegex: re"(?i)[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}",
    ipRegex: re"\b(129\.153|141\.148|193\.122|147\.15|163\.176)\.\d{1,3}\.\d{1,3}\b",
    tokenRegex: re"(?i)(Bearer\s+)[A-Za-z0-9\-_.]+"
  )

proc scrubString*(s: DataScrubber, input: string): string =
  if input.startsWith("http://") or input.startsWith("https://"):
    return input
  var res = input.replace(s.emailRegex, "[EMAIL_PROTEGIDO]")
  res = res.replace(s.ipRegex, "127.0.0.1")
  res = res.replace(s.tokenRegex, "$1[REDACTED_TOKEN]")
  res = res.replace(s.nickRegex, "anonimo")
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
      let cleanKey = if not key.startsWith("http"): key.replace(s.nickRegex, "anonimo") else: key
      obj[cleanKey] = s.deepScrub(val)
    return obj
  else:
    return node
