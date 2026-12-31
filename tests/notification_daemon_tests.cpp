#include "SystemServices.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QFileInfo>
#include <QProcess>
#include <QSignalSpy>
#include <QtTest>

namespace {
const QString kNotifications = QStringLiteral("org.freedesktop.Notifications");
}

class NotificationDaemonTests : public QObject {
    Q_OBJECT

private slots:
    void initTestCase() {
        QVERIFY2(!qEnvironmentVariableIsEmpty("DBUS_SESSION_BUS_ADDRESS"), "Run this test through CTest (dbus-run-session).");
    }

    void aNoticeNamesAnotherNotificationDaemon() {
        SystemServices services;
        QSignalSpy notices(&services, &SystemServices::noticeRequested);
        services.checkNotificationDaemonOwner();
        QCOMPARE(notices.count(), 0);

        QProcess other;
        other.start(QCoreApplication::applicationFilePath(), {QStringLiteral("--daemon")});
        QTRY_VERIFY(QDBusConnection::sessionBus().interface()->isServiceRegistered(kNotifications));
        services.checkNotificationDaemonOwner();
        QCOMPARE(notices.count(), 1);
        // A process name has at most 15 characters.
        QCOMPARE(notices.at(0).at(1).toString(),
                 QStringLiteral("Notifications go to ") + QFileInfo(QCoreApplication::applicationFilePath()).fileName().left(15));
        other.kill();
        QVERIFY(other.waitForFinished());
        QTRY_VERIFY(!QDBusConnection::sessionBus().interface()->isServiceRegistered(kNotifications));

        QVERIFY(QDBusConnection::sessionBus().registerService(kNotifications));
        services.checkNotificationDaemonOwner();
        QCOMPARE(notices.count(), 1);
    }
};

int main(int argc, char *argv[]) {
    QCoreApplication application(argc, argv);
    if (application.arguments().contains(QStringLiteral("--daemon")))
        return QDBusConnection::sessionBus().registerService(kNotifications) ? application.exec() : 1;
    NotificationDaemonTests tests;
    return QTest::qExec(&tests, argc, argv);
}

#include "notification_daemon_tests.moc"
