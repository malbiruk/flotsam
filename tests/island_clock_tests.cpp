#include <QDBusConnection>
#include <QDBusMessage>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QTemporaryDir>
#include <QTime>
#include <QtTest>

#include <memory>

class IslandClockTests : public QObject {
    Q_OBJECT

private slots:
    void theTimeIsRightAsSoonAsTheComputerWakes() {
        QVERIFY2(!qEnvironmentVariableIsEmpty("DBUS_SESSION_BUS_ADDRESS"), "Run this test through CTest (dbus-run-session).");
        // The private bus stands in for the system bus; no monitors on PATH.
        qputenv("DBUS_SYSTEM_BUS_ADDRESS", qgetenv("DBUS_SESSION_BUS_ADDRESS"));
        const QTemporaryDir empty;
        qputenv("PATH", empty.path().toUtf8());
        qputenv("XDG_CONFIG_HOME", empty.path().toUtf8());
        QDBusConnection logind = QDBusConnection::connectToBus(qEnvironmentVariable("DBUS_SESSION_BUS_ADDRESS"), QStringLiteral("logind"));
        QVERIFY(logind.registerService(QStringLiteral("org.freedesktop.login1")));

        QQmlEngine engine;
        engine.addImportPath(QStringLiteral(BUILD_DIR));
        QQmlComponent component(&engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/IslandClock.qml")));
        const std::unique_ptr<QObject> clock(component.create());
        QVERIFY2(clock, qPrintable(component.errorString()));
        const auto shown = [&clock] { return clock->property("currentTime").toString(); };
        const auto now = [] { return QTime::currentTime().toString(QStringLiteral("HH:mm")); };
        QTRY_COMPARE(shown(), now());

        // What it showed when the computer went to sleep.
        clock->setProperty("currentTime", QStringLiteral("99:99"));
        QDBusMessage woke = QDBusMessage::createSignal(QStringLiteral("/org/freedesktop/login1"),
                                                       QStringLiteral("org.freedesktop.login1.Manager"),
                                                       QStringLiteral("PrepareForSleep"));
        woke << false;
        QVERIFY(logind.send(woke));
        QTRY_COMPARE_WITH_TIMEOUT(shown(), now(), 1000);
    }
};

QTEST_MAIN(IslandClockTests)

#include "island_clock_tests.moc"
