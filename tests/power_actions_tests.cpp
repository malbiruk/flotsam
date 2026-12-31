#include <QDir>
#include <QFile>
#include <QProcess>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QScopeGuard>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

#include <memory>

// Quickshell.Io's Process as the control center uses it. Like Quickshell's, it kills its program
// when it is destroyed.
class Process : public QObject {
    Q_OBJECT
    Q_PROPERTY(QStringList command MEMBER m_command)
    Q_PROPERTY(bool running READ running WRITE setRunning NOTIFY runningChanged)
    Q_PROPERTY(QObject *stdout MEMBER m_stdout)

public:
    explicit Process(QObject *parent = nullptr)
        : QObject(parent)
    {
        connect(&m_process, &QProcess::stateChanged, this, &Process::runningChanged);
        connect(&m_process, &QProcess::finished, this, &Process::exited);
    }

    // ~QProcess kills the program and reports it finished, which must not reach the dying layer.
    ~Process() override { m_process.disconnect(); }

    bool running() const { return m_process.state() != QProcess::NotRunning; }

    void setRunning(bool running)
    {
        if (running && !this->running() && !m_command.isEmpty())
            m_process.start(m_command.first(), m_command.mid(1));
    }

signals:
    void runningChanged();
    void exited(int exitCode);

private:
    QStringList m_command;
    QObject *m_stdout = nullptr;
    QProcess m_process;
};

class SplitParser : public QObject {
    Q_OBJECT

public:
    using QObject::QObject;

signals:
    void read(const QString &data);
};

namespace {
// As the island does when it does not slide away: the control center unloads at once.
const char *const kHost = R"(import QtQuick
import IslandBackend
Loader {
    id: loader
    property int triggered: 0
    function idle() { return SystemServices.pendingCommands.length === 0; }
    Connections {
        target: loader.item
        function onPowerActionTriggered() {
            loader.triggered++;
            loader.active = false;
        }
    }
})";

QObject *layer(QObject *host)
{
    return host->property("item").value<QObject *>();
}

bool idle(QObject *host)
{
    QVariant result;
    return QMetaObject::invokeMethod(host, "idle", Q_RETURN_ARG(QVariant, result)) && result.toBool();
}

// Stands in for systemctl: touches <dir>/<verb> after a pause the unload cannot outlast.
QStringList standIn(const QTemporaryDir &dir, const QString &seconds)
{
    return {QStringLiteral("sh"), QStringLiteral("-c"),
            QStringLiteral("sleep %1 && touch '%2'/\"$0\"").arg(seconds, dir.path())};
}
}

class PowerActionsTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_config;

    std::unique_ptr<QObject> loadControlCenter(QQmlEngine &engine)
    {
        engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        engine.addImportPath(QStringLiteral(BUILD_DIR));
        QQmlComponent component(&engine);
        component.setData(kHost, QUrl());
        std::unique_ptr<QObject> host(component.create());
        if (!host) {
            qWarning().noquote() << component.errorString();
            return host;
        }
        host->setProperty("source", QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/controlcenter/ControlCenterLayer.qml")));
        return host;
    }

    void addActions()
    {
        QTest::addColumn<QByteArray>("trigger");
        QTest::addColumn<QString>("verb");
        QTest::newRow("shutdown") << QByteArray("triggerShutdown") << QStringLiteral("poweroff");
        QTest::newRow("restart") << QByteArray("triggerRestart") << QStringLiteral("reboot");
        QTest::newRow("sleep") << QByteArray("triggerSleep") << QStringLiteral("suspend");
    }

private slots:
    void initTestCase()
    {
        QVERIFY(m_config.isValid());
        const QString bin = qEnvironmentVariable("PATH");
        QVERIFY2(bin.endsWith(QStringLiteral("power_actions_bin")), "Run this test through CTest.");
        QDir(bin).removeRecursively();
        QVERIFY(QDir().mkpath(bin));
        for (const QString &tool : {QStringLiteral("sh"), QStringLiteral("sleep"), QStringLiteral("touch")})
            QVERIFY(QFile::link(QStringLiteral("/bin/") + tool, bin + QLatin1Char('/') + tool));
        qputenv("XDG_CONFIG_HOME", m_config.path().toUtf8());
        qmlRegisterType<Process>("Quickshell.Io", 0, 1, "Process");
        qmlRegisterType<SplitParser>("Quickshell.Io", 0, 1, "SplitParser");
    }

    void commandOutlivesTheControlCenter_data() { addActions(); }

    void commandOutlivesTheControlCenter()
    {
        QFETCH(QByteArray, trigger);
        QFETCH(QString, verb);
        QTemporaryDir work;
        QVERIFY(work.isValid());
        QQmlEngine engine;
        const auto host = loadControlCenter(engine);
        QVERIFY(host && layer(host.get()));
        QVERIFY(layer(host.get())->setProperty("systemctlCommand", standIn(work, QStringLiteral("0.3"))));

        QVERIFY(QMetaObject::invokeMethod(layer(host.get()), trigger.constData()));
        QCOMPARE(host->property("triggered").toInt(), 1);
        QVERIFY(!layer(host.get()));
        QTRY_VERIFY(QFile::exists(work.filePath(verb)));
        QTRY_VERIFY(idle(host.get()));
    }

    void secondPressWhileRunningIsIgnored_data() { addActions(); }

    // E.g. from the control center opened again: nothing starts and the island stays open.
    void secondPressWhileRunningIsIgnored()
    {
        QFETCH(QByteArray, trigger);
        QFETCH(QString, verb);
        QTemporaryDir work;
        QVERIFY(work.isValid());
        QQmlEngine engine;
        const auto host = loadControlCenter(engine);
        QVERIFY(host && layer(host.get()));
        QVERIFY(layer(host.get())->setProperty("systemctlCommand", standIn(work, QStringLiteral("1"))));
        QVERIFY(QMetaObject::invokeMethod(layer(host.get()), trigger.constData()));
        QVERIFY(!layer(host.get()));

        host->setProperty("active", true);
        QVERIFY(layer(host.get()));
        QVERIFY(layer(host.get())->setProperty("systemctlCommand", standIn(work, QStringLiteral("1"))));
        QVERIFY(QMetaObject::invokeMethod(layer(host.get()), trigger.constData()));
        QCOMPARE(host->property("triggered").toInt(), 1);
        QVERIFY(layer(host.get()));
        QTRY_VERIFY(QFile::exists(work.filePath(verb)));
        QTRY_VERIFY(idle(host.get()));
    }

    void lockSaysWhenTheScreenMayNotBeLocked_data()
    {
        QTest::addColumn<QMap<QString, QString>>("programs");
        QTest::addColumn<bool>("notice");
        QTest::newRow("no locker answers") << QMap<QString, QString>{{"loginctl", "[ \"$1\" = lock-session ] || echo no"}} << true;
        QTest::newRow("a locker answers") << QMap<QString, QString>{{"loginctl", "[ \"$1\" = lock-session ] || echo yes"}} << false;
        QTest::newRow("no session") << QMap<QString, QString>{{"loginctl", "exit 1"}} << true;
        QTest::newRow("nothing installed") << QMap<QString, QString>{} << true;
        QTest::newRow("hyprlock") << QMap<QString, QString>{{"hyprlock", "exit 0"}, {"loginctl", "exit 1"}} << false;
        QTest::newRow("hyprlock fails") << QMap<QString, QString>{{"hyprlock", "exit 1"}} << true;
    }

    void lockSaysWhenTheScreenMayNotBeLocked()
    {
        using Programs = QMap<QString, QString>;
        QFETCH(Programs, programs);
        QFETCH(bool, notice);
        const QDir bin(qEnvironmentVariable("PATH"));
        const auto removePrograms = qScopeGuard([&] {
            for (const QString &program : programs.keys())
                QFile::remove(bin.filePath(program));
        });
        for (auto program = programs.cbegin(); program != programs.cend(); ++program) {
            QFile file(bin.filePath(program.key()));
            QVERIFY(file.open(QIODevice::WriteOnly));
            file.write("#!/bin/sh\n" + program.value().toUtf8() + "\n");
            file.close();
            QVERIFY(file.setPermissions(QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        }

        QQmlEngine engine;
        const auto host = loadControlCenter(engine);
        QVERIFY(host && layer(host.get()));
        QSignalSpy notices(engine.singletonInstance<QObject *>("IslandBackend", "SystemServices"),
                           SIGNAL(noticeRequested(QString,QString,QString,bool)));
        QVERIFY(notices.isValid());
        QVERIFY(QMetaObject::invokeMethod(layer(host.get()), "triggerLock"));
        QTRY_VERIFY(idle(host.get()));
        QCOMPARE(notices.count(), notice ? 1 : 0);
        if (notice) {
            QCOMPARE(notices.at(0).at(1).toString(), QStringLiteral("The screen may not be locked"));
            QVERIFY(notices.at(0).at(3).toBool());
        }
    }
};

QTEST_MAIN(PowerActionsTests)
#include "power_actions_tests.moc"
