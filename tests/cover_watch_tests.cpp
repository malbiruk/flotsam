#include "CoverWatch.h"
#include "DriftwmCoverSource.h"

#include <QElapsedTimer>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QThread>
#include <QtTest>

#include <atomic>
#include <functional>
#include <memory>

#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

namespace {
// The island at the top of a 1920x1080 output.
const QRectF kIsland(890, 4, 140, 38);
const QByteArray kAck = "{\"Ok\":\"Ok\"}\n";
const QRegularExpression kNoAnswer("driftwm did not answer");

QJsonObject output(const QString &name, QPointF camera = {}, double zoom = 1, QSize size = {1920, 1080})
{
    return {{"name", name}, {"camera", QJsonArray{camera.x(), camera.y()}}, {"zoom", zoom},
            {"size", QJsonArray{size.width(), size.height()}}, {"active", true}};
}

// A canvas window: its center, y up, and its size.
QJsonObject window(int x, int y, int width, int height, const QString &title = "~")
{
    return {{"id", 3}, {"app_id", "foot"}, {"title", title}, {"position", QJsonArray{x, y}}, {"size", QJsonArray{width, height}},
            {"is_focused", true}, {"is_widget", false}, {"suspended", false}, {"mode", "Normal"}};
}

QJsonObject with(QJsonObject object, const QString &key, const QJsonValue &value)
{
    object.insert(key, value);
    return object;
}

// The top-level camera and zoom are the focused output's; the outputs carry their own.
QJsonObject state(const QJsonArray &windows, const QJsonArray &outputs = {output("DP-1")})
{
    return {{"camera", QJsonArray{-4000, 4000}}, {"zoom", 3}, {"windows", windows}, {"fullscreen", QJsonArray{}},
            {"pinned", QJsonArray{}}, {"outputs", outputs}};
}

bool covered(const QJsonObject &state, const QRectF &area = kIsland, const QString &output = "DP-1")
{
    return DriftwmCoverSource::covered(DriftwmCoverSource::screens(state), output, area);
}

QByteArray stateLine(const QJsonObject &state)
{
    return QJsonDocument(QJsonObject{{"State", state}}).toJson(QJsonDocument::Compact) + '\n';
}

const QJsonObject kFree = state({window(-600, 0, 400, 1080)});
const QJsonObject kMaximized = state({window(0, 0, 1920, 1080)});

// driftwm's end of the socket, on a thread of its own: the source waits for it synchronously.
// Answers "Subscribe" with the chunks of `reply`, 30 ms apart.
class FakeDriftwm {
public:
    FakeDriftwm(const QString &path, const QList<QByteArray> &reply)
        : m_server(new QLocalServer)
    {
        m_server->moveToThread(&m_thread);
        m_thread.start();
        run([this, path, reply] {
            QObject::connect(m_server, &QLocalServer::newConnection, m_server, [this, reply] {
                QLocalSocket *client = m_server->nextPendingConnection();
                ++connections;
                ++open;
                QObject::connect(client, &QLocalSocket::disconnected, client, [this] { --open; });
                QObject::connect(client, &QLocalSocket::readyRead, client, [client, reply] {
                    if (!client->canReadLine() || client->readLine() != "\"Subscribe\"\n")
                        return;
                    for (int i = 0; i < reply.size(); ++i)
                        QTimer::singleShot(i * 30, client, [client, chunk = reply.at(i)] {
                            client->write(chunk);
                            client->flush();
                        });
                });
            });
            m_server->listen(path);
        });
    }

    ~FakeDriftwm()
    {
        run([this] { delete m_server; });
        m_thread.quit();
        m_thread.wait();
    }

    void send(const QByteArray &bytes)
    {
        run([this, bytes] {
            for (QLocalSocket *client : m_server->findChildren<QLocalSocket *>()) {
                client->write(bytes);
                client->flush();
            }
        });
    }

    void closeConnections()
    {
        run([this] {
            for (QLocalSocket *client : m_server->findChildren<QLocalSocket *>())
                client->disconnectFromServer();
        });
    }

    std::atomic<int> connections{0};
    std::atomic<int> open{0};

private:
    void run(const std::function<void()> &function) { QMetaObject::invokeMethod(m_server, function, Qt::BlockingQueuedConnection); }

    QThread m_thread;
    QLocalServer *m_server;
};
}

class CoverWatchTests : public QObject {
    Q_OBJECT

    std::unique_ptr<QTemporaryDir> m_dir;

    QString socketPath() const { return m_dir->filePath(QStringLiteral("ipc.sock")); }

    static void watch(CoverWatch &watch, const QRectF &area = kIsland)
    {
        watch.setOutput(QStringLiteral("DP-1"));
        watch.setArea(area);
        watch.setActive(true);
    }

private slots:
    void init()
    {
        m_dir = std::make_unique<QTemporaryDir>();
        QVERIFY(m_dir->isValid());
        // Never the session's own driftwm.
        qputenv("DRIFTWM_SOCKET", QFile::encodeName(socketPath()));
    }

    void windowsOverTheIsland()
    {
        QVERIFY(covered(kMaximized));
        QVERIFY(!covered(kFree));
        QVERIFY(!covered(state({})));
        QVERIFY(!covered(kMaximized, kIsland, QStringLiteral("HDMI-A-1")));
    }

    // A window whose bottom edge is at y 4 touches the island; 1 px further it covers it.
    void lessThanOnePixelOfOverlapIsNoCover()
    {
        QVERIFY(!covered(state({window(0, 540 - 2, 400, 4)})));
        QVERIFY(covered(state({window(0, 540 - 2, 400, 6)})));
        // Half a pixel, at zoom 0.5.
        QVERIFY(!covered(state({window(0, 1080 - 4, 400, 10)}, {output("DP-1", {}, 0.5)})));
    }

    void widgetsDoNotCoverSuspendedWindowsDo()
    {
        QVERIFY(!covered(state({with(window(0, 0, 1920, 1080), "is_widget", true)})));
        QVERIFY(covered(state({with(window(0, 0, 1920, 1080), "suspended", true)})));
    }

    void zoomAndCameraOfTheOutputItself()
    {
        // At zoom 1 far above the screen; at 0.5 it reaches the top.
        const QJsonArray above{window(0, 1000, 400, 200)};
        QVERIFY(!covered(state(above)));
        QVERIFY(covered(state(above, {output("DP-1", {}, 0.5)})));
        // At zoom 2 a small window near the middle grows over the island.
        const QJsonArray small{window(0, 260, 60, 20)};
        QVERIFY(!covered(state(small)));
        QVERIFY(covered(state(small, {output("DP-1", {}, 2)})));
        // The camera moved up instead.
        QVERIFY(covered(state(above, {output("DP-1", {0, 500})})));
        // Two outputs showing the canvas at different zoom.
        const QJsonObject both = state(above, {output("DP-1"), output("DP-2", {}, 0.5)});
        QVERIFY(!covered(both, kIsland, QStringLiteral("DP-1")));
        QVERIFY(covered(both, kIsland, QStringLiteral("DP-2")));
    }

    void pinnedWindowsIgnoreZoom()
    {
        const QJsonObject pinned{{"id", 4}, {"output", "DP-1"}, {"app_id", "clock"}, {"title", ""},
                                 {"position", QJsonArray{0, 540 - 21}}, {"size", QJsonArray{200, 42}}};
        for (const double zoom : {0.5, 1.0, 2.0})
            QVERIFY(covered(with(state({}, {output("DP-1", {300, 300}, zoom)}), "pinned", QJsonArray{pinned})));
        QVERIFY(!covered(with(state({}, {output("DP-1"), output("DP-2")}), "pinned", QJsonArray{pinned}), kIsland,
                         QStringLiteral("DP-2")));
    }

    void fullscreenCoversItsOutputOnly()
    {
        const QJsonObject both = with(state({}, {output("DP-1"), output("DP-2")}), "fullscreen",
                                      QJsonArray{QJsonObject{{"id", 5}, {"output", "DP-2"}, {"app_id", "mpv"}, {"title", "film"}}});
        QVERIFY(covered(both, kIsland, QStringLiteral("DP-2")));
        QVERIFY(!covered(both, kIsland, QStringLiteral("DP-1")));
    }

    void fullscreenFollowsTheWindowOnItsOutput()
    {
        const QJsonArray both{output("DP-1"), output("DP-2")};
        const auto fullscreenOn = [&both](const QString &name) {
            return stateLine(with(state({}, both), "fullscreen",
                                  QJsonArray{QJsonObject{{"id", 5}, {"output", name}, {"app_id", "mpv"}, {"title", "film"}}}));
        };
        FakeDriftwm driftwm(socketPath(), {kAck + fullscreenOn("DP-1")});
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(coverWatch.fullscreen());
        driftwm.send(fullscreenOn("DP-2"));
        QTRY_VERIFY_WITH_TIMEOUT(!coverWatch.fullscreen(), 500);
        driftwm.send(fullscreenOn("DP-1"));
        QTRY_VERIFY_WITH_TIMEOUT(coverWatch.fullscreen(), 500);
        driftwm.send(stateLine(state({}, both)));
        QTRY_VERIFY_WITH_TIMEOUT(!coverWatch.fullscreen(), 500);
        driftwm.send(fullscreenOn("DP-1"));
        QTRY_VERIFY_WITH_TIMEOUT(coverWatch.fullscreen(), 500);

        coverWatch.setActive(false);
        QVERIFY(!coverWatch.fullscreen());
        // Connects again, to the fullscreen window on DP-1.
        coverWatch.setActive(true);
        QVERIFY(coverWatch.fullscreen());
        driftwm.closeConnections();
        QTRY_VERIFY_WITH_TIMEOUT(!coverWatch.fullscreen(), 1000);
        QVERIFY(coverWatch.available());
    }

    void fullscreenChangedOnlyWhenFullscreenChanges()
    {
        const QJsonArray outputs{output("DP-1")};
        const QByteArray fullscreenLine = stateLine(
            with(state({}, outputs), "fullscreen",
                 QJsonArray{QJsonObject{{"id", 5}, {"output", "DP-1"}, {"app_id", "mpv"}, {"title", "film"}}}));
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kFree)});
        CoverWatch coverWatch;
        watch(coverWatch);
        QSignalSpy changed(&coverWatch, &CoverWatch::fullscreenChanged);

        // An area the window covers: the cover answer changes, fullscreen does not.
        coverWatch.setArea(QRectF(300, 4, 140, 38));
        QCOMPARE(changed.count(), 0);
        QTRY_VERIFY(coverWatch.covered());
        QCOMPARE(changed.count(), 0);

        driftwm.send(fullscreenLine);
        QTRY_COMPARE_WITH_TIMEOUT(changed.count(), 1, 500);
        QVERIFY(coverWatch.fullscreen());

        coverWatch.setArea(kIsland);
        QCOMPARE(changed.count(), 1);
    }

    // A reaction to fullscreenChanged may switch the watch off; its cover answer is not taken then.
    void aWatchSwitchedOffByItsFullscreenReactionIsNotCovered()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kFree)});
        CoverWatch first;
        CoverWatch second;
        watch(first);
        watch(second);
        connect(&first, &CoverWatch::fullscreenChanged, this, [&first] { first.setActive(false); });

        driftwm.send(stateLine(with(state({}), "fullscreen",
                                    QJsonArray{QJsonObject{{"id", 5}, {"output", "DP-1"}, {"app_id", "mpv"}, {"title", "film"}}})));
        QTRY_VERIFY_WITH_TIMEOUT(!first.active(), 500);
        QTRY_VERIFY_WITH_TIMEOUT(second.covered(), 500);
        QVERIFY(!first.covered());
    }

    void bottomEdge()
    {
        const QRectF bottom(890, 1080 - 4 - 38, 140, 38);
        const QJsonObject dock = state({window(0, -540 + 50, 400, 100)});
        QVERIFY(covered(dock, bottom));
        QVERIFY(!covered(dock));
    }

    // A rotated output reports its size swapped.
    void rotatedOutput()
    {
        const QRectF island(470, 4, 140, 38);
        const QJsonArray top{window(0, 900, 200, 100)};
        QVERIFY(covered(state(top, {output("DP-1", {}, 1, {1080, 1920})}), island));
        QVERIFY(!covered(state(top), island));
    }

    void aStreamOfCoveredStatesHidesAfterAbout80Ms()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kFree)});
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(coverWatch.available());
        QVERIFY(!coverWatch.covered());
        QSignalSpy changed(&coverWatch, &CoverWatch::coveredChanged);

        QElapsedTimer clock;
        clock.start();
        QTimer frames;
        int frame = 0;
        connect(&frames, &QTimer::timeout, this, [&] { driftwm.send(stateLine(state({window(0, frame++, 1920, 1080)}))); });
        frames.start(16);
        QVERIFY(changed.wait(1000));
        // Qt fires a coarse timer up to 5 % plus 1 ms early (it cuts the deadline to whole milliseconds
        // first), and the first frame goes out after 16 ms: the 400 ms timer would show after 395 ms.
        QVERIFY2(clock.elapsed() >= 76 && clock.elapsed() < 380, qPrintable(QString::number(clock.elapsed())));
        QVERIFY(coverWatch.covered());
        QTest::qWait(200);
        QCOMPARE(changed.count(), 1);
    }

    void aFreeMomentShorterThan400MsDoesNotShow()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kMaximized)});
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(coverWatch.covered());
        QSignalSpy changed(&coverWatch, &CoverWatch::coveredChanged);

        driftwm.send(stateLine(kFree));
        QTest::qWait(150);
        driftwm.send(stateLine(kMaximized));
        QTest::qWait(500);
        QCOMPARE(changed.count(), 0);

        QElapsedTimer clock;
        clock.start();
        driftwm.send(stateLine(kFree));
        QVERIFY(changed.wait(2000));
        // The 400 ms timer fires after more than 379 ms, and the clock started before it.
        QVERIFY2(clock.elapsed() >= 379 && clock.elapsed() < 1000, qPrintable(QString::number(clock.elapsed())));
        QVERIFY(!coverWatch.covered());
    }

    // driftwm sends a state for a new title too.
    void oneChangeForManyEqualStates()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kFree)});
        const std::unique_ptr<DriftwmCoverSource> source(DriftwmCoverSource::start());
        QVERIFY(source);
        QSignalSpy changed(source.get(), &CoverSource::changed);
        for (int i = 0; i < 50; ++i)
            driftwm.send(stateLine(state({window(-600, 0, 400, 1080, QString::number(i))})));
        QTest::qWait(150);
        QCOMPARE(changed.count(), 0);
        for (int i = 0; i < 50; ++i)
            driftwm.send(stateLine(kMaximized));
        QTest::qWait(150);
        QCOMPARE(changed.count(), 1);
        QVERIFY(source->covered(QStringLiteral("DP-1"), kIsland) == true);
    }

    // Another kind of event would not mean that nothing is covered.
    void aLineWithoutStateIsSkipped()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kMaximized)});
        const std::unique_ptr<DriftwmCoverSource> source(DriftwmCoverSource::start());
        QVERIFY(source);
        QSignalSpy changed(source.get(), &CoverSource::changed);
        driftwm.send("{\"Bindings\":{}}\n");
        QTest::qWait(100);
        QCOMPARE(changed.count(), 0);
        QVERIFY(source->covered(QStringLiteral("DP-1"), kIsland) == true);
    }

    void aStateFollowedByAnotherEventInOneRead()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kMaximized)});
        const std::unique_ptr<DriftwmCoverSource> source(DriftwmCoverSource::start());
        QVERIFY(source);
        QSignalSpy changed(source.get(), &CoverSource::changed);
        driftwm.send(stateLine(kFree) + "{\"Bindings\":{}}\n");
        QVERIFY(changed.wait(500));
        QVERIFY(source->covered(QStringLiteral("DP-1"), kIsland) == false);
    }

    void ackAndStateInOneRead()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kMaximized)});
        const std::unique_ptr<DriftwmCoverSource> source(DriftwmCoverSource::start());
        QVERIFY(source);
        QVERIFY(source->covered(QStringLiteral("DP-1"), kIsland) == true);
    }

    void aLineSplitAcrossReads()
    {
        const QByteArray first = stateLine(kMaximized);
        FakeDriftwm driftwm(socketPath(), {kAck.left(5), kAck.mid(5) + first.left(40), first.mid(40)});
        const std::unique_ptr<DriftwmCoverSource> source(DriftwmCoverSource::start());
        QVERIFY(source);
        QVERIFY(source->covered(QStringLiteral("DP-1"), kIsland) == true);

        QSignalSpy changed(source.get(), &CoverSource::changed);
        const QByteArray next = stateLine(kFree);
        driftwm.send(next.left(30));
        QTest::qWait(50);
        QCOMPARE(changed.count(), 0);
        driftwm.send(next.mid(30));
        QVERIFY(changed.wait(500));
        QVERIFY(source->covered(QStringLiteral("DP-1"), kIsland) == false);
    }

    void notAvailable_data()
    {
        QTest::addColumn<QList<QByteArray>>("reply");
        QTest::addColumn<int>("atLeastMs");
        QTest::newRow("Err") << QList<QByteArray>{"{\"Err\":\"cannot subscribe: no\"}\n"} << 0;
        QTest::newRow("no answer") << QList<QByteArray>{} << 150;
        QTest::newRow("no state") << QList<QByteArray>{kAck} << 150;
    }

    void notAvailable()
    {
        QFETCH(QList<QByteArray>, reply);
        QFETCH(int, atLeastMs);
        FakeDriftwm driftwm(socketPath(), reply);
        QTest::ignoreMessage(QtWarningMsg, kNoAnswer);
        QElapsedTimer clock;
        clock.start();
        QVERIFY(!DriftwmCoverSource::start());
        QVERIFY(clock.elapsed() >= atLeastMs && clock.elapsed() < 1000);

        QTest::ignoreMessage(QtWarningMsg, kNoAnswer);
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(!coverWatch.available());
    }

    void noSocketOrAStaleOne()
    {
        // Not driftwm: nothing to say.
        QTest::failOnWarning(kNoAnswer);
        QVERIFY(!DriftwmCoverSource::start());

        // Left behind by a driftwm that is gone: refused at once.
        const int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
        sockaddr_un address{};
        address.sun_family = AF_UNIX;
        qstrncpy(address.sun_path, QFile::encodeName(socketPath()).constData(), sizeof(address.sun_path));
        QCOMPARE(::bind(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)), 0);
        ::close(fd);
        QVERIFY(QFile::exists(socketPath()));
        QTest::ignoreMessage(QtWarningMsg, kNoAnswer);
        QElapsedTimer clock;
        clock.start();
        QVERIFY(!DriftwmCoverSource::start());
        QVERIFY(clock.elapsed() < 140);

        QTest::ignoreMessage(QtWarningMsg, kNoAnswer);
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(!coverWatch.available());
        QVERIFY(!coverWatch.covered());
    }

    void aClosedConnectionUncovers()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kMaximized)});
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(coverWatch.covered());
        QSignalSpy changed(&coverWatch, &CoverWatch::coveredChanged);
        driftwm.closeConnections();
        QVERIFY(changed.wait(1000));
        QVERIFY(!coverWatch.covered());
        QVERIFY(coverWatch.available());
    }

    // Such as a screen just plugged in. Its first answer is taken at once, without the delay.
    void anOutputNotKnownYetWaitsForItsFirstAnswer()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kFree)});
        CoverWatch coverWatch;
        coverWatch.setOutput(QStringLiteral("DP-2"));
        coverWatch.setArea(kIsland);
        coverWatch.setActive(true);
        QSignalSpy changes(&coverWatch, &CoverWatch::coveredChanged);
        const QJsonArray both{output("DP-1"), output("DP-2")};
        driftwm.send(stateLine(state({window(0, 0, 1920, 1080)}, both)));
        QTest::qWait(20);
        driftwm.send(stateLine(state({}, both)));
        // Covered, then free again.
        QTRY_VERIFY_WITH_TIMEOUT(changes.count() == 2, 1000);
        QVERIFY(!coverWatch.covered());
    }

    void anOutputGoneFromTheStateIsFree()
    {
        const QJsonArray both{output("DP-1"), output("DP-2")};
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(state({window(0, 0, 1920, 1080)}, both))});
        CoverWatch coverWatch;
        coverWatch.setOutput(QStringLiteral("DP-2"));
        coverWatch.setArea(kIsland);
        coverWatch.setActive(true);
        QVERIFY(coverWatch.covered());
        driftwm.send(stateLine(kMaximized));
        QTRY_VERIFY_WITH_TIMEOUT(!coverWatch.covered(), 1000);
    }

    void anAreaChangeNeedsNoNewEvent()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kFree)});
        CoverWatch coverWatch;
        watch(coverWatch);
        QVERIFY(!coverWatch.covered());
        coverWatch.setArea(QRectF(300, 4, 140, 38));
        QTRY_VERIFY_WITH_TIMEOUT(coverWatch.covered(), 500);
    }

    void oneConnectionWhileAnyWatchIsActive()
    {
        FakeDriftwm driftwm(socketPath(), {kAck + stateLine(kMaximized)});
        CoverWatch inactive;
        inactive.setOutput(QStringLiteral("DP-1"));
        inactive.setArea(kIsland);
        QCOMPARE(driftwm.connections.load(), 0);
        QVERIFY(!inactive.available());

        CoverWatch first;
        CoverWatch second;
        watch(first);
        watch(second, QRectF(300, 4, 140, 38));
        QCOMPARE(driftwm.connections.load(), 1);
        QVERIFY(first.covered() && second.covered());

        first.setActive(false);
        QVERIFY(!first.available());
        QVERIFY(!first.covered());
        QTest::qWait(100);
        QCOMPARE(driftwm.open.load(), 1);
        second.setActive(false);
        QTRY_COMPARE(driftwm.open.load(), 0);

        second.setActive(true);
        QCOMPARE(driftwm.connections.load(), 2);
        QVERIFY(second.covered());
    }
};

QTEST_GUILESS_MAIN(CoverWatchTests)
#include "cover_watch_tests.moc"
