#pragma once

#include <QObject>
#include <QPointer>
#include <QQuickItem>
#include <QQuickWindow>
#include <QtQml/qqml.h>

#include <atomic>
#include <memory>

// Decides when OverlayRemap maps the window again. It holds no window: observations come in as plain calls.
// Re-map when the layer is Overlay, the window is visible, its QQuickWindow was exposed once, is
// not exposed now, and the layer is not committed on it: the window attached while on Overlay, or
// a frame synced after the switch to Overlay rendered.
class RemapDecision {
public:
    // Per QQuickWindow; the render thread writes it, the GUI thread reads it.
    struct Frames {
        std::atomic<int> synced{0};
        std::atomic<int> rendered{0}; // synced as it was when the last frame rendered
        void sync() { ++synced; }
        void render() { rendered = synced.load(); }
    };

    // Each returns true when a re-map is to be queued; none was pending.
    bool setOverlay(bool overlay);
    bool setExposed(bool exposed);
    // window: a number above every earlier one, 0 for none. shown: the window was already shown
    // when it attached (Quickshell keeps it through a reload), so it counts as exposed once.
    bool attach(int window, bool shown);
    void setVisible(bool visible);
    void swapped(int window);
    // The queued re-map: true to re-map now. remapping holds until a newer window swaps.
    bool run();

    bool overlay() const { return m_overlay; }
    bool exposed() const { return m_exposed; }
    bool remapping() const { return m_remapping; }
    std::shared_ptr<Frames> frames() const { return m_frames; }

private:
    bool shouldRemap() const;
    bool queue();

    bool m_overlay = false;
    bool m_visible = false;
    int m_window = 0;
    std::shared_ptr<Frames> m_frames;
    bool m_exposed = false;
    bool m_exposedOnce = false;
    bool m_attachedOnOverlay = false;
    int m_overlaySync = 0;
    bool m_pending = false;
    bool m_remapping = false;
    int m_heldWindow = 0;
};

// Maps window again (hidden, then shown) when the layer goes to Overlay while the compositor
// shows nothing of item's window: a hidden surface never commits the new layer, a new surface
// starts on it. remapping is true from the re-map until the new window's first frame, and the
// layer has to stay Overlay that long: Quickshell 0.3.2's LayerSurface constructor leaves
// `committed` at its defaults (layer Top), so a switch back to Top before the new surface's
// first commit sends no set_layer and leaves the resting island on Overlay.
class OverlayRemap : public QObject {
    Q_OBJECT
    QML_ELEMENT

    Q_PROPERTY(QObject *window READ window WRITE setWindow NOTIFY windowChanged FINAL)
    Q_PROPERTY(QQuickItem *item READ item WRITE setItem NOTIFY itemChanged FINAL)
    Q_PROPERTY(bool overlay READ overlay WRITE setOverlay NOTIFY overlayChanged FINAL)
    // The QQuickWindow's exposure as last seen; false without a window.
    Q_PROPERTY(bool exposed READ exposed NOTIFY exposedChanged FINAL)
    Q_PROPERTY(bool remapping READ remapping NOTIFY remappingChanged FINAL)

public:
    explicit OverlayRemap(QObject *parent = nullptr);

    QObject *window() const { return m_window; }
    void setWindow(QObject *window);
    QQuickItem *item() const { return m_item; }
    void setItem(QQuickItem *item);
    bool overlay() const { return m_decision.overlay(); }
    void setOverlay(bool overlay);
    bool exposed() const { return m_decision.exposed(); }
    bool remapping() const { return m_decision.remapping(); }

signals:
    void windowChanged();
    void itemChanged();
    void overlayChanged();
    void exposedChanged();
    void remappingChanged();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void attach(QQuickWindow *window);
    template <typename Change>
    void feed(Change change);
    void run();

    RemapDecision m_decision;
    QPointer<QObject> m_window;
    QPointer<QQuickItem> m_item;
    QPointer<QQuickWindow> m_quickWindow;
    QMetaObject::Connection m_itemConnection;
    QList<QMetaObject::Connection> m_windowConnections;
    int m_generation = 0;
};
