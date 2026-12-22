#include "OverlayRemap.h"

#include <QCoreApplication>
#include <QEvent>

bool RemapDecision::setOverlay(bool overlay)
{
    if (m_overlay == overlay)
        return false;
    m_overlay = overlay;
    if (!overlay)
        return false;
    m_attachedOnOverlay = false;
    m_overlaySync = m_frames ? m_frames->synced.load() : 0;
    return queue();
}

bool RemapDecision::setExposed(bool exposed)
{
    if (m_exposed == exposed)
        return false;
    m_exposed = exposed;
    m_exposedOnce = m_exposedOnce || exposed;
    return queue();
}

bool RemapDecision::attach(int window, bool shown)
{
    m_window = window;
    m_frames = window ? std::make_shared<Frames>() : nullptr;
    m_exposed = false;
    m_exposedOnce = shown;
    // A new surface starts on the current layer.
    m_attachedOnOverlay = m_overlay;
    m_overlaySync = 0;
    return queue();
}

void RemapDecision::setVisible(bool visible)
{
    m_visible = visible;
}

void RemapDecision::swapped(int window)
{
    if (window > m_heldWindow)
        m_remapping = false;
}

bool RemapDecision::run()
{
    if (!m_pending)
        return false;
    m_pending = false;
    if (!shouldRemap())
        return false;
    m_remapping = true;
    m_heldWindow = m_window;
    return true;
}

bool RemapDecision::shouldRemap() const
{
    if (!m_overlay || !m_visible || !m_window || !m_exposedOnce || m_exposed || m_attachedOnOverlay)
        return false;
    return m_frames->rendered <= m_overlaySync;
}

bool RemapDecision::queue()
{
    if (!shouldRemap())
        return false;
    const bool wasPending = m_pending;
    m_pending = true;
    return !wasPending;
}

OverlayRemap::OverlayRemap(QObject *parent)
    : QObject(parent)
{
}

// One change into the decision, then what comes out. The re-map runs one turn later, never
// inside the binding update that made the change: showing the window emits its size signals.
template <typename Change>
void OverlayRemap::feed(Change change)
{
    const bool remapping = m_decision.remapping();
    const bool exposed = m_decision.exposed();
    m_decision.setVisible(m_window && m_window->property("visible").toBool());
    const bool queue = change();
    if (remapping != m_decision.remapping())
        emit remappingChanged();
    if (exposed != m_decision.exposed())
        emit exposedChanged();
    if (queue)
        QMetaObject::invokeMethod(this, &OverlayRemap::run, Qt::QueuedConnection);
}

void OverlayRemap::setWindow(QObject *window)
{
    if (m_window == window)
        return;
    m_window = window;
    emit windowChanged();
}

void OverlayRemap::setItem(QQuickItem *item)
{
    if (m_item == item)
        return;
    disconnect(m_itemConnection);
    m_item = item;
    if (item)
        m_itemConnection = connect(item, &QQuickItem::windowChanged, this, &OverlayRemap::attach);
    attach(item ? item->window() : nullptr);
    emit itemChanged();
}

void OverlayRemap::setOverlay(bool overlay)
{
    if (m_decision.overlay() == overlay)
        return;
    feed([&] { return m_decision.setOverlay(overlay); });
    emit overlayChanged();
}

void OverlayRemap::attach(QQuickWindow *window)
{
    if (m_quickWindow == window)
        return;
    for (const QMetaObject::Connection &connection : std::as_const(m_windowConnections))
        disconnect(connection);
    m_windowConnections.clear();
    if (m_quickWindow)
        m_quickWindow->removeEventFilter(this);
    m_quickWindow = window;
    const int generation = window ? ++m_generation : 0;
    feed([&] { return m_decision.attach(generation, window && window->isVisible()); });
    if (!window)
        return;
    window->installEventFilter(this);
    // The render thread touches only the window's counts, never this element.
    const std::shared_ptr<RemapDecision::Frames> frames = m_decision.frames();
    m_windowConnections
        << connect(window, &QQuickWindow::afterSynchronizing, this, [frames] { frames->sync(); },
                   Qt::DirectConnection)
        << connect(window, &QQuickWindow::afterRendering, this, [frames] { frames->render(); },
                   Qt::DirectConnection)
        << connect(window, &QQuickWindow::frameSwapped, this, [this, generation] {
               feed([&] {
                   m_decision.swapped(generation);
                   return false;
               });
           }, Qt::QueuedConnection);
    feed([&] { return m_decision.setExposed(window->isExposed()); });
}

bool OverlayRemap::eventFilter(QObject *watched, QEvent *event)
{
    const QEvent::Type type = event->type();
    if (watched == m_quickWindow
        && (type == QEvent::Expose || type == QEvent::Show || type == QEvent::Hide
            || type == QEvent::PlatformSurface))
        feed([this] { return m_decision.setExposed(m_quickWindow->isExposed()); });
    return QObject::eventFilter(watched, event);
}

void OverlayRemap::run()
{
    bool remap = false;
    feed([&] {
        remap = m_decision.run();
        return false;
    });
    if (!remap)
        return;
    // Quickshell deletes the hidden window only in a later turn, and until then its BackgroundEffect
    // keeps that window's blur object for the new one. Delete it before the new one is made.
    QQuickWindow *hidden = m_quickWindow;
    m_window->setProperty("visible", false);
    QCoreApplication::sendPostedEvents(hidden, QEvent::DeferredDelete);
    m_window->setProperty("visible", true);
}
