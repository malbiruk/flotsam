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
}

class NotificationPopupTests : public QObject {
    Q_OBJECT

    QQmlEngine m_engine;
    QQuickWindow m_window;
    QQuickItem m_island; // the popup fills it
    std::unique_ptr<QObject> m_popup;
    std::unique_ptr<QSignalSpy> m_triggered;
    std::unique_ptr<QSignalSpy> m_opened;

    QQuickItem *popup() const { return qobject_cast<QQuickItem *>(m_popup.get()); }

    void show(const QString &summary, const QString &body, const QVariantList &actions, QVariantMap properties = {})
    {
        properties.insert({{"summary", summary}, {"body", body}, {"actions", actions}, {"showCondition", true}});
        QQmlComponent component(&m_engine, QUrl::fromLocalFile(QStringLiteral(SOURCE_DIR "/qml/island/NotificationLayer.qml")));
        m_popup.reset(component.createWithInitialProperties(properties));
        QVERIFY2(m_popup, qPrintable(component.errorString()));
        m_triggered = std::make_unique<QSignalSpy>(popup(), SIGNAL(actionTriggered(QString)));
        m_opened = std::make_unique<QSignalSpy>(popup(), SIGNAL(expansionToggleRequested()));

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
            m_island.setSize(QSizeF(popup()->property("preferredWidth").toReal(), popup()->property("preferredHeight").toReal()));
            QTest::qWait(20);
        }
    }

    // The label of each button on screen, from the left; the last text in a button is its label.
    QList<QQuickItem *> labels() const
    {
        QList<QQuickItem *> found;
        for (QQuickItem *item : below(popup())) {
            if (!item->isVisible() || !item->inherits("QQuickMouseArea"))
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
        QQuickItem *label = labels().at(button);
        QTest::mouseClick(&m_window, Qt::LeftButton, {},
            label->mapToScene(QPointF(label->width() / 2, label->height() / 2)).toPoint());
    }

private slots:
    void initTestCase()
    {
        m_engine.addImportPath(QStringLiteral(SOURCE_DIR "/tests/qml-stubs"));
        m_engine.addImportPath(QStringLiteral(BUILD_DIR));
        m_window.resize(560, 440);
        m_island.setParentItem(m_window.contentItem());
    }

    void cleanup()
    {
        m_triggered.reset();
        m_opened.reset();
        m_popup.reset();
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
        QCOMPARE(buttons(), expected << "Dismiss");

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
};

QTEST_MAIN(NotificationPopupTests)
#include "notification_popup_tests.moc"
