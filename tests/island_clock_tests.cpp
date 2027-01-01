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

    const QTemporaryDir m_empty;
    QQmlEngine m_engine;
    std::unique_ptr<QObject> m_clock;

    QString shown(const char *time) const { return m_clock->property(time).toString(); }
    static QString now(const char *format) { return QTime::currentTime().toString(QLatin1String(format)); }

private slots:
    void initTestCase() {
        QVERIFY2(!qEnvironmentVariableIsEmpty("DBUS_SESSION_BUS_ADDRESS"), "Run this test through CTest (dbus-run-session).");
        // The private bus stands in for the system bus; no monitors on PATH.
        qputenv("DBUS_SYSTEM_BUS_ADDRESS", qgetenv("DBUS_SESSION_BUS_ADDRESS"));
        qputenv("PATH", m_empty.path().toUtf8());
        qputenv("XDG_CONFIG_HOME", m_empty.path().toUtf8());
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));
    }

    void init() {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/IslandClock.qml")));
        m_clock.reset(component.create());
        QVERIFY2(m_clock, qPrintable(component.errorString()));
    }

    void theTimeIsRightAsSoonAsTheComputerWakes() {
        QDBusConnection logind = QDBusConnection::connectToBus(qEnvironmentVariable("DBUS_SESSION_BUS_ADDRESS"), QStringLiteral("logind"));
        QVERIFY(logind.registerService(QStringLiteral("org.freedesktop.login1")));

        QTRY_COMPARE(shown("currentTime"), now("HH:mm"));

        // What it showed when the computer went to sleep.
        m_clock->setProperty("currentTime", QStringLiteral("99:99"));
        QDBusMessage woke = QDBusMessage::createSignal(QStringLiteral("/org/freedesktop/login1"),
                                                       QStringLiteral("org.freedesktop.login1.Manager"),
                                                       QStringLiteral("PrepareForSleep"));
        woke << false;
        QVERIFY(logind.send(woke));
        QTRY_COMPARE_WITH_TIMEOUT(shown("currentTime"), now("HH:mm"), 1000);
    }

    void secondsTickOnlyWhenOnAndInSight() {
        QSignalSpy ticks(m_clock.get(), SIGNAL(islandTimeChanged()));
        QTRY_COMPARE(shown("islandTime"), now("HH:mm"));

        // Turned on in the middle of a second, it ticks at the full ones. A busy machine may delay some.
        QTest::qWait((1500 - QTime::currentTime().msec()) % 1000);
        m_clock->setProperty("showSeconds", true);
        QTRY_COMPARE_WITH_TIMEOUT(shown("islandTime"), now("HH:mm:ss"), 200);
        int earliest = 999;
        for (int tick = 0; tick < 3; ++tick) {
            QVERIFY(ticks.wait(3000));
            earliest = qMin(earliest, QTime::currentTime().msec());
        }
        QVERIFY2(earliest < 300, qPrintable(QString::number(earliest)));
        QTRY_COMPARE_WITH_TIMEOUT(shown("islandTime"), now("HH:mm:ss"), 500);
        QCOMPARE(shown("currentTime").size(), 5);

        m_clock->setProperty("inSight", false);
        ticks.clear();
        QTest::qWait(2500);
        QVERIFY(ticks.count() <= 1); // A new minute may begin.
        m_clock->setProperty("inSight", true);
        QTRY_COMPARE_WITH_TIMEOUT(shown("islandTime"), now("HH:mm:ss"), 500);

        m_clock->setProperty("clockFormat", QStringLiteral("12"));
        QTRY_COMPARE_WITH_TIMEOUT(shown("islandTime"), now("hh:mm:ss ap"), 500);

        m_clock->setProperty("showSeconds", false);
        QTRY_COMPARE_WITH_TIMEOUT(shown("islandTime"), now("hh:mm ap"), 500);
        ticks.clear();
        QTest::qWait(2500);
        QVERIFY(ticks.count() <= 1);
    }
};

QTEST_MAIN(IslandClockTests)

#include "island_clock_tests.moc"
