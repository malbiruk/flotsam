#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>

#include "backend.hpp"

int main(int argc, char *argv[]) {
    bool validateQml = false;
    for (int index = 1; index < argc; ++index) {
        const QString argument = QString::fromLocal8Bit(argv[index]);
        validateQml = validateQml || argument == QStringLiteral("--validate-qml");
    }

    // Debian and openSUSE have tlp here, outside a user's PATH.
    qputenv("PATH", qgetenv("PATH") + ":/usr/sbin");

    QGuiApplication app(argc, argv);
    // Before Theme loads the app's own fonts, which the system may not have.
    Backend backend(Backend::systemFontFamilies());
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
    engine.loadFromModule(QStringLiteral("FlotsamSettings"), QStringLiteral("Main"));
    if (engine.rootObjects().isEmpty()) return -1;
    if (validateQml) return 0;
    return app.exec();
}
