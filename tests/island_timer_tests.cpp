#include <QDateTime>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QSignalSpy>
#include <QtTest>

#include <memory>

// The timer without an island, as while no monitor is connected.
class IslandTimerTests : public QObject {
    Q_OBJECT

    QQmlEngine m_engine;
    std::unique_ptr<QObject> m_timer;

    void toggle() { QMetaObject::invokeMethod(m_timer.get(), "toggle", Q_ARG(QVariant, 0), Q_ARG(QVariant, 1)); }

    // As the countdown reaching its last 100 ms.
    void nearTheEnd() { m_timer->setProperty("deadlineMs", QDateTime::currentMSecsSinceEpoch() + 100); }

private slots:
    void init()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/common/IslandTimer.qml")));
        m_timer.reset(component.create());
        QVERIFY2(m_timer, qPrintable(component.errorString()));
    }

    void endsOnce()
    {
        QSignalSpy finished(m_timer.get(), SIGNAL(finished()));
        toggle();
        QCOMPARE(m_timer->property("remainingSeconds").toInt(), 60);
        nearTheEnd();
        QTRY_COMPARE(finished.count(), 1);
        QVERIFY(!m_timer->property("active").toBool());
        QTest::qWait(600);
        QCOMPARE(finished.count(), 1);
    }

    void pausedItKeepsWhatIsLeft()
    {
        QSignalSpy finished(m_timer.get(), SIGNAL(finished()));
        toggle();
        toggle();
        nearTheEnd();
        QTest::qWait(600);
        QCOMPARE(finished.count(), 0);
        QVERIFY(m_timer->property("active").toBool());
        QCOMPARE(m_timer->property("remainingSeconds").toInt(), 60);
    }
};

QTEST_GUILESS_MAIN(IslandTimerTests)
#include "island_timer_tests.moc"
