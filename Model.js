.pragma library

// Pure validation, bounds checking, and markup neutralization for untrusted
// network, IPC, environment, and on-disk JSON inputs.

var MAX_LINE_LENGTH = 16384
var MAX_HISTORY_BYTES = 262144
var MAX_HISTORY_ENTRIES = 100
var MAX_SPEED_MBPS = 1000000
var MAX_LATENCY_MS = 60000
var MIN_TIMESTAMP_MS = 1577836800000 // 2020-01-01T00:00:00Z

function clampNumber(value, maxValue) {
  if (typeof value === "boolean" || value === null || value === undefined || value === "")
    return 0
  var n = Number(value)
  if (!isFinite(n) || n < 0) return 0
  var cap = (maxValue !== undefined && isFinite(maxValue) && maxValue > 0) ? maxValue : MAX_SPEED_MBPS
  return n > cap ? cap : n
}

function cleanText(value, maxLen) {
  if (value === undefined || value === null) return ""
  var limit = (typeof maxLen === "number" && maxLen > 0) ? Math.floor(maxLen) : 80
  var s = String(value)
    .replace(/[\u0000-\u001f\u007f-\u009f]/g, " ")
    .replace(/[<>]/g, "")
    .replace(/\s+/g, " ")
    .trim()
  if (s.length <= limit) return s
  return limit > 1 ? s.slice(0, limit - 1).trim() + "…" : s.slice(0, limit)
}

function resolveStateDir(xdgStateHome, homeDir) {
  var xdg = typeof xdgStateHome === "string" ? xdgStateHome.trim().replace(/\/+$/, "") : ""
  if (xdg.length > 1 && xdg.charAt(0) === "/" && xdg.indexOf("..") === -1 && xdg.indexOf("\u0000") === -1)
    return xdg + "/omarchy/speedtest"

  var home = typeof homeDir === "string" ? homeDir.trim().replace(/\/+$/, "") : ""
  if (home.length > 1 && home.charAt(0) === "/" && home.indexOf("..") === -1 && home.indexOf("\u0000") === -1)
    return home + "/.local/state/omarchy/speedtest"

  return ""
}

function isValidTimestamp(t, nowMs) {
  if (typeof t !== "number" || !isFinite(t)) return false
  var ceiling = (typeof nowMs === "number" && isFinite(nowMs) ? nowMs : Date.now()) + 86400000
  return t >= MIN_TIMESTAMP_MS && t <= ceiling
}

function parseHistory(raw, maxEntries, nowMs) {
  if (typeof raw !== "string" || raw.length === 0 || raw.length > MAX_HISTORY_BYTES)
    return []
  var cap = (typeof maxEntries === "number" && maxEntries > 0)
    ? Math.min(Math.floor(maxEntries), MAX_HISTORY_ENTRIES)
    : MAX_HISTORY_ENTRIES
  var now = (typeof nowMs === "number" && isFinite(nowMs)) ? nowMs : Date.now()
  var arr
  try {
    arr = JSON.parse(raw)
  } catch (e) {
    return []
  }
  if (!Array.isArray(arr)) return []

  var out = []
  for (var i = 0; i < arr.length && out.length < cap; i++) {
    var e = arr[i]
    if (!e || typeof e !== "object" || Array.isArray(e)) continue
    var t = Number(e.t)
    if (!isValidTimestamp(t, now)) continue
    var down = clampNumber(e.down, MAX_SPEED_MBPS)
    var up = clampNumber(e.up, MAX_SPEED_MBPS)
    if (down <= 0 && up <= 0) continue
    out.push({
      t: Math.floor(t),
      ping: clampNumber(e.ping, MAX_LATENCY_MS),
      jitter: clampNumber(e.jitter, MAX_LATENCY_MS),
      down: down,
      up: up,
      server: cleanText(e.server, 48),
      isp: cleanText(e.isp, 40)
    })
  }
  return out
}

function averageField(history, key) {
  if (!Array.isArray(history) || history.length === 0) return 0
  if (key !== "down" && key !== "up" && key !== "ping" && key !== "jitter") return 0
  var sum = 0
  var count = 0
  for (var i = 0; i < history.length; i++) {
    var v = Number(history[i] && history[i][key])
    if (isFinite(v) && v >= 0) {
      sum += v
      count++
    }
  }
  return count > 0 ? sum / count : 0
}

function parseEventLine(line) {
  if (typeof line !== "string") return null
  var s = line.trim()
  if (s.length === 0 || s.length > MAX_LINE_LENGTH || s.charAt(0) !== "{") return null

  var o
  try {
    o = JSON.parse(s)
  } catch (e) {
    return null
  }
  if (!o || typeof o !== "object" || Array.isArray(o)) return null

  if (o.type === "testStart") {
    var srv = (o.server && typeof o.server === "object") ? o.server : {}
    return {
      type: "testStart",
      serverName: cleanText(srv.name, 48),
      serverLocation: cleanText(srv.location, 32),
      ispName: cleanText(o.isp, 40)
    }
  }

  if (o.type === "ping" && o.ping && typeof o.ping === "object") {
    return {
      type: "ping",
      latency: clampNumber(o.ping.latency, MAX_LATENCY_MS),
      jitter: clampNumber(o.ping.jitter, MAX_LATENCY_MS),
      progress: clampNumber(o.ping.progress, 1)
    }
  }

  if (o.type === "download" && o.download && typeof o.download === "object") {
    return {
      type: "download",
      mbps: clampNumber(Number(o.download.bandwidth) / 125000, MAX_SPEED_MBPS),
      progress: clampNumber(o.download.progress, 1)
    }
  }

  if (o.type === "upload" && o.upload && typeof o.upload === "object") {
    return {
      type: "upload",
      mbps: clampNumber(Number(o.upload.bandwidth) / 125000, MAX_SPEED_MBPS),
      progress: clampNumber(o.upload.progress, 1)
    }
  }

  if (o.type === "result") {
    return {
      type: "result",
      hasPing: !!(o.ping && typeof o.ping === "object"),
      latency: o.ping ? clampNumber(o.ping.latency, MAX_LATENCY_MS) : 0,
      jitter: o.ping ? clampNumber(o.ping.jitter, MAX_LATENCY_MS) : 0,
      hasDownload: !!(o.download && typeof o.download === "object"),
      downloadMbps: o.download ? clampNumber(Number(o.download.bandwidth) / 125000, MAX_SPEED_MBPS) : 0,
      hasUpload: !!(o.upload && typeof o.upload === "object"),
      uploadMbps: o.upload ? clampNumber(Number(o.upload.bandwidth) / 125000, MAX_SPEED_MBPS) : 0
    }
  }

  if (o.type === "log" && o.level === "error") {
    return {
      type: "errorLog",
      message: cleanText(o.message, 120)
    }
  }

  return null
}
