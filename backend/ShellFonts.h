#pragma once

#include <QObject>
#include <QString>
#include <QtQml/qqml.h>

// The fonts built into this library, registered with Qt once per process when first used.
class ShellFonts final : public QObject {
    Q_OBJECT
    QML_ELEMENT
    QML_SINGLETON

    Q_PROPERTY(QString iconFamily READ iconFamily CONSTANT FINAL)
    Q_PROPERTY(QString textFamily READ textFamily CONSTANT FINAL)
    // Weather Icons glyphs draw 0.894 times as large in Symbols Nerd Font as in JetBrains Mono Nerd Font.
    Q_PROPERTY(qreal weatherGlyphScale READ weatherGlyphScale CONSTANT FINAL)
    // A glyph scaled so the larger side of its ink box equals that of the glyph beside it. Ink boxes, width x height:
    // at 18 px Wi-Fi U+F1EB 20.77 x 14.54 and Bluetooth U+F294 8.72 x 16.61; at 13 px bell U+F009C 9.75 x 11.38 and
    // power U+F0425 8.68 x 9.22.
    Q_PROPERTY(qreal wifiGlyphScale READ wifiGlyphScale CONSTANT FINAL)
    Q_PROPERTY(qreal powerGlyphScale READ powerGlyphScale CONSTANT FINAL)

public:
    explicit ShellFonts(QObject *parent = nullptr);

    QString iconFamily() const;
    QString textFamily() const;
    qreal weatherGlyphScale() const { return 1.0 / 0.894; }
    qreal wifiGlyphScale() const { return 16.61 / 20.77; }
    qreal powerGlyphScale() const { return 11.38 / 9.22; }

    // The icons are drawn 15 % larger than the sizes the layouts were designed with.
    static constexpr qreal iconScale = 1.15;

    Q_INVOKABLE int icon(qreal designedPx) const { return qRound(designedPx * iconScale); }
    // An icon beside text that follows Text Size: 18 px designed at the default 14 px.
    Q_INVOKABLE int iconSize(int textSize) const { return icon(textSize * 18.0 / 14.0); }
};
