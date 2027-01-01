#include <QElapsedTimer>
#include <QFile>
#include <QJSEngine>
#include <QJSValue>
#include <QtTest>

class NotificationTextTests : public QObject
{
    Q_OBJECT

private:
    QJSEngine m_engine;

    QString call(const QString &name, const QJSValueList &arguments)
    {
        const QJSValue result = m_engine.globalObject().property(name).call(arguments);
        if (result.isError())
            qWarning() << result.toString();
        return result.toString();
    }
    QString fromMarkup(const QString &markup) { return call(QStringLiteral("fromMarkup"), {markup, true}); }
    QString styled(const QString &text) { return call(QStringLiteral("toStyledText"), {text}); }

private slots:
    void initTestCase()
    {
        QFile source(QStringLiteral(NOTIFICATION_TEXT_SOURCE));
        QVERIFY2(source.open(QIODevice::ReadOnly | QIODevice::Text), qPrintable(source.errorString()));
        QString script = QString::fromUtf8(source.readAll());
        script.remove(QStringLiteral(".pragma library"));
        const QJSValue result = m_engine.evaluate(script, source.fileName());
        QVERIFY2(!result.isError(), qPrintable(result.toString()));
    }

    void entitiesAndQuotesAreDecodedThenEscapedForDisplay()
    {
        const QString plain = fromMarkup(QStringLiteral("Tom &amp; Jerry say &quot;hi&quot; &amp;lt;"));
        QCOMPARE(plain, QStringLiteral("Tom & Jerry say \"hi\" &lt;"));
        QCOMPARE(styled(plain), QStringLiteral("Tom &amp; Jerry say &quot;hi&quot; &amp;lt;"));
    }

    void onlyFormattingTagsAreRemoved()
    {
        QCOMPARE(fromMarkup(QStringLiteral("<b>bold</b> a < b > c, <name> and <i>x</i>")),
                 QStringLiteral("bold a < b > c, <name> and x"));
    }

    void bareUrlsLinkTheRealUrlWithoutTrailingPunctuation()
    {
        QCOMPARE(styled(QStringLiteral("see https://x.com/?a=1&b=2.")),
                 QStringLiteral("see <a href=\"https://x.com/?a=1&b=2\">https://x.com/?a=1&amp;b=2</a>."));
        QCOMPARE(styled(QStringLiteral("(https://x.com/a), 'https://y.org/b'!")),
                 QStringLiteral("(<a href=\"https://x.com/a\">https://x.com/a</a>), "
                                "'<a href=\"https://y.org/b\">https://y.org/b</a>'!"));
        QCOMPARE(styled(QStringLiteral("https://en.wikipedia.org/wiki/Foo_(bar)")),
                 QStringLiteral("<a href=\"https://en.wikipedia.org/wiki/Foo_(bar)\">"
                                "https://en.wikipedia.org/wiki/Foo_(bar)</a>"));
    }

    void anchorsFromMarkupKeepTheirHttpTarget()
    {
        const QString plain = fromMarkup(
            QStringLiteral("Open <a href=\"https://x.com/?a=1&amp;b=(2)\">the <b>page</b></a> now"));
        QCOMPARE(plain, QStringLiteral("Open [the page](https://x.com/?a=1&b=%282%29) now"));
        QCOMPARE(styled(plain), QStringLiteral("Open <a href=\"https://x.com/?a=1&b=%282%29\">the page</a> now"));
        QCOMPARE(call(QStringLiteral("oneLine"), {plain}), QStringLiteral("Open the page now"));
    }

    void nonWebTargetsAreNotLinked()
    {
        QCOMPARE(fromMarkup(QStringLiteral("<a href=\"javascript:alert(1)\">click</a> "
                                           "<a href='file:///etc/passwd'>file</a>")),
                 QStringLiteral("click file"));
        const QString result = styled(QStringLiteral("[x](javascript:alert(1)) file:///etc/passwd javascript:void(0)"));
        QVERIFY(!result.contains(QStringLiteral("<a")));
    }

    void lineBreaksAreKept()
    {
        const QString plain = fromMarkup(QStringLiteral("line 1<br>line 2\n  line 3<br/><br/><br/>end"));
        QCOMPARE(plain, QStringLiteral("line 1\nline 2\nline 3\n\nend"));
        QCOMPARE(styled(plain), QStringLiteral("line 1<br>line 2<br>line 3<br><br>end"));
        QCOMPARE(call(QStringLiteral("oneLine"), {plain}), QStringLiteral("line 1 line 2 line 3 end"));
        QCOMPARE(call(QStringLiteral("fromMarkup"), {QStringLiteral("a\nb"), false}), QStringLiteral("a b"));
    }

    void openActionIsTheOneWithIdDefault()
    {
        const QJSValue actions = m_engine.evaluate(QStringLiteral("[{id: 'mute', text: 'Mute'}, {id: 'default', text: 'Open'}]"));
        const QJSValue found = m_engine.globalObject().property(QStringLiteral("openAction")).call({actions});
        QCOMPARE(found.property(QStringLiteral("text")).toString(), QStringLiteral("Open"));
    }

    void openActionIsNullForASettingsDefault_data()
    {
        QTest::addColumn<QString>("actions");
        QTest::newRow("Settings") << QStringLiteral("[{id: 'default', text: 'Settings'}]");
        QTest::newRow("configure") << QStringLiteral("[{id: 'default', text: 'configure'}]");
        QTest::newRow("after another action") << QStringLiteral("[{id: 'mute', text: 'Mute'}, {id: 'default', text: 'Settings'}]");
    }

    void openActionIsNullForASettingsDefault()
    {
        QFETCH(QString, actions);
        const QJSValue function = m_engine.globalObject().property(QStringLiteral("openAction"));
        QVERIFY(function.call({m_engine.evaluate(actions)}).isNull());
    }

    void openActionIgnoresASettingsActionThatIsNotTheDefault()
    {
        const QJSValue actions = m_engine.evaluate(QStringLiteral("[{id: 'settings', text: 'Settings'}, {id: 'default', text: 'Reply'}]"));
        const QJSValue found = m_engine.globalObject().property(QStringLiteral("openAction")).call({actions});
        QCOMPARE(found.property(QStringLiteral("text")).toString(), QStringLiteral("Reply"));
    }

    // The popup drops settings actions before it looks for the default one; the list agrees.
    void openActionSkipsASettingsDefaultForALaterDefault()
    {
        const QJSValue actions = m_engine.evaluate(QStringLiteral("[{id: 'default', text: 'Settings'}, {id: 'default', text: 'Open'}]"));
        const QJSValue found = m_engine.globalObject().property(QStringLiteral("openAction")).call({actions});
        QCOMPARE(found.property(QStringLiteral("text")).toString(), QStringLiteral("Open"));
    }

    void openActionIsNullWithoutADefaultOrActions()
    {
        const QJSValue function = m_engine.globalObject().property(QStringLiteral("openAction"));
        QVERIFY(function.call({m_engine.evaluate(QStringLiteral("[{id: 'mute', text: 'Mute'}]"))}).isNull());
        QVERIFY(function.call({m_engine.evaluate(QStringLiteral("[]"))}).isNull());
        QVERIFY(function.call({QJSValue(QJSValue::UndefinedValue)}).isNull());
    }

    void appActionsAreAllButTheSettingsOnes_data()
    {
        QTest::addColumn<QString>("actions");
        QTest::addColumn<QString>("expected");
        QTest::newRow("undefined") << "undefined" << "[]";
        QTest::newRow("null") << "null" << "[]";
        QTest::newRow("none") << "[]" << "[]";
        QTest::newRow("array") << "[{id: 'default', text: ''}, {id: 'mute', text: 'Mute', icon: 'bell'}]"
                               << R"([{"id":"default","text":""},{"id":"mute","text":"Mute"}])";
        QTest::newRow("settings left out")
            << "[{id: 'settings', text: 'Notifications'}, {id: 'App-Settings', text: 'Options'}, {id: 'mute', text: 'Mute'},"
               " {id: 'default', text: 'Settings'}, {id: 'prefs', text: 'Configure'}]"
            << R"([{"id":"mute","text":"Mute"}])";
        QTest::newRow("list model") << "{count: 2, get: i => [{id: 'yes', text: 'Yes'}, {id: 'settings', text: 'Settings'}][i]}"
                                    << R"([{"id":"yes","text":"Yes"}])";
    }

    void appActionsAreAllButTheSettingsOnes()
    {
        QFETCH(QString, actions);
        const QJSValue result = m_engine.evaluate(QStringLiteral("JSON.stringify(appActions(%1))").arg(actions));
        QVERIFY2(!result.isError(), qPrintable(result.toString()));
        QTEST(result.toString(), "expected");
    }

    void anActionIsLabelledAsSent_data()
    {
        QTest::addColumn<QString>("id");
        QTest::addColumn<QString>("text");
        QTest::addColumn<QString>("label");
        QTest::newRow("empty default") << "default" << "" << "Open";
        QTest::newRow("default") << "default" << "Default" << "Open";
        QTest::newRow("default with a label") << "default" << "Open the chat" << "Open the chat";
        QTest::newRow("numbered") << "default" << "1. Reply" << "1. Reply";
        QTest::newRow("starts with a number") << "snooze" << "5 minutes" << "5 minutes";
        QTest::newRow("two lines") << "show" << " Show\n  again " << "Show again";
        QTest::newRow("empty") << "mark-read" << "" << "mark-read";
        QTest::newRow("another action called default") << "layout" << "Default" << "Default";
    }

    void anActionIsLabelledAsSent()
    {
        QFETCH(QString, id);
        QFETCH(QString, text);
        QFETCH(QString, label);
        QJSValue action = m_engine.newObject();
        action.setProperty(QStringLiteral("id"), id);
        action.setProperty(QStringLiteral("text"), text);
        QCOMPARE(call(QStringLiteral("actionLabel"), {action}), label);
    }

    // Hostile bodies must stay linear: each case finishes well under a second.
    void pathologicalInputStaysFast_data()
    {
        QTest::addColumn<QString>("markup");
        QTest::newRow("closing-paren tail") << QStringLiteral("https://x.com/") + QString(40000, QLatin1Char(')'));
        QTest::newRow("dot tail") << QStringLiteral("see https://x.com/a") + QString(40000, QLatin1Char('.'));
        QTest::newRow("unclosed anchors") << QStringLiteral("<a href=\"https://x.com\">x ").repeated(20000);
        QTest::newRow("unclosed brackets") << QStringLiteral("[a").repeated(100000);
    }

    void pathologicalInputStaysFast()
    {
        QFETCH(QString, markup);
        QElapsedTimer timer;
        timer.start();
        const QString styled = this->styled(fromMarkup(markup));
        QVERIFY(!styled.isEmpty());
        QVERIFY2(timer.elapsed() < 1000, qPrintable(QStringLiteral("%1 ms").arg(timer.elapsed())));
    }
};

QTEST_GUILESS_MAIN(NotificationTextTests)
#include "notification_text_tests.moc"
