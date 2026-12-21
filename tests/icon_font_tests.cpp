#include "shell_icons.h"

#include <QRawFont>
#include <QtTest>

class IconFontTests : public QObject {
    Q_OBJECT

private slots:
    void everyShellIconIsInTheShippedFont();
};

void IconFontTests::everyShellIconIsInTheShippedFont()
{
    const QRawFont font(QStringLiteral(ICON_FONT_FILE), 16);
    QVERIFY(font.isValid());

    const QList<ShellIcons::Icon> icons = ShellIcons::used(QStringLiteral(SHELL_SOURCE_DIR));
    QVERIFY(!icons.isEmpty());
    QStringList missing;
    for (const ShellIcons::Icon &icon : icons) {
        if (!font.supportsCharacter(icon.codepoint))
            missing << QStringLiteral("U+%1 in %2").arg(uint(icon.codepoint), 0, 16).arg(icon.file);
    }
    QVERIFY2(missing.isEmpty(), qPrintable(missing.join(QStringLiteral(", "))));
}

QTEST_MAIN(IconFontTests)

#include "icon_font_tests.moc"
