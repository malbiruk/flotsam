#include <QDir>
#include <QFile>
#include <QImage>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTemporaryDir>
#include <QtTest>

#include <memory>

class FileShelfDragTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_home;

private slots:
    // An icon theme with a 64 px icon for text files, smaller than the card shows it.
    void initTestCase()
    {
        QVERIFY(m_home.isValid());
        qputenv("XDG_CONFIG_HOME", m_home.filePath("config").toUtf8());
        qputenv("XDG_DATA_HOME", m_home.filePath("data").toUtf8());

        QVERIFY(QDir().mkpath(m_home.filePath("config/gtk-3.0")));
        QFile settings(m_home.filePath("config/gtk-3.0/settings.ini"));
        QVERIFY(settings.open(QIODevice::WriteOnly));
        settings.write("[Settings]\ngtk-icon-theme-name=plain\n");

        QVERIFY(QDir().mkpath(m_home.filePath("data/icons/plain/scalable/mimetypes")));
        QImage icon(64, 64, QImage::Format_RGB32);
        icon.fill(Qt::red);
        QVERIFY(icon.save(m_home.filePath("data/icons/plain/scalable/mimetypes/text-plain.png")));

        QFile file(m_home.filePath("note.txt"));
        QVERIFY(file.open(QIODevice::WriteOnly));
        file.write("note\n");
    }

    void theDragPreviewIsCentredOnTheCursor()
    {
        QQmlEngine engine;
        engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        engine.addImportPath(QStringLiteral(BUILD_DIR));

        QQmlComponent add(&engine);
        add.setData("import QtQml\nimport IslandBackend\nQtObject { function add(url) { FileShelf.clear(); FileShelf.addUrls([url]) } }", QUrl());
        std::unique_ptr<QObject> shelf(add.create());
        QVERIFY2(shelf, qPrintable(add.errorString()));
        const QVariant url = QUrl::fromLocalFile(m_home.filePath("note.txt")).toString();
        QMetaObject::invokeMethod(shelf.get(), "add", Q_ARG(QVariant, url));

        QQuickWindow window;
        window.resize(900, 220);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/FileShelfLayer.qml")));
        std::unique_ptr<QObject> layer(component.createWithInitialProperties({{"showCondition", true}}));
        QVERIFY2(layer, qPrintable(component.errorString()));
        QQuickItem *item = qobject_cast<QQuickItem *>(layer.get());
        item->setParentItem(window.contentItem());
        item->setSize(window.size());
        window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&window));

        // The one card is in the middle of the shelf.
        const QPoint card(450, 110);
        const QPoint pointer = card + QPoint(40, 60);
        QTest::mousePress(&window, Qt::LeftButton, {}, card);

        // The drag runs its own event loop, so look from inside it and then drop.
        QRect preview;
        QTimer look;
        QObject::connect(&look, &QTimer::timeout, &window, [&] {
            for (QWindow *other : QGuiApplication::topLevelWindows()) {
                if (other == &window || !other->isVisible())
                    continue;
                look.stop();
                QTest::mouseMove(&window, pointer);
                preview = other->geometry().translated(-window.position());
                QTest::mouseRelease(&window, Qt::LeftButton, {}, pointer);
                return;
            }
        });
        look.start(20);
        // Far enough down to take the file out of the shelf, with no wait between the moves, as in a flick.
        for (int y = 20; y <= 60; y += 20)
            QTest::mouseMove(&window, card + QPoint(0, y));
        QTRY_VERIFY(!preview.isNull());

        const QPoint off = preview.topLeft() + QPoint(preview.width() / 2, preview.height() / 2) - pointer;
        QVERIFY2(off.manhattanLength() <= 2, qPrintable(QStringLiteral("preview %1x%2 is off the cursor by %3,%4")
            .arg(preview.width()).arg(preview.height()).arg(off.x()).arg(off.y())));
    }
};

QTEST_MAIN(FileShelfDragTests)
#include "file_shelf_drag_tests.moc"
