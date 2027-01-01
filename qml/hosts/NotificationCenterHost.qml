import QtQuick
import "../controlcenter"

// Loaded by URL from DynamicIslandWindow so the layer's type is only compiled when it first opens.
NotificationCenterLayer {
    required property var host
    required property var island

    notificationModel: host.notificationLog
    hoverTracker: island.hoverTracker
    iconFontFamily: host.iconFontFamily
    textFontFamily: host.textFontFamily
    heroFontFamily: host.heroFontFamily

    onClearAllRequested: {
        if (host.shellRootController && host.shellRootController.clearAllNotifications)
            host.shellRootController.clearAllNotifications();
        else
            host.notificationLog.clear();
        island.smartRestoreState(true);
    }
    onNotificationDismissRequested: function(id) {
        host.dismissNotification(id);
    }
    onNotificationActionTriggered: function(id, actionKey) {
        host.activateNotification(id, actionKey);
        island.smartRestoreState();
    }
    onCloseRequested: island.smartRestoreState()
}
