import QtQuick
import FlotsamSettings 1.0

PagePanel {
    title: "Look"

    SectionCard {
        title: "Island"

        ChoiceRow {
            title: "Screen Edge"
            help: "Where the island sits"
            keyName: "islandEdge"
            options: [
                { label: "Top", value: "top" },
                { label: "Bottom", value: "bottom" }
            ]
        }

        SliderRow {
            title: "Width"
            help: "Width while it shows only the clock"
            keyName: "islandWidth"
            from: 40
            to: 600
            unit: "px"
        }

        SliderRow {
            title: "Height"
            help: "Height while nothing is open"
            keyName: "islandHeight"
            from: 20
            to: 120
            unit: "px"
        }

        SliderRow {
            title: "Horizontal Position"
            help: "Where the island's center sits, left (0 %) to right (100 %)"
            keyName: "islandPositionX"
            to: 100
            minimum: 0
            maximum: 100
            unit: "%"
        }

        SliderRow {
            title: "Gap to Edge"
            help: "Space between the island and the screen edge"
            keyName: "islandTopMargin"
            to: 100
            minimum: 0
            unit: "px"
        }

        SliderRow {
            title: "Background Opacity"
            help: "0 % is see-through, 100 % is solid"
            keyName: "islandBackgroundOpacity"
            to: 100
            minimum: 0
            maximum: 100
            unit: "%"
        }

        SwitchRow {
            title: "Background Blur"
            help: "Blur what shows through the island and its panels. Needs an opacity between 1 and 99 %."
            keyName: "islandBlurEnabled"
        }
    }

    SectionCard {
        title: "Clock"

        ChoiceRow {
            title: "Format"
            help: "How the island writes the time"
            keyName: "clockFormat"
            options: [
                { label: "12 hour", value: "12" },
                { label: "24 hour", value: "24" }
            ]
        }

        SwitchRow {
            title: "Seconds"
            help: "Show seconds on the island. The screen is then redrawn every second."
            keyName: "clockSecondsEnabled"
        }
    }

    SectionCard {
        title: "Colors"

        SwitchRow {
            title: "Use a Palette File"
            help: "Take the island's colors from a file, for example one that a wallpaper tool writes"
            keyName: "colorPaletteEnabled"
        }

        TextRow {
            title: "Palette File"
            help: "A JSON file with colors. Empty means colors.json in the settings folder."
            keyName: "colorsFilePath"
            placeholder: backend.configDir + "/colors.json"
        }
    }

    SectionCard {
        title: "Fonts"

        FontRow {
            title: "Text"
            help: "Font of most text"
            keyName: "textFontFamily"
        }

        FontRow {
            title: "Headings"
            help: "Font of titles and big numbers"
            keyName: "heroFontFamily"
        }

        FontRow {
            title: "Clock"
            help: "Font of the time on the island"
            keyName: "timeFontFamily"
        }

        NumberRow {
            title: "Text Size"
            help: "Size of the clock and song title on the island, the displays that pop up on it and dictation (icons too), the player and timer, and the tray menu"
            keyName: "bodyFontSize"
            maximum: 200
            unit: "px"
        }
    }
}
