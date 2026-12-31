#include "SysBackend.h"

#include <QFile>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

class VolumeEventsTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_bin;

    void write(const QString &name, const QByteArray &contents) {
        QFile file(m_bin.filePath(name));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write(contents);
        file.close();
        QVERIFY(file.setPermissions(QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
    }

    // The sound server changes the volume and tells its subscriber.
    void changeVolume(const QByteArray &volume) {
        write(QStringLiteral("volume"), volume);
        write(QStringLiteral("changed"), {});
    }

    bool pactlRuns() const { return QFile::exists(m_bin.filePath(QStringLiteral("runs"))); }

private slots:
    void initTestCase() {
        QVERIFY(m_bin.isValid());
        write(QStringLiteral("volume"), "0.40");
        write(QStringLiteral("wpctl"), "#!/bin/sh\ncd $FAKES && echo \"Volume: $(cat volume)\"\n");
        // pactl in German: its lines have none of the English words. It ends when the server does.
        write(QStringLiteral("pactl"),
              "#!/bin/sh\n"
              "[ \"$1\" = subscribe ] || exit 1\n"
              "cd $FAKES && : > runs\n"
              "[ \"$LC_ALL\" = C ] && event=\"Event 'change' on sink #49\" || event=\"Ereignis »ändern« auf Ziel #49\"\n"
              "while [ ! -e server-stops ]; do\n"
              "    [ -e changed ] && rm changed && echo \"$event\"\n"
              "    sleep 0.05\n"
              "done\n"
              "rm runs server-stops\n");
        qputenv("FAKES", m_bin.path().toUtf8());
        qputenv("PATH", m_bin.path().toUtf8() + ":" + qgetenv("PATH"));
        qputenv("LANG", "de_DE.UTF-8");
        qunsetenv("LC_ALL");
    }

    void aChangeShowsInEveryLanguageAndAfterTheSoundServerRestarts() {
        SysBackend backend;
        QSignalSpy volume(&backend, &SysBackend::volumeChanged);
        const auto lastVolume = [&volume] { return volume.isEmpty() ? -1 : volume.last().first().toInt(); };
        QTRY_COMPARE(lastVolume(), 40);
        QTRY_VERIFY(pactlRuns());

        // 0.29, 0.57 and 0.58 times 100 are a little less than 29, 57 and 58.
        changeVolume("0.29");
        QTRY_COMPARE(lastVolume(), 29);

        // Changed while the server was away: no event tells it.
        write(QStringLiteral("server-stops"), {});
        QTRY_VERIFY(!pactlRuns());
        write(QStringLiteral("volume"), "0.57");
        QTRY_COMPARE(lastVolume(), 57);

        QTRY_VERIFY(pactlRuns());
        changeVolume("0.58");
        QTRY_COMPARE(lastVolume(), 58);
        write(QStringLiteral("server-stops"), {});
    }
};

QTEST_GUILESS_MAIN(VolumeEventsTests)

#include "volume_events_tests.moc"
