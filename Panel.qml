import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Minimal internet connection measurement widget for Omarchy. Two side-by-side
// logarithmic arc gauges (download and upload), each with its own colour and
// directional particle animation, plus latency, jitter and persistent history.
Panel {
  id: root
  moduleName: "archguima.speedtest"
  ipcTarget: "archguima.speedtest"
  manageIpc: true

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ---------------------------------------------------------------- paths
  readonly property string pluginDir: {
    var raw = String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/+$/, "")
    try { return decodeURIComponent(raw) } catch (e) { return raw }
  }
  readonly property string runnerScript: pluginDir + "/scripts/speedtest-runner.py"

  // ---------------------------------------------------------------- palette
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  function fade(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  // Download and upload each own a colour, used by the gauges, the particles
  // and the numbers, so the two directions read apart at a glance.
  readonly property color downColor: "#22d3ee"
  readonly property color upColor: "#a78bfa"
  readonly property color phaseColor: testStatus === "upload" ? upColor
    : (testStatus === "download" || testStatus === "done") ? downColor : accent

  // ---------------------------------------------------------------- icons
  readonly property string iconGauge: String.fromCodePoint(0xF04C5)
  readonly property string iconPing: String.fromCodePoint(0xF0430)
  readonly property string iconDown: String.fromCodePoint(0xF01DA)
  readonly property string iconUp: String.fromCodePoint(0xF0552)
  readonly property string iconPlay: String.fromCodePoint(0xF040A)
  readonly property string iconStop: String.fromCodePoint(0xF04DB)
  readonly property string iconAgain: String.fromCodePoint(0xF0450)
  readonly property string iconGear: String.fromCodePoint(0xF0493)
  readonly property string iconTrash: String.fromCodePoint(0xF01B4)

  // ---------------------------------------------------------------- state
  // idle | connecting | ping | download | upload | done | error
  property string testStatus: "idle"
  property bool expectedStop: false
  property bool restartPending: false
  property real pingMs: 0
  property real jitterMs: 0
  property real downloadMbps: 0
  property real uploadMbps: 0
  property real phaseProgress: 0
  property string serverName: ""
  property string serverLocation: ""
  property string ispName: ""
  property string errorKey: ""
  property string errorDetail: ""

  // History of finished measurements, newest first, kept on disk.
  readonly property int historyMax: Model.MAX_HISTORY_ENTRIES
  readonly property string stateDir: Model.resolveStateDir(
    Quickshell.env("XDG_STATE_HOME"),
    Quickshell.env("HOME")
  )
  property bool storeReady: false
  property bool historyLoaded: false
  property bool pendingSave: false
  property var history: []
  property bool showHistory: false
  property bool confirmClear: false

  readonly property bool running: testStatus === "connecting" || testStatus === "ping"
    || testStatus === "download" || testStatus === "upload"
  readonly property bool transferring: testStatus === "download" || testStatus === "upload"
  readonly property bool animationsOn: Style.duration(1000) > 0

  readonly property real maxScale: 1000
  readonly property real liveMbps: testStatus === "download" ? downloadMbps
    : testStatus === "upload" ? uploadMbps
    : testStatus === "done" ? downloadMbps : 0
  readonly property real activeFrac: Math.min(1, Math.log(1 + Math.max(0, liveMbps)) / Math.log(1 + maxScale))

  // Flow animation: phase of the pulses travelling round the dot ring, always
  // advancing [0..1); upload reverses direction in Dial itself.
  property real flowPhase: 0
  readonly property real flowRate: !running ? 0 : (transferring ? 0.06 + 0.9 * activeFrac : 0.05)

  // Particle clock: always forward, faster the faster the link is.
  property real particlePhase: 0

  // Subtle bar icon breathing state via WidgetButton.dimmed without breaking
  // WidgetButton's own opacity binding.
  property bool barPulseDim: false

  // ---------------------------------------------------------------- helpers
  function fmt(v) {
    return Commons.I18n.formatNumber(v, v < 10 ? 1 : 0)
  }

  readonly property string statusLabel: {
    if (testStatus === "error") {
      if (errorDetail !== "") return errorDetail
      return strings.t(errorKey !== "" ? errorKey : "error.generic")
    }
    return strings.t("status." + testStatus)
  }

  readonly property string footerText: {
    if (serverName === "") return strings.t("footer.powered")
    var s = serverName
    if (serverLocation !== "") s += " · " + serverLocation
    return s
  }

  // ---------------------------------------------------------------- history
  function loadHistory(raw) {
    var diskEntries = Model.parseHistory(raw, historyMax, Date.now())
    if (history.length > 0 && pendingSave) {
      history = history.concat(diskEntries).slice(0, historyMax)
    } else {
      history = diskEntries
    }
    historyLoaded = true
    if (pendingSave) {
      pendingSave = false
      flushHistory()
    }
  }

  function recordResult() {
    if (downloadMbps <= 0 && uploadMbps <= 0) return
    var entry = {
      t: Date.now(),
      ping: Model.clampNumber(pingMs, Model.MAX_LATENCY_MS),
      jitter: Model.clampNumber(jitterMs, Model.MAX_LATENCY_MS),
      down: Model.clampNumber(downloadMbps, Model.MAX_SPEED_MBPS),
      up: Model.clampNumber(uploadMbps, Model.MAX_SPEED_MBPS),
      server: Model.cleanText(serverName, 48),
      isp: Model.cleanText(ispName, 40)
    }
    history = [entry].concat(history).slice(0, historyMax)
    saveHistory()
  }

  function clearHistory() {
    history = []
    confirmClear = false
    saveHistory()
  }

  function saveHistory() {
    if (stateDir === "") return
    if (!storeReady || !historyLoaded) {
      pendingSave = true
      return
    }
    flushHistory()
  }

  function flushHistory() {
    if (storeReady) {
      historyFile.setText(JSON.stringify(root.history))
    }
  }

  function toggleHistory() {
    showHistory = !showHistory
    confirmClear = false
  }

  function entryDate(t) {
    return Qt.locale(Commons.I18n.formatLocale).toString(new Date(t), "d MMM  HH:mm")
  }

  function average(key) {
    return Model.averageField(history, key)
  }

  Component.onCompleted: {
    if (root.stateDir !== "") storePrepare.running = true
  }

  // Once at startup: create private state directory (0700) and file (0600).
  Process {
    id: storePrepare
    command: ["bash", "-c",
      "umask 077\n" +
      "dir=$1\n" +
      "mkdir -p -- \"$dir\" && chmod 700 -- \"$dir\" || exit 1\n" +
      "file=$dir/history.json\n" +
      "if [[ -L $file ]]; then rm -f -- \"$file\"; fi\n" +
      "touch -- \"$file\" && chmod 600 -- \"$file\"\n",
      "omarchy-speedtest-state", root.stateDir]
    onExited: function(code) {
      root.storeReady = (code === 0)
    }
  }

  FileView {
    id: historyFile
    path: root.storeReady ? root.stateDir + "/history.json" : ""
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadHistory(text())
    onLoadFailed: root.loadHistory("")
  }

  Timer {
    id: confirmTimer
    interval: 3000
    running: root.confirmClear
    onTriggered: root.confirmClear = false
  }

  // ---------------------------------------------------------------- control
  function startTest() {
    showHistory = false
    confirmClear = false
    if (speedProc.running) {
      if (expectedStop) restartPending = true
      return
    }
    expectedStop = false
    restartPending = false
    pingMs = 0; jitterMs = 0; downloadMbps = 0; uploadMbps = 0
    phaseProgress = 0
    serverName = ""; serverLocation = ""; ispName = ""
    errorKey = ""; errorDetail = ""
    testStatus = "connecting"
    speedProc.command = ["/usr/bin/python3", "-u", root.runnerScript]
    speedProc.running = true
    watchdog.restart()
  }

  function stopTest() {
    watchdog.stop()
    restartPending = false
    if (speedProc.running) {
      expectedStop = true
      speedProc.running = false
    }
    testStatus = "idle"
  }

  function toggleTest() {
    if (running) stopTest()
    else startTest()
  }

  function handleLine(line) {
    if (expectedStop) return
    var ev = Model.parseEventLine(line)
    if (!ev) return

    if (running) watchdog.restart()

    if (ev.type === "testStart") {
      serverName = ev.serverName
      serverLocation = ev.serverLocation
      ispName = ev.ispName
    } else if (ev.type === "ping") {
      testStatus = "ping"
      pingMs = ev.latency
      jitterMs = ev.jitter
      phaseProgress = ev.progress
    } else if (ev.type === "download") {
      testStatus = "download"
      downloadMbps = ev.mbps
      phaseProgress = ev.progress
    } else if (ev.type === "upload") {
      testStatus = "upload"
      uploadMbps = ev.mbps
      phaseProgress = ev.progress
    } else if (ev.type === "result") {
      if (ev.hasPing) { pingMs = ev.latency; jitterMs = ev.jitter }
      if (ev.hasDownload) downloadMbps = ev.downloadMbps
      if (ev.hasUpload) uploadMbps = ev.uploadMbps
      phaseProgress = 1
      testStatus = "done"
      watchdog.stop()
      recordResult()
    } else if (ev.type === "errorLog") {
      errorDetail = ev.message
    }
  }

  // omarchy-shell archguima.speedtest.run start|stop|toggle|history
  ShellIpc {
    target: "archguima.speedtest.run"
    function start(): void { root.open(); root.startTest() }
    function stop(): void { root.stopTest() }
    function toggle(): void { root.toggleTest() }
    function history(): void { root.open(); root.toggleHistory() }
  }

  Process {
    id: speedProc
    stdout: SplitParser { onRead: function(line) { root.handleLine(line) } }
    stderr: SplitParser { onRead: function(line) { root.handleLine(line) } }
    onExited: function(exitCode) {
      watchdog.stop()
      if (root.restartPending) {
        root.restartPending = false
        root.expectedStop = false
        Qt.callLater(root.startTest)
        return
      }
      if (root.expectedStop) {
        root.expectedStop = false
        return
      }
      if (root.testStatus !== "done") {
        if (root.errorDetail === "" && root.errorKey === "") {
          root.errorKey = (exitCode === 126 || exitCode === 127) ? "error.missing" : "error.generic"
        }
        root.testStatus = "error"
      }
    }
  }

  Timer {
    id: watchdog
    interval: 45000
    repeat: false
    onTriggered: {
      root.errorDetail = ""
      root.errorKey = "error.timeout"
      if (speedProc.running) {
        root.expectedStop = true
        speedProc.running = false
      }
      root.testStatus = "error"
    }
  }

  Timer {
    id: barPulseTimer
    interval: 700
    repeat: true
    running: root.running && root.animationsOn
    onTriggered: root.barPulseDim = !root.barPulseDim
    onRunningChanged: if (!running) root.barPulseDim = false
  }

  FrameAnimation {
    running: root.opened && root.running && root.animationsOn
    onTriggered: {
      var p = root.flowPhase + frameTime * root.flowRate
      root.flowPhase = p - Math.floor(p)
      if (root.transferring) {
        var q = root.particlePhase + frameTime * (0.4 + 1.6 * root.activeFrac)
        root.particlePhase = q - Math.floor(q)
      }
    }
  }

  onOpenedChanged: {
    if (opened) Qt.callLater(function() {
      if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
    })
  }

  // ---------------------------------------------------------------- dial
  // One gauge per direction: arc on a log scale, a dot ring, its own
  // particles (download streaks fly in, upload dots rise out) and readout.
  component Dial: Item {
    id: dial
    property string key: "download"
    property real value: 0
    property color tint: root.accent
    property string icon: ""

    readonly property bool active: root.testStatus === key
    readonly property bool has: value > 0
    readonly property real targetFrac: Math.min(1, Math.log(1 + Math.max(0, value)) / Math.log(1 + root.maxScale))
    property real frac: targetFrac
    Behavior on frac { NumberAnimation { duration: Style.duration(280); easing.type: Easing.OutCubic } }
    property real shown: value
    Behavior on shown { NumberAnimation { duration: Style.duration(250); easing.type: Easing.OutCubic } }

    height: cy + radius * 0.72 + Style.space(20)

    readonly property real cx: width / 2
    readonly property real cy: width / 2
    readonly property real stroke: Style.space(4)
    readonly property real radius: width / 2 - stroke - Style.space(4)
    readonly property real ringRadius: radius - Style.space(10)
    readonly property real startDeg: 135
    readonly property real spanDeg: 270
    readonly property real arcFrac: frac > 0.003 ? frac : 0

    function pointAt(f, r) {
      var a = (startDeg + spanDeg * f) * Math.PI / 180
      return Qt.point(cx + r * Math.cos(a), cy + r * Math.sin(a))
    }

    Shape {
      anchors.fill: parent
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        strokeColor: root.fade(root.foreground, 0.12)
        strokeWidth: dial.stroke
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: dial.cx; centerY: dial.cy
          radiusX: dial.radius; radiusY: dial.radius
          startAngle: dial.startDeg; sweepAngle: dial.spanDeg
        }
      }
    }

    Shape {
      anchors.fill: parent
      visible: dial.arcFrac > 0
      preferredRendererType: Shape.CurveRenderer
      ShapePath {
        strokeColor: dial.tint
        strokeWidth: dial.stroke
        fillColor: "transparent"
        capStyle: ShapePath.RoundCap
        PathAngleArc {
          centerX: dial.cx; centerY: dial.cy
          radiusX: dial.radius; radiusY: dial.radius
          startAngle: dial.startDeg
          sweepAngle: dial.spanDeg * dial.arcFrac
        }
      }
    }

    // Glowing tip
    Item {
      visible: dial.arcFrac > 0
      readonly property point p: dial.pointAt(dial.frac, dial.radius)
      x: p.x; y: p.y
      Rectangle {
        id: halo
        anchors.centerIn: parent
        width: dial.stroke * 3.4; height: width; radius: width / 2
        color: root.fade(dial.tint, 0.28)
        SequentialAnimation on scale {
          running: dial.active && root.opened && root.animationsOn
          loops: Animation.Infinite
          NumberAnimation { from: 0.9; to: 1.3; duration: Style.duration(280); easing.type: Easing.OutCubic }
          NumberAnimation { to: 0.9; duration: Style.duration(240); easing.type: Easing.OutCubic }
          onRunningChanged: if (!running) halo.scale = 1.0
        }
      }
      Rectangle {
        anchors.centerIn: parent
        width: dial.stroke * 1.6; height: width; radius: width / 2
        color: root.foreground
      }
    }

    // Dot ring
    Repeater {
      model: 32
      Rectangle {
        required property int index
        readonly property real t: index / 31
        readonly property point p: dial.pointAt(t, dial.ringRadius)
        readonly property real wave: {
          if (!dial.active) return 0
          var delta = dial.key === "upload" ? (t + root.flowPhase) : (t - root.flowPhase)
          var c = Math.cos(2 * Math.PI * 3 * delta)
          return Math.pow(Math.max(0, c), 10)
        }
        readonly property bool lit: dial.arcFrac > 0 && t <= dial.frac + 0.0001
        width: Style.space(2.5); height: width; radius: width / 2
        x: p.x - width / 2; y: p.y - height / 2
        color: lit || wave > 0.2 ? dial.tint : root.foreground
        opacity: 0.12 + (lit ? 0.18 : 0) + 0.7 * wave
        scale: 1 + 0.6 * wave
      }
    }

    // Download: streaks flying in
    Repeater {
      model: dial.key === "download" ? 14 : 0
      Rectangle {
        required property int index
        readonly property real a: 0.05 + 0.90 * ((index * 0.381966) % 1)
        readonly property real t: (root.particlePhase + (index * 0.618034) % 1) % 1
        readonly property point p: dial.pointAt(a, dial.radius * (1.04 - 0.42 * t))
        visible: dial.active
        width: Style.space(4) + Style.space(8) * dial.frac
        height: Style.space(2)
        radius: height / 2
        x: p.x - width / 2; y: p.y - height / 2
        rotation: dial.startDeg + dial.spanDeg * a
        color: dial.tint
        opacity: Math.sin(Math.PI * t) * 0.8
      }
    }

    // Upload: dots rising out
    Repeater {
      model: dial.key === "upload" ? 14 : 0
      Rectangle {
        required property int index
        readonly property real a: 0.05 + 0.90 * ((index * 0.618034 + 0.19) % 1)
        readonly property real t: (root.particlePhase + (index * 0.381966) % 1) % 1
        readonly property point p: dial.pointAt(a, dial.radius * (0.62 + 0.42 * t))
        visible: dial.active
        width: Style.space(3) + Style.space(2) * dial.frac
        height: width
        radius: width / 2
        x: p.x - width / 2; y: p.y - height / 2
        color: dial.tint
        opacity: Math.sin(Math.PI * t) * 0.85
      }
    }

    // Readout
    Column {
      x: dial.cx - width / 2
      y: dial.cy - height / 2
      spacing: 0
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: dial.has ? root.fmt(dial.shown) : "—"
        color: dial.active || dial.has ? dial.tint : root.fade(root.foreground, 0.5)
        font.family: root.fontFamily
        font.pixelSize: Style.space(22)
        font.weight: Font.Light
        Behavior on color { ColorAnimation { duration: Style.duration(180) } }
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: "Mbps"
        color: root.fade(root.foreground, 0.5)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body * 0.75
      }
    }

    // Label in the opening of the arc
    Row {
      x: dial.cx - width / 2
      y: dial.cy + dial.radius * 0.72
      spacing: Style.space(4)
      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: dial.icon
        color: dial.active || dial.has ? dial.tint : root.fade(root.foreground, 0.5)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: strings.t("stat." + dial.key)
        color: root.fade(root.foreground, dial.active ? 0.9 : 0.55)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body * 0.8
      }
    }
  }

  // ---------------------------------------------------------------- bar
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.iconGauge
    dimmed: root.barPulseDim
    tooltipText: root.running && root.transferring
      ? strings.t("tooltip.running").arg(root.fmt(root.liveMbps) + " Mbps")
      : strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.LeftButton) root.toggle()
      else if (mouseButton === Qt.MiddleButton) root.toggleTest()
    }
  }

  // ---------------------------------------------------------------- panel
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(340))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      implicitHeight: column.implicitHeight

      onActivateRequested: {
        if (!root.showHistory) root.toggleTest()
      }
      onCloseRequested: {
        if (root.showHistory) root.showHistory = false
        else root.close()
      }
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        spacing: Style.space(10)

        // ------------------------------------------------ header
        Item {
          width: parent.width
          height: Math.max(headerTitle.implicitHeight, gearButton.implicitHeight)

          PanelSectionHeader {
            id: headerTitle
            anchors.left: parent.left
            anchors.right: gearButton.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            elide: Text.ElideRight
            text: (root.showHistory ? strings.t("history.title") : strings.t("title")).toUpperCase()
            foreground: root.foreground
            fontFamily: root.fontFamily
            font.letterSpacing: 1.0
          }

          PanelActionButton {
            id: gearButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            focusable: true
            iconText: root.iconGear
            outlined: root.showHistory
            tooltipText: root.showHistory ? strings.t("history.back") : strings.t("history.open")
            foreground: root.foreground
            fontFamily: root.fontFamily
            onClicked: root.toggleHistory()
          }
        }

        // ------------------------------------------------ dials
        Row {
          id: dials
          width: parent.width
          visible: !root.showHistory
          spacing: Style.space(12)

          Dial {
            width: (dials.width - dials.spacing) / 2
            key: "download"
            value: root.downloadMbps
            tint: root.downColor
            icon: root.iconDown
          }
          Dial {
            width: (dials.width - dials.spacing) / 2
            key: "upload"
            value: root.uploadMbps
            tint: root.upColor
            icon: root.iconUp
          }
        }

        // ------------------------------------------------ status
        Column {
          width: parent.width
          visible: !root.showHistory
          spacing: Style.space(6)

          Text {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: root.statusLabel
            color: root.testStatus === "error" ? root.urgent
              : root.running ? root.phaseColor : root.fade(root.foreground, 0.6)
            font.family: root.fontFamily
            font.pixelSize: Style.font.body * 0.85
            Behavior on color { ColorAnimation { duration: Style.duration(180) } }
          }

          Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width * 0.5
            height: 2
            radius: 1
            color: root.fade(root.foreground, 0.1)
            opacity: root.running ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
            Rectangle {
              height: parent.height; radius: 1
              width: parent.width * Math.min(1, root.phaseProgress)
              color: root.phaseColor
              Behavior on width { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
            }
          }
        }

        // ------------------------------------------------ ping
        Column {
          id: pingStat
          width: parent.width
          visible: !root.showHistory
          spacing: Style.space(3)

          readonly property bool active: root.testStatus === "ping"
          readonly property bool has: root.pingMs > 0

          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(4)
            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: root.iconPing
              color: pingStat.active || pingStat.has ? root.accent : root.fade(root.foreground, 0.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: strings.t("stat.ping")
              color: root.fade(root.foreground, pingStat.active ? 0.9 : 0.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.8
            }
          }

          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            textFormat: Text.PlainText
            text: pingStat.has ? root.fmt(root.pingMs) + " ms" : "—"
            color: pingStat.active ? root.accent : (pingStat.has ? root.foreground : root.fade(root.foreground, 0.35))
            font.family: root.fontFamily
            font.pixelSize: Style.font.body * 1.05
            Behavior on color { ColorAnimation { duration: Style.duration(180) } }
          }
        }

        Text {
          width: parent.width
          visible: !root.showHistory && root.jitterMs > 0
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: strings.t("stat.jitter").arg(root.fmt(root.jitterMs))
            + (root.ispName !== "" ? "  ·  " + root.ispName : "")
          color: root.fade(root.foreground, 0.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.body * 0.75
          elide: Text.ElideRight
        }

        // ------------------------------------------------ history
        Column {
          id: historyView
          width: parent.width
          visible: root.showHistory
          spacing: Style.space(6)

          readonly property real colDate: width * 0.34
          readonly property real colDown: width * 0.24
          readonly property real colUp: width * 0.24
          readonly property real colPing: width * 0.18

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.history.length === 0 ? ""
              : strings.tn("history.count", root.history.length).arg(Commons.I18n.formatNumber(root.history.length))
            color: root.fade(root.foreground, 0.5)
            font.family: root.fontFamily
            font.pixelSize: Style.font.body * 0.75
            visible: root.history.length > 0
          }

          // Averages
          Row {
            width: parent.width
            visible: root.history.length > 0
            Text {
              width: historyView.colDate
              textFormat: Text.PlainText
              text: strings.t("history.average")
              color: root.fade(root.foreground, 0.5)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.8
            }
            Text {
              width: historyView.colDown
              textFormat: Text.PlainText
              text: root.fmt(root.average("down"))
              color: root.downColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.85
              font.bold: true
            }
            Text {
              width: historyView.colUp
              textFormat: Text.PlainText
              text: root.fmt(root.average("up"))
              color: root.upColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.85
              font.bold: true
            }
            Text {
              width: historyView.colPing
              textFormat: Text.PlainText
              text: root.fmt(root.average("ping"))
              color: root.fade(root.foreground, 0.7)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.85
              font.bold: true
            }
          }

          // Column titles
          Row {
            width: parent.width
            Text {
              width: historyView.colDate
              textFormat: Text.PlainText
              text: strings.t("history.date")
              color: root.fade(root.foreground, 0.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.7
            }
            Text {
              width: historyView.colDown
              textFormat: Text.PlainText
              text: root.iconDown + " Mbps"
              color: root.fade(root.downColor, 0.8)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.7
            }
            Text {
              width: historyView.colUp
              textFormat: Text.PlainText
              text: root.iconUp + " Mbps"
              color: root.fade(root.upColor, 0.8)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.7
            }
            Text {
              width: historyView.colPing
              textFormat: Text.PlainText
              text: root.iconPing + " ms"
              color: root.fade(root.foreground, 0.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.7
            }
          }

          Item {
            width: parent.width
            height: Style.space(200)

            ListView {
              anchors.fill: parent
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              model: root.history

              delegate: Item {
                required property var modelData
                width: ListView.view.width
                height: Style.space(26)

                Row {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width
                  Text {
                    width: historyView.colDate
                    textFormat: Text.PlainText
                    text: root.entryDate(modelData.t)
                    elide: Text.ElideRight
                    color: root.fade(root.foreground, 0.6)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body * 0.8
                  }
                  Text {
                    width: historyView.colDown
                    textFormat: Text.PlainText
                    text: root.fmt(modelData.down)
                    color: root.downColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body * 0.9
                  }
                  Text {
                    width: historyView.colUp
                    textFormat: Text.PlainText
                    text: root.fmt(modelData.up)
                    color: root.upColor
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body * 0.9
                  }
                  Text {
                    width: historyView.colPing
                    textFormat: Text.PlainText
                    text: root.fmt(modelData.ping)
                    color: root.fade(root.foreground, 0.5)
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.body * 0.9
                  }
                }
              }
            }

            Text {
              anchors.centerIn: parent
              visible: root.history.length === 0
              textFormat: Text.PlainText
              text: strings.t("history.empty")
              color: root.fade(root.foreground, 0.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body * 0.85
            }
          }

          Item {
            width: parent.width
            height: clearButton.implicitHeight
            visible: root.history.length > 0

            Button {
              id: clearButton
              anchors.right: parent.right
              focusable: true
              bordered: true
              iconText: root.iconTrash
              text: root.confirmClear ? strings.t("history.confirm") : strings.t("history.clear")
              foreground: root.confirmClear ? root.urgent : root.foreground
              fontFamily: root.fontFamily
              onClicked: {
                if (root.confirmClear) root.clearHistory()
                else root.confirmClear = true
              }
            }
          }
        }

        PanelSeparator {
          width: parent.width
          foreground: root.foreground
        }

        // ------------------------------------------------ actions
        Item {
          width: parent.width
          height: actionButton.implicitHeight

          Text {
            anchors.left: parent.left
            anchors.right: actionButton.left
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: root.footerText
            color: root.fade(root.foreground, 0.45)
            font.family: root.fontFamily
            font.pixelSize: Style.font.body * 0.75
            elide: Text.ElideRight
          }

          Button {
            id: actionButton
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            focusable: true
            bordered: true
            iconText: root.running ? root.iconStop
              : (root.testStatus === "idle" ? root.iconPlay : root.iconAgain)
            text: root.running ? strings.t("action.stop")
              : (root.testStatus === "idle" ? strings.t("action.start") : strings.t("action.again"))
            foreground: root.running ? root.urgent : root.foreground
            fontFamily: root.fontFamily
            onClicked: root.toggleTest()
          }
        }
      }
    }
  }
}
