#include "../common/ShippedFonts.h"
#include "shell_icons.h"

#include <QFont>
#include <QFontDatabase>
#include <QFontInfo>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QRawFont>
#include <QTemporaryDir>
#include <QtTest>

#include <memory>

// Run with an empty fontconfig: the only fonts are the ones IslandBackend loads.
class ShellFontsTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_config;
    QQmlEngine m_engine;

    // `expression` as the shell's QML reads it.
    QVariant read(const QByteArray &expression)
    {
        QQmlComponent component(&m_engine);
        component.setData("import QtQml\nimport IslandBackend\nQtObject { readonly property var value: " + expression + " }",
                          QUrl());
        std::unique_ptr<QObject> object(component.create());
        if (!object) {
            qWarning().noquote() << component.errorString();
            return {};
        }
        return object->property("value");
    }

    QString iconFamily() { return read("ShellFonts.iconFamily").toString(); }
    QString textFamily() { return read("ShellFonts.textFamily").toString(); }

private slots:
    void initTestCase()
    {
        QVERIFY(m_config.isValid());
        qputenv("XDG_CONFIG_HOME", m_config.path().toUtf8());
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));

        const QStringList families = QFontDatabase::families();
        QVERIFY2(!families.contains(QStringLiteral("Symbols Nerd Font")), qPrintable(families.join(QStringLiteral(", "))));
        QVERIFY2(!families.contains(ShippedFonts::textFamily()), qPrintable(families.join(QStringLiteral(", "))));
    }

    void bothFamiliesAreLoaded()
    {
        const QString icon = iconFamily();
        const QString text = textFamily();
        const QStringList families = QFontDatabase::families();
        QVERIFY2(families.contains(icon), qPrintable(icon + QStringLiteral(" not in ") + families.join(QStringLiteral(", "))));
        QVERIFY2(families.contains(text), qPrintable(text + QStringLiteral(" not in ") + families.join(QStringLiteral(", "))));
    }

    // A QRawFont of a missing family falls back to boxes that "support" every character, or crashes: hence the family
    // checks.
    void everyShellIconIsInTheIconFamily()
    {
        const QString family = iconFamily();
        QVERIFY(QFontDatabase::families().contains(family));
        const QRawFont font = QRawFont::fromFont(QFont(family, 16));
        QCOMPARE(font.familyName(), family);

        const QList<ShellIcons::Icon> icons = ShellIcons::used(QStringLiteral(SOURCE_DIR));
        QVERIFY(!icons.isEmpty());
        QStringList missing;
        for (const ShellIcons::Icon &icon : icons) {
            if (!font.supportsCharacter(icon.codepoint))
                missing << QStringLiteral("U+%1 in %2").arg(uint(icon.codepoint), 0, 16).arg(icon.file);
        }
        QVERIFY2(missing.isEmpty(), qPrintable(missing.join(QStringLiteral(", "))));
    }

    // An emoji, for example, is an empty box on a system without a font for it.
    void everyOtherSignIsInTheTextFamily()
    {
        const QString family = textFamily();
        QVERIFY(QFontDatabase::families().contains(family));
        const QRawFont font = QRawFont::fromFont(QFont(family, 16));
        QCOMPARE(font.familyName(), family);

        const QList<ShellIcons::Icon> signs = ShellIcons::used(QStringLiteral(SOURCE_DIR), ShellIcons::isOtherSign);
        QVERIFY(!signs.isEmpty());
        QStringList missing;
        for (const ShellIcons::Icon &sign : signs) {
            if (!font.supportsCharacter(sign.codepoint))
                missing << QStringLiteral("U+%1 in %2").arg(uint(sign.codepoint), 0, 16).arg(sign.file);
        }
        QVERIFY2(missing.isEmpty(), qPrintable(missing.join(QStringLiteral(", "))));
    }

    void textFamilyResolvesToItself()
    {
        const QString family = textFamily();
        QVERIFY(!family.isEmpty());
        QCOMPARE(QFontInfo(QFont(family)).family(), family);
    }

    void textFamilyHasLatinLetters()
    {
        const QString family = textFamily();
        QVERIFY(QFontDatabase::families().contains(family));
        const QRawFont font = QRawFont::fromFont(QFont(family));
        QCOMPARE(font.familyName(), family);
        QString missing;
        for (char16_t letter = u'A'; letter <= u'Z'; ++letter) {
            for (const QChar character : {QChar(letter), QChar(letter).toLower()}) {
                if (!font.supportsCharacter(character))
                    missing += character;
            }
        }
        QVERIFY2(missing.isEmpty(), qPrintable(missing));
    }

    void textFamilyHasFourStyles()
    {
        const QStringList styles = QFontDatabase::styles(textFamily());
        for (const QString style : {QStringLiteral("Regular"), QStringLiteral("Medium"), QStringLiteral("SemiBold"), QStringLiteral("Bold")})
            QVERIFY2(styles.contains(style), qPrintable(style + QStringLiteral(" not in ") + styles.join(QStringLiteral(", "))));
    }

    void eachWeightDrawsWithItsOwnStyle_data()
    {
        QTest::addColumn<int>("weight");
        QTest::addColumn<QString>("style");
        QTest::newRow("medium") << 500 << QStringLiteral("Medium");
        QTest::newRow("demibold") << 600 << QStringLiteral("SemiBold");
        QTest::newRow("bold") << 700 << QStringLiteral("Bold");
    }

    void eachWeightDrawsWithItsOwnStyle()
    {
        QFETCH(int, weight);
        QFETCH(QString, style);
        const QString family = textFamily();
        QVERIFY(QFontDatabase::families().contains(family));
        QFont font(family);
        font.setWeight(QFont::Weight(weight));
        QCOMPARE(QRawFont::fromFont(font).styleName(), style);
    }

    void textFamilyIsTheSharedName()
    {
        QCOMPARE(textFamily(), ShippedFonts::textFamily());
    }

    void userConfigWithNoFileUsesTheTextFamily()
    {
        QCOMPARE(read("UserConfig.textFontFamily").toString(), textFamily());
        QCOMPARE(read("UserConfig.heroFontFamily").toString(), textFamily());
        QCOMPARE(read("UserConfig.timeFontFamily").toString(), textFamily());
    }

    void userConfigWithNoFileSizes()
    {
        QCOMPARE(read("UserConfig.bodyFontSize").toInt(), 14);
        QCOMPARE(read("UserConfig.islandHeight").toInt(), 32);
    }

    void iconsDrawAtTheirDesignedSize()
    {
        QCOMPARE(read("ShellFonts.icon(18)").toInt(), 18);
        QCOMPARE(read("ShellFonts.iconSize(14)").toInt(), 18);
    }
};

QTEST_MAIN(ShellFontsTests)
#include "shell_fonts_tests.moc"
