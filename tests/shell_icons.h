#pragma once

#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QList>
#include <QRegularExpression>
#include <QString>
#include <QStringList>

// The icons the shell's QML shows: the private-use codepoints in shell.qml, DynamicIslandWindow.qml and qml/.
namespace ShellIcons {

struct Icon {
    char32_t codepoint;
    QString file;
};

// The text with its \u{...} and \uXXXX escapes replaced by what they stand for.
inline QString unescaped(const QString &text)
{
    static const QRegularExpression escape(QStringLiteral(R"(\\u\{([0-9A-Fa-f]+)\}|\\u([0-9A-Fa-f]{4}))"));
    QString result;
    qsizetype last = 0;
    QRegularExpressionMatchIterator matches = escape.globalMatch(text);
    while (matches.hasNext()) {
        const QRegularExpressionMatch match = matches.next();
        result += text.mid(last, match.capturedStart() - last);
        if (match.hasCaptured(1)) {
            const char32_t codepoint = match.captured(1).toUInt(nullptr, 16);
            result += QString::fromUcs4(&codepoint, 1);
        } else {
            result += QChar(char16_t(match.captured(2).toUShort(nullptr, 16)));
        }
        last = match.capturedEnd();
    }
    return result + text.mid(last);
}

inline bool isPrivateUse(char32_t codepoint)
{
    return (codepoint >= 0xE000 && codepoint <= 0xF8FF) || codepoint >= 0xF0000;
}

// The signs the shell's QML shows in the text font.
inline bool isOtherSign(char32_t codepoint)
{
    return codepoint > 0x7F && !isPrivateUse(codepoint);
}

// Empty if a file can't be read.
inline QList<Icon> used(const QString &sourceDir, bool (*wanted)(char32_t) = isPrivateUse)
{
    QStringList files{sourceDir + QStringLiteral("/shell.qml"), sourceDir + QStringLiteral("/DynamicIslandWindow.qml")};
    QDirIterator qml(sourceDir + QStringLiteral("/qml"), {QStringLiteral("*.qml"), QStringLiteral("*.js")}, QDir::Files,
                     QDirIterator::Subdirectories);
    while (qml.hasNext())
        files << qml.next();

    static const QRegularExpression commentLine(QStringLiteral(R"(^\s*//.*$)"), QRegularExpression::MultilineOption);
    QList<Icon> icons;
    for (const QString &path : files) {
        QFile file(path);
        if (!file.open(QIODevice::ReadOnly))
            return {};
        const QString text = unescaped(QString::fromUtf8(file.readAll()).remove(commentLine));
        for (const char32_t codepoint : text.toUcs4()) {
            if (wanted(codepoint))
                icons.append({codepoint, QFileInfo(path).fileName()});
        }
    }
    return icons;
}

} // namespace ShellIcons
