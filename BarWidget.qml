import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.sky-digger.ikev2vpn"

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  function close() { popupOpen = false }

  readonly property color colorRed: "#e04848"
  readonly property color colorGreen: "#3fc265"

  property var profiles: []
  property bool anyConnected: false
  property bool anyConnecting: false
  property string selectedUuid: ""
  property string formMode: "edit"
  property string nameDraft: ""
  property string serverDraft: ""
  property string userDraft: ""
  property string subnetDraft: ""
  property string passwordDraft: ""
  property bool busy: false
  property string errorText: ""
  property string connectionError: ""
  property string noteText: ""
  property bool listInFlight: false
  property string pendingKind: ""

  readonly property bool iconAlert: (busy && pendingKind === "up") || anyConnecting || connectionError !== ""
  readonly property bool iconActive: iconAlert || anyConnected

  readonly property string helperPath: Qt.resolvedUrl("vpn_ctl.py").toString().replace(/^file:\/\//, "")

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function fmt(key, val) {
    return strings.t(key).replace("%1", String(val))
  }

  function currentProfile() {
    for (var i = 0; i < profiles.length; i++) {
      if (profiles[i].uuid === selectedUuid) return profiles[i]
    }
    return profiles.length > 0 ? profiles[0] : null
  }

  function refreshList() {
    if (listInFlight || listProc.running) return
    listInFlight = true
    listProc.command = ["python3", helperPath, "list"]
    listProc.running = true
  }

  function scheduleRefresh() {
    refreshDebounce.restart()
  }

  function syncDrafts() {
    if (formMode !== "edit") return
    var chosen = currentProfile()
    if (!chosen) return
    if (selectedUuid !== chosen.uuid) selectedUuid = chosen.uuid
    if (!userField.activeFocus) userDraft = String(chosen.user || "")
    if (!subnetField.activeFocus) subnetDraft = String(chosen.subnets || "").replace(/;/g, ", ")
  }

  function selectProfile(uuid) {
    selectedUuid = uuid
    formMode = "edit"
    errorText = ""
    noteText = ""
    for (var i = 0; i < profiles.length; i++) {
      if (profiles[i].uuid === uuid) {
        userDraft = String(profiles[i].user || "")
        subnetDraft = String(profiles[i].subnets || "").replace(/;/g, ", ")
      }
    }
    passwordDraft = ""
  }

  function startAdd() {
    formMode = "add"
    errorText = ""
    noteText = ""
    nameDraft = ""
    serverDraft = ""
    userDraft = ""
    subnetDraft = "192.168.0.0/24"
    passwordDraft = ""
  }

  function runAction(kind, args) {
    if (busy || actionProc.running) return
    busy = true
    errorText = ""
    noteText = ""
    pendingKind = kind
    if (kind === "up" || kind === "down") connectionError = ""
    actionProc.command = ["python3", helperPath].concat(args)
    actionProc.running = true
  }

  function handleActionOutput(raw) {
    var kind = pendingKind
    busy = false
    pendingKind = ""
    var parsed = null
    try { parsed = JSON.parse(String(raw || "").trim()) } catch (e) { parsed = null }
    if (!parsed) {
      if (kind === "up") connectionError = "Connection failed"
      errorText = String(raw || "Command failed").slice(0, 200)
    } else if (!parsed.ok) {
      if (kind === "up") connectionError = String(parsed.error || "Connection failed")
      errorText = String(parsed.error || "Error")
    } else {
      if (kind === "update-profile" || kind === "set-subnets") {
        noteText = strings.t("saved")
        passwordDraft = ""
      } else if (kind === "add-profile") {
        noteText = strings.t("created")
        formMode = "edit"
        if (parsed.uuid) selectedUuid = String(parsed.uuid)
        passwordDraft = ""
        errorText = ""
      } else if (kind === "up") {
        connectionError = ""
        popupOpen = false
      }
    }
    refreshList()
  }

  onPopupOpenChanged: if (popupOpen) refreshList()

  Process {
    id: listProc
    stdout: StdioCollector {
      onStreamFinished: {
        root.listInFlight = false
        try {
          var d = JSON.parse(String(text || ""))
          if (d.ok) {
            root.profiles = d.profiles || []
            root.anyConnected = !!d.anyConnected
            root.anyConnecting = !!d.anyConnecting
            root.syncDrafts()
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector {
      onStreamFinished: root.handleActionOutput(text)
    }
  }

  Process {
    id: nmMonitor
    command: ["nmcli", "monitor"]
    stdout: SplitParser {
      onRead: function(data) { root.scheduleRefresh() }
    }
    onExited: monitorRestartTimer.restart()
  }

  Timer {
    id: monitorRestartTimer
    interval: 5000
    repeat: false
    onTriggered: { if (!nmMonitor.running) nmMonitor.running = true }
  }

  Timer {
    id: refreshDebounce
    interval: 350
    repeat: false
    onTriggered: root.refreshList()
  }

  Component.onCompleted: {
    refreshList()
    nmMonitor.running = true
  }

  readonly property string statusText: iconAlert
    ? (connectionError !== "" && !busy && !anyConnecting ? strings.t("tooltip.error") : strings.t("tooltip.connecting"))
    : (anyConnected
       ? (currentProfile() && currentProfile().state === "connected" ? fmt("tooltip.on", currentProfile().name) : strings.t("tooltip.on").replace(" (%1)", ""))
       : strings.t("tooltip.off"))

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.anyConnected || root.iconAlert ? "󰦝" : "󰳌"
    active: root.iconActive
    activeColor: root.iconAlert ? root.colorRed : root.colorGreen
    tooltipText: root.statusText
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        var p = root.currentProfile()
        if (p && !root.busy) {
          var verb = p.state === "connected" ? "down" : "up"
          root.runAction(verb, [verb, p.uuid])
        }
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(370))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(7)

      Row {
        width: parent.width
        Text {
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }
      }

      Text {
        visible: root.profiles.length === 0 && root.formMode === "edit"
        textFormat: Text.PlainText
        text: strings.t("empty")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.WordWrap
        width: parent.width
      }

      Repeater {
        model: root.profiles
        delegate: Rectangle {
          id: profRow
          required property var modelData
          width: column.width
          radius: Style.space(5)
          border.width: 1
          border.color: (root.formMode === "edit" && profRow.modelData.uuid === root.selectedUuid)
                        ? Commons.Color.accent : "transparent"
          color: "transparent"
          implicitHeight: rowContent.implicitHeight + Style.space(10)

          MouseArea {
            anchors.fill: parent
            onClicked: root.selectProfile(profRow.modelData.uuid)
          }

          Row {
            id: rowContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.space(7)
            anchors.rightMargin: Style.space(6)
            spacing: Style.space(8)

            Column {
              width: parent.width - actionBtn.implicitWidth - parent.spacing
              spacing: Style.space(2)
              anchors.verticalCenter: parent.verticalCenter

              Text {
                textFormat: Text.PlainText
                text: profRow.modelData.name
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: root.formMode === "edit" && profRow.modelData.uuid === root.selectedUuid
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                textFormat: Text.PlainText
                text: {
                  var p = profRow.modelData
                  if (p.state === "connected") return p.ip ? strings.t("connected") + " · " + p.ip : strings.t("connected")
                  return p.state === "connecting" ? strings.t("connecting") : strings.t("disconnected")
                }
                color: profRow.modelData.state === "connected" ? root.colorGreen : Commons.Color.popups.text
                opacity: profRow.modelData.state === "connected" ? 1 : 0.7
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
            }

            Button {
              id: actionBtn
              text: profRow.modelData.state === "connected" ? strings.t("disconnect") : strings.t("connect")
              fontFamily: Style.font.family
              fontSize: Style.font.body
              bordered: true
              opacity: root.busy ? 0.5 : 1
              anchors.verticalCenter: parent.verticalCenter
              onClicked: {
                if (root.busy) return
                root.selectedUuid = profRow.modelData.uuid
                root.formMode = "edit"
                var verb = profRow.modelData.state === "connected" ? "down" : "up"
                root.runAction(verb, [verb, profRow.modelData.uuid])
              }
            }
          }
        }
      }

      Button {
        visible: root.formMode === "edit"
        width: parent.width
        text: strings.t("addProfile")
        fontFamily: Style.font.family
        fontSize: Style.font.body
        bordered: true
        onClicked: root.startAdd()
      }

      Column {
        visible: root.formMode === "add"
        width: parent.width
        spacing: Style.space(5)

        Text {
          textFormat: Text.PlainText
          text: strings.t("nameLabel")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
        TextField {
          width: parent.width
          placeholderText: strings.t("namePlaceholder")
          text: root.nameDraft
          onTextChanged: root.nameDraft = text
        }
        Text {
          textFormat: Text.PlainText
          text: strings.t("serverLabel")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
        TextField {
          width: parent.width
          placeholderText: strings.t("serverPlaceholder")
          text: root.serverDraft
          onTextChanged: root.serverDraft = text
        }
      }

      Column {
        visible: root.formMode === "edit" && !!root.currentProfile()
        width: parent.width
        spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          text: root.currentProfile() ? fmt("settingsFor", root.currentProfile().name) : ""
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
          width: parent.width
          wrapMode: Text.WordWrap
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("subnetsLabel")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
          width: parent.width
        }

        TextField {
          id: subnetField
          width: parent.width
          text: root.subnetDraft
          onTextChanged: root.subnetDraft = text
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("userLabel")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        TextField {
          id: userField
          width: parent.width
          text: root.userDraft
          onTextChanged: root.userDraft = text
        }

        Text {
          textFormat: Text.PlainText
          text: root.currentProfile() ? fmt("passwordLabel", root.currentProfile().hasPassword ? strings.t("passwordSaved") : strings.t("passwordMissing")) : ""
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        TextField {
          id: passwordFieldEdit
          width: parent.width
          password: true
          placeholderText: strings.t("passwordPlaceholder")
          text: root.passwordDraft
          onTextChanged: root.passwordDraft = text
        }

        Button {
          width: parent.width
          text: strings.t("saveChanges")
          fontFamily: Style.font.family
          fontSize: Style.font.body
          bordered: true
          onClicked: {
            if (root.busy || !root.currentProfile()) return
            root.runAction("update-profile", ["update-profile", root.currentProfile().uuid, root.userDraft, root.subnetDraft, root.passwordDraft])
          }
        }
      }

      Column {
        visible: root.formMode === "add"
        width: parent.width
        spacing: Style.space(5)

        Text {
          textFormat: Text.PlainText
          text: strings.t("userLabel")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
        TextField {
          width: parent.width
          text: root.userDraft
          onTextChanged: root.userDraft = text
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("subnetsLabel")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
        TextField {
          width: parent.width
          text: root.subnetDraft
          onTextChanged: root.subnetDraft = text
        }

        Text {
          textFormat: Text.PlainText
          text: fmt("passwordLabel", strings.t("passwordMissing"))
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
        TextField {
          width: parent.width
          password: true
          text: root.passwordDraft
          onTextChanged: root.passwordDraft = text
        }

        Button {
          width: parent.width
          text: strings.t("createProfile")
          fontFamily: Style.font.family
          fontSize: Style.font.body
          bordered: true
          onClicked: {
            if (root.busy) return
            root.runAction("add-profile", ["add-profile", root.nameDraft, root.serverDraft, root.userDraft, root.subnetDraft, root.passwordDraft])
          }
        }

        Button {
          width: parent.width
          text: strings.t("cancel")
          fontFamily: Style.font.family
          fontSize: Style.font.body
          bordered: true
          onClicked: {
            root.formMode = "edit"
            root.errorText = ""
            root.syncDrafts()
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: strings.t("applyHint")
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        width: parent.width
        wrapMode: Text.WordWrap
      }

      Text {
        visible: root.errorText !== ""
        textFormat: Text.PlainText
        text: root.errorText
        color: root.colorRed
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        width: parent.width
        wrapMode: Text.WordWrap
      }

      Text {
        visible: root.noteText !== "" && root.errorText === ""
        textFormat: Text.PlainText
        text: root.noteText
        color: root.colorGreen
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }
    }
  }
}
