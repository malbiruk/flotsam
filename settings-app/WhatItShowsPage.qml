import QtQuick
import QtQuick.Effects
import FlotsamSettings 1.0

PagePanel {
    title: "What it shows"

    SectionCard {
        title: "Music"

        SwitchRow {
            title: "Synced Lyrics"
            help: "Sends title, artist, album and length of each track to lrclib.net and lrc.cx. If they have no synced lyrics within 1.8 seconds, title and artist also go to NetEase, QQ Music and Kugou."
            keyName: "lyricsEnabled"
        }

        SwitchRow {
            title: "Scroll Long Titles"
            help: "Scroll a song title that is too long for the player. Off cuts it short."
            keyName: "marqueeTrackTitleEnabled"
        }
    }

    SectionCard {
        title: "Weather"

        SwitchRow {
            title: "Show Weather"
            help: "Gets the weather from wttr.in at start, at each refresh interval, when you change the town or units, when you refresh, and when you open it with no data yet. wttr.in sees your IP address and the town you set."
            keyName: "weatherEnabled"
        }

        TextRow {
            title: "Location"
            help: "Town or region. Empty lets wttr.in find it from your IP address."
            keyName: "weatherLocation"
            placeholder: "Automatic"
        }

        ChoiceRow {
            title: "Units"
            help: "For temperature and wind"
            keyName: "weatherUnits"
            selected: UserConfig.weatherUnits === "imperial" ? "imperial" : "metric"
            options: [
                { label: "°C, km/h", value: "metric" },
                { label: "°F, mph", value: "imperial" }
            ]
        }

        ChoiceRow {
            title: "Refresh"
            help: "How often to get the weather again"
            keyName: "weatherRefreshInterval"
            options: [
                { label: "15 min", value: 900000 },
                { label: "30 min", value: 1800000 },
                { label: "1 hour", value: 3600000 },
                { label: "2 hours", value: 7200000 }
            ]
        }
    }

    SectionCard {
        title: "Battery"

        ChoiceRow {
            title: "Show Battery"
            help: "When the island shows the battery"
            keyName: "islandBatteryMode"
            options: [
                { label: "When low", value: "low" },
                { label: "Always", value: "always" },
                { label: "Never", value: "never" }
            ]
        }

        NumberRow {
            title: "Low Means Below"
            help: "The island shows the battery when its charge is below this"
            keyName: "islandBatteryThreshold"
            minimum: 5
            maximum: 100
            unit: "%"
            visible: UserConfig.islandBatteryMode === "low"
        }
    }

    SectionCard {
        title: "Notifications"

        SwitchRow {
            title: "Do Not Disturb"
            help: "Show no pop-ups except critical ones. The bell in the notification center switches this too."
            keyName: "doNotDisturb"
        }

        NumberRow {
            title: "Pop-up Duration"
            help: "Seconds a pop-up stays if the app doesn't set its own time. Critical ones stay until you close them."
            keyName: "notificationTimeout"
            maximum: 600
            unit: "s"
        }

        NumberRow {
            title: "Low-Priority Duration"
            help: "The same for pop-ups that the app marks as less important"
            keyName: "notificationTimeoutLow"
            maximum: 600
            unit: "s"
        }
    }

    SectionCard {
        title: "Clipboard"

        SwitchRow {
            title: "Clipboard History"
            help: "Keeps copied text and pictures in ~/.cache/cliphist. Copies that a password manager marks as secret are left out. Turning it off keeps what is there. The clipboard panel can clear it."
            keyName: "clipboardHistoryEnabled"
        }
    }

    SectionCard {
        title: "Camera and Microphone"

        SwitchRow {
            title: "Camera Bubble"
            help: "Show a bubble beside the island while an app uses the camera"
            keyName: "privacyCameraBubbleEnabled"
        }

        SwitchRow {
            title: "Microphone Bubble"
            help: "Show a bubble beside the island while an app uses the microphone"
            keyName: "privacyMicBubbleEnabled"
        }
    }

    SectionCard {
        title: "Profile"

        Item {
            width: parent.width
            height: pictureRow.height

            HiddenPathDialog {
                id: fileDialog

                nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.svg", "*.gif", "*.bmp"]
                onPathAccepted: path => pathField.commit(path)
            }

            DropArea {
                id: dropArea

                anchors.fill: parent
                onDropped: drop => {
                    const dropped = drop.hasUrls ? String(drop.urls[0]) : drop.text.trim()
                    if (dropped !== "")
                        pathField.commit(dropped.startsWith("file://") ? decodeURIComponent(dropped.substring(7)) : dropped)
                }
            }

            Rectangle {
                id: picture

                readonly property bool active: dropArea.containsDrag || pictureMouse.containsMouse

                width: 52
                height: 52
                anchors.verticalCenter: parent.verticalCenter
                radius: 26
                color: Theme.componentBgColor
                border.width: 1
                border.color: active ? Theme.accentColor : Theme.inputBorderColor

                Behavior on border.color { ColorAnimation { duration: Theme.animationDuration } }

                Text {
                    anchors.centerIn: parent
                    visible: image.status !== Image.Ready
                    text: backend.homeDirectory.split("/").pop().charAt(0).toUpperCase()
                    textFormat: Text.PlainText
                    color: Theme.accentColor
                    font.family: Theme.textFontFamily
                    font.pixelSize: 20
                    font.weight: Font.Bold
                }

                Image {
                    id: image

                    anchors.fill: parent
                    // The one the island uses, set here or found.
                    source: UserConfig.avatarPath === "" ? "" : "file://" + UserConfig.avatarPath
                    fillMode: Image.PreserveAspectCrop
                    visible: false
                    asynchronous: true
                    cache: false
                }

                Rectangle {
                    id: circle

                    anchors.fill: parent
                    radius: 26
                    visible: false
                    layer.enabled: true
                }

                MultiEffect {
                    anchors.fill: parent
                    source: image
                    maskEnabled: true
                    maskSource: circle
                    visible: image.status === Image.Ready
                }

                Rectangle {
                    anchors.fill: parent
                    radius: 26
                    color: "#73000000"
                    opacity: picture.active ? 1 : 0

                    Behavior on opacity { NumberAnimation { duration: Theme.animationDuration } }

                    Text {
                        anchors.centerIn: parent
                        text: dropArea.containsDrag ? "Drop" : "Change"
                        color: "#ffffff"
                        font.family: Theme.textFontFamily
                        font.pixelSize: 10
                        font.weight: Font.Bold
                    }
                }

                MouseArea {
                    id: pictureMouse

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: fileDialog.openForPath(pathField.text)
                }
            }

            SettingRow {
                id: pictureRow

                x: 68
                width: parent.width - 68
                title: "Picture"
                help: "Your picture in the Glance, which opens when you drag the island away from its edge"
                keyName: "avatarPath"

                ConfigTextField {
                    id: pathField

                    width: 180
                    placeholderText: "Automatic (~/.face)"
                    savedText: ConfigStore.text("avatarPath")
                    onCommitted: text => ConfigStore.writeText("avatarPath", text)
                }

                PushButton {
                    id: saveButton

                    text: "Save"
                    primary: true
                    visible: pathField.dirty
                    onClicked: pathField.commit(pathField.text)
                }

                PushButton {
                    text: "Browse"
                    primary: !saveButton.visible
                    onClicked: fileDialog.openForPath(pathField.text)
                }

                PushButton {
                    text: "Clear"
                    enabled: pathField.text.length > 0
                    onClicked: pathField.commit("")
                }
            }
        }
    }
}
