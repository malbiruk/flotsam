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

public:
    explicit ShellFonts(QObject *parent = nullptr);

    QString iconFamily() const;
    QString textFamily() const;
    qreal weatherGlyphScale() const { return 1.0 / 0.894; }

    // An icon beside text that follows Text Size: 18 px at the default 14 px.
    Q_INVOKABLE int iconSize(int textSize) const { return qRound(textSize * 18.0 / 14.0); }
};
