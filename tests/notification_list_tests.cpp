#include <QFile>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QPointingDevice>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QWheelEvent>
#include <QtTest>

#include <algorithm>
#include <memory>

namespace {
// Rows as the island appends them, so `actions` becomes a nested ListModel.
const char *const kModel = R"(import QtQuick
NotificationLog {
    Component.onCompleted: {
        append({id: "a1", appName: "Pebble Chat", appIcon: "", summary: "Marta Quill",
                body: "Are we still on for the harbour lanterns on Friday evening, or should I move it?",
                actions: [{id: "default", text: ""}], imagePath: "", urgency: 1, timestamp: 1, count: 1});
        append({id: "a2", appName: "Pebble Chat", appIcon: "", summary: "Tobias Finch",
                body: "Are we still on for the harbour lanterns on Friday evening, or should I move it?",
                actions: [{id: "default", text: "Reply"}], imagePath: "", urgency: 1, timestamp: 2, count: 1});
        append({id: "a3", appName: "Tidewatch", appIcon: "", summary: "Low tide at noon",
                body: "Mind the slipway.",
                actions: [{id: "mute", text: "Mute"}], imagePath: "", urgency: 1, timestamp: 3, count: 1});
        append({id: "a4", appName: "Pebble Chat", appIcon: "", summary: "Marta Quill sent a long note about the harbour lantern festival schedule and the new route",
                body: "",
                actions: [{id: "default", text: ""}], imagePath: "", urgency: 1, timestamp: 4, count: 1});
        append({id: "a5", appName: "Tidewatch", appIcon: "", summary: "Slack water",
                body: "No current for twenty minutes.",
                actions: [], imagePath: "", urgency: 1, timestamp: 5, count: 1});
        append({id: "a6", appName: "Pebble Chat", appIcon: "", summary: "Preferences", body: "",
                actions: [{id: "default", text: "Settings"}], imagePath: "", urgency: 1, timestamp: 7, count: 1});
        append({id: "a7", appName: "Pebble Chat", appIcon: "", summary: "Setup", body: "",
                actions: [{id: "default", text: "Configure"}], imagePath: "", urgency: 1, timestamp: 8, count: 1});
        append({id: "a8", appName: "Pebble Chat", appIcon: "", summary: "Ines Harrow", body: "Photo from the lantern walk.",
                actions: [{id: "default", text: ""}], imagePath: avatarPath, urgency: 1, timestamp: 9, count: 1});
        append({id: "a9", appName: "Pebble Chat", appIcon: "", summary: "Tobias Finch replied to the thread about moving the lantern festival to the old pier",
                body: "Saturday works better for the boats.",
                actions: [{id: "default", text: "Open the thread about the lantern festival"}], imagePath: "", urgency: 1, timestamp: 10, count: 1});
    }
    function dropFirst() { remove(0); }
    function addFirst() {
        insert(0, {id: "n1", appName: "Tidewatch", appIcon: "", summary: "Fresh", body: "",
                   actions: [{id: "default", text: ""}], imagePath: "", urgency: 1, timestamp: 6, count: 1});
    }
})";

// The list as the island has it: as high as it asks for, at the top or the bottom edge.
const char *const kIsland = R"(import QtQuick
import "../qml/controlcenter"
Item {
    id: island
    property alias notificationModel: panel.notificationModel
    property bool atTheBottom: false
    property bool deletes: false
    anchors.fill: parent
    HoverHandler { id: pointer }
    NotificationCenterLayer {
        id: panel
        objectName: "panel"
        width: parent.width
        height: contentHeight
        y: island.atTheBottom ? island.height - height : 0
        hoverTracker: pointer
        Behavior on height { NumberAnimation { duration: 170; easing.type: Easing.OutQuint } }
        onNotificationDismissRequested: (id) => {
            if (island.deletes)
                notificationModel.drop(id);
        }
    }
})";

constexpr QSize kWindow(520, 420);
constexpr qreal kClosedPanel = 218;
constexpr qreal kClosedCard = 49;

QVariantMap action(const char *id, const QString &text)
{
    return {{"id", QString::fromLatin1(id)}, {"text", text}};
}

QVariantMap note(const QString &id, const QString &summary, const QString &body, const QVariantList &actions = {})
{
    return {{"id", id}, {"appName", "Pebble Chat"}, {"appIcon", ""}, {"summary", summary}, {"body", body},
            {"actions", actions}, {"imagePath", ""}, {"urgency", 1}};
}

// Three rows make the panel grow with any card that opens.
QVariantList aboveTwoOthers(const QVariantMap &notification)
{
    return {notification, note("o1", "Fog", "Until ten."), note("o2", "Ferry", "On time.")};
}

QVariantList boats(int count)
{
    QVariantList list;
    for (int i = 0; i < count; ++i)
        list << note(QString("b%1").arg(i), QString("Boat %1").arg(i), "In at ten.\nOut at noon.");
    return list;
}

QString longText() { return QStringLiteral("The lantern on the old pier went out at 4. ").repeated(47).left(2000); }

QList<QQuickItem *> below(QQuickItem *item)
{
    QList<QQuickItem *> items = item->childItems();
    for (QQuickItem *child : item->childItems())
        items << below(child);
    return items;
}

QPoint centre(QQuickItem *item)
{
    return item->mapToScene(QPointF(item->width() / 2, item->height() / 2)).toPoint();
}

qreal middleY(QQuickItem *item)
{
    return item->mapToScene(QPointF(0, item->height() / 2)).y();
}

QQuickItem *byName(QQuickItem *parent, const char *name)
{
    return parent->findChild<QQuickItem *>(QString::fromLatin1(name));
}

QQuickItem *listViewIn(QQuickItem *parent)
{
    for (QQuickItem *item : below(parent)) {
        if (item->property("currentIndex").isValid() && item->property("contentY").isValid())
            return item;
    }
    return nullptr;
}

QQuickItem *textShowing(QQuickItem *card, const QString &text)
{
    for (QQuickItem *item : below(card)) {
        if (item->property("text").toString() == text && item->property("contentWidth").isValid())
            return item;
    }
    return nullptr;
}

qreal textRight(QQuickItem *text)
{
    return text->mapToScene(QPointF(text->property("contentWidth").toReal(), 0)).x();
}

QRectF onScreen(QQuickItem *item)
{
    return item->mapRectToScene(QRectF(0, 0, item->width(), item->height()));
}

QStringList ids(const QSignalSpy &spy)
{
    QStringList list;
    for (const QList<QVariant> &arguments : spy)
        list << arguments.first().toString();
    return list;
}
}

class NotificationListTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_config;
    QQmlEngine m_engine;
    QQuickWindow m_window;
    const std::unique_ptr<QPointingDevice> m_finger{QTest::createTouchDevice()};
    std::unique_ptr<QObject> m_model;
    std::unique_ptr<QObject> m_island;
    std::unique_ptr<QSignalSpy> m_dismissed;
    std::unique_ptr<QSignalSpy> m_activated;
    std::unique_ptr<QSignalSpy> m_closed;
    std::unique_ptr<QSignalSpy> m_cleared;

    QQuickItem *layer() const { return m_island->findChild<QQuickItem *>(QStringLiteral("panel")); }

    // The panel with these notifications, or with kModel's.
    void show(const QVariantList &notifications = {})
    {
        m_island.reset();
        QQmlComponent modelComponent(&m_engine);
        modelComponent.setData(notifications.isEmpty() ? kModel : "import QtQuick\nNotificationLog {}",
                               QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/common/test.qml")));
        m_model.reset(modelComponent.create());
        QVERIFY2(m_model, qPrintable(modelComponent.errorString()));
        for (auto it = notifications.crbegin(); it != notifications.crend(); ++it)
            change("add", *it);

        QQmlComponent component(&m_engine);
        component.setData(kIsland, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/tests/test.qml")));
        m_island.reset(component.beginCreate(m_engine.rootContext()));
        QVERIFY2(m_island, qPrintable(component.errorString()));
        m_island->setProperty("notificationModel", QVariant::fromValue(m_model.get()));
        qobject_cast<QQuickItem *>(m_island.get())->setParentItem(m_window.contentItem());
        component.completeCreate();
        QCOMPARE(layer()->height(), kClosedPanel);

        m_window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&m_window));
        QVERIFY(QTest::qWaitForWindowActive(&m_window));
        // As the island focuses the panel.
        QMetaObject::invokeMethod(layer(), "forceActiveFocus");

        m_dismissed = std::make_unique<QSignalSpy>(layer(), SIGNAL(notificationDismissRequested(QVariant)));
        m_activated = std::make_unique<QSignalSpy>(layer(), SIGNAL(notificationActionTriggered(QVariant,QString)));
        m_closed = std::make_unique<QSignalSpy>(layer(), SIGNAL(closeRequested()));
        m_cleared = std::make_unique<QSignalSpy>(layer(), SIGNAL(clearAllRequested()));
        QVERIFY(listViewIn(layer()));
        QTRY_VERIFY(card(0) != nullptr);
        hoverNothing();
    }

    // "add" (also moves one there already to the top), "update" or "drop", as the island does.
    void change(const char *how, const QVariant &what)
    {
        // Plain JavaScript, as NotificationText.normalizeNotification returns it.
        const QByteArray json = QJsonDocument(QJsonArray{QJsonValue::fromVariant(what)}).toJson();
        const QJSValue value = m_engine.evaluate(QString::fromUtf8(json)).property(0);
        QVERIFY(QMetaObject::invokeMethod(m_model.get(), how, Q_ARG(QVariant, QVariant::fromValue(value))));
    }

    // The row's card, top to bottom.
    QQuickItem *card(int row) const
    {
        QList<QQuickItem *> cards;
        for (QQuickItem *item : below(layer())) {
            if (item->objectName() == QLatin1String("cardMouse"))
                cards << item;
        }
        std::sort(cards.begin(), cards.end(), [](QQuickItem *a, QQuickItem *b) {
            return a->mapToScene(QPointF()).y() < b->mapToScene(QPointF()).y();
        });
        return row < cards.size() ? cards[row] : nullptr;
    }

    int cardCount() const
    {
        int n = 0;
        for (QQuickItem *item : below(layer()))
            n += item->objectName() == QLatin1String("cardMouse");
        return n;
    }

    QQuickItem *openButton(int row) const { return byName(card(row)->parentItem(), "openButton"); }

    bool buttonShows(int row) const
    {
        QQuickItem *button = openButton(row);
        return button && button->isVisible();
    }

    // The list shows three rows at the island's height; scroll only a row below them into view.
    void reveal(int row)
    {
        QQuickItem *list = listViewIn(layer());
        QQuickItem *delegate = card(row)->parentItem();
        if (delegate->y() + delegate->height() <= list->height())
            return;
        const qreal last = list->property("contentHeight").toReal() - list->height();
        list->setProperty("contentY", std::max<qreal>(0, std::min(delegate->y(), last)));
    }

    QString buttonLabel(int row) const
    {
        for (QQuickItem *item : below(openButton(row))) {
            if (item->property("contentWidth").isValid())
                return item->property("text").toString();
        }
        return {};
    }

    bool highlighted(int row) const
    {
        for (QQuickItem *item : below(card(row)->parentItem())) {
            if (item->property("hovered").isValid())
                return item->property("hovered").toBool();
        }
        return false;
    }

    void hover(int row)
    {
        reveal(row);
        QTest::mouseMove(&m_window, centre(card(row)));
    }
    void hoverButton(int row)
    {
        reveal(row);
        QTest::mouseMove(&m_window, centre(openButton(row)));
    }
    void click(int row)
    {
        reveal(row);
        QTest::mouseClick(&m_window, Qt::LeftButton, {}, centre(card(row)));
    }
    void clickClose(int row)
    {
        hover(row);
        QTest::mouseClick(&m_window, Qt::LeftButton, {}, centre(byName(card(row)->parentItem(), "dismissButton")));
    }
    // The layer's header, where no card is.
    void hoverNothing() { QTest::mouseMove(&m_window, QPoint(260, 5)); }

    QVariant firstId(const QSignalSpy &spy) const { return spy.isEmpty() ? QVariant() : spy.first().first(); }

    // Cards that show the whole notification, at once while they still grow.
    QList<int> openRows() const
    {
        QList<int> rows;
        for (int row = 0; row < cardCount(); ++row) {
            if (scrollingText(row))
                rows << row;
        }
        return rows;
    }

    qreal wantedHeight() const { return layer()->property("contentHeight").toReal(); }

    QPoint at(int row, qreal x, qreal y) const { return card(row)->mapToScene(QPointF(x, y)).toPoint(); }
    // On the title, open or closed.
    QPoint onTitle(int row) const { return at(row, 90, 14); }
    void clickAt(const QPoint &point) { QTest::mouseClick(&m_window, Qt::LeftButton, {}, point); }
    void tap(const QPoint &point)
    {
        QTest::touchEvent(&m_window, m_finger.get()).press(0, point, &m_window);
        QTest::touchEvent(&m_window, m_finger.get()).release(0, point, &m_window);
    }
    bool scrolledDown(QQuickItem *flickable, const QPoint &pointer)
    {
        if (flickable->property("moving").toBool())
            return false;
        if (flickable->property("atYEnd").toBool())
            return true;
        QWheelEvent wheel(pointer, m_window.mapToGlobal(pointer), {}, {0, -120 * 40}, Qt::NoButton, {}, Qt::NoScrollPhase, false);
        QCoreApplication::sendEvent(&m_window, &wheel);
        return false;
    }
    void hold(Qt::Key key)
    {
        QTest::keyPress(&m_window, key);
        for (int i = 0; i < 4; ++i) {
            QKeyEvent repeated(QEvent::KeyPress, key, Qt::NoModifier, {}, true);
            QCoreApplication::sendEvent(&m_window, &repeated);
        }
        QTest::keyRelease(&m_window, key);
    }
    void choose(int row)
    {
        for (int i = 0; i <= row; ++i)
            QTest::keyClick(&m_window, Qt::Key_J);
    }

    QString openedLink() const { return m_config.filePath(QStringLiteral("opened")); }

    // For a click that is meant: the 400 ms after the cards moved are over.
    static void outwaitTheGuard() { QTest::qWait(500); }

    bool xShows(int row) const { return byName(card(row)->parentItem(), "dismissButton")->isVisible(); }

    bool inView(int row) const { return onScreen(listViewIn(layer())).adjusted(-1, -1, 1, 1).contains(onScreen(card(row))); }

    QList<QQuickItem *> appButtons(int row) const
    {
        QList<QQuickItem *> found;
        for (QQuickItem *item : below(card(row)->parentItem())) {
            if (item->property("label").isValid() && item->isVisible())
                found << item;
        }
        return found;
    }
    QStringList appButtonLabels(int row) const
    {
        QStringList labels;
        for (QQuickItem *button : appButtons(row))
            labels << button->property("label").toString();
        return labels;
    }

    // What scrolls a long text in an open card.
    QQuickItem *scrollingText(int row) const
    {
        for (QQuickItem *item : below(card(row)->parentItem())) {
            if (item->inherits("QQuickFlickable"))
                return item;
        }
        return nullptr;
    }

private slots:
    void initTestCase()
    {
        QVERIFY(m_config.isValid());
        qputenv("XDG_CONFIG_HOME", m_config.path().toUtf8());
        const QString avatar = m_config.filePath(QStringLiteral("avatar.png"));
        QImage image(56, 56, QImage::Format_RGB32);
        image.fill(QColor(0x2a, 0x7f, 0x9e));
        QVERIFY(image.save(avatar));
        m_engine.rootContext()->setContextProperty(QStringLiteral("avatarPath"), avatar);

        // Stands in for the browser: nothing else is on PATH.
        QFile browser(m_config.filePath(QStringLiteral("xdg-open")));
        QVERIFY(browser.open(QIODevice::WriteOnly));
        browser.write("#!/bin/sh\necho \"$1\" > " + openedLink().toUtf8() + "\n");
        browser.close();
        QVERIFY(browser.setPermissions(QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        qputenv("PATH", m_config.path().toUtf8());
    }

    void init()
    {
        QTest::failOnWarning(QRegularExpression(QStringLiteral("Binding loop")));
        m_engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));
        // The island provides this; the layer reads its fonts from it.
        m_engine.rootContext()->setContextProperty(QStringLiteral("userConfig"),
            QVariantMap{{"textFontFamily", ""}, {"heroFontFamily", ""}});

        m_window.resize(kWindow);
        show();
        // Keep every row's item alive so card(row) is stable while the list scrolls.
        listViewIn(layer())->setProperty("cacheBuffer", 10000);
        QTRY_VERIFY(card(8) != nullptr);
    }

    void cleanup()
    {
        m_dismissed.reset();
        m_activated.reset();
        m_closed.reset();
        m_cleared.reset();
        m_island.reset();
        m_model.reset();
        m_window.hide();
    }

    void clickingTheXDismissesTheRow_data()
    {
        QTest::addColumn<QString>("card");
        QTest::newRow("hovered") << "hovered";
        QTest::newRow("open") << "open";
        QTest::newRow("chosen") << "chosen";
    }

    void clickingTheXDismissesTheRow()
    {
        QFETCH(QString, card);
        if (card == "hovered") {
            hover(1);
        } else if (card == "open") {
            click(1);
            QTRY_COMPARE(openRows(), QList<int>{1});
            outwaitTheGuard();
            hoverNothing();
        } else {
            choose(1);
        }
        QTRY_VERIFY(xShows(1));
        QVERIFY(!xShows(0) && !xShows(2));
        clickClose(1);
        QCOMPARE(ids(*m_dismissed), QStringList{"a2"});
        QCOMPARE(m_activated->count(), 0);
    }

    void aDoubleClickOnTheXDeletesOne()
    {
        m_island->setProperty("deletes", true);
        hover(1);
        QTRY_VERIFY(xShows(1));
        QTest::mouseDClick(&m_window, Qt::LeftButton, {}, centre(byName(card(1)->parentItem(), "dismissButton")));
        QCOMPARE(ids(*m_dismissed), QStringList{"a2"});
    }

    void aDoubleClickOnlyOpensAndLeavesTheXWhereItWas()
    {
        hover(1);
        QTRY_VERIFY(buttonShows(1));
        QQuickItem *x = byName(card(1)->parentItem(), "dismissButton");
        const QPoint before = centre(x);
        QTest::mouseDClick(&m_window, Qt::LeftButton, {}, onTitle(1));
        QCOMPARE(openRows(), QList<int>{1});
        QCOMPARE(m_dismissed->count() + m_activated->count(), 0);
        QVERIFY(!buttonShows(1));
        QTRY_COMPARE(layer()->height(), wantedHeight());
        QCOMPARE(centre(x), before);
    }

    void aSecondClickClosesTheCard_data()
    {
        QTest::addColumn<QPoint>("moved");
        QTest::addColumn<bool>("nothingMoreByNow");
        QTest::newRow("the pointer unmoved") << QPoint(0, 0) << false;
        QTest::newRow("on its text") << QPoint(40, 0) << false;
        QTest::newRow("on its icon") << QPoint(-64, 10) << false;
        QTest::newRow("after an update that left nothing more") << QPoint(-64, 10) << true;
    }

    void aSecondClickClosesTheCard()
    {
        QFETCH(QPoint, moved);
        QFETCH(bool, nothingMoreByNow);
        show(aboveTwoOthers(note("b1", "Tobias Finch", "Is Friday\nfine?")));
        const QPoint point = onTitle(0);
        clickAt(point);
        QTRY_VERIFY(layer()->height() > kClosedPanel);
        if (nothingMoreByNow)
            change("update", note("b1", "Tobias Finch", "Never mind."));
        outwaitTheGuard();
        QCOMPARE(openRows(), QList<int>{0});
        clickAt(point + moved);
        QCOMPARE(openRows(), QList<int>{});
        QTRY_COMPARE(layer()->height(), kClosedPanel);
        QCOMPARE(m_dismissed->count() + m_activated->count() + m_closed->count(), 0);
    }

    void anOpenCardShowsItsWholeText()
    {
        QVariantMap ferry = note("b1", "The ferry to the north pier leaves half an hour later than it did last week, on Friday",
                                 "The crew changes there.\nPlatform 2 is closed.");
        show({ferry});
        ferry["id"] = "b2"; // the same again, so the title counts them
        change("add", ferry);
        QTRY_COMPARE(cardCount(), 1);
        choose(0);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(openRows(), QList<int>{0});
        for (const QString &text : {ferry["summary"].toString() + "  (2)", QStringLiteral("The crew changes there.<br>Platform 2 is closed.")}) {
            QQuickItem *shown = textShowing(scrollingText(0), text);
            QVERIFY2(shown && shown->isVisible(), qPrintable(text));
            QVERIFY(!shown->property("truncated").toBool());
        }
        QVERIFY(scrollingText(0)->height() >= scrollingText(0)->property("contentHeight").toReal());
    }

    void onlyOneCardIsOpenAndThePanelFitsIt()
    {
        show({note("b1", "Ferry", "In at ten.\nOut at noon."), note("b2", "Tobias Finch", "Is\nFriday\nstill\nfine?"), note("b3", "Fog", "")});
        choose(0);
        for (int row : {0, 1, 0}) {
            QTest::keyClick(&m_window, Qt::Key_Return);
            QTRY_COMPARE(openRows(), QList<int>{row});
            QTRY_COMPARE(qRound(layer()->height() - kClosedPanel), qRound(card(row)->height() - kClosedCard));
            QTest::keyClick(&m_window, row == 0 ? Qt::Key_J : Qt::Key_K);
        }
    }

    // At the bottom edge the panel grows up, and the button of the third card comes to where that was clicked.
    void aSlowSecondPressWhereAnAppsButtonCame_data()
    {
        QTest::addColumn<bool>("windowGrows");
        QTest::addColumn<bool>("finger");
        QTest::newRow("a click closes the card") << false << false;
        QTest::newRow("a click closes the card, when the window grew too") << true << false;
        QTest::newRow("a tap runs the button") << false << true;
    }

    void aSlowSecondPressWhereAnAppsButtonCame()
    {
        QFETCH(bool, windowGrows);
        QFETCH(bool, finger);
        m_island->setProperty("atTheBottom", true);
        if (windowGrows) {
            m_window.resize(kWindow.width(), int(kClosedPanel));
            QTRY_COMPARE(layer()->y(), 0.0);
        }
        QPoint pointer = at(2, 70, 25);
        const auto press = [&] { finger ? tap(pointer) : clickAt(pointer); };
        press();
        QCOMPARE(openRows(), QList<int>{2});
        if (windowGrows) {
            m_window.resize(kWindow);
            pointer.ry() += kWindow.height() - int(kClosedPanel);
        }
        QTRY_VERIFY(onScreen(appButtons(2).value(0)).contains(pointer));
        outwaitTheGuard();
        press();
        QCOMPARE(openRows(), finger ? QList<int>{2} : QList<int>{});
        QCOMPARE(ids(*m_activated), finger ? QStringList{"a3"} : QStringList{});
        QCOMPARE(m_dismissed->count(), 0);
    }

    void aClickAtRestIsNotForACardThatIsGone_data()
    {
        QTest::addColumn<QString>("how");
        QTest::addColumn<int>("under");
        QTest::newRow("deleted") << "deleted" << 0;
        QTest::newRow("scrolled away by key") << "key" << 3;
        QTest::newRow("scrolled away by the wheel") << "wheel" << 3;
    }

    void aClickAtRestIsNotForACardThatIsGone()
    {
        QFETCH(QString, how);
        QFETCH(int, under);
        show(boats(6));
        const QPoint pointer = at(0, 90, 30);
        clickAt(pointer);
        QCOMPARE(openRows(), QList<int>{0});
        QTRY_COMPARE(layer()->height(), wantedHeight());
        if (how == "deleted") {
            change("drop", "b0");
            QTRY_COMPARE(layer()->height(), kClosedPanel);
        } else if (how == "key") {
            QTest::keyClick(&m_window, Qt::Key_K); // round to the last one
        } else {
            QTRY_VERIFY(scrolledDown(listViewIn(layer()), pointer));
        }
        outwaitTheGuard();
        QVERIFY(onScreen(card(under)).contains(pointer));
        if (how != "wheel") { // the first click is eaten
            const QList<int> before = openRows();
            clickAt(pointer);
            QCOMPARE(openRows(), before);
        }
        clickAt(pointer);
        QCOMPARE(openRows(), QList<int>{under});
    }

    void onlyATapChoosesACardWithNothingMore_data()
    {
        QTest::addColumn<bool>("finger");
        QTest::newRow("mouse") << false;
        QTest::newRow("finger") << true;
    }

    void onlyATapChoosesACardWithNothingMore()
    {
        QFETCH(bool, finger);
        show(aboveTwoOthers(note("b1", "Ines Harrow", "On my way.", {action("default", "Reply")})));
        finger ? tap(onTitle(0)) : clickAt(onTitle(0));
        QCOMPARE(openRows(), QList<int>{});
        QCOMPARE(m_dismissed->count() + m_activated->count(), 0);
        hoverNothing(); // a tap counts as hover until then
        QTest::qWait(50);
        QCOMPARE(xShows(0), finger);
        QCOMPARE(buttonShows(0), finger);
    }

    void aDoubleTapDoesNotHitTheXThatTheFirstTapShowed()
    {
        show(aboveTwoOthers(note("b1", "Ines Harrow", "On my way.")));
        const QPoint finger = centre(byName(card(0)->parentItem(), "dismissButton"));
        tap(finger);
        QVERIFY(xShows(0));
        tap(finger);
        QCOMPARE(m_dismissed->count(), 0);
    }

    void aCardOpensOnlyWhenThereIsMoreToShow_data()
    {
        QTest::addColumn<QVariantMap>("notification");
        QTest::addColumn<bool>("opens");
        const QVariantList open{action("default", "")};
        const QVariantList longOpen{action("default", "Open the thread about the lantern festival")};
        const QString longTitle = QStringLiteral("Tobias Finch moved the lantern festival");
        QTest::newRow("nothing") << note("b1", "Low tide", "Mind the slipway.") << false;
        QTest::newRow("a main action") << note("b1", "Low tide", "Mind the slipway.", open) << false;
        QTest::newRow("a settings action") << note("b1", "Low tide", "", {action("settings", "Notification settings")}) << false;
        QTest::newRow("another action") << note("b1", "Low tide", "Mind the slipway.", {open[0], action("mute", "Mute")}) << true;
        QTest::newRow("a line break") << note("b1", "Low tide", "Mind\nthe slipway.") << true;
        QTest::newRow("a link") << note("b1", "Low tide", "See [the table](https://example.org/tides).") << true;
        QTest::newRow("a cut title") << note("b1", longTitle + " to the old pier, a week later than we said", "") << true;
        QTest::newRow("a cut body") << note("b1", "Low tide", longTitle + " to the old pier, a week later than we said it would be") << true;
        QTest::newRow("a title that fits") << note("b1", longTitle, "") << false;
        QTest::newRow("a title its buttons cut") << note("b1", longTitle, "", longOpen) << true;
    }

    void aCardOpensOnlyWhenThereIsMoreToShow()
    {
        QFETCH(QVariantMap, notification);
        QFETCH(bool, opens);
        show(aboveTwoOthers(notification));
        clickAt(onTitle(0));
        QCOMPARE(openRows(), opens ? QList<int>{0} : QList<int>{});
        QCOMPARE(wantedHeight() > kClosedPanel, opens);
    }

    void aNewOneLeavesTheOpenCardOpenAndInView()
    {
        show({note("b1", "Low tide", "Mind the slipway."), note("b2", "Fog", "Until ten."), note("long", "Log", longText())});
        clickAt(onTitle(2));
        QTRY_COMPARE(layer()->height(), 420.0);
        QTRY_VERIFY(inView(2));

        change("add", note("new", "Fresh", "Two\nlines."));
        QTRY_COMPARE(cardCount(), 4);
        QCOMPARE(openRows(), QList<int>{3});
        QTRY_VERIFY(inView(3));
        QCOMPARE(wantedHeight(), 420.0);
    }

    void aNewOneDoesNotScrollToTheChosenCard()
    {
        show(boats(6));
        choose(4);
        listViewIn(layer())->setProperty("contentY", 0);
        change("add", note("new", "Fresh", ""));
        QTRY_COMPARE(cardCount(), 7);
        QTest::qWait(50);
        QVERIFY(textShowing(card(0)->parentItem(), "Fresh"));
        QVERIFY(inView(0));
    }

    void anUpdateShowsInTheOpenCard()
    {
        show(aboveTwoOthers(note("b1", "Tobias Finch", "Is Friday fine?", {action("default", "Reply"), action("mute", "Mute")})));
        choose(0);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(openRows(), QList<int>{0});
        QCOMPARE(appButtonLabels(0), (QStringList{"Reply", "Mute"}));
        QTRY_COMPARE(layer()->height(), wantedHeight());
        const qreal before = layer()->height();

        change("update", note("b1", "Tobias Finch", "Moved.\nBy a week.\nTo the old pier.",
                              {action("yes", "Fine"), action("no", "Not for me")}));
        QTRY_COMPARE(appButtonLabels(0), (QStringList{"Fine", "Not for me"}));
        QVERIFY(textShowing(scrollingText(0), "Moved.<br>By a week.<br>To the old pier."));
        QTRY_VERIFY(layer()->height() > before);
        QCOMPARE(openRows(), QList<int>{0});
    }

    void aCardThatMovedUpWhenTheOpenOneGotShorterIsGuarded()
    {
        show(aboveTwoOthers(note("b1", "Tobias Finch", "Is\nFriday\nstill\nfine?")));
        choose(0);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTest::keyClick(&m_window, Qt::Key_J); // the next one shows its x
        QTRY_COMPARE(layer()->height(), wantedHeight());
        outwaitTheGuard();
        QQuickItem *x = byName(card(1)->parentItem(), "dismissButton");
        QVERIFY(x->isVisible());
        const int before = centre(x).y();
        change("update", note("b1", "Tobias Finch", "Never\nmind."));
        QTRY_VERIFY(centre(x).y() < before);
        clickAt(centre(x));
        QCOMPARE(m_dismissed->count(), 0);
    }

    void anOpenCardThatMovesToTheTopStaysOpen()
    {
        show({note("b1", "Fog", "Until ten."), note("b2", "Tobias Finch", "Is Friday\nfine?"), note("b3", "Ferry", "On time.")});
        choose(1);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(openRows(), QList<int>{1});
        const qreal left = onScreen(scrollingText(1)).left();
        change("add", note("b2", "Tobias Finch", "Moved.\nBy a week."));
        QTRY_COMPARE(cardCount(), 3);
        QTRY_COMPARE(openRows(), QList<int>{0});
        QVERIFY(textShowing(scrollingText(0), "Moved.<br>By a week."));
        QCOMPARE(onScreen(scrollingText(0)).left(), left); // beside the icon
    }

    void aLongTextScrollsAboveItsButtons()
    {
        show(aboveTwoOthers(note("b1", "Log", longText(), {action("default", "Open"), action("archive", "Archive")})));
        clickAt(onTitle(0));
        QTRY_COMPARE(layer()->height(), 420.0);
        QCOMPARE(wantedHeight(), 420.0);
        QTRY_VERIFY(inView(0));
        QQuickItem *text = scrollingText(0);
        QCOMPARE(appButtonLabels(0), (QStringList{"Open", "Archive"}));
        for (QQuickItem *button : appButtons(0)) {
            QVERIFY(onScreen(card(0)).contains(onScreen(button)));
            QVERIFY(onScreen(button).top() >= onScreen(text).bottom());
        }
        const QPoint pointer = centre(text);
        QVERIFY(!text->property("atYEnd").toBool());
        QTRY_VERIFY(scrolledDown(text, pointer));
        outwaitTheGuard();
        clickAt(pointer);
        QTRY_COMPARE(openRows(), QList<int>{});
        QCOMPARE(m_dismissed->count() + m_activated->count(), 0);
    }

    void aLongWordIsNotCut_data()
    {
        QTest::addColumn<QString>("title");
        QTest::addColumn<QString>("body");
        const QString word = QStringLiteral("lanternfestival").repeated(12);
        QTest::newRow("title") << word << "";
        QTest::newRow("body") << "Log" << word;
        QTest::newRow("address") << "Log" << "https://example.org/" + word;
    }

    void aLongWordIsNotCut()
    {
        QFETCH(QString, title);
        QFETCH(QString, body);
        show({note("b1", title, body)});
        clickAt(onTitle(0));
        QTRY_COMPARE(openRows(), QList<int>{0});
        QQuickItem *area = scrollingText(0);
        for (QQuickItem *text : below(area)) {
            if (text->isVisible() && text->inherits("QQuickText"))
                QVERIFY2(textRight(text) <= onScreen(area).right() + 1, qPrintable(text->property("text").toString()));
        }
    }

    void anAppsButtonSaysWhichAndForWhat()
    {
        show({note("b1", "Low tide", "Mind the slipway."),
              note("b2", "May it run the tests?", "", {action("once", "Once"), action("always", "Always"), action("no", "No")})});
        clickAt(onTitle(1));
        QTRY_COMPARE(openRows(), QList<int>{1});
        QCOMPARE(appButtonLabels(1), (QStringList{"Once", "Always", "No"}));
        outwaitTheGuard();
        clickAt(centre(appButtons(1).at(1)));
        QCOMPARE(*m_activated, (QList<QList<QVariant>>{{"b2", "always"}}));
        QCOMPARE(m_dismissed->count(), 0);
    }

    void aClickedLinkOpensAndClosesThePanel()
    {
        show({note("b1", "The plan", "https://example.org/lanterns is where it is")});
        clickAt(onTitle(0));
        QTRY_COMPARE(openRows(), QList<int>{0});
        outwaitTheGuard();
        QQuickItem *title = textShowing(scrollingText(0), "The plan");
        clickAt(title->mapToScene(QPointF(30, title->height() + 8 + 9)).toPoint());
        QCOMPARE(m_closed->count(), 1);
        QFile opened(openedLink());
        QTRY_VERIFY(opened.exists() && opened.size() > 0);
        QVERIFY(opened.open(QIODevice::ReadOnly));
        QCOMPARE(opened.readAll().trimmed(), "https://example.org/lanterns");
    }

    void anOpenCardScrolledFarAwayIsStillOpen()
    {
        QVariantList notifications{note("open", "Log", longText().left(300))};
        for (int i = 0; i < 30; ++i)
            notifications << note(QString("b%1").arg(i), QString("Boat %1").arg(i), "");
        show(notifications);
        choose(0);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(layer()->height(), wantedHeight());
        QTRY_COMPARE(openRows(), QList<int>{0});
        const qreal panel = layer()->height();
        QVERIFY(panel > kClosedPanel);
        const QRectF text = onScreen(scrollingText(0));

        QTest::keyClick(&m_window, Qt::Key_K); // round to the last one
        QTRY_COMPARE(openRows(), QList<int>{}); // the list keeps no card that far away
        QCOMPARE(layer()->height(), panel);
        QTest::keyClick(&m_window, Qt::Key_J);
        QTRY_COMPARE(openRows(), QList<int>{0});
        QCOMPARE(onScreen(scrollingText(0)), text);
        QTRY_COMPARE(qRound(card(0)->height()), qRound(kClosedCard + panel - kClosedPanel));
        QVERIFY(inView(0));
        QCOMPARE(layer()->height(), panel);
    }

    void onlyALaterClickCountsWhenARowWasInserted_data()
    {
        QTest::addColumn<QString>("on");
        for (const char *on : {"the card", "openButton", "dismissButton", "Clear"})
            QTest::newRow(on) << on;
    }

    void onlyALaterClickCountsWhenARowWasInserted()
    {
        QFETCH(QString, on);
        QMetaObject::invokeMethod(m_model.get(), "addFirst");
        QTRY_COMPARE(cardCount(), 10);
        hover(1);
        QTRY_VERIFY(buttonShows(1));
        const QPoint point = on == "Clear" ? QPoint(int(layer()->width()) - 36, 25)
            : on == "the card" ? onTitle(1) : centre(byName(card(1)->parentItem(), qPrintable(on)));
        const auto done = [this] { return openRows().size() + m_activated->count() + m_dismissed->count() + m_cleared->count(); };
        clickAt(point);
        QCOMPARE(done(), 0);
        outwaitTheGuard();
        clickAt(point);
        QCOMPARE(done(), 1);
        QVERIFY(on == "Clear" ? m_cleared->count() == 1 : on == "the card" ? openRows() == QList<int>{1}
            : firstId(on == "openButton" ? *m_activated : *m_dismissed) == QVariant("a1"));
    }

    void hoveringACardThatCanBeOpenedShowsOpen()
    {
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        QCOMPARE(buttonLabel(0), QStringLiteral("Open"));
    }

    void theButtonUsesTheLabelOfTheDefaultAction()
    {
        hover(1);
        QTRY_VERIFY(buttonShows(1));
        QCOMPARE(buttonLabel(1), QStringLiteral("Reply"));
    }

    void aLongLabelIsElided()
    {
        hover(8);
        QTRY_VERIFY(buttonShows(8));
        QCOMPARE(buttonLabel(8), QStringLiteral("Open the thread about the lantern festival"));
        QVERIFY(openButton(8)->width() < 200);
        QVERIFY(textShowing(openButton(8), buttonLabel(8))->property("truncated").toBool());
    }

    void hoveringACardThatCannotBeOpenedShowsNoButton()
    {
        hover(2);
        QTRY_VERIFY(highlighted(2));
        QVERIFY(openButton(2));
        QVERIFY(!buttonShows(2));
    }

    void aCardWithoutActionsShowsNoButtonAndClickDoesNothing()
    {
        hover(4);
        QTRY_VERIFY(highlighted(4));
        QVERIFY(openButton(4));
        QVERIFY(!buttonShows(4));
        click(4);
        QCOMPARE(m_dismissed->count(), 0);
        QCOMPARE(m_activated->count(), 0);
    }

    void aCardWhoseDefaultActionIsSettingsShowsNoButtonAndClickDoesNothing_data()
    {
        QTest::addColumn<int>("row");
        QTest::newRow("Settings") << 5;
        QTest::newRow("Configure") << 6;
    }

    void aCardWhoseDefaultActionIsSettingsShowsNoButtonAndClickDoesNothing()
    {
        QFETCH(int, row);
        hover(row);
        QTRY_VERIFY(highlighted(row));
        QVERIFY(openButton(row));
        QVERIFY(!buttonShows(row));
        click(row);
        QCOMPARE(m_dismissed->count(), 0);
        QCOMPARE(m_activated->count(), 0);
    }

    void theButtonIsHiddenWithoutThePointer()
    {
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        hoverNothing();
        QVERIFY(openButton(0));
        QTRY_VERIFY(!buttonShows(0));
    }

    void arrivingStraightOnTheButtonShowsItWithoutABindingLoop()
    {
        hoverNothing();
        QVERIFY(openButton(0));
        QVERIFY(!buttonShows(0));
        hoverButton(0);
        QTRY_VERIFY(buttonShows(0));
        QTRY_VERIFY(openButton(0)->property("hovered").toBool());
        QVERIFY(highlighted(0));
    }

    void theButtonDoesNotFlickerWhenThePointerArrivesOnIt()
    {
        hoverNothing();
        QTRY_VERIFY(!buttonShows(0));
        QSignalSpy changes(openButton(0), SIGNAL(visibleChanged()));
        hoverButton(0);
        QTRY_VERIFY(buttonShows(0));
        QTest::qWait(100);
        QCOMPARE(changes.count(), 1);
        QVERIFY(buttonShows(0));
    }

    void movingFromTheCardOntoTheButtonKeepsItShown()
    {
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        hoverButton(0);
        QTRY_VERIFY(openButton(0)->property("hovered").toBool());
        QVERIFY(buttonShows(0));
    }

    void theCardStaysHighlightedUnderTheButton()
    {
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        hoverButton(0);
        QTRY_VERIFY(openButton(0)->property("hovered").toBool());
        QVERIFY(highlighted(0));
    }

    void clickingTheButtonActivatesTheRow()
    {
        hover(1);
        QTRY_VERIFY(buttonShows(1));
        QTest::mouseClick(&m_window, Qt::LeftButton, {}, centre(openButton(1)));
        QCOMPARE(firstId(*m_activated), QVariant(QStringLiteral("a2")));
    }

    void clickingTheButtonDoesNotDismissTheRow()
    {
        hover(1);
        QTRY_VERIFY(buttonShows(1));
        QTest::mouseClick(&m_window, Qt::LeftButton, {}, centre(openButton(1)));
        QVERIFY(m_activated->count() == 1);
        QCOMPARE(m_dismissed->count(), 0);
    }

    void theBodyStaysPutAndClearsTheButton()
    {
        const QString body = QStringLiteral("Are we still on for the harbour lanterns on Friday evening, or should I move it?");
        QQuickItem *text = textShowing(card(0)->parentItem(), body);
        QVERIFY(text);
        QVERIFY(openButton(0));
        const qreal buttonLeft = openButton(0)->mapToScene(QPointF()).x();
        QVERIFY(textRight(text) > buttonLeft);
        const qreal before = text->mapToScene(QPointF()).x();
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        QCOMPARE(text->mapToScene(QPointF()).x(), before);
        QTRY_VERIFY(textRight(text) <= buttonLeft);
    }

    void aTitleWithoutBodyClearsTheButton()
    {
        const QString title = QStringLiteral("Marta Quill sent a long note about the harbour lantern festival schedule and the new route");
        reveal(3);
        QQuickItem *text = textShowing(card(3)->parentItem(), title);
        QVERIFY(text);
        QVERIFY(openButton(3));
        const qreal buttonLeft = openButton(3)->mapToScene(QPointF()).x();
        QVERIFY(textRight(text) > buttonLeft);
        hover(3);
        QTRY_VERIFY(buttonShows(3));
        QTRY_VERIFY(textRight(text) <= buttonLeft);
    }

    void aTitleAboveABodyClearsTheButton()
    {
        const QString title = QStringLiteral("Tobias Finch replied to the thread about moving the lantern festival to the old pier");
        reveal(8);
        QQuickItem *text = textShowing(card(8)->parentItem(), title);
        QVERIFY(text);
        QVERIFY(openButton(8));
        const qreal buttonLeft = openButton(8)->mapToScene(QPointF()).x();
        QVERIFY(textRight(text) > buttonLeft);
        hover(8);
        QTRY_VERIFY(buttonShows(8));
        QTRY_VERIFY(textRight(text) <= buttonLeft);
    }

    void theButtonSitsInTheMiddleOfItsCard_data()
    {
        QTest::addColumn<int>("row");
        QTest::addColumn<bool>("byKeys");
        for (bool byKeys : {false, true}) {
            const char *how = byKeys ? "selected" : "hovered";
            QTest::addRow("body, %s", how) << 0 << byKeys;
            QTest::addRow("long title, no body, %s", how) << 3 << byKeys;
            QTest::addRow("image, %s", how) << 7 << byKeys;
            QTest::addRow("long title above a body, %s", how) << 8 << byKeys;
        }
    }

    void theButtonSitsInTheMiddleOfItsCard()
    {
        QFETCH(int, row);
        QFETCH(bool, byKeys);
        if (byKeys) {
            for (int i = 0; i <= row; ++i)
                QTest::keyClick(&m_window, Qt::Key_J);
        } else {
            hover(row);
        }
        QTRY_VERIFY(buttonShows(row));
        const qreal offset = middleY(openButton(row)) - middleY(card(row));
        QVERIFY2(qAbs(offset) <= 0.5, qPrintable(QStringLiteral("the button's centre is %1 px below the card's").arg(offset)));
    }

    void keysSelectAndDismissWithThePanelFocused()
    {
        QTest::keyClick(&m_window, Qt::Key_J);
        QTest::keyClick(&m_window, Qt::Key_Delete);
        QCOMPARE(firstId(*m_dismissed), QVariant(QStringLiteral("a1")));
    }

    void aKeyActsOnlyOnAChosenCardThatShows_data()
    {
        QTest::addColumn<int>("key");
        QTest::addColumn<int>("scrolled");
        QTest::addColumn<bool>("shows");
        QTest::newRow("Delete, far away") << int(Qt::Key_Delete) << 168 << false;
        QTest::newRow("Enter, far away") << int(Qt::Key_Return) << 168 << false;
        QTest::newRow("Delete, less than half shows") << int(Qt::Key_Delete) << 30 << false;
        QTest::newRow("Delete, more than half shows") << int(Qt::Key_Delete) << 20 << true;
    }

    void aKeyActsOnlyOnAChosenCardThatShows()
    {
        QFETCH(int, key);
        QFETCH(int, scrolled);
        QFETCH(bool, shows);
        show(boats(6));
        choose(0);
        listViewIn(layer())->setProperty("contentY", scrolled);
        QVERIFY(!inView(0));
        if (!shows) {
            QTest::keyClick(&m_window, Qt::Key(key));
            QCOMPARE(ids(*m_dismissed), QStringList{});
            QCOMPARE(openRows(), QList<int>{});
            QVERIFY(inView(0));
        }
        QTest::keyClick(&m_window, Qt::Key(key));
        QCOMPARE(ids(*m_dismissed), key == Qt::Key_Delete ? QStringList{"b0"} : QStringList{});
        QCOMPARE(openRows(), key == Qt::Key_Delete ? QList<int>{} : QList<int>{0});
    }

    void theSelectedCardShowsItsButton()
    {
        QTest::keyClick(&m_window, Qt::Key_J);
        QTRY_VERIFY(buttonShows(0));
    }

    void enterOpensTheSelectedCardAndThenActivatesIt()
    {
        QTest::keyClick(&m_window, Qt::Key_J);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(m_activated->count(), 0);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(firstId(*m_activated), QVariant(QStringLiteral("a1")));
        QCOMPARE(m_activated->count(), 1);
        QCOMPARE(m_dismissed->count(), 0);
    }

    void afterEnterAClickAtRestIsForTheCardUnderThePointer()
    {
        const QPoint pointer = onTitle(0);
        QTest::mouseMove(&m_window, pointer);
        choose(1);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(openRows(), QList<int>{1});
        outwaitTheGuard();
        clickAt(pointer);
        QTRY_COMPARE(openRows(), QList<int>{0});
    }

    void enterClosesAnOpenCardWithoutAMainAction()
    {
        choose(2);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(openRows(), QList<int>{2});
        QTest::keyClick(&m_window, Qt::Key_Return);
        QTRY_COMPARE(openRows(), QList<int>{});
        QCOMPARE(m_activated->count(), 0);
    }

    void aKeyHeldDownActsOnce_data()
    {
        QTest::addColumn<int>("key");
        QTest::addColumn<QVariantMap>("notification");
        QTest::addColumn<bool>("opens");
        QTest::addColumn<int>("activated");
        QTest::addColumn<int>("dismissed");
        const QVariantList reply{action("default", "Reply")};
        QTest::newRow("Enter opens") << int(Qt::Key_Return) << note("b1", "Ines", "On my\nway.", reply) << true << 0 << 0;
        QTest::newRow("Enter runs") << int(Qt::Key_Enter) << note("b1", "Ines", "On my way.", reply) << false << 1 << 0;
        QTest::newRow("Delete") << int(Qt::Key_Delete) << note("b1", "Ines", "On my way.", reply) << false << 0 << 1;
    }

    void aKeyHeldDownActsOnce()
    {
        QFETCH(int, key);
        QFETCH(QVariantMap, notification);
        QFETCH(bool, opens);
        show(aboveTwoOthers(notification));
        choose(0);
        hold(Qt::Key(key));
        QCOMPARE(openRows(), opens ? QList<int>{0} : QList<int>{});
        QTEST(int(m_activated->count()), "activated");
        QTEST(int(m_dismissed->count()), "dismissed");
    }

    void enterOnASelectedCardWithNothingMoreDoesNothing()
    {
        for (int i = 0; i < 5; ++i)
            QTest::keyClick(&m_window, Qt::Key_J);
        QTest::keyClick(&m_window, Qt::Key_Enter);
        QCOMPARE(m_activated->count(), 0);
        QCOMPARE(m_dismissed->count(), 0);
        QCOMPARE(m_closed->count(), 0);
    }

    void enterOnASelectedCardWhoseDefaultActionIsSettingsDoesNothing()
    {
        for (int i = 0; i < 6; ++i)
            QTest::keyClick(&m_window, Qt::Key_J);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(m_activated->count(), 0);
        QCOMPARE(m_dismissed->count(), 0);
    }

    void enterWithoutASelectionDoesNothing()
    {
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(m_activated->count(), 0);
        QCOMPARE(m_dismissed->count(), 0);
    }

    void escapeStillClosesThePanel()
    {
        QTest::keyClick(&m_window, Qt::Key_Escape);
        QCOMPARE(m_closed->count(), 1);
    }

    void escapeStillClosesThePanelAfterTheLastRowIsDismissed()
    {
        for (int i = 0; i < 9; ++i) {
            clickClose(0);
            QMetaObject::invokeMethod(m_model.get(), "dropFirst");
            QTRY_COMPARE(m_model->property("count").toInt(), 8 - i);
            QTRY_COMPARE(cardCount(), 8 - i);
        }
        QTRY_VERIFY(!listViewIn(layer())->isVisible());
        QTest::keyClick(&m_window, Qt::Key_Escape);
        QCOMPARE(m_closed->count(), 1);
    }
};

QTEST_MAIN(NotificationListTests)
#include "notification_list_tests.moc"
