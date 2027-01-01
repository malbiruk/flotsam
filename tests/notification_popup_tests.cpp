#include <QPointingDevice>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QtTest>

#include <algorithm>
#include <memory>

namespace {
QList<QQuickItem *> below(QQuickItem *item)
{
    QList<QQuickItem *> items;
    for (QQuickItem *child : item->childItems())
        items << child << below(child);
    return items;
}

QVariantMap action(const char *id, const QString &text)
{
    return {{"id", QString::fromLatin1(id)}, {"text", text}};
}

const QString kDontShow = QStringLiteral("Don’t show this message again");
const QVariantList kBluetooth{action("always", "Always accept"), action("accept", "Accept"), action("deny", "Deny")};
const QVariantList kFourChoices{action("once", "Allow this one time"), action("session", "Allow for this session"),
                                action("always", "Always allow in this folder"), action("no", "No, and tell it what to do")};
// Each as wide as the open popup.
const QVariantList kWideChoices{action("page", QString("Open the harbour office's page about the lantern festival ").repeated(3)),
                                action("map", QString("Show the way to the old pier on the harbour office's map ").repeated(3))};
const QString kLongText = QString("The lantern on the old pier went out at 4. ").repeated(47);

// Signs of the symbols font.
const QString kX = QStringLiteral("\U000F0156");
const QString kUnfold = QStringLiteral("\U000F0140");
const QString kFold = QStringLiteral("\U000F0143");

QPoint centre(QQuickItem *item)
{
    return item->mapToScene(QPointF(item->width() / 2, item->height() / 2)).toPoint();
}
}

class NotificationPopupTests : public QObject {
    Q_OBJECT

    QQmlEngine m_engine;
    QQuickWindow m_window;
    const std::unique_ptr<QPointingDevice> m_finger{QTest::createTouchDevice()};
    std::unique_ptr<QObject> m_pointer; // the island's HoverHandler
    QQuickItem m_island; // the popup fills it
    bool m_atTheBottom = false;
    std::unique_ptr<QObject> m_popup;
    std::unique_ptr<QSignalSpy> m_triggered;
    std::unique_ptr<QSignalSpy> m_opened;
    std::unique_ptr<QSignalSpy> m_dismissed;

    QQuickItem *popup() const { return qobject_cast<QQuickItem *>(m_popup.get()); }

    void show(const QString &summary, const QString &body, const QVariantList &actions, QVariantMap properties = {})
    {
        properties.insert({{"summary", summary}, {"body", body}, {"actions", actions}, {"showCondition", true},
                           {"hoverTracker", QVariant::fromValue(m_pointer.get())}});
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/NotificationLayer.qml")));
        m_popup.reset(component.createWithInitialProperties(properties));
        QVERIFY2(m_popup, qPrintable(component.errorString()));
        m_triggered = std::make_unique<QSignalSpy>(popup(), SIGNAL(actionTriggered(QString)));
        m_opened = std::make_unique<QSignalSpy>(popup(), SIGNAL(expansionToggleRequested()));
        m_dismissed = std::make_unique<QSignalSpy>(popup(), SIGNAL(dismissRequested()));

        popup()->setParentItem(&m_island);
        m_window.show();
        QVERIFY(QTest::qWaitForWindowActive(&m_window));
        popup()->forceActiveFocus();
        fitIsland();
    }

    // The island takes the size the popup asks for, which its layout can change.
    void fitIsland()
    {
        for (int i = 0; i < 3; ++i) {
            m_island.setSize(QSizeF(std::min(popup()->property("preferredWidth").toReal(), popup()->property("availableWidth").toReal()),
                                    popup()->property("preferredHeight").toReal()));
            m_island.setPosition(QPointF((m_window.width() - m_island.width()) / 2,
                                         m_atTheBottom ? m_window.height() - m_island.height() : 0));
            QTest::qWait(20);
        }
    }

    // As the island does when the popup asks for it.
    void unfold()
    {
        popup()->setProperty("expanded", true);
        fitIsland();
    }

    QQuickItem *sign(const QString &glyph) const
    {
        for (QQuickItem *item : below(popup())) {
            if (item->isVisible() && item->property("text").toString() == glyph)
                return item;
        }
        return nullptr;
    }

    void clickAt(const QPoint &point) { QTest::mouseClick(&m_window, Qt::LeftButton, {}, point); }
    void tap(const QPoint &point)
    {
        QTest::touchEvent(&m_window, m_finger.get()).press(0, point, &m_window);
        QTest::touchEvent(&m_window, m_finger.get()).release(0, point, &m_window);
    }

    // For a click that is meant: the 400 ms after the popup changed are over.
    static void outwaitTheGuard() { QTest::qWait(500); }

    // The label of each button on screen, from the left; the last text in a button is its label.
    QList<QQuickItem *> labels() const
    {
        QList<QQuickItem *> found;
        for (QQuickItem *item : below(popup())) {
            // The one over the whole popup, NotificationClickGuard's, is no button.
            if (!item->isVisible() || !item->inherits("QQuickMouseArea") || item->size() == popup()->size())
                continue;
            QQuickItem *label = nullptr;
            for (QQuickItem *text : below(item->parentItem())) {
                if (text->isVisible() && text->inherits("QQuickText"))
                    label = text;
            }
            // The chevron is a glyph of the symbols font.
            if (label && !label->property("text").toString().at(0).isSurrogate())
                found << label;
        }
        std::stable_sort(found.begin(), found.end(), [](QQuickItem *a, QQuickItem *b) {
            const QPointF p = a->mapToScene(QPointF()), q = b->mapToScene(QPointF());
            return qAbs(p.y() - q.y()) > 10 ? p.y() < q.y() : p.x() < q.x();
        });
        return found;
    }

    QStringList buttons() const
    {
        QStringList texts;
        for (QQuickItem *label : labels())
            texts << label->property("text").toString();
        return texts;
    }

    bool anyCut() const
    {
        const QList<QQuickItem *> all = labels();
        return std::any_of(all.begin(), all.end(), [](QQuickItem *label) { return label->property("truncated").toBool(); });
    }

    qreal textWidth(const QString &text) const
    {
        for (QQuickItem *item : below(popup())) {
            if (item->isVisible() && item->inherits("QQuickText") && item->property("text").toString() == text)
                return item->width();
        }
        return 0;
    }

    void click(int button)
    {
        clickAt(centre(labels().at(button)));
    }

private slots:
    void initTestCase()
    {
        m_engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));
        m_window.resize(560, 440);
        m_island.setParentItem(m_window.contentItem());
        QQmlComponent pointer(&m_engine);
        pointer.setData("import QtQuick\nHoverHandler {}", QUrl());
        m_pointer.reset(pointer.create());
        QVERIFY(m_pointer && m_pointer->setProperty("parent", QVariant::fromValue(m_window.contentItem())));
    }

    void cleanup()
    {
        m_triggered.reset();
        m_opened.reset();
        m_dismissed.reset();
        m_popup.reset();
        m_atTheBottom = false;
    }

    void everyButtonSaysWhatTheAppSent_data()
    {
        QTest::addColumn<QVariantList>("actions");
        QTest::addColumn<QStringList>("expected");
        QTest::newRow("blueman") << kBluetooth << QStringList{"Always accept", "Accept", "Deny"};
        QTest::newRow("snooze") << QVariantList{action("s5", "5 minutes"), action("s10", "10 minutes")}
                                << QStringList{"5 minutes", "10 minutes"};
        QTest::newRow("numbered") << QVariantList{action("default", "1. Reply now"), action("r", "Reply")}
                                  << QStringList{"1. Reply now", "Reply"};
        QTest::newRow("default in the app's order") << QVariantList{action("later", "Later"), action("default", "")}
                                                    << QStringList{"Later", "Open"};
        QTest::newRow("two lines") << QVariantList{action("a", "Show\n<b>it</b>")} << QStringList{"Show <b>it</b>"};
        QTest::newRow("settings") << QVariantList{action("default", "Settings"), action("mute", "Mute")} << QStringList{"Mute"};
    }

    void everyButtonSaysWhatTheAppSent()
    {
        QFETCH(QVariantList, actions);
        QFETCH(QStringList, expected);
        show("Harbour tour", "Starts in 10 minutes", actions);
        QCOMPARE(buttons(), expected);
        QVERIFY(!anyCut());
    }

    void aLongLabelIsElided()
    {
        show("Connection Established", "You are now connected to the Wi-Fi network Harbour.", {action("dont-show", kDontShow)});
        QCOMPARE(buttons(), QStringList{kDontShow});
        QVERIFY(anyCut());
    }

    void actionsThatDoNotFitGiveWayToTheirCount()
    {
        show("Claude Code", "May it run the tests?", kFourChoices);
        QCOMPARE(buttons(), QStringList{"4 choices"});
        click(0);
        QCOMPARE(m_opened->count(), 1);
        QCOMPARE(m_triggered->count(), 0);
    }

    void aNarrowScreenShowsTheCountEarlier()
    {
        const QString body = QStringLiteral("Authorization request for Headphones: Service Audio Sink");
        show("Bluetooth", body, kBluetooth);
        QVERIFY(textWidth(body) >= 140);
        show("Bluetooth", body, kBluetooth, {{"availableWidth", 420}});
        QCOMPARE(buttons(), QStringList{"3 choices"});
    }

    void aCodeStaysNextToTheActions_data()
    {
        QTest::addColumn<QVariantList>("actions");
        QTest::addColumn<QStringList>("expected");
        QTest::newRow("fit") << QVariantList{action("yes", "Confirm"), action("no", "Cancel")}
                             << QStringList{"Copy 48213", "Confirm", "Cancel"};
        QTest::newRow("do not fit") << kFourChoices << QStringList{"Copy 48213", "4 choices"};
        QTest::newRow("one does not fit") << QVariantList{action("dont-show", kDontShow)} << QStringList{"Copy 48213", "1 choice"};
        QTest::newRow("none") << QVariantList{} << QStringList{"Copy 48213"};
    }

    void aCodeStaysNextToTheActions()
    {
        QFETCH(QVariantList, actions);
        QFETCH(QStringList, expected);
        show("Please confirm order 48213", "Two tickets for the ferry", actions);
        QCOMPARE(buttons(), expected);
    }

    void nothingMovesWhenTheCodeIsCopied()
    {
        const QString title = QStringLiteral("Your code is 48213");
        show(title, "", {action("yes", "Confirm")});
        const qreal before = textWidth(title);
        const qreal width = popup()->property("preferredWidth").toReal();
        popup()->setProperty("otpCopied", true);
        QTRY_COMPARE(buttons(), (QStringList{"Copied!", "Confirm"}));
        QTest::qWait(50);
        QCOMPARE(textWidth(title), before);
        QCOMPARE(popup()->property("preferredWidth").toReal(), width);
    }

    void aClickRunsThatAction()
    {
        show("Bluetooth", "Authorization request", kBluetooth);
        QCOMPARE(buttons().size(), 3);
        click(1);
        QCOMPARE(m_triggered->value(0), QVariantList{"accept"});
    }

    void enterRunsTheFirstActionWhenItsButtonShows()
    {
        show("Bluetooth", "Authorization request", kBluetooth);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(m_triggered->value(0), QVariantList{"always"});
        QCOMPARE(m_opened->count(), 0);
    }

    void enterOpensThePopupWhenTheButtonsDoNotShow()
    {
        show("Claude Code", "May it run the tests?", kFourChoices);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(m_triggered->count(), 0);
        QCOMPARE(m_opened->count(), 1);

        // Held down until the popup is open.
        popup()->setProperty("expanded", true);
        QKeyEvent held(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier, "\r", true);
        QCoreApplication::sendEvent(&m_window, &held);
        QCOMPARE(m_triggered->count(), 0);
        QTest::keyClick(&m_window, Qt::Key_Return);
        QCOMPARE(m_triggered->value(0), QVariantList{"once"});
    }

    void theOpenPopupHasEveryActionAndRoomForItsText()
    {
        QVariantList actions = kFourChoices;
        actions << action("long", QString("Open the harbour office's page about the lantern festival ").repeated(3));
        show("Claude Code", "May it run the tests?\nThey take a minute.", actions);
        popup()->setProperty("expanded", true);
        fitIsland();

        QStringList expected;
        for (const QVariant &sent : std::as_const(actions))
            expected << sent.toMap().value("text").toString().trimmed();
        QCOMPARE(buttons(), expected);

        for (QQuickItem *label : labels()) {
            QCOMPARE(label->property("truncated").toBool(), label->property("text").toString().size() > 100);
            const QRectF area = label->mapRectToItem(popup(), label->boundingRect());
            QVERIFY(area.left() >= 0 && area.right() <= popup()->width() && area.bottom() <= popup()->height());
        }
        for (QQuickItem *item : below(popup())) {
            if (item->inherits("QQuickFlickable"))
                QVERIFY(item->height() >= item->property("contentHeight").toReal());
        }
    }

    void aLongTextLeavesRoomForTheButtons_data()
    {
        QTest::addColumn<qreal>("availableWidth");
        QTest::newRow("wide screen") << 540.0;
        QTest::newRow("narrow screen") << 420.0;
    }

    void aLongTextLeavesRoomForTheButtons()
    {
        QFETCH(qreal, availableWidth);
        show("Claude Code", kLongText, kFourChoices, {{"availableWidth", availableWidth}});
        unfold();
        QCOMPARE(popup()->size(), QSizeF(availableWidth, 420));
        QCOMPARE(buttons().size(), 4);
        const QRectF inside(0, 0, popup()->width(), popup()->height());
        QVERIFY(sign(kX));
        QVERIFY(inside.contains(sign(kX)->mapRectToItem(popup(), sign(kX)->boundingRect())));
        for (QQuickItem *text : below(popup())) {
            if (!text->inherits("QQuickFlickable"))
                continue;
            QVERIFY(text->property("contentHeight").toReal() > text->height());
            for (QQuickItem *label : labels()) {
                QQuickItem *button = label->parentItem();
                QVERIFY(inside.contains(button->mapRectToItem(popup(), button->boundingRect())));
                QVERIFY(button->mapToItem(text, QPointF()).y() >= text->height());
            }
        }
    }

    void theXDismissesTheOpenPopup_data()
    {
        QTest::addColumn<QVariantList>("actions");
        QTest::addColumn<QStringList>("expected");
        QTest::newRow("with buttons") << kBluetooth << QStringList{"Always accept", "Accept", "Deny"};
        QTest::newRow("without") << QVariantList{} << QStringList{};
    }

    void theXDismissesTheOpenPopup()
    {
        QFETCH(QVariantList, actions);
        show("Bluetooth", "Authorization request", actions);
        unfold();
        QTEST(buttons(), "expected");
        QVERIFY(sign(kX) && sign(kFold));
        QVERIFY(centre(sign(kX)).x() > centre(sign(kFold)).x());
        clickAt(centre(sign(kX)));
        QCOMPARE(m_dismissed->count(), 1);
        QCOMPARE(m_opened->count() + m_triggered->count(), 0);
    }

    void theSmallPopupHasNoX()
    {
        show("Bluetooth", "Authorization request", kBluetooth);
        QVERIFY(sign(kUnfold));
        QVERIFY(!sign(kX));
    }

    void aDoubleClickOnTheArrowOnlyOpens()
    {
        show("Claude Code", "May it run the tests?", kFourChoices);
        QTest::mouseDClick(&m_window, Qt::LeftButton, {}, centre(sign(kUnfold)));
        QCOMPARE(m_opened->count(), 1);
        QCOMPARE(m_dismissed->count() + m_triggered->count(), 0);
    }

    void aClickRightAfterOpeningRunsNothing()
    {
        m_atTheBottom = true;
        show("Harbour", kLongText.left(100), kWideChoices);
        QCOMPARE(buttons(), QStringList{"2 choices"});
        const QPoint pointer = centre(labels().at(0));
        clickAt(pointer);
        QCOMPARE(m_opened->count(), 1);
        unfold();
        QQuickItem *button = labels().at(1)->parentItem();
        QVERIFY(button->contains(button->mapFromScene(pointer)));
        clickAt(pointer);
        QCOMPARE(m_dismissed->count() + m_triggered->count(), 0);
    }

    // `fromTheRight` of the small popup, 520 wide; its arrow takes clicks from 10 to 36.
    void aSlowSecondClickWithoutMovingAsksToFold_data()
    {
        QTest::addColumn<int>("fromTheRight");
        QTest::addColumn<bool>("atTheBottom");
        QTest::addColumn<bool>("finger");
        QTest::newRow("on the arrow") << 23 << false << false;
        QTest::newRow("on the arrow's edge") << 11 << false << false;
        QTest::newRow("on the arrow, by a finger") << 23 << false << true;
        QTest::newRow("where the app's button came") << 80 << true << false;
    }

    void aSlowSecondClickWithoutMovingAsksToFold()
    {
        QFETCH(int, fromTheRight);
        QFETCH(bool, finger);
        QFETCH(bool, atTheBottom);
        m_atTheBottom = atTheBottom;
        show("Harbour", kLongText.left(100), kWideChoices);
        QCOMPARE(popup()->width(), 520.0);
        const QPoint point = popup()->mapToScene(QPointF(popup()->width() - fromTheRight, popup()->height() / 2)).toPoint();
        const auto press = [&] { finger ? tap(point) : clickAt(point); };
        press();
        QCOMPARE(m_opened->count(), 1);
        unfold();
        outwaitTheGuard();
        press();
        QCOMPARE(m_dismissed->count() + m_triggered->count(), 0);
        QCOMPARE(m_opened->count(), 2);
    }

    void aClickAsAnotherNotificationComesRunsNothing()
    {
        show("Bluetooth", "Authorization request", kBluetooth);
        popup()->setProperty("notificationId", 2);
        click(1);
        QCOMPARE(m_triggered->count(), 0);
    }

    void aSlowClickAtRestIsForTheButtonThere_data()
    {
        QTest::addColumn<bool>("byKey");
        QTest::newRow("opened with Enter") << true;
        QTest::newRow("another notification came after the click") << false;
    }

    void aSlowClickAtRestIsForTheButtonThere()
    {
        QFETCH(bool, byKey);
        m_atTheBottom = true;
        show("Harbour", kLongText.left(100), kWideChoices);
        const QPoint pointer = centre(labels().at(0));
        QTest::mouseMove(&m_window, pointer);
        if (byKey)
            QTest::keyClick(&m_window, Qt::Key_Return);
        else
            clickAt(pointer);
        QCOMPARE(m_opened->count(), 1);
        unfold();
        if (!byKey)
            popup()->setProperty("notificationId", 2);
        outwaitTheGuard();
        clickAt(pointer);
        QCOMPARE(m_triggered->value(0), QVariantList{"map"});
        QCOMPARE(m_opened->count(), 1);
    }
};

QTEST_MAIN(NotificationPopupTests)
#include "notification_popup_tests.moc"
