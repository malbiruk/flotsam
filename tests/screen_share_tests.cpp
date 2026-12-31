#include "SystemServices.h"

#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusVirtualObject>
#include <QStandardPaths>
#include <QtTest>

namespace {
const QString kPortal = QStringLiteral("org.freedesktop.portal.Desktop");
const QString kPortalPath = QStringLiteral("/org/freedesktop/portal/desktop");
const QString kScreenCast = QStringLiteral("org.freedesktop.portal.ScreenCast");

class AnswersAll : public QDBusVirtualObject {
public:
    QString introspect(const QString &) const override { return {}; }
    bool handleMessage(const QDBusMessage &message, const QDBusConnection &bus) override {
        return bus.send(message.createReply());
    }
};

QDBusConnection connectTo(const QString &name) {
    return QDBusConnection::connectToBus(qEnvironmentVariable("DBUS_SESSION_BUS_ADDRESS"), name);
}
}

// The portal, its backend and the app are the test's; dbus-monitor is the real one.
class ScreenShareTests : public QObject {
    Q_OBJECT

    AnswersAll m_service;
    QDBusConnection m_portal{QString()};
    QDBusConnection m_backend{QString()};
    QDBusConnection m_app{QString()};

    static QString sessionPath(const QString &name) { return kPortalPath + QStringLiteral("/session/1_10/") + name; }

    void appCalls(const QString &member, const QString &session) {
        QDBusMessage call = QDBusMessage::createMethodCall(kPortal, kPortalPath, kScreenCast, member);
        call << QVariant::fromValue(QDBusObjectPath(sessionPath(session))) << QVariantMap();
        QVERIFY(m_app.send(call));
    }

    void closesAtTheBackend(const QDBusConnection &sender, const QString &session) {
        QVERIFY(sender.send(QDBusMessage::createMethodCall(
            m_backend.baseService(), sessionPath(session), QStringLiteral("org.freedesktop.impl.portal.Session"), QStringLiteral("Close"))));
    }

    // As the portal does when the app closes the session or quits.
    void portalClosesAtItsBackend(const QString &session) { closesAtTheBackend(m_portal, session); }

    void backendEnds(const QString &session) {
        QVERIFY(m_portal.send(QDBusMessage::createSignal(
            sessionPath(session), QStringLiteral("org.freedesktop.portal.Session"), QStringLiteral("Closed"))));
    }

    // dbus-monitor needs a moment to become a monitor.
    void share(const SystemServices &services, const QString &session) {
        QVERIFY(QTest::qWaitFor([&] {
            appCalls(QStringLiteral("OpenPipeWireRemote"), session);
            QTest::qWait(100);
            return services.screenRecordingActive();
        }, 5000));
    }

private slots:
    void initTestCase() {
        QVERIFY2(!qEnvironmentVariableIsEmpty("DBUS_SESSION_BUS_ADDRESS"), "Run this test through CTest (dbus-run-session).");
        QVERIFY2(!QStandardPaths::findExecutable(QStringLiteral("dbus-monitor")).isEmpty(), "dbus-monitor is not on PATH");
        m_portal = connectTo(QStringLiteral("portal"));
        m_backend = connectTo(QStringLiteral("backend"));
        m_app = connectTo(QStringLiteral("app"));
        QVERIFY(m_portal.registerVirtualObject(kPortalPath, &m_service, QDBusConnection::SubPath));
        QVERIFY(m_backend.registerVirtualObject(kPortalPath, &m_service, QDBusConnection::SubPath));
    }

    void init() { QVERIFY(m_portal.registerService(kPortal)); }

    void theSignGoesWhenTheSharingEnds() {
        SystemServices services;
        share(services, QStringLiteral("a"));
        portalClosesAtItsBackend(QStringLiteral("a"));
        QTRY_VERIFY(!services.screenRecordingActive());

        share(services, QStringLiteral("b"));
        backendEnds(QStringLiteral("b"));
        QTRY_VERIFY(!services.screenRecordingActive());

        share(services, QStringLiteral("c"));
        QVERIFY(m_portal.unregisterService(kPortal));
        QTRY_VERIFY(!services.screenRecordingActive());
    }

    void theSignStaysWhileAnotherAppShares() {
        SystemServices services;
        share(services, QStringLiteral("a"));
        appCalls(QStringLiteral("OpenPipeWireRemote"), QStringLiteral("b"));
        portalClosesAtItsBackend(QStringLiteral("a"));
        QTest::qWait(300);
        QVERIFY(services.screenRecordingActive());
        portalClosesAtItsBackend(QStringLiteral("b"));
        QTRY_VERIFY(!services.screenRecordingActive());
    }

    void theAppCannotHideItsSharing() {
        SystemServices services;
        share(services, QStringLiteral("a"));
        closesAtTheBackend(m_app, QStringLiteral("a"));
        QTest::qWait(300);
        QVERIFY(services.screenRecordingActive());
        portalClosesAtItsBackend(QStringLiteral("a"));
        QTRY_VERIFY(!services.screenRecordingActive());
    }

    // The user is still asked what to share.
    void askingToShareIsNoSharing() {
        SystemServices services;
        share(services, QStringLiteral("a"));
        portalClosesAtItsBackend(QStringLiteral("a"));
        QTRY_VERIFY(!services.screenRecordingActive());
        appCalls(QStringLiteral("SelectSources"), QStringLiteral("b"));
        appCalls(QStringLiteral("Start"), QStringLiteral("b"));
        QTest::qWait(300);
        QVERIFY(!services.screenRecordingActive());
    }
};

QTEST_GUILESS_MAIN(ScreenShareTests)

#include "screen_share_tests.moc"
