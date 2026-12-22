#include "OverlayRemap.h"

#include <QGuiApplication>
#include <QQuickItem>
#include <QQuickWindow>
#include <QSignalSpy>
#include <QtTest>

#include <memory>

namespace {
// A window attached, shown and drawn once, then not exposed, as under a fullscreen window.
void drawnThenCovered(RemapDecision &decision, int window = 1)
{
    decision.setVisible(true);
    decision.attach(window, false);
    decision.setExposed(true);
    decision.setExposed(false);
}
}

class RemapDecisionTests : public QObject {
    Q_OBJECT

private slots:
    void remapsWhenOverlayTurnsOnWhileNotExposed()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        QVERIFY(decision.setOverlay(true));
        QVERIFY(decision.run());
    }

    void doesNotRemapWhileExposed()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        decision.setExposed(true);
        QVERIFY(!decision.setOverlay(true));
        QVERIFY(!decision.run());
    }

    void doesNotRemapWhenNotVisible()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setVisible(false);
        QVERIFY(!decision.setOverlay(true));
    }

    void doesNotRemapAWindowNeverExposed()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        QVERIFY(!decision.setOverlay(true));
    }

    void doesNotRemapWithoutAWindow()
    {
        RemapDecision decision;
        decision.setVisible(true);
        QVERIFY(!decision.setOverlay(true));
    }

    void doesNotRemapAWindowAttachedWithOverlayOn()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.setOverlay(true);
        decision.attach(1, false);
        decision.setExposed(true);
        QVERIFY(!decision.setExposed(false));
    }

    void remapsAWindowShownWhenItAttached()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, true);
        decision.setExposed(false);
        QVERIFY(decision.setOverlay(true));
        QVERIFY(decision.run());
    }

    void doesNotRemapAWindowNotShownWhenItAttached()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        decision.setExposed(false);
        QVERIFY(!decision.setOverlay(true));
        QVERIFY(!decision.run());
    }

    void remapsWhenCoveredBeforeAFrameAfterTheSwitchRendered()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        decision.setExposed(true);
        decision.setOverlay(true);
        decision.frames()->sync();
        QVERIFY(decision.setExposed(false));
    }

    void doesNotRemapWhenCoveredAfterAFrameAfterTheSwitchRendered()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        decision.setExposed(true);
        decision.setOverlay(true);
        decision.frames()->sync();
        decision.frames()->render();
        QVERIFY(!decision.setExposed(false));
    }

    void aFrameSyncedBeforeTheSwitchAndRenderedAfterItDoesNotCount()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        decision.setExposed(true);
        decision.frames()->sync();
        decision.setOverlay(true);
        decision.frames()->render();
        QVERIFY(decision.setExposed(false));
    }

    void aFrameRenderedAfterAnEarlierSwitchDoesNotCountForTheNext()
    {
        RemapDecision decision;
        decision.setVisible(true);
        decision.attach(1, false);
        decision.setExposed(true);
        decision.setOverlay(true);
        decision.frames()->sync();
        decision.frames()->render();
        QVERIFY(!decision.setExposed(false));
        decision.setOverlay(false);
        decision.frames()->sync();
        decision.frames()->render();
        QVERIFY(decision.setOverlay(true));
        QVERIFY(decision.run());
    }

    void twoTriggersQueueOneRemap()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.setExposed(true);
        decision.setExposed(false);
        QVERIFY(decision.run());
        QVERIFY(!decision.run());
    }

    void queuedRunDoesNotRemapWhenOverlayTurnedOffMeanwhile()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.setOverlay(false);
        QVERIFY(!decision.run());
    }

    void queuedRunDoesNotRemapWhenExposedAgainMeanwhile()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.setExposed(true);
        QVERIFY(!decision.run());
    }

    void queuedRunDoesNotRemapWhenTheWindowWasReplacedMeanwhile()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.attach(2, false);
        QVERIFY(!decision.run());
    }

    void aReplacementWindowAttachedWithOverlayOnIsNotRemapped()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.run();
        decision.attach(2, false);
        decision.setExposed(true);
        QVERIFY(!decision.setExposed(false));
    }

    void aWindowAttachedWithOverlayOnIsRemappedAfterOverlayOffAndOn()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.run();
        decision.attach(2, false);
        decision.setExposed(true);
        decision.setExposed(false);
        decision.setOverlay(false);
        QVERIFY(decision.setOverlay(true));
        QVERIFY(decision.run());
    }

    void aReplacementWindowNeedsItsOwnFirstExposure()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.attach(2, false);
        QVERIFY(!decision.setOverlay(true));
    }

    void aReplacementWindowAttachedWithOverlayOffIsRemappedLikeTheFirst()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        drawnThenCovered(decision, 2);
        QVERIFY(decision.setOverlay(true));
    }

    void noWindowAtAllIsNotRemapped()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.attach(0, false);
        QVERIFY(!decision.setOverlay(true));
    }

    void notRemappingBeforeARemap()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        QVERIFY(!decision.remapping());
    }

    void remappingFromTheRemap()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.run();
        QVERIFY(decision.remapping());
    }

    void notRemappingWhenTheRunDoesNotRemap()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.setExposed(true);
        decision.run();
        QVERIFY(!decision.remapping());
    }

    void remappingThroughALateSwapOfTheOldWindow()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.run();
        decision.swapped(1);
        QVERIFY(decision.remapping());
    }

    void remappingThroughOverlayOffUntilTheFirstSwapOfANewerWindow()
    {
        RemapDecision decision;
        drawnThenCovered(decision);
        decision.setOverlay(true);
        decision.run();
        decision.setOverlay(false);
        QVERIFY(decision.remapping());
        decision.attach(2, false);
        QVERIFY(decision.remapping());
        decision.swapped(2);
        QVERIFY(!decision.remapping());
    }
};

// Stands in for the PanelWindow: re-mapping is visible going false, then true. Given an item it also
// keeps a window around it as Quickshell does: hiding leaves the window to deleteLater, showing makes
// a new one.
class PanelStandIn : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool visible READ visible WRITE setVisible)

public:
    ~PanelStandIn() override { delete window; }

    bool visible() const { return m_visible; }
    void setVisible(bool visible)
    {
        m_visible = visible;
        sets << visible;
        if (!m_item)
            return;
        if (visible) {
            hiddenWindowGone = !window;
            makeWindow(m_item);
        } else {
            m_item->setParentItem(nullptr);
            window->hide();
            window->deleteLater();
        }
    }
    void makeWindow(QQuickItem *item)
    {
        m_item = item;
        window = new QQuickWindow;
        window->resize(100, 100);
        item->setParentItem(window->contentItem());
        window->show();
    }
    QList<bool> sets;
    QPointer<QQuickWindow> window;
    bool hiddenWindowGone = false; // as it was when visible last turned true

private:
    bool m_visible = true;
    QQuickItem *m_item = nullptr;
};

class OverlayRemapWiringTests : public QObject {
    Q_OBJECT

    struct Scene {
        QQuickWindow first;
        QQuickWindow second;
        QQuickItem item;
        PanelStandIn panel;
        OverlayRemap remap;

        Scene()
        {
            first.resize(100, 100);
            second.resize(100, 100);
            item.setParentItem(first.contentItem());
            remap.setWindow(&panel);
            remap.setItem(&item);
        }

        bool drawFirst()
        {
            QSignalSpy frames(&first, &QQuickWindow::frameSwapped);
            first.show();
            return QTest::qWaitForWindowExposed(&first) && QTest::qWaitFor([&] { return frames.count() > 0; });
        }

        bool coverFirst()
        {
            first.hide();
            return QTest::qWaitFor([&] { return !first.isExposed(); });
        }

        bool moveToSecondAndDraw()
        {
            QSignalSpy frames(&second, &QQuickWindow::frameSwapped);
            item.setParentItem(second.contentItem());
            second.show();
            return QTest::qWaitForWindowExposed(&second) && QTest::qWaitFor([&] { return frames.count() > 0; });
        }
    };

private slots:
    void doesNotRemapWhenOverlayTurnsOnWhileDrawn()
    {
        Scene scene;
        QVERIFY(scene.drawFirst());
        scene.remap.setOverlay(true);
        QTest::qWait(50);
        QVERIFY(scene.panel.sets.isEmpty());
    }

    void aFrameRenderedAfterTheSwitchPreventsTheRemap()
    {
        Scene scene;
        QVERIFY(scene.drawFirst());
        scene.remap.setOverlay(true);
        QSignalSpy frames(&scene.first, &QQuickWindow::frameSwapped);
        scene.first.update();
        QTRY_VERIFY(frames.count() > 0);
        QVERIFY(scene.coverFirst());
        QTest::qWait(50);
        QVERIFY(scene.panel.sets.isEmpty());
    }

    void remapsTheWindowWhenOverlayTurnsOnWhileNotExposed()
    {
        Scene scene;
        QVERIFY(scene.drawFirst());
        QVERIFY(scene.coverFirst());
        scene.remap.setOverlay(true);
        // Queued: never inside the change of overlay.
        QVERIFY(scene.panel.sets.isEmpty());
        QTRY_COMPARE(scene.panel.sets, (QList<bool>{false, true}));
    }

    void theHiddenWindowIsGoneBeforeTheNewOneIsMade()
    {
        QQuickItem item;
        PanelStandIn panel;
        OverlayRemap remap;
        panel.makeWindow(&item);
        remap.setWindow(&panel);
        remap.setItem(&item);
        QVERIFY(QTest::qWaitForWindowExposed(panel.window));
        panel.window->hide();
        QTRY_VERIFY(!remap.exposed());
        remap.setOverlay(true);
        QTRY_COMPARE(panel.sets, (QList<bool>{false, true}));
        QVERIFY(panel.hiddenWindowGone);
    }

    void remappingFromTheRemap()
    {
        Scene scene;
        QVERIFY(scene.drawFirst());
        QVERIFY(scene.coverFirst());
        scene.remap.setOverlay(true);
        QTRY_VERIFY(scene.remap.remapping());
    }

    void remappingEndsAtTheFirstFrameOfTheWindowTheItemMovedTo()
    {
        Scene scene;
        QVERIFY(scene.drawFirst());
        QVERIFY(scene.coverFirst());
        scene.remap.setOverlay(true);
        QTRY_VERIFY(scene.remap.remapping());
        QVERIFY(scene.moveToSecondAndDraw());
        QTRY_VERIFY(!scene.remap.remapping());
    }

    void remappingChangesAtTheRemapAndAtTheNewWindowsFirstFrameOnly()
    {
        Scene scene;
        QSignalSpy changes(&scene.remap, &OverlayRemap::remappingChanged);
        QVERIFY(scene.drawFirst());
        QVERIFY(scene.coverFirst());
        scene.remap.setOverlay(true);
        QTRY_COMPARE(changes.count(), 1);
        // Late swaps of the old window: one queued before the item moves, one after.
        emit scene.first.frameSwapped();
        scene.item.setParentItem(scene.second.contentItem());
        emit scene.first.frameSwapped();
        QTest::qWait(50);
        QVERIFY(scene.remap.remapping());
        QCOMPARE(changes.count(), 1);
        QVERIFY(scene.moveToSecondAndDraw());
        QTRY_VERIFY(!scene.remap.remapping());
        QCOMPARE(changes.count(), 2);
    }

    void notExposedWithoutAWindow()
    {
        OverlayRemap remap;
        QVERIFY(!remap.exposed());
        QQuickItem item;
        remap.setItem(&item);
        QVERIFY(!remap.exposed());
    }

    void exposedFollowsTheWindowsExposure()
    {
        Scene scene;
        QSignalSpy changes(&scene.remap, &OverlayRemap::exposedChanged);
        QVERIFY(!scene.remap.exposed());
        QVERIFY(scene.drawFirst());
        QVERIFY(scene.remap.exposed());
        QVERIFY(scene.coverFirst());
        QTRY_VERIFY(!scene.remap.exposed());
        QCOMPARE(changes.count(), 2);
        // Into a window not shown yet, which is then drawn, then out of any window.
        scene.item.setParentItem(scene.second.contentItem());
        QVERIFY(!scene.remap.exposed());
        QVERIFY(scene.moveToSecondAndDraw());
        QVERIFY(scene.remap.exposed());
        scene.item.setParentItem(nullptr);
        QVERIFY(!scene.remap.exposed());
        QCOMPARE(changes.count(), 4);
    }

    void doesNotRemapAgainInTheWindowTheItemMovedTo()
    {
        Scene scene;
        QVERIFY(scene.drawFirst());
        QVERIFY(scene.coverFirst());
        scene.remap.setOverlay(true);
        QTRY_VERIFY(scene.remap.remapping());
        QVERIFY(scene.moveToSecondAndDraw());
        scene.second.hide();
        QTest::qWait(50);
        QCOMPARE(scene.panel.sets.size(), 2);
    }
};

int main(int argc, char **argv)
{
    qputenv("QT_QPA_PLATFORM", "offscreen");
    qputenv("QT_QUICK_BACKEND", "software");
    QGuiApplication app(argc, argv);
    RemapDecisionTests decision;
    OverlayRemapWiringTests wiring;
    return QTest::qExec(&decision, argc, argv) | QTest::qExec(&wiring, argc, argv);
}

#include "overlay_remap_tests.moc"
