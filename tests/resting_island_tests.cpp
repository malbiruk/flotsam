#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QtTest>

#include <memory>

class RestingIslandTests : public QObject {
    Q_OBJECT

    QQmlEngine m_engine;
    std::unique_ptr<QObject> m_layer;

    qreal real(const char *name) const { return m_layer->property(name).toReal(); }

    QString sectionRightOfClock() const
    {
        QVariant section;
        const qreal x = real("centerX") + real("centerSectionWidth") + real("bellWidth") / 2;
        QMetaObject::invokeMethod(m_layer.get(), "sectionAt", Q_RETURN_ARG(QVariant, section),
            Q_ARG(QVariant, x), Q_ARG(QVariant, real("height") / 2));
        return section.toString();
    }

    bool dotShows() const
    {
        QQuickItem *dot = m_layer->findChild<QQuickItem *>(QStringLiteral("unreadDot"));
        return dot && dot->isVisible();
    }

private slots:
    void initTestCase()
    {
        m_engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));
    }

    void init()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/RestingIslandLayer.qml")));
        m_layer.reset(component.create());
        QVERIFY2(m_layer, qPrintable(component.errorString()));
        qobject_cast<QQuickItem *>(m_layer.get())->setSize(QSizeF(400, 34));
    }

    void theBell_data()
    {
        QTest::addColumn<bool>("battery");
        QTest::addColumn<bool>("unread");
        QTest::addColumn<bool>("doNotDisturb");
        QTest::addColumn<QString>("section");

        for (const bool battery : {false, true}) {
            const QString without = battery ? QStringLiteral("battery") : QStringLiteral("clock");
            const QByteArray suffix = battery ? ", with battery" : "";
            QTest::newRow("nothing" + suffix) << battery << false << false << without;
            QTest::newRow("do not disturb" + suffix) << battery << false << true << QStringLiteral("bell");
            QTest::newRow("unread" + suffix) << battery << true << false << QStringLiteral("bell");
            QTest::newRow("unread, do not disturb" + suffix) << battery << true << true << QStringLiteral("bell");
        }
    }

    void theBell()
    {
        QFETCH(bool, battery);
        QFETCH(bool, unread);
        QFETCH(bool, doNotDisturb);
        QFETCH(QString, section);

        m_layer->setProperty("batteryVisible", battery);
        m_layer->setProperty("unreadVisible", unread);
        m_layer->setProperty("doNotDisturb", doNotDisturb);

        QCOMPARE(sectionRightOfClock(), section);
        QCOMPARE(dotShows(), unread);
    }

    void doNotDisturbShowsAnotherBell()
    {
        QQuickItem *icon = m_layer->findChild<QQuickItem *>(QStringLiteral("bellIcon"));
        QVERIFY(icon);
        m_layer->setProperty("unreadVisible", true);
        const QString plain = icon->property("text").toString();
        m_layer->setProperty("doNotDisturb", true);
        QVERIFY(icon->property("text").toString() != plain);
    }
};

QTEST_MAIN(RestingIslandTests)
#include "resting_island_tests.moc"
