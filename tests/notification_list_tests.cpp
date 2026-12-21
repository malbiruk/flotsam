#include <QImage>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QtTest>

#include <algorithm>
#include <memory>

namespace {
// Rows as the island appends them, so `actions` becomes a nested ListModel.
const char *const kModel = R"(import QtQuick
ListModel {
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
                actions: [{id: "default", text: ""}], imagePath: "", urgency: 1, timestamp: 10, count: 1});
    }
    function dropFirst() { remove(0); }
    function addFirst() {
        insert(0, {id: "n1", appName: "Tidewatch", appIcon: "", summary: "Fresh", body: "",
                   actions: [{id: "default", text: ""}], imagePath: "", urgency: 1, timestamp: 6, count: 1});
    }
})";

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
}

class NotificationListTests : public QObject {
    Q_OBJECT

    QTemporaryDir m_config;
    QQmlEngine m_engine;
    QQuickWindow m_window;
    std::unique_ptr<QObject> m_model;
    std::unique_ptr<QObject> m_layer;
    std::unique_ptr<QSignalSpy> m_dismissed;
    std::unique_ptr<QSignalSpy> m_activated;
    std::unique_ptr<QSignalSpy> m_closed;

    QQuickItem *layer() const { return qobject_cast<QQuickItem *>(m_layer.get()); }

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
    QQuickItem *openMouse(int row) const { return byName(card(row)->parentItem(), "openMouse"); }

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
    // The layer's header, where no card is.
    void hoverNothing() { QTest::mouseMove(&m_window, QPoint(260, 5)); }

    QVariant firstId(const QSignalSpy &spy) const { return spy.isEmpty() ? QVariant() : spy.first().first(); }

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
    }

    void init()
    {
        QTest::failOnWarning(QRegularExpression(QStringLiteral("Binding loop")));
        m_engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));
        // The island provides this; the layer reads its fonts from it.
        m_engine.rootContext()->setContextProperty(QStringLiteral("userConfig"),
            QVariantMap{{"textFontFamily", ""}, {"heroFontFamily", ""}});

        QQmlComponent modelComponent(&m_engine);
        modelComponent.setData(kModel, QUrl());
        m_model.reset(modelComponent.create());
        QVERIFY2(m_model, qPrintable(modelComponent.errorString()));

        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/controlcenter/NotificationCenterLayer.qml")));
        m_layer.reset(component.beginCreate(m_engine.rootContext()));
        QVERIFY2(m_layer, qPrintable(component.errorString()));
        m_layer->setProperty("notificationModel", QVariant::fromValue(m_model.get()));
        component.completeCreate();

        // The notification center's panel height.
        const qreal panelHeight = layer()->property("contentHeight").toReal();
        QCOMPARE(panelHeight, 218.0);
        m_window.resize(520, int(panelHeight));
        layer()->setSize(QSizeF(520, panelHeight));
        layer()->setParentItem(m_window.contentItem());
        m_window.show();
        QVERIFY(QTest::qWaitForWindowExposed(&m_window));
        QVERIFY(QTest::qWaitForWindowActive(&m_window));
        // As the island focuses the panel.
        QMetaObject::invokeMethod(layer(), "forceActiveFocus");

        m_dismissed = std::make_unique<QSignalSpy>(layer(), SIGNAL(notificationDismissRequested(QVariant)));
        m_activated = std::make_unique<QSignalSpy>(layer(), SIGNAL(notificationActivated(QVariant)));
        m_closed = std::make_unique<QSignalSpy>(layer(), SIGNAL(closeRequested()));
        // Keep every row's item alive so card(row) is stable while the list scrolls.
        QQuickItem *list = listViewIn(layer());
        QVERIFY(list);
        list->setProperty("cacheBuffer", 10000);
        QTRY_VERIFY(card(8) != nullptr);
        hoverNothing();
    }

    void cleanup()
    {
        m_dismissed.reset();
        m_activated.reset();
        m_closed.reset();
        m_layer.reset();
        m_model.reset();
        m_window.hide();
    }

    void clickingACardDismissesIt()
    {
        click(1);
        QCOMPARE(firstId(*m_dismissed), QVariant(QStringLiteral("a2")));
    }

    void clickingACardDoesNotActivateIt()
    {
        click(1);
        QVERIFY(m_dismissed->count() == 1);
        QCOMPARE(m_activated->count(), 0);
    }

    void aClickRightAfterARowIsInsertedDoesNothing()
    {
        hover(1);
        QMetaObject::invokeMethod(m_model.get(), "addFirst");
        QTRY_COMPARE(cardCount(), 10);
        QTest::mouseClick(&m_window, Qt::LeftButton, {}, centre(card(1)));
        QCOMPARE(m_dismissed->count(), 0);
        QCOMPARE(m_activated->count(), 0);
    }

    void aButtonClickRightAfterARowIsInsertedDoesNothing()
    {
        hoverButton(0);
        QTRY_VERIFY(buttonShows(0));
        QMetaObject::invokeMethod(m_model.get(), "addFirst");
        QTRY_COMPARE(cardCount(), 10);
        hoverButton(0);
        QTRY_VERIFY(buttonShows(0));
        QTest::mouseClick(&m_window, Qt::LeftButton, {}, centre(openButton(0)));
        QCOMPARE(m_dismissed->count(), 0);
        QCOMPARE(m_activated->count(), 0);
    }

    void aClickAfterTheInsertSettlesActsOnTheCardUnderThePointer()
    {
        hover(1);
        QMetaObject::invokeMethod(m_model.get(), "addFirst");
        QTRY_COMPARE(cardCount(), 10);
        QTest::qWait(700);
        click(1);
        QCOMPARE(firstId(*m_dismissed), QVariant(QStringLiteral("a1")));
    }

    void hoveringACardThatCanBeOpenedShowsOpen()
    {
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        QCOMPARE(buttonLabel(0), QStringLiteral("Open"));
    }

    void theButtonUsesTheShortLabelOfTheDefaultAction()
    {
        hover(1);
        QTRY_VERIFY(buttonShows(1));
        QCOMPARE(buttonLabel(1), QStringLiteral("Reply"));
    }

    void hoveringACardThatCannotBeOpenedShowsNoButton()
    {
        hover(2);
        QTRY_VERIFY(highlighted(2));
        QVERIFY(openButton(2));
        QVERIFY(!buttonShows(2));
    }

    void aCardWithoutActionsShowsNoButtonAndClickDismissesIt()
    {
        hover(4);
        QTRY_VERIFY(highlighted(4));
        QVERIFY(openButton(4));
        QVERIFY(!buttonShows(4));
        click(4);
        QCOMPARE(firstId(*m_dismissed), QVariant(QStringLiteral("a5")));
        QCOMPARE(m_activated->count(), 0);
    }

    void aCardWhoseDefaultActionIsSettingsShowsNoButtonAndClickDismissesIt_data()
    {
        QTest::addColumn<int>("row");
        QTest::addColumn<QString>("id");
        QTest::newRow("Settings") << 5 << QStringLiteral("a6");
        QTest::newRow("Configure") << 6 << QStringLiteral("a7");
    }

    void aCardWhoseDefaultActionIsSettingsShowsNoButtonAndClickDismissesIt()
    {
        QFETCH(int, row);
        QFETCH(QString, id);
        hover(row);
        QTRY_VERIFY(highlighted(row));
        QVERIFY(openButton(row));
        QVERIFY(!buttonShows(row));
        click(row);
        QCOMPARE(firstId(*m_dismissed), QVariant(id));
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
        QTRY_VERIFY(openMouse(0)->property("containsMouse").toBool());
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
        QTRY_VERIFY(openMouse(0)->property("containsMouse").toBool());
        QVERIFY(buttonShows(0));
    }

    void theCardStaysHighlightedUnderTheButton()
    {
        hover(0);
        QTRY_VERIFY(buttonShows(0));
        hoverButton(0);
        QTRY_VERIFY(openMouse(0)->property("containsMouse").toBool());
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

    void theSelectedCardShowsItsButton()
    {
        QTest::keyClick(&m_window, Qt::Key_J);
        QTRY_VERIFY(buttonShows(0));
    }

    void enterOnASelectedCardThatCanBeOpenedActivatesIt()
    {
        QTest::keyClick(&m_window, Qt::Key_J);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(firstId(*m_activated), QVariant(QStringLiteral("a1")));
        QCOMPARE(m_activated->count(), 1);
        QCOMPARE(m_dismissed->count(), 0);
    }

    void enterOnASelectedCardThatCannotBeOpenedDoesNothing()
    {
        for (int i = 0; i < 3; ++i)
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

    QStringList popupLabels(QObject *popup, const char *property)
    {
        QStringList labels;
        for (const QVariant &action : popup->property(property).toList())
            labels << action.toMap().value(QStringLiteral("text")).toString();
        return labels;
    }

    // The popup shares the label rule; it must keep its labels.
    void thePopupKeepsItsActionLabels()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/NotificationLayer.qml")));
        QVariantList actions{QVariantMap{{"id", "default"}, {"text", "1. Reply now"}}, QVariantMap{{"id", "reply"}, {"text", "Reply"}}};
        std::unique_ptr<QObject> popup(component.createWithInitialProperties({{"actions", actions}}));
        QVERIFY2(popup, qPrintable(component.errorString()));
        QCOMPARE(popupLabels(popup.get(), "compactActions"), (QStringList{QStringLiteral("Reply now"), QStringLiteral("Reply")}));
    }

    void aPopupWhoseDefaultActionIsSettingsHasNoOpenAction()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/NotificationLayer.qml")));
        QVariantList actions{QVariantMap{{"id", "default"}, {"text", "Settings"}}};
        std::unique_ptr<QObject> popup(component.createWithInitialProperties({{"actions", actions}}));
        QVERIFY2(popup, qPrintable(component.errorString()));
        QVERIFY(popup->property("openAction").isNull());
    }

    void thePopupKeepsItsLabelsWithMoreThanTwoActions()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/NotificationLayer.qml")));
        QVariantList actions{QVariantMap{{"id", "default"}, {"text", ""}},
                             QVariantMap{{"id", "a"}, {"text", "1. Allow once"}},
                             QVariantMap{{"id", "b"}, {"text", "2. Always allow here"}},
                             QVariantMap{{"id", "c"}, {"text", "3. Deny"}}};
        std::unique_ptr<QObject> popup(component.createWithInitialProperties({{"actions", actions}}));
        QVERIFY2(popup, qPrintable(component.errorString()));
        QCOMPARE(popupLabels(popup.get(), "compactActions"),
                 (QStringList{QStringLiteral("Open"), QStringLiteral("Allow"), QStringLiteral("Deny")}));
    }

    void theExpandedPopupBarKeepsItsPillLabels()
    {
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/NotificationLayer.qml")));
        QVariantList actions{QVariantMap{{"id", "default"}, {"text", "1. Reply now"}}, QVariantMap{{"id", "snooze"}, {"text", "Snooze"}}};
        std::unique_ptr<QObject> popup(component.createWithInitialProperties({{"actions", actions}, {"expanded", true}}));
        QVERIFY2(popup, qPrintable(component.errorString()));
        QStringList labels;
        for (QQuickItem *item : below(qobject_cast<QQuickItem *>(popup.get()))) {
            if (!item->property("btnText").isValid() || !item->isVisible())
                continue;
            const QList<QQuickItem *> inside = below(item);
            for (auto it = inside.crbegin(); it != inside.crend(); ++it) {
                if ((*it)->property("contentWidth").isValid()) {
                    labels << (*it)->property("text").toString();
                    break;
                }
            }
        }
        QCOMPARE(labels, (QStringList{QStringLiteral("Reply now"), QStringLiteral("Snooze")}));
    }

    void escapeStillClosesThePanel()
    {
        QTest::keyClick(&m_window, Qt::Key_Escape);
        QCOMPARE(m_closed->count(), 1);
    }

    void escapeStillClosesThePanelAfterTheLastRowIsDismissed()
    {
        for (int i = 0; i < 9; ++i) {
            click(0);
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
