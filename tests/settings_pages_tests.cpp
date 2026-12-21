#include "UserConfigBackend.h"
#include "backend.hpp"

#include <QAccessible>
#include <QClipboard>
#include <QDir>
#include <QFile>
#include <QFontDatabase>
#include <QInputMethodEvent>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJSValue>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQmlExpression>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTemporaryDir>
#include <QtTest>

#include <memory>

namespace {
const QStringList pageFiles{QStringLiteral("LookPage"), QStringLiteral("BehaviorPage"), QStringLiteral("WhatItShowsPage"),
                            QStringLiteral("SystemPage")};
// The island turns these into something else; the app shows the text in the file.
const QStringList rawTexts{QStringLiteral("idleInhibitCommand"), QStringLiteral("lockCommand"), QStringLiteral("avatarPath")};
// Their fields show a name for the family, such as "System font" for "Sans Serif"; the tests compare families.
const QStringList fontKeys{QStringLiteral("textFontFamily"), QStringLiteral("heroFontFamily"), QStringLiteral("timeFontFamily")};
const QString flotsamFont = QStringLiteral("flotsam's font (Inter)");

// As the app takes it, before its own fonts load.
const QStringList &installedFonts()
{
    static const QStringList families = Backend::systemFontFamilies();
    return families;
}

// The families a font list has after flotsam's two entries: flotsam's own family is the first entry already.
QStringList listedFonts()
{
    QStringList families = installedFonts();
    families.removeIf([](const QString &family) { return family.compare(QLatin1String("Inter"), Qt::CaseInsensitive) == 0; });
    return families;
}

// What the field shows for the family the island uses.
QString fontLabel(const QString &family)
{
    return family == QLatin1String("Inter") ? flotsamFont : family == QLatin1String("Sans Serif") ? QStringLiteral("System font") : family;
}

// A font row's list: what it lists, which entry is highlighted, which of those in view are marked, and where it is.
struct FontList {
    bool open = false;
    QStringList entries;
    QString highlighted;
    QStringList seen;
    QStringList marked;
    QRectF area;
};

// ↑ ↓ ⏎ ⎋ ⇥ ⌫ as those keys, anything else typed.
void press(QWindow *window, const QString &keys)
{
    const QHash<QChar, Qt::Key> named{{u'↑', Qt::Key_Up}, {u'↓', Qt::Key_Down}, {u'⏎', Qt::Key_Return},
                                      {u'⎋', Qt::Key_Escape}, {u'⇥', Qt::Key_Tab}, {u'⌫', Qt::Key_Backspace}};
    for (const QChar key : keys) {
        if (named.contains(key))
            QTest::keyClick(window, named[key]);
        else
            QTest::keyClick(window, key.toLatin1());
    }
}

void wheel(QQuickWindow *window, QPointF at, int degrees)
{
    QWheelEvent event(at, window->mapToGlobal(at), QPoint(), QPoint(0, degrees * 8), Qt::NoButton, Qt::NoModifier,
                      Qt::NoScrollPhase, false);
    QCoreApplication::sendEvent(window, &event);
}

// The settings app's pages, one over the other in a window high enough for all their rows.
struct App {
    Backend backend{installedFonts()};
    QQmlEngine engine;
    QQuickWindow window;
    QList<QQuickItem *> rows;
    QString error;

    App()
    {
        engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
        window.resize(1000, 3000);
        for (const QString &file : pageFiles) {
            QQmlComponent component(&engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/settings-app/%1.qml").arg(file)));
            auto *page = qobject_cast<QQuickItem *>(component.create());
            if (!page) {
                error = component.errorString();
                return;
            }
            page->setParent(&window);
            page->setParentItem(window.contentItem());
            for (QQuickItem *item : below(page)) {
                if (!item->property("keyName").toString().isEmpty())
                    rows << item;
            }
        }
        window.show();
        if (!QTest::qWaitForWindowExposed(&window))
            error = QStringLiteral("The window doesn't show");
    }

    static QList<QQuickItem *> below(QQuickItem *item)
    {
        QList<QQuickItem *> items = item->childItems();
        for (QQuickItem *child : item->childItems())
            items << below(child);
        return items;
    }

    UserConfigBackend *island() { return engine.singletonInstance<UserConfigBackend *>("FlotsamSettings", "UserConfig"); }

    QQuickItem *row(const QString &key) const
    {
        const auto found = std::find_if(rows.begin(), rows.end(), [&key](QQuickItem *row) { return row->property("keyName") == key; });
        return found == rows.end() ? nullptr : *found;
    }

    // The row's switch, field, or choice buttons.
    static QList<QQuickItem *> controls(QQuickItem *row)
    {
        QList<QQuickItem *> found;
        for (QQuickItem *item : below(row)) {
            if (item->property("checked").isValid() || item->property("savedText").isValid()
                || item->property("modelData").toMap().contains(QStringLiteral("value")))
                found << item;
        }
        return found;
    }

    static QQuickItem *slider(QQuickItem *row)
    {
        for (QQuickItem *item : below(row)) {
            if (item->property("visualPosition").isValid())
                return item;
        }
        return nullptr;
    }

    static QVariant shown(QQuickItem *row)
    {
        for (QQuickItem *control : controls(row)) {
            if (control->property("checked").isValid())
                return control->property("checked");
            if (control->property("savedText").isValid())
                return control->property(fontKeys.contains(row->property("keyName").toString()) ? "savedText" : "text");
            if (control->property("selected").toBool())
                return control->property("modelData").toMap().value(QStringLiteral("value"));
        }
        return QStringLiteral("nothing");
    }

    // As `shown` would give it.
    QVariant used(const QString &key)
    {
        if (key == QLatin1String("islandAutoHideEnabled")) {
            return QVariantMap{{QStringLiteral("always"), true}, {QStringLiteral("never"), false}}
                .value(island()->islandAutoHideMode(), QStringLiteral("smart"));
        }
        if (key == QLatin1String("islandAutoHideDelayMs"))
            return island()->islandAutoHideDelayMs() / 1000.0;
        if (key == QLatin1String("islandOutputs"))
            return true; // Without a list, each monitor.
        if (rawTexts.contains(key))
            return backend.userConfig().value(key);
        return island()->property(key.toUtf8());
    }

    void showPageOf(QQuickItem *row)
    {
        for (QQuickItem *page : window.contentItem()->childItems())
            page->setVisible(page->isAncestorOf(row));
        window.grabWindow(); // Lays it out.
    }

    // What a click on the island opens: the first action with that button, as in DynamicIslandWindow.qml.
    QString clickAction(int button)
    {
        for (const QByteArray &slot : {"dynamicIslandPrimary", "dynamicIslandSecondary", "dynamicIslandMiddle"}) {
            if (island()->mouseButton(island()->property(slot + "Button")) == button)
                return island()->property(slot + "Action").toString();
        }
        return QStringLiteral("none");
    }

    void click(QQuickItem *item)
    {
        QTest::mouseClick(&window, Qt::LeftButton, {}, item->mapToScene(QPointF(item->width() / 2, item->height() / 2)).toPoint());
    }

    void press(const QString &keys) { ::press(&window, keys); }

    static QQuickItem *field(QQuickItem *row)
    {
        for (QQuickItem *item : below(row)) {
            if (item->property("selectedText").isValid())
                return item;
        }
        return nullptr;
    }

    static FontList fontList(QQuickItem *row)
    {
        row->window()->grabWindow(); // Lays it out.
        FontList found;
        QObject *popup = nullptr;
        for (QObject *child : row->findChildren<QObject *>()) {
            if (child->inherits("QQuickPopup") && !child->inherits("QQuickMenu"))
                popup = child;
        }
        if (!popup || !popup->property("opened").toBool())
            return found;
        found.open = true;
        auto *list = popup->property("contentItem").value<QQuickItem *>();
        found.area = list->mapRectToScene(list->boundingRect());
        QVariant model = list->property("model");
        if (model.canConvert<QJSValue>())
            model = model.value<QJSValue>().toVariant();
        for (const QVariant &entry : model.toList())
            found.entries << entry.toMap().value(QStringLiteral("label")).toString();
        found.highlighted = found.entries.value(list->property("currentIndex").toInt());
        const QRectF view(0, list->property("contentY").toReal(), list->width(), list->height());
        for (int i = 0; i < found.entries.size(); ++i) {
            QQuickItem *entry = nullptr;
            QMetaObject::invokeMethod(list, "itemAtIndex", Q_RETURN_ARG(QQuickItem *, entry), Q_ARG(int, i));
            if (!entry || !view.contains(QRectF(entry->position(), entry->size())))
                continue;
            found.seen << found.entries[i];
            if (entry->property("marked").toBool())
                found.marked << found.entries[i];
        }
        return found;
    }
};

struct MainWindow {
    Backend backend{installedFonts()};
    QQmlEngine engine;
    std::unique_ptr<QObject> app;
    QQuickWindow *window = nullptr;

    MainWindow()
    {
        engine.rootContext()->setContextProperty(QStringLiteral("backend"), &backend);
        QQmlComponent component(&engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/settings-app/Main.qml")));
        app.reset(component.create());
        window = qobject_cast<QQuickWindow *>(app.get());
        if (!window)
            qCritical().noquote() << component.errorString();
        else
            window->requestActivate();
    }

    void showPage(int page)
    {
        window->setProperty("currentPage", page);
        QTest::qWait(300); // The page before fades out above this one.
    }

    static QRectF area(QQuickItem *item) { return item->mapRectToScene(item->boundingRect()); }

    void click(QQuickItem *item) { QTest::mouseClick(window, Qt::LeftButton, {}, area(item).center().toPoint()); }

    QQuickItem *row(const QString &key) const
    {
        for (QQuickItem *item : App::below(window->contentItem())) {
            if (item->property("keyName") == key)
                return item;
        }
        return nullptr;
    }

    QQuickItem *page(const QString &title) const
    {
        for (QQuickItem *item : App::below(window->contentItem())) {
            if (item->property("title") == title && item->property("contentY").isValid())
                return item;
        }
        return nullptr;
    }
};
} // namespace

// The settings app reads userconfig.json with the island's own reader, and writes what that reads.
class SettingsPagesTests : public QObject {
    Q_OBJECT

    std::unique_ptr<QTemporaryDir> m_config;

    bool writeConfig(const QByteArray &contents)
    {
        QFile file(m_config->path() + QStringLiteral("/flotsam/userconfig.json"));
        return QDir().mkpath(QFileInfo(file).path()) && file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
    }

    QByteArray config() const
    {
        QFile file(m_config->path() + QStringLiteral("/flotsam/userconfig.json"));
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
    }

private slots:
    void initTestCase()
    {
        // What the app's module declares.
        for (const char *name : {"Theme", "ConfigStore"}) {
            qmlRegisterSingletonType(QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/settings-app/%1.qml").arg(QLatin1String(name))),
                                     "FlotsamSettings", 1, 0, name);
        }
        qmlRegisterSingletonType<UserConfigBackend>("FlotsamSettings", 1, 0, "UserConfig",
                                                    [](QQmlEngine *, QJSEngine *) { return new UserConfigBackend; });
    }

    void init()
    {
        QTest::failOnWarning(QRegularExpression(QStringLiteral("Binding loop")));
        m_config = std::make_unique<QTemporaryDir>();
        QVERIFY(m_config->isValid());
        qputenv("XDG_CONFIG_HOME", m_config->path().toUtf8());
    }

    void everySettingHasARow()
    {
        const QStringList noSettings{QStringLiteral("userConfigPath"), QStringLiteral("configDir"), QStringLiteral("configError")};
        // Left out on purpose: the buttons, which the click rows write.
        const QStringList leftOut{QStringLiteral("dynamicIslandPrimaryButton"),
                                  QStringLiteral("dynamicIslandSecondaryButton"), QStringLiteral("dynamicIslandMiddleButton")};
        QStringList read;
        const QMetaObject &island = UserConfigBackend::staticMetaObject;
        for (int i = island.propertyOffset(); i < island.propertyCount(); ++i)
            read << QLatin1String(island.property(i).name());
        for (const QString &name : noSettings)
            QVERIFY2(read.removeOne(name), qPrintable(name));
        read.replaceInStrings(QStringLiteral("islandAutoHideMode"), QStringLiteral("islandAutoHideEnabled"));
        QVERIFY2(read.size() >= 45, qPrintable(QString::number(read.size())));

        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QStringList accounted = leftOut;
        for (QQuickItem *row : std::as_const(app.rows))
            accounted << row->property("keyName").toString();
        accounted.removeDuplicates();
        for (const QString &key : std::as_const(read))
            QVERIFY2(accounted.removeOne(key), qPrintable(key + QStringLiteral(" has no row")));
        QVERIFY2(accounted.isEmpty(), qPrintable(QStringLiteral("The island doesn't read ") + accounted.join(QStringLiteral(", "))));
    }

    void rowsShowWhatTheIslandUses_data()
    {
        QTest::addColumn<bool>("wrongTypes");
        QTest::newRow("no settings") << false;
        QTest::newRow("a wrong type in each") << true;
    }

    void rowsShowWhatTheIslandUses()
    {
        QFETCH(bool, wrongTypes);
        QVERIFY(writeConfig("{}"));
        if (wrongTypes) {
            const UserConfigBackend defaults;
            QJsonObject config;
            for (int i = 0; i < defaults.metaObject()->propertyCount(); ++i) {
                const QMetaProperty property = defaults.metaObject()->property(i);
                const QVariant value = property.read(&defaults);
                config.insert(QLatin1String(property.name()),
                              value.typeId() == QMetaType::Bool  ? QJsonValue(value.toBool() ? QStringLiteral("false") : QStringLiteral("true"))
                              : value.typeId() == QMetaType::Int ? QJsonValue(QStringLiteral("77"))
                                                                 : QJsonValue(77));
            }
            config.insert(QStringLiteral("islandAutoHideEnabled"), 1);
            QVERIFY(writeConfig(QJsonDocument(config).toJson()));
        }

        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        for (QQuickItem *row : std::as_const(app.rows)) {
            const QString key = row->property("keyName").toString();
            const QString used = rawTexts.contains(key) ? QString() : app.used(key).toString();
            QVERIFY2(App::shown(row).toString() == used, qPrintable(key + QStringLiteral(" shows ") + App::shown(row).toString()
                                                                    + QStringLiteral(", the island uses ") + used));
            if (fontKeys.contains(key))
                QCOMPARE(App::field(row)->property("text").toString(), fontLabel(used));
        }
    }

    void controlsWriteWhatTheIslandReads()
    {
        // Every row usable.
        const QByteArray config = R"({"islandAutoHideEnabled": true, "powerProfileDriver": "tlp", "avatarPath": "/a.png"})";
        QVERIFY(writeConfig(config));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        const auto agree = [&app](QQuickItem *row, const QString &expected) {
            const QString key = row->property("keyName").toString();
            if (App::shown(row).toString() == expected && app.used(key).toString() == expected)
                return true;
            qWarning().noquote() << key << "should be" << expected << "shows" << App::shown(row) << "the island uses" << app.used(key);
            return false;
        };
        for (QQuickItem *row : std::as_const(app.rows)) {
            if (row->property("keyName") == QLatin1String("islandOutputs"))
                continue; // Below.
            app.showPageOf(row);
            const QList<QQuickItem *> controls = App::controls(row);
            QVERIFY2(!controls.isEmpty(), qPrintable(row->property("keyName").toString()));
            for (QQuickItem *control : controls) {
                QVERIFY2(control->isVisible() && control->isEnabled(), qPrintable(row->property("keyName").toString()));
                app.click(control);
                if (control->property("checked").isValid()) {
                    const bool on = control->property("checked").toBool();
                    QVERIFY(agree(row, QVariant(on).toString()));
                    app.click(control);
                    QVERIFY(agree(row, QVariant(!on).toString()));
                } else if (fontKeys.contains(row->property("keyName").toString())) {
                    app.press(QStringLiteral("↓⏎")); // From flotsam's font to the system font.
                    QVERIFY(agree(row, QStringLiteral("Sans Serif")));
                } else if (control->property("savedText").isValid()) {
                    QTest::keyClick(&app.window, Qt::Key_A, Qt::ControlModifier);
                    QTest::keyClick(&app.window, '7');
                    QTest::keyClick(&app.window, Qt::Key_Return);
                    QVERIFY(agree(row, QStringLiteral("7")));
                } else {
                    QVERIFY(agree(row, control->property("modelData").toMap().value(QStringLiteral("value")).toString()));
                }
            }
            QVERIFY(writeConfig(config));
            app.backend.reload();
            app.island()->reload();
        }
    }

    void numberOutsideTheSliderStays()
    {
        const QByteArray outside = R"({"islandWidth": 900, "islandHeight": 5})";
        QVERIFY(writeConfig(outside));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QCOMPARE(App::shown(app.row(QStringLiteral("islandWidth"))).toInt(), 900);
        QCOMPARE(App::slider(app.row(QStringLiteral("islandWidth")))->property("visualPosition").toReal(), 1.0);
        QCOMPARE(App::shown(app.row(QStringLiteral("islandHeight"))).toInt(), 5);
        QCOMPARE(App::slider(app.row(QStringLiteral("islandHeight")))->property("visualPosition").toReal(), 0.0);
        QTest::qWait(300);
        QCOMPARE(config(), outside);
    }

    void draggedSliderWritesAsItGoes()
    {
        QVERIFY(writeConfig(R"({"islandWidth": 40})"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        app.showPageOf(app.row(QStringLiteral("islandWidth")));
        QQuickItem *slider = App::slider(app.row(QStringLiteral("islandWidth")));
        const auto at = [slider](qreal position) {
            return slider->mapToScene(QPointF(12 + position * (slider->width() - 24), slider->height() / 2)).toPoint();
        };

        QSignalSpy changes(app.island(), &UserConfigBackend::islandWidthChanged);
        QElapsedTimer time;
        time.start();
        QTest::mousePress(&app.window, Qt::LeftButton, {}, at(0));
        for (int step = 1; step <= 50; ++step) {
            QTest::mouseMove(&app.window, at(step / 100.0));
            QTest::qWait(10);
        }
        QVERIFY(changes.count() > 1);
        QVERIFY2(changes.count() <= time.elapsed() / 100, qPrintable(QString::number(changes.count())));

        QTest::mouseRelease(&app.window, Qt::LeftButton, {}, at(0.777));
        const int last = qRound(slider->property("value").toReal());
        QVERIFY2(qAbs(last - (40 + 0.777 * 560)) < 4, qPrintable(QString::number(last)));
        QCOMPARE(app.island()->islandWidth(), last);
        QCOMPARE(QJsonDocument::fromJson(config())[QStringLiteral("islandWidth")].toDouble(), double(last));
        QCOMPARE(App::shown(app.row(QStringLiteral("islandWidth"))).toInt(), last);

        QTest::keyClick(&app.window, Qt::Key_Right);
        QTRY_COMPARE(app.island()->islandWidth(), last + 1);
    }

    void monitors_data()
    {
        QTest::addColumn<QString>("listed");
        QTest::addColumn<QString>("on");
        QTest::addColumn<QString>("switched");
        QTest::addColumn<QString>("after"); // Empty: all, and the key is gone.
        // DP-1, DP-2 and eDP-1 are connected.
        QTest::newRow("off, from all") << "" << "DP-1 DP-2 eDP-1" << "DP-1" << "DP-2 eDP-1";
        QTest::newRow("off, from a list") << "DP-2 eDP-1" << "DP-2 eDP-1" << "eDP-1" << "DP-2";
        QTest::newRow("the last one stays on") << "DP-2" << "DP-2" << "DP-2" << "DP-2";
        QTest::newRow("on") << "DP-2" << "DP-2" << "eDP-1" << "DP-2 eDP-1";
        QTest::newRow("on, then all") << "DP-2 HDMI-1 eDP-1" << "DP-2 eDP-1" << "DP-1" << "";
        QTest::newRow("one that isn't connected stays listed") << "DP-1 HDMI-1" << "DP-1" << "DP-2" << "DP-1 DP-2 HDMI-1";
        QTest::newRow("off, with none of the listed connected") << "HDMI-1" << "DP-1 DP-2 eDP-1" << "DP-1" << "DP-2 HDMI-1 eDP-1";
    }

    void monitors()
    {
        QFETCH(QString, listed);
        QFETCH(QString, on);
        QFETCH(QString, switched);
        QFETCH(QString, after);
        const auto names = [](const QString &list) { return QJsonArray::fromStringList(list.split(' ', Qt::SkipEmptyParts)); };
        QVERIFY(writeConfig(QJsonDocument(QJsonObject{{QStringLiteral("islandOutputs"), names(listed)}}).toJson()));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));

        QStringList shown;
        QQuickItem *row = nullptr;
        for (QQuickItem *monitor : std::as_const(app.rows)) {
            if (monitor->property("keyName") != QLatin1String("islandOutputs"))
                continue;
            const QString name = monitor->property("title").toString();
            if (App::shown(monitor).toBool())
                shown << name;
            if (name == switched)
                row = monitor;
        }
        shown.sort();
        QCOMPARE(shown.join(' '), on);
        QVERIFY(row);

        app.showPageOf(row);
        QVERIFY(!row->isVisible()); // Only Wayland has the names that the island knows.
        for (QQuickItem *item = row; item != app.window.contentItem(); item = item->parentItem())
            item->setVisible(true);
        app.window.grabWindow();
        app.click(App::controls(row).first());
        const QJsonObject written = QJsonDocument::fromJson(config()).object();
        QStringList now = written[QStringLiteral("islandOutputs")].toVariant().toStringList();
        now.sort();
        QCOMPARE(now.join(' '), after);
        QCOMPARE(written.contains(QStringLiteral("islandOutputs")), !after.isEmpty());
    }

    void unsavedChangeIsGoneWithTheError()
    {
        QVERIFY(writeConfig("{ broken"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        app.showPageOf(app.row(QStringLiteral("weatherEnabled")));
        app.click(App::controls(app.row(QStringLiteral("weatherEnabled"))).first());
        QVERIFY(!app.backend.errorString().isEmpty());

        QVERIFY(writeConfig("{}"));
        QTRY_VERIFY(app.backend.errorString().isEmpty());
        app.click(App::controls(app.row(QStringLiteral("lyricsEnabled"))).first());
        QCOMPARE(QJsonDocument::fromJson(config()).object(), (QJsonObject{{QStringLiteral("lyricsEnabled"), true}}));
    }

    void retrySavesTheChange()
    {
        QFile inTheWay(m_config->path() + QStringLiteral("/flotsam")); // Of the folder.
        QVERIFY(inTheWay.open(QIODevice::WriteOnly));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        app.showPageOf(app.row(QStringLiteral("weatherEnabled")));
        app.click(App::controls(app.row(QStringLiteral("weatherEnabled"))).first());
        const QString error = app.backend.errorString();
        QVERIFY(!error.isEmpty());

        app.backend.reload(); // As when the window is focused again.
        QCOMPARE(app.backend.errorString(), error);
        QVERIFY(inTheWay.remove());
        QVERIFY(QMetaObject::invokeMethod(app.engine.singletonInstance<QObject *>("FlotsamSettings", "ConfigStore"), "save"));
        QVERIFY(app.backend.errorString().isEmpty());
        QCOMPARE(QJsonDocument::fromJson(config()).object(), (QJsonObject{{QStringLiteral("weatherEnabled"), true}}));
    }

    void clicksKeepTheirButtons_data()
    {
        QTest::addColumn<QByteArray>("config");
        QTest::addColumn<QString>("before"); // Left, middle, right and the side button 8: none, c(ontrol center), C(lipboard) or g(lance).
        QTest::addColumn<QString>("changed"); // To the control center.
        QTest::addColumn<QString>("after");
        const QString left = QStringLiteral("dynamicIslandPrimaryAction");
        const QString right = QStringLiteral("dynamicIslandSecondaryAction");
        QTest::newRow("the middle button as 4")
            << QByteArray(R"({"dynamicIslandPrimaryAction": "none", "dynamicIslandSecondaryAction": "toggleControlCenter", "dynamicIslandMiddleButton": 4})") << QStringLiteral("-Cc-") << left << QStringLiteral("cCc-");
        QTest::newRow("two with the middle button")
            << QByteArray(R"({"dynamicIslandPrimaryAction": "none", "dynamicIslandSecondaryButton": 2, "dynamicIslandSecondaryAction": "none", "dynamicIslandMiddleButton": 4})")
            << QStringLiteral("----") << right << QStringLiteral("--c-");
        QTest::newRow("the left button's own place")
            << QByteArray(R"({"dynamicIslandPrimaryAction": "none", "dynamicIslandSecondaryAction": "toggleControlCenter", "dynamicIslandPrimaryButton": 8})") << QStringLiteral("-Cc-") << left << QStringLiteral("cCc-");
        QTest::newRow("a side button, another row")
            << QByteArray(R"({"dynamicIslandPrimaryAction": "none", "dynamicIslandSecondaryAction": "toggleControlCenter", "dynamicIslandSecondaryButton": 8})") << QStringLiteral("-C-c") << left << QStringLiteral("cC-c");
        QTest::newRow("a side button, the row without one")
            << QByteArray(R"({"dynamicIslandPrimaryAction": "none", "dynamicIslandSecondaryAction": "toggleControlCenter", "dynamicIslandSecondaryButton": 8, "dynamicIslandMiddleAction": "none"})") << QStringLiteral("---c") << right
            << QStringLiteral("--cc");
        QTest::newRow("a side button, no place left")
            << QByteArray(R"({"dynamicIslandPrimaryAction": "none", "dynamicIslandSecondaryAction": "toggleControlCenter", "dynamicIslandSecondaryButton": 8})") << QStringLiteral("-C-c") << right << QStringLiteral("-C-c");
        QTest::newRow("the defaults") << QByteArray("{}") << QStringLiteral("cCg-") << right << QStringLiteral("cCc-");
    }

    void clicksKeepTheirButtons()
    {
        QFETCH(QByteArray, config);
        QFETCH(QString, before);
        QFETCH(QString, changed);
        QFETCH(QString, after);
        QVERIFY(writeConfig(config));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        const auto letter = [](const QString &action) {
            return action == QLatin1String("toggleControlCenter") ? 'c'
                 : action == QLatin1String("toggleClipboard") ? 'C'
                 : action == QLatin1String("toggleGlance")    ? 'g'
                                                                : '-';
        };
        const auto island = [&] {
            QString letters;
            for (const int button : {1, 4, 2, 8}) // Qt's numbers.
                letters += letter(app.clickAction(button));
            return letters;
        };
        const auto shown = [&] {
            QString letters;
            for (const char *key : {"dynamicIslandPrimaryAction", "dynamicIslandMiddleAction", "dynamicIslandSecondaryAction"})
                letters += letter(App::shown(app.row(QLatin1String(key))).toString());
            return letters;
        };
        QCOMPARE(island(), before);
        QCOMPARE(shown(), before.left(3));

        QQuickItem *row = app.row(changed);
        app.showPageOf(row);
        app.click(App::controls(row).at(1));
        QCOMPARE(island(), after);
        QCOMPARE(shown(), after.left(3));
    }

    void pageChangeTakesTheKeyboard()
    {
        QVERIFY(writeConfig("{}"));
        MainWindow main;
        QQuickWindow *window = main.window;
        QVERIFY(window && QTest::qWaitForWindowActive(window));
        QQuickItem *field = App::controls(main.row(QStringLiteral("islandHeight"))).first();
        QQuickItem *slider = App::slider(main.row(QStringLiteral("islandHeight")));
        QQuickItem *font = main.row(QStringLiteral("textFontFamily"));
        QQuickItem *page = main.page(QStringLiteral("Look"));
        const auto *island = main.engine.singletonInstance<UserConfigBackend *>("FlotsamSettings", "UserConfig");

        main.click(slider);
        QTRY_COMPARE(island->islandHeight(), 70);
        window->setProperty("currentPage", 1);
        QTest::keyClick(window, Qt::Key_Right);
        QTest::qWait(200);
        QCOMPARE(island->islandHeight(), 70);

        main.showPage(0);
        main.click(field);
        QTest::keyClick(window, Qt::Key_A, Qt::ControlModifier);
        QTest::keyClick(window, '5');
        QTest::keyClick(window, '5');
        QCOMPARE(island->islandHeight(), 70);
        window->setProperty("currentPage", 1);
        QCOMPARE(island->islandHeight(), 55);

        main.showPage(0);
        page->setProperty("contentY", MainWindow::area(font).top() - 100);
        main.click(App::controls(font).first());
        press(window, QStringLiteral("system"));
        QVERIFY(App::fontList(font).open);
        window->setProperty("currentPage", 1);
        QVERIFY(!App::fontList(font).open);
        QCOMPARE(island->textFontFamily(), QStringLiteral("Inter"));
    }

    void switchWithTheKeyboard()
    {
        QVERIFY(writeConfig("{}"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("lyricsEnabled"));
        app.showPageOf(row);
        QTest::keyClick(&app.window, Qt::Key_Tab);
        QTest::keyClick(&app.window, Qt::Key_Space);
        QVERIFY(app.island()->lyricsEnabled());

        const QAccessibleInterface *access = QAccessible::queryAccessibleInterface(App::controls(row).first());
        QVERIFY(access);
        QCOMPARE(access->role(), QAccessible::CheckBox);
        QCOMPARE(access->text(QAccessible::Name), QStringLiteral("Synced Lyrics"));
        QVERIFY(access->state().checked);
    }

    void tabScrollsToTheControl_data()
    {
        QTest::addColumn<int>("page");
        QTest::newRow("Look, with the font fields") << 0;
        QTest::newRow("What it shows") << 2;
    }

    void tabScrollsToTheControl()
    {
        QFETCH(int, page);
        QVERIFY(writeConfig("{}"));
        MainWindow main;
        QQuickWindow *window = main.window;
        QVERIFY(window && QTest::qWaitForWindowActive(window));
        main.showPage(page);
        const QRectF seen(0, 0, window->width(), window->height());
        QList<QQuickItem *> controls;
        for (;;) {
            QTest::keyClick(window, Qt::Key_Tab);
            QQuickItem *control = window->activeFocusItem();
            QVERIFY2(seen.contains(MainWindow::area(control)), qPrintable(QStringLiteral("Tab %1").arg(controls.size() + 1)));
            if (controls.contains(control))
                break;
            controls << control;
        }
        QVERIFY(controls.size() > 5);
        QCOMPARE(config(), QByteArray("{}"));
        for (const QString &key : fontKeys) {
            if (page == 0)
                QVERIFY2(controls.contains(App::field(main.row(key))), qPrintable(key));
        }
    }

    void pageStaysUnderThePointer_data()
    {
        QTest::addColumn<int>("index");
        QTest::addColumn<QString>("title");
        QTest::addColumn<QString>("key");
        QTest::newRow("a text field") << 2 << QStringLiteral("What it shows") << QStringLiteral("notificationTimeout");
        QTest::newRow("a font field") << 0 << QStringLiteral("Look") << QStringLiteral("textFontFamily");
    }

    // Else a click could land on another control.
    void pageStaysUnderThePointer()
    {
        QFETCH(int, index);
        QFETCH(QString, title);
        QFETCH(QString, key);
        QVERIFY(writeConfig("{}"));
        MainWindow main;
        QQuickWindow *window = main.window;
        QVERIFY(window && QTest::qWaitForWindowActive(window));
        main.showPage(index);
        QQuickItem *field = App::controls(main.row(key)).first();
        QQuickItem *page = main.page(title);

        page->setProperty("contentY", MainWindow::area(field).top() - 10);
        const QVariant position = page->property("contentY");
        main.click(field);
        QVERIFY(field->hasActiveFocus() || field->isAncestorOf(window->activeFocusItem()));
        QCOMPARE(page->property("contentY"), position);

        page->setProperty("contentY", 0);
        QWindow other;
        other.show();
        other.requestActivate();
        QTRY_VERIFY(!window->activeFocusItem());
        window->requestActivate();
        QTRY_VERIFY(window->activeFocusItem());
        QCOMPARE(page->property("contentY"), QVariant(0.0));
    }

    void heldKeyWritesAsADragDoes()
    {
        QVERIFY(writeConfig("{}"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("islandWidth"));
        app.showPageOf(row);
        App::slider(row)->forceActiveFocus();
        const int width = app.island()->islandWidth();
        QSignalSpy writes(app.island(), &UserConfigBackend::islandWidthChanged);
        const auto send = [&app](QEvent::Type type, bool repeat) {
            QKeyEvent event(type, Qt::Key_Right, {}, {}, repeat);
            QCoreApplication::sendEvent(&app.window, &event);
        };

        QElapsedTimer time;
        time.start();
        send(QEvent::KeyPress, false);
        for (int i = 0; i < 30; ++i) { // As Qt repeats a key under Wayland.
            QTest::qWait(10);
            send(QEvent::KeyRelease, true);
            send(QEvent::KeyPress, true);
        }
        send(QEvent::KeyRelease, false);
        QCOMPARE(app.island()->islandWidth(), width + 31);
        QVERIFY2(writes.count() <= time.elapsed() / 100 + 1, qPrintable(QString::number(writes.count())));
    }

    void autoHideModes_data()
    {
        QTest::addColumn<QByteArray>("value");
        QTest::addColumn<QString>("mode");
        QTest::newRow("smart") << QByteArray(R"("smart")") << QStringLiteral("smart");
        QTest::newRow("true") << QByteArray("true") << QStringLiteral("always");
        QTest::newRow("\"true\"") << QByteArray(R"("true")") << QStringLiteral("always");
        QTest::newRow("always") << QByteArray(R"("always")") << QStringLiteral("always");
        QTest::newRow("false") << QByteArray("false") << QStringLiteral("never");
        QTest::newRow("\"false\"") << QByteArray(R"("false")") << QStringLiteral("never");
        QTest::newRow("never") << QByteArray(R"("never")") << QStringLiteral("never");
        QTest::newRow("nonsense") << QByteArray(R"("Always")") << QStringLiteral("smart");
    }

    void autoHideModes()
    {
        QFETCH(QByteArray, value);
        QFETCH(QString, mode);
        QVERIFY(writeConfig(R"({"islandAutoHideEnabled": )" + value + '}'));
        QCOMPARE(UserConfigBackend().islandAutoHideMode(), mode);
    }

    void stayForMusicAndBatteryWhileTheIslandHides_data()
    {
        QTest::addColumn<QByteArray>("value");
        QTest::addColumn<bool>("enabled");
        QTest::newRow("When covered") << QByteArray(R"("smart")") << true;
        QTest::newRow("Always") << QByteArray("true") << true;
        QTest::newRow("Never") << QByteArray("false") << false;
    }

    void stayForMusicAndBatteryWhileTheIslandHides()
    {
        QFETCH(QByteArray, value);
        QFETCH(bool, enabled);
        QVERIFY(writeConfig(R"({"islandAutoHideEnabled": )" + value + '}'));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QCOMPARE(app.row(QStringLiteral("islandAutoHideKeepActivities"))->isEnabled(), enabled);
    }

    void textSizeIs14WithNoFile()
    {
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QCOMPARE(App::shown(app.row(QStringLiteral("bodyFontSize"))).toString(), QStringLiteral("14"));
    }

    void fontListOpensOnAClick_data()
    {
        QTest::addColumn<qreal>("x"); // Of the click, from the field's right end.
        QTest::newRow("on the field") << 115.0;
        QTest::newRow("on its chevron") << 18.0;
    }

    void fontListOpensOnAClick()
    {
        QFETCH(qreal, x);
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        QQuickItem *field = App::field(row);
        QCOMPARE(field->property("text").toString(), flotsamFont);
        QVERIFY(!App::fontList(row).open);

        QQuickItem *box = App::controls(row).first();
        QTest::mouseClick(&app.window, Qt::LeftButton, {}, box->mapToScene(QPointF(box->width() - x, box->height() / 2)).toPoint());
        const FontList list = App::fontList(row);
        QCOMPARE(list.entries, QStringList({flotsamFont, QStringLiteral("System font")}) + listedFonts());
        QCOMPARE(list.highlighted, flotsamFont);
        QCOMPARE(list.marked, QStringList{flotsamFont});
        QCOMPARE(field->property("selectedText").toString(), flotsamFont);
        QVERIFY(field->hasActiveFocus());

        QAccessibleInterface *access = QAccessible::queryAccessibleInterface(field);
        QVERIFY(access);
        QCOMPARE(access->role(), QAccessible::EditableText);
        QCOMPARE(access->text(QAccessible::Name), QStringLiteral("Text"));
        QCOMPARE(access->text(QAccessible::Value), flotsamFont);
        QVERIFY(access->textInterface());
        QCOMPARE(access->textInterface()->text(0, flotsamFont.size()), flotsamFont);
    }

    void typingFiltersTheFontList_data()
    {
        QTest::addColumn<QString>("typed");
        QTest::newRow("mono") << QStringLiteral("mono");
        QTest::newRow("both of flotsam's entries") << QStringLiteral("font");
        QTest::newRow("in capitals") << QStringLiteral("SYSTEM");
        QTest::newRow("flotsam's font by its family") << QStringLiteral("inter");
        QTest::newRow("no match") << QStringLiteral("no such font");
    }

    void typingFiltersTheFontList()
    {
        QFETCH(QString, typed);
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("heroFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(app.row(QStringLiteral("textFontFamily"))).first());
        app.press(QStringLiteral("⇥"));
        QVERIFY(App::field(row)->hasActiveFocus());
        QVERIFY(!App::fontList(row).open);

        app.press(typed);
        QStringList expected;
        for (const QString &entry : QStringList({flotsamFont, QStringLiteral("System font")}) + listedFonts()) {
            if (entry.contains(typed, Qt::CaseInsensitive))
                expected << entry;
        }
        const FontList list = App::fontList(row);
        QVERIFY(list.open);
        QCOMPARE(list.entries, expected);
        QCOMPARE(list.highlighted, expected.value(0));
        QCOMPARE(App::field(row)->property("text").toString(), typed);
    }

    void fontPicks_data()
    {
        QTest::addColumn<QByteArray>("file");
        QTest::addColumn<QString>("keys"); // After a click on the field.
        QTest::addColumn<QJsonValue>("after"); // Undefined: the key is gone.
        const QByteArray none = "{}";
        const QByteArray system = R"({"textFontFamily": "Sans Serif"})";
        QTest::newRow("the system font") << none << QStringLiteral("↓⏎") << QJsonValue(QStringLiteral("Sans Serif"));
        if (!listedFonts().isEmpty()) {
            QTest::newRow("a family") << none << QStringLiteral("↓↓⏎") << QJsonValue(listedFonts().first());
            QTest::newRow("down and up") << none << QStringLiteral("↓↓↑⏎") << QJsonValue(QStringLiteral("Sans Serif"));
        }
        QTest::newRow("flotsam's font removes the key") << system << QStringLiteral("↑⏎") << QJsonValue(QJsonValue::Undefined);
        QTest::newRow("typed, the first match") << none << QStringLiteral("system⏎") << QJsonValue(QStringLiteral("Sans Serif"));
        QTest::newRow("typed, flotsam's font") << system << QStringLiteral("flotsam⏎") << QJsonValue(QJsonValue::Undefined);
        QTest::newRow("typed, no match: as typed, trimmed")
            << none << QStringLiteral(" No Such Font ⏎") << QJsonValue(QStringLiteral("No Such Font"));
        QTest::newRow("typed, no match, then down and up")
            << none << QStringLiteral("No Such Font↓↑⏎") << QJsonValue(QStringLiteral("No Such Font"));
        QTest::newRow("typed the name of an entry that is not the first match")
            << QByteArray(R"({"textFontFamily": "System font Nowhere"})") << QStringLiteral("system font ⏎") << QJsonValue(QStringLiteral("Sans Serif"));
        QTest::newRow("typed the family of one")
            << QByteArray(R"({"textFontFamily": "Interstate Nowhere"})") << QStringLiteral("inter⏎") << QJsonValue(QJsonValue::Undefined);
        QTest::newRow("typed text all deleted: the current one again") << system << QStringLiteral("x⌫⏎") << QJsonValue(QStringLiteral("Sans Serif"));
        QTest::newRow("the current one, flotsam's font, writes nothing")
            << QByteArray(R"({"textFontFamily": "inter"})") << QStringLiteral("⏎") << QJsonValue(QStringLiteral("inter"));
        QTest::newRow("the current one, the system font, writes nothing")
            << QByteArray(R"({"textFontFamily": "sans serif"})") << QStringLiteral("⏎") << QJsonValue(QStringLiteral("sans serif"));
    }

    void fontPicks()
    {
        QFETCH(QByteArray, file);
        QFETCH(QString, keys);
        QFETCH(QJsonValue, after);
        QVERIFY(writeConfig(file));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(row).first());
        app.press(keys);
        QVERIFY(!App::fontList(row).open);
        QCOMPARE(QJsonDocument::fromJson(config())[QStringLiteral("textFontFamily")].toVariant(), after.toVariant());
        QCOMPARE(app.island()->textFontFamily(), after.isUndefined() ? QStringLiteral("Inter") : after.toString());
    }

    void fontClickPicks()
    {
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(row).first());
        QQuickItem *entry = nullptr;
        for (QQuickItem *item : App::below(app.window.contentItem())) {
            if (item->isVisible() && item->property("modelData").toMap().value(QStringLiteral("label")) == QLatin1String("System font"))
                entry = item;
        }
        QVERIFY(entry);
        app.click(entry);
        QVERIFY(!App::fontList(row).open);
        QCOMPARE(app.island()->textFontFamily(), QStringLiteral("Sans Serif"));
        QCOMPARE(App::field(row)->property("text").toString(), QStringLiteral("System font"));
    }

    void fontListClosesWithoutWriting_data()
    {
        QTest::addColumn<QString>("how");
        QTest::newRow("Esc") << QStringLiteral("⎋");
        QTest::newRow("Tab") << QStringLiteral("⇥");
        QTest::newRow("a press outside") << QString();
    }

    void fontListClosesWithoutWriting()
    {
        QFETCH(QString, how);
        QVERIFY(writeConfig("{}"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(row).first());
        app.press(QStringLiteral("system"));
        QCOMPARE(App::fontList(row).highlighted, QStringLiteral("System font"));

        if (how.isEmpty())
            QTest::mouseClick(&app.window, Qt::LeftButton, {}, QPoint(5, 5));
        else
            app.press(how);
        QVERIFY(!App::fontList(row).open);
        QVERIFY(!App::fontList(app.row(QStringLiteral("heroFontFamily"))).open);
        QCOMPARE(App::field(row)->property("text").toString(), flotsamFont);
        QCOMPARE(config(), QByteArray("{}"));
    }

    void fontThatIsNotInstalledStays()
    {
        const QByteArray file = R"({"textFontFamily": "Nowhere Sans"})";
        QVERIFY(writeConfig(file));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        const QString label = QStringLiteral("Nowhere Sans (not installed)");
        QCOMPARE(App::field(row)->property("text").toString(), label);

        app.click(App::controls(row).first());
        const FontList list = App::fontList(row);
        QCOMPARE(list.entries.mid(0, 3), QStringList({label, flotsamFont, QStringLiteral("System font")}));
        QCOMPARE(list.highlighted, label);
        QCOMPARE(list.marked, QStringList{label});
        app.press(QStringLiteral("⏎"));
        QCOMPARE(config(), file);
        QCOMPARE(App::field(row)->property("text").toString(), label);
    }

    void longFontLabelShowsItsStart()
    {
        QVERIFY(writeConfig(R"({"textFontFamily": "A Family With A Name Much Too Long For The Field"})"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        QQuickItem *field = App::field(row);
        QQmlExpression atLeftEdge(qmlContext(field), field, QStringLiteral("positionAt(leftPadding + 1, height / 2)"));
        QCOMPARE(atLeftEdge.evaluate().toInt(), 0);
        app.click(App::controls(row).first());
        app.press(QStringLiteral("⎋⇥"));
        QVERIFY(!field->hasActiveFocus());
        QCOMPARE(atLeftEdge.evaluate().toInt(), 0);
    }

    void fontListShowsTheCurrentFamily()
    {
        if (listedFonts().isEmpty())
            QSKIP("No font is installed.");
        const QString family = listedFonts().last();
        QVERIFY(writeConfig(QJsonDocument(QJsonObject{{QStringLiteral("textFontFamily"), family}}).toJson()));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        QCOMPARE(App::field(row)->property("text").toString(), family);

        app.click(App::controls(row).first());
        const FontList list = App::fontList(row);
        QCOMPARE(list.highlighted, family);
        QVERIFY2(list.seen.contains(family), qPrintable(list.seen.join(QStringLiteral(", "))));
        QCOMPARE(list.marked, QStringList{family});
    }

    void fontListHasEachFamilyOnce()
    {
        if (qEnvironmentVariable("FONTCONFIG_FILE").endsWith(QLatin1String("two-foundries-fonts.conf"))) {
            QCOMPARE(QFontDatabase::families().filter(QStringLiteral("Inter [")).size(), 2);
            QVERIFY(installedFonts().contains(QStringLiteral("Inter")));
        }
        const QStringList families = Backend::systemFontFamilies();
        const QRegularExpression foundry(QStringLiteral(" \\[[^\\]]*\\]$"));
        for (const QString &family : families) {
            QVERIFY2(!family.contains(foundry), qPrintable(family));
            QVERIFY2(!Backend::genericFontFamilies().contains(family, Qt::CaseInsensitive), qPrintable(family));
        }
        for (int i = 1; i < families.size(); ++i)
            QVERIFY2(families[i - 1].compare(families[i], Qt::CaseInsensitive) < 0, qPrintable(families[i - 1] + QStringLiteral(", ") + families[i]));
        for (const QString &family : QFontDatabase::families()) {
            const QString name = QString(family).remove(foundry);
            QVERIFY2(QFontDatabase::isPrivateFamily(family) || families.contains(name, Qt::CaseInsensitive)
                         || Backend::genericFontFamilies().contains(name, Qt::CaseInsensitive),
                     qPrintable(family));
        }
    }

    void fontLabels_data()
    {
        QTest::addColumn<QByteArray>("file");
        QTest::addColumn<QString>("label");
        QTest::newRow("no file") << QByteArray() << flotsamFont;
        QTest::newRow("flotsam's family in capitals") << QByteArray(R"({"textFontFamily": "INTER"})") << flotsamFont;
        QTest::newRow("the system font") << QByteArray(R"({"textFontFamily": "Sans Serif"})") << QStringLiteral("System font");
        QTest::newRow("fontconfig's name for it") << QByteArray(R"({"textFontFamily": "sans-serif"})") << QStringLiteral("sans-serif");
        QTest::newRow("another generic name") << QByteArray(R"({"textFontFamily": "system-ui"})") << QStringLiteral("system-ui");
        QTest::newRow("not installed") << QByteArray(R"({"textFontFamily": "Nowhere Sans"})") << QStringLiteral("Nowhere Sans (not installed)");
        QTest::newRow("a font of the app's own") << QByteArray(R"({"textFontFamily": "Lora"})") << QStringLiteral("Lora (not installed)");
    }

    void fontLabels()
    {
        QFETCH(QByteArray, file);
        QFETCH(QString, label);
        if (installedFonts().contains(QStringLiteral("Lora"), Qt::CaseInsensitive))
            QSKIP("Lora is installed.");
        // As the app's Theme loads it, after the list was taken.
        QVERIFY(QFontDatabase::addApplicationFont(QStringLiteral(SOURCE_DIR "/settings-app/RES/Lora-Regular.ttf")) >= 0);
        if (!file.isNull())
            QVERIFY(writeConfig(file));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QCOMPARE(App::field(app.row(QStringLiteral("textFontFamily")))->property("text").toString(), label);
    }

    void fontListOpensFromTheKeyboard_data()
    {
        QTest::addColumn<QString>("key");
        QTest::addColumn<QString>("text"); // Selected, but for Backspace.
        QTest::newRow("Down") << QStringLiteral("↓") << QStringLiteral("System font");
        QTest::newRow("Up") << QStringLiteral("↑") << QStringLiteral("System font");
        QTest::newRow("Enter") << QStringLiteral("⏎") << QStringLiteral("System font");
        QTest::newRow("Backspace") << QStringLiteral("⌫") << QString();
    }

    void fontListOpensFromTheKeyboard()
    {
        QFETCH(QString, key);
        QFETCH(QString, text);
        QVERIFY(writeConfig(R"({"heroFontFamily": "Sans Serif"})"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("heroFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(app.row(QStringLiteral("textFontFamily"))).first());
        app.press(QStringLiteral("⇥"));
        QVERIFY(!App::fontList(row).open);

        app.press(key);
        const FontList list = App::fontList(row);
        QVERIFY(list.open);
        QCOMPARE(list.entries, QStringList({flotsamFont, QStringLiteral("System font")}) + listedFonts());
        QCOMPARE(list.highlighted, QStringLiteral("System font"));
        QCOMPARE(App::field(row)->property("text").toString(), text);
        QCOMPARE(App::field(row)->property("selectedText").toString(), text);
    }

    void fontListStopsAtItsEnds()
    {
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(row).first());
        app.press(QStringLiteral("↑"));
        QCOMPARE(App::fontList(row).highlighted, flotsamFont);
        const FontList list = App::fontList(row);
        app.press(QString(list.entries.size() + 1, u'↓'));
        QCOMPARE(App::fontList(row).highlighted, list.entries.last());
        QVERIFY(App::fontList(row).seen.contains(list.entries.last()));
    }

    void textWithoutATypedKeyReplacesTheLabel_data()
    {
        QTest::addColumn<QString>("how");
        QTest::newRow("Ctrl+V") << QStringLiteral("paste");
        QTest::newRow("Ctrl+V after the cursor moved") << QStringLiteral("move, paste");
        QTest::newRow("an input method") << QStringLiteral("input method");
    }

    void textWithoutATypedKeyReplacesTheLabel()
    {
        QFETCH(QString, how);
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("heroFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(app.row(QStringLiteral("textFontFamily"))).first());
        app.press(QStringLiteral("⇥"));
        QGuiApplication::clipboard()->setText(QStringLiteral("system"));

        if (how.startsWith(QLatin1String("move")))
            QTest::keyClick(&app.window, Qt::Key_End);
        if (how.endsWith(QLatin1String("paste"))) {
            QTest::keyClick(&app.window, Qt::Key_V, Qt::ControlModifier);
        } else {
            QInputMethodEvent event;
            event.setCommitString(QStringLiteral("system"));
            QCoreApplication::sendEvent(QGuiApplication::focusObject(), &event);
        }
        QCOMPARE(App::field(row)->property("text").toString(), QStringLiteral("system"));
        QCOMPARE(App::fontList(row).entries, QStringList{QStringLiteral("System font")});
        app.press(QStringLiteral("⏎"));
        QCOMPARE(app.island()->heroFontFamily(), QStringLiteral("Sans Serif"));
    }

    // At the window's least height, with the field in the middle.
    void fontListStaysInTheWindow()
    {
        if (!listedFonts().isEmpty())
            QVERIFY(writeConfig(QJsonDocument(QJsonObject{{QStringLiteral("textFontFamily"), listedFonts().last()}}).toJson()));
        MainWindow main;
        QQuickWindow *window = main.window;
        QVERIFY(window && QTest::qWaitForWindowActive(window));
        window->resize(window->width(), 500);
        QQuickItem *row = main.row(QStringLiteral("textFontFamily"));
        QQuickItem *page = main.page(QStringLiteral("Look"));
        QTRY_COMPARE(page->height(), 500.0); // Qt 6.8 gives the window its new height before the page has it.
        page->setProperty("contentY", page->property("contentY").toReal() + MainWindow::area(row).center().y() - 250);
        main.click(App::controls(row).first());

        const FontList list = App::fontList(row);
        QVERIFY(list.open);
        QVERIFY(QRectF(0, 0, window->width(), 500).contains(list.area));
        QVERIFY(!list.area.intersects(MainWindow::area(App::controls(row).first())));
        QVERIFY(list.seen.contains(list.highlighted));
    }

    void fontListClosesWhenThePageScrolls()
    {
        MainWindow main;
        QQuickWindow *window = main.window;
        QVERIFY(window && QTest::qWaitForWindowActive(window));
        QQuickItem *row = main.row(QStringLiteral("textFontFamily"));
        QQuickItem *page = main.page(QStringLiteral("Look"));
        page->setProperty("contentY", MainWindow::area(row).top() - 100);
        main.click(App::controls(row).first());
        QVERIFY(App::fontList(row).open);
        wheel(window, QPointF(300, 300), 15);
        QVERIFY(!App::fontList(row).open);
        QCOMPARE(App::field(row)->property("text").toString(), flotsamFont);
    }

    void fontListOpensAtTheCurrentFamilyAgain()
    {
        if (listedFonts().size() < 10)
            QSKIP("Too few fonts to scroll.");
        const QString family = listedFonts().last();
        QVERIFY(writeConfig(QJsonDocument(QJsonObject{{QStringLiteral("textFontFamily"), family}}).toJson()));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(row).first());
        wheel(&app.window, App::fontList(row).area.center(), 15 * 40);
        QTRY_VERIFY(!App::fontList(row).seen.contains(family));
        app.press(QStringLiteral("⎋"));
        app.click(App::controls(row).first());
        QVERIFY(App::fontList(row).seen.contains(family));
    }

    // A list that scrolls under a mouse that does not move keeps the highlight where the keys put it.
    void fontListHighlightFollowsTheMouseOnlyWhenItMoves()
    {
        if (listedFonts().size() < 10)
            QSKIP("Too few fonts to scroll.");
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(row).first());
        const FontList list = App::fontList(row);
        for (const int y : {12, 16})
            QTest::mouseMove(&app.window, QPointF(list.area.center().x(), list.area.top() + 2 * 32 + y).toPoint());
        QCOMPARE(App::fontList(row).highlighted, list.entries[2]);
        app.press(QString(9, u'↓'));
        QCOMPARE(App::fontList(row).highlighted, list.entries[11]);
        QTest::qWait(100);
        QCOMPARE(App::fontList(row).highlighted, list.entries[11]);
    }

    // Tab in, and the list opens from the keyboard for the first time under a mouse that rests there.
    void fontListOpensUnderAMouseThatRests()
    {
        if (listedFonts().size() < 3)
            QSKIP("Too few fonts.");
        QVERIFY(writeConfig(R"({"heroFontFamily": "Sans Serif"})"));
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("heroFontFamily"));
        app.showPageOf(row);
        app.click(App::controls(app.row(QStringLiteral("textFontFamily"))).first());
        app.press(QStringLiteral("⇥"));
        // On the fourth entry of the list to come, below the field.
        const QRectF box = MainWindow::area(App::controls(row).first());
        const QPointF resting(box.center().x(), box.bottom() + 4 + 4 + 3 * 32 + 16);
        QTest::mouseMove(&app.window, resting.toPoint());

        app.press(QStringLiteral("↓"));
        for (int i = 0; i < 3; ++i) {
            QTest::qWait(50);
            QCOMPARE(App::fontList(row).highlighted, QStringLiteral("System font"));
        }
        QVERIFY(App::fontList(row).area.contains(resting));
        app.press(QStringLiteral("⏎"));
        QCOMPARE(app.island()->heroFontFamily(), QStringLiteral("Sans Serif"));

        // It follows the mouse once it moves.
        app.press(QStringLiteral("↓"));
        for (const int y : {28, 30, 32})
            QTest::mouseMove(&app.window, (resting + QPointF(0, y)).toPoint());
        QCOMPARE(App::fontList(row).highlighted, App::fontList(row).entries[4]);
    }

    // A list too short to scroll takes the wheel too, so the page stays and so does the list.
    void wheelOverAShortFontList()
    {
        QVERIFY(writeConfig("{}"));
        MainWindow main;
        QVERIFY(main.window && QTest::qWaitForWindowActive(main.window));
        QQuickItem *row = main.row(QStringLiteral("textFontFamily"));
        QQuickItem *page = main.page(QStringLiteral("Look"));
        page->setProperty("contentY", MainWindow::area(row).top() - 100);
        main.click(App::controls(row).first());
        press(main.window, QStringLiteral("flotsam"));
        const FontList list = App::fontList(row);
        QCOMPARE(list.entries, QStringList{flotsamFont});
        const QVariant position = page->property("contentY");

        wheel(main.window, list.area.center(), -15);
        wheel(main.window, list.area.center(), 15);
        QVERIFY(App::fontList(row).open);
        QCOMPARE(page->property("contentY"), position);
        QCOMPARE(App::field(row)->property("text").toString(), QStringLiteral("flotsam"));
    }

    void rightClickLeavesTheFontListClosed()
    {
        App app;
        QVERIFY2(app.error.isEmpty(), qPrintable(app.error));
        QQuickItem *row = app.row(QStringLiteral("textFontFamily"));
        app.showPageOf(row);
        QTest::mouseClick(&app.window, Qt::RightButton, {}, MainWindow::area(App::controls(row).first()).center().toPoint());
        QVERIFY(!App::fontList(row).open);
        QCOMPARE(App::field(row)->property("text").toString(), flotsamFont);
    }
};

QTEST_MAIN(SettingsPagesTests)
#include "settings_pages_tests.moc"
