import test from "node:test"
import assert from "node:assert/strict"
import fs from "node:fs"
import vm from "node:vm"
import path from "node:path"
import { fileURLToPath } from "node:url"

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const modelPath = path.resolve(__dirname, "../Model.js")
const panelPath = path.resolve(__dirname, "../Panel.qml")

const rawSource = fs.readFileSync(modelPath, "utf8").replace(/^\s*\.pragma\s+library\s*\r?\n/, "")
const Model = {}
vm.runInNewContext(rawSource, Model, { filename: "Model.js" })

test("cleanText neutralizes markup, strips control characters, and enforces max length", () => {
  assert.equal(
    Model.cleanText('<img src="https://example.invalid/tracker">Claro\x00\x07\nBSB', 80),
    'img src="https://example.invalid/tracker"Claro BSB'
  )
  assert.equal(Model.cleanText("<script>alert(1)</script>", 80), "scriptalert(1)/script")
  assert.equal(Model.cleanText("abcdefghij", 5), "abcd…")
  assert.equal(Model.cleanText(null, 20), "")
  assert.equal(Model.cleanText(undefined, 20), "")
})

test("clampNumber rejects NaN, negatives, booleans, and clamps extreme values", () => {
  assert.equal(Model.clampNumber(-5, 1000), 0)
  assert.equal(Model.clampNumber(NaN, 1000), 0)
  assert.equal(Model.clampNumber(Infinity, 1000), 0)
  assert.equal(Model.clampNumber(true, 1000), 0)
  assert.equal(Model.clampNumber("", 1000), 0)
  assert.equal(Model.clampNumber(1e308, 1000000), 1000000)
  assert.equal(Model.clampNumber(1e309, 1000000), 0)
  assert.equal(Model.clampNumber(99999999, 1000000), 1000000)
  assert.equal(Model.clampNumber("250.5", 1000), 250.5)
})

test("resolveStateDir validates XDG_STATE_HOME and HOME against traversal and empty values", () => {
  assert.equal(Model.resolveStateDir("", ""), "")
  assert.equal(Model.resolveStateDir("relative/path", ""), "")
  assert.equal(Model.resolveStateDir("/tmp/../etc", "/home/user"), "/home/user/.local/state/omarchy/speedtest")
  assert.equal(Model.resolveStateDir("/home/user/.state/", "/home/user"), "/home/user/.state/omarchy/speedtest")
  assert.equal(Model.resolveStateDir("", "/home/user/"), "/home/user/.local/state/omarchy/speedtest")
})

test("parseEventLine bounds sizes, sanitizes untrusted strings, and clamps metrics", () => {
  assert.equal(Model.parseEventLine(""), null)
  assert.equal(Model.parseEventLine("not json"), null)
  assert.equal(Model.parseEventLine("{" + "a".repeat(20000) + "}"), null)

  const start = Model.parseEventLine(JSON.stringify({
    type: "testStart",
    server: { name: "<b>Cloudflare GRU</b>", location: "Sao\nPaulo" },
    isp: "<img src=x>V.tal"
  }))
  assert.deepEqual({ ...start }, {
    type: "testStart",
    serverName: "bCloudflare GRU/b",
    serverLocation: "Sao Paulo",
    ispName: "img src=xV.tal"
  })

  const dl = Model.parseEventLine(JSON.stringify({
    type: "download",
    download: { bandwidth: 125000 * 500, progress: 2.5 }
  }))
  assert.equal(dl.mbps, 500)
  assert.equal(dl.progress, 1)

  const err = Model.parseEventLine(JSON.stringify({
    type: "log",
    level: "error",
    message: "<a href='javascript:evil'>Connection reset</a>\x07"
  }))
  assert.equal(err.type, "errorLog")
  assert.equal(err.message, "a href='javascript:evil'Connection reset/a")
})

test("parseHistory enforces byte limits, entry limits, timestamp bounds, and sanitizes text", () => {
  const now = 1795674455451
  assert.deepEqual([...Model.parseHistory("x".repeat(300000), 100, now)], [])
  assert.deepEqual([...Model.parseHistory("{}", 100, now)], [])

  const raw = JSON.stringify([
    { t: now - 1000, ping: 4.2, jitter: 0.5, down: 800, up: 400, server: "<b>GRU</b>", isp: "V.tal" },
    { t: 100, ping: 4, jitter: 0.5, down: 100, up: 100 }, // invalid old timestamp
    { t: now + 999999999, ping: 4, jitter: 0.5, down: 100, up: 100 }, // far-future timestamp
    { t: now - 2000, ping: 4, jitter: 0.5, down: 0, up: 0 }, // zero transfer
    { t: now - 3000, ping: 999999, jitter: -5, down: 999999999, up: 50, server: null, isp: "<svg>" }
  ])
  const parsed = Model.parseHistory(raw, 100, now)
  assert.equal(parsed.length, 2)
  assert.equal(parsed[0].server, "bGRU/b")
  assert.equal(parsed[1].ping, 60000)
  assert.equal(parsed[1].jitter, 0)
  assert.equal(parsed[1].down, 1000000)
  assert.equal(parsed[1].isp, "svg")
  assert.equal(Model.averageField(parsed, "up"), 225)
})

test("every QML Text element in Panel.qml explicitly sets textFormat: Text.PlainText", () => {
  const lines = fs.readFileSync(panelPath, "utf8").split("\n")
  for (let i = 0; i < lines.length; i++) {
    if (/^\s*Text\s*\{/.test(lines[i])) {
      let depth = 0
      let block = ""
      for (let j = i; j < lines.length; j++) {
        block += lines[j] + "\n"
        for (const ch of lines[j]) {
          if (ch === "{") depth++
          else if (ch === "}") depth--
        }
        if (depth === 0) break
      }
      assert.match(block, /textFormat:\s*Text\.PlainText/, `Missing Text.PlainText at Panel.qml:${i + 1}`)
    }
  }
})
