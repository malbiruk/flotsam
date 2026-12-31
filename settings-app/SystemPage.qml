import QtQuick
import FlotsamSettings 1.0

PagePanel {
    title: "System"

    SectionCard {
        id: power

        // As the island reads it: "none" is disabled too, anything unknown is auto.
        readonly property string service: {
            const name = UserConfig.powerProfileDriver.trim().toLowerCase()
            return name === "none" ? "disabled" : ["powerprofilesctl", "tlp", "disabled"].includes(name) ? name : "auto"
        }
        readonly property bool usesTlp: service === "tlp" || service === "auto" && !backend.hasPowerProfiles

        title: "Power modes"

        ChoiceRow {
            title: "Service"
            help: {
                if (power.service === "disabled")
                    return "The control center shows no power modes"
                if (power.service === "tlp")
                    return "Uses TLP, which asks for your password"
                if (backend.hasPowerProfiles)
                    return "Uses Power Profiles Daemon or tuned-ppd, without a password"
                if (power.service === "powerprofilesctl")
                    return "Neither Power Profiles Daemon nor tuned-ppd was found"
                return backend.hasTlp() ? "Found TLP, which asks for your password" : "No supported service was found"
            }
            keyName: "powerProfileDriver"
            selected: power.service
            options: [
                { label: "Auto", value: "auto" },
                { label: "Power Profiles Daemon", value: "powerprofilesctl" },
                { label: "TLP", value: "tlp" },
                { label: "Disabled", value: "disabled" }
            ]
        }

        ChoiceRow {
            title: "TLP Permission"
            help: selected === "skip" ? "The control center shows no power modes"
                                      : "Changing the power mode asks for your password"
            keyName: "tlpPermissionMode"
            visible: power.usesTlp
            selected: UserConfig.tlpPermissionMode.trim() === "skip" ? "skip" : "ask"
            options: [
                { label: "Hide", value: "skip" },
                { label: "Ask for Password", value: "ask" }
            ]
        }
    }

    SectionCard {
        title: "Commands"

        CommandRow {
            title: "Lock"
            help: "The screen locker that Lock in the power menu starts, for example gtklock -d. Empty tries gtklock, swaylock, hyprlock, then loginctl lock-session. Quotes work as in a shell, variables and pipes don't."
            keyName: "lockCommand"
            placeholder: "Automatic"
        }

        CommandRow {
            title: "Caffeine"
            help: "Adds a button that keeps the screen awake to the control center. It runs the command with toggle and with status, which has to print on or off."
            keyName: "idleInhibitCommand"
            placeholder: "Not set"
        }
    }

    component CommandRow: TextRow {
        id: command

        stored: ConfigStore.text(keyName)

        PushButton {
            text: "Clear"
            enabled: command.field.text.length > 0
            onClicked: command.field.commit("")
        }
    }
}
