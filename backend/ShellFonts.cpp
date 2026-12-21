#include "ShellFonts.h"
#include "../common/ShippedFonts.h"

#include <QDebug>
#include <QFontDatabase>
#include <QResource>
#include <QStringList>

namespace {
struct Families {
    QString icon;
    QString text;
};

// Registers the files and returns the family of the first, or expected if Qt can't load it. Qt reads each file in
// place, where the library is mapped, so CMakeLists.txt stores them uncompressed.
QString addFonts(const QStringList &files, const QString &expected)
{
    QString family = expected;
    for (const QString &file : files) {
        const QResource resource(QStringLiteral(":/flotsam/fonts/") + file);
        const int id = QFontDatabase::addApplicationFontFromData(resource.uncompressedData());
        const QStringList added = id < 0 ? QStringList() : QFontDatabase::applicationFontFamilies(id);
        if (added.isEmpty())
            qWarning().noquote() << QStringLiteral("[ShellFonts] Could not load %1").arg(file);
        else if (file == files.first())
            family = added.first();
    }
    return family;
}

const Families &families()
{
    static const Families shipped{
        addFonts({QStringLiteral("SymbolsNerdFont-Regular.ttf")}, QStringLiteral("Symbols Nerd Font")),
        addFonts({QStringLiteral("Inter-Regular.ttf"), QStringLiteral("Inter-Medium.ttf"), QStringLiteral("Inter-SemiBold.ttf"),
                  QStringLiteral("Inter-Bold.ttf")},
                 ShippedFonts::textFamily()),
    };
    return shipped;
}
} // namespace

ShellFonts::ShellFonts(QObject *parent)
    : QObject(parent)
{
    families();
}

QString ShellFonts::iconFamily() const
{
    return families().icon;
}

QString ShellFonts::textFamily() const
{
    return families().text;
}
