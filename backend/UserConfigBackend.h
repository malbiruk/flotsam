#pragma once

#include "../common/ShippedFonts.h"

#include <QFileSystemWatcher>
#include <QJsonValue>
#include <QObject>
#include <QTimer>
#include <QVariantMap>
#include <QtQml/qqml.h>

class UserConfigBackend final : public QObject {
    Q_OBJECT
    QML_NAMED_ELEMENT(UserConfig)
    QML_SINGLETON

    Q_PROPERTY(QString userConfigPath READ userConfigPath CONSTANT FINAL)
    Q_PROPERTY(QString configDir READ configDir CONSTANT FINAL)
    Q_PROPERTY(QString configError READ configError NOTIFY configErrorChanged FINAL)

    Q_PROPERTY(QString textFontFamily READ textFontFamily NOTIFY textFontFamilyChanged FINAL)
    Q_PROPERTY(QString heroFontFamily READ heroFontFamily NOTIFY heroFontFamilyChanged FINAL)
    Q_PROPERTY(QString timeFontFamily READ timeFontFamily NOTIFY timeFontFamilyChanged FINAL)
    Q_PROPERTY(QString clockFormat READ clockFormat NOTIFY clockFormatChanged FINAL)
    Q_PROPERTY(bool clockSecondsEnabled READ clockSecondsEnabled NOTIFY clockSecondsEnabledChanged FINAL)
    Q_PROPERTY(QString tlpPermissionMode READ tlpPermissionMode NOTIFY tlpPermissionModeChanged FINAL)
    Q_PROPERTY(QString powerProfileDriver READ powerProfileDriver NOTIFY powerProfileDriverChanged FINAL)


    Q_PROPERTY(int dynamicIslandPrimaryButton READ dynamicIslandPrimaryButton NOTIFY dynamicIslandPrimaryButtonChanged FINAL)
    Q_PROPERTY(QString dynamicIslandPrimaryAction READ dynamicIslandPrimaryAction NOTIFY dynamicIslandPrimaryActionChanged FINAL)
    Q_PROPERTY(int dynamicIslandSecondaryButton READ dynamicIslandSecondaryButton NOTIFY dynamicIslandSecondaryButtonChanged FINAL)
    Q_PROPERTY(QString dynamicIslandSecondaryAction READ dynamicIslandSecondaryAction NOTIFY dynamicIslandSecondaryActionChanged FINAL)
    Q_PROPERTY(int dynamicIslandMiddleButton READ dynamicIslandMiddleButton NOTIFY dynamicIslandMiddleButtonChanged FINAL)
    Q_PROPERTY(QString dynamicIslandMiddleAction READ dynamicIslandMiddleAction NOTIFY dynamicIslandMiddleActionChanged FINAL)
    Q_PROPERTY(int hoverExpandAction READ hoverExpandAction NOTIFY hoverExpandActionChanged FINAL)
    // From islandAutoHideEnabled: "always", "never", or "smart", hidden while a window covers it.
    Q_PROPERTY(QString islandAutoHideMode READ islandAutoHideMode NOTIFY islandAutoHideModeChanged FINAL)
    Q_PROPERTY(int islandAutoHideDelayMs READ islandAutoHideDelayMs NOTIFY islandAutoHideDelayMsChanged FINAL)
    Q_PROPERTY(QString islandBatteryMode READ islandBatteryMode NOTIFY islandBatteryModeChanged FINAL)
    Q_PROPERTY(int islandBatteryThreshold READ islandBatteryThreshold NOTIFY islandBatteryThresholdChanged FINAL)
    Q_PROPERTY(bool islandAutoHideKeepActivities READ islandAutoHideKeepActivities NOTIFY islandAutoHideKeepActivitiesChanged FINAL)
    Q_PROPERTY(bool islandAboveFullscreen READ islandAboveFullscreen NOTIFY islandAboveFullscreenChanged FINAL)
    // Output names that get an island; empty means every output.
    Q_PROPERTY(QStringList islandOutputs READ islandOutputs NOTIFY islandOutputsChanged FINAL)
    // Popup timeouts in seconds for normal and low urgency (critical popups stay until dismissed).
    // Screen edge the island lives on: "top" or "bottom" (anything else is "top").
    Q_PROPERTY(QString islandEdge READ islandEdge NOTIFY islandEdgeChanged FINAL)
    Q_PROPERTY(int notificationTimeout READ notificationTimeout NOTIFY notificationTimeoutChanged FINAL)
    Q_PROPERTY(int notificationTimeoutLow READ notificationTimeoutLow NOTIFY notificationTimeoutLowChanged FINAL)
    Q_PROPERTY(QStringList idleInhibitCommand READ idleInhibitCommand NOTIFY idleInhibitCommandChanged FINAL)
    Q_PROPERTY(QStringList lockCommand READ lockCommand NOTIFY lockCommandChanged FINAL)

    Q_PROPERTY(int islandWidth READ islandWidth NOTIFY islandWidthChanged FINAL)
    Q_PROPERTY(int islandHeight READ islandHeight NOTIFY islandHeightChanged FINAL)
    Q_PROPERTY(int islandExclusiveZone READ islandExclusiveZone NOTIFY islandExclusiveZoneChanged FINAL)
    Q_PROPERTY(int islandTopMargin READ islandTopMargin NOTIFY islandTopMarginChanged FINAL)
    Q_PROPERTY(int islandPositionX READ islandPositionX NOTIFY islandPositionXChanged FINAL)
    Q_PROPERTY(int islandBackgroundOpacity READ islandBackgroundOpacity NOTIFY islandBackgroundOpacityChanged FINAL)
    Q_PROPERTY(bool islandBlurEnabled READ islandBlurEnabled NOTIFY islandBlurEnabledChanged FINAL)
    Q_PROPERTY(int bodyFontSize READ bodyFontSize NOTIFY bodyFontSizeChanged FINAL)

    Q_PROPERTY(bool lyricsEnabled READ lyricsEnabled NOTIFY lyricsEnabledChanged FINAL)
    Q_PROPERTY(bool weatherEnabled READ weatherEnabled NOTIFY weatherEnabledChanged FINAL)
    Q_PROPERTY(QString weatherLocation READ weatherLocation NOTIFY weatherLocationChanged FINAL)
    Q_PROPERTY(QString weatherUnits READ weatherUnits NOTIFY weatherUnitsChanged FINAL)
    Q_PROPERTY(int weatherRefreshInterval READ weatherRefreshInterval NOTIFY weatherRefreshIntervalChanged FINAL)

    Q_PROPERTY(bool colorPaletteEnabled READ colorPaletteEnabled NOTIFY colorPaletteEnabledChanged FINAL)
    Q_PROPERTY(QString colorsFilePath READ colorsFilePath NOTIFY colorsFilePathChanged FINAL)
    Q_PROPERTY(bool marqueeTrackTitleEnabled READ marqueeTrackTitleEnabled NOTIFY marqueeTrackTitleEnabledChanged FINAL)
    Q_PROPERTY(bool privacyCameraBubbleEnabled READ privacyCameraBubbleEnabled NOTIFY privacyCameraBubbleEnabledChanged FINAL)
    Q_PROPERTY(bool privacyMicBubbleEnabled READ privacyMicBubbleEnabled NOTIFY privacyMicBubbleEnabledChanged FINAL)
    Q_PROPERTY(bool clipboardHistoryEnabled READ clipboardHistoryEnabled NOTIFY clipboardHistoryEnabledChanged FINAL)
    Q_PROPERTY(QString avatarPath READ avatarPath WRITE setAvatarPath NOTIFY avatarPathChanged FINAL)
    Q_PROPERTY(bool doNotDisturb READ doNotDisturb WRITE setDoNotDisturb NOTIFY doNotDisturbChanged FINAL)

public:
    explicit UserConfigBackend(QObject *parent = nullptr);

    QString userConfigPath() const;
    QString configDir() const;
    QString configError() const;
    QString textFontFamily() const;
    QString heroFontFamily() const;
    QString timeFontFamily() const;
    QString clockFormat() const;
    bool clockSecondsEnabled() const;
    QString tlpPermissionMode() const;
    QString powerProfileDriver() const;
    int dynamicIslandPrimaryButton() const;
    QString dynamicIslandPrimaryAction() const;
    int dynamicIslandSecondaryButton() const;
    QString dynamicIslandSecondaryAction() const;
    int dynamicIslandMiddleButton() const;
    QString dynamicIslandMiddleAction() const;
    int hoverExpandAction() const;
    QString islandBatteryMode() const;
    int islandBatteryThreshold() const;
    bool islandAutoHideKeepActivities() const;
    bool islandAboveFullscreen() const;
    QStringList islandOutputs() const;
    int notificationTimeout() const;
    QString islandEdge() const;
    int notificationTimeoutLow() const;
    QStringList idleInhibitCommand() const;
    QStringList lockCommand() const;
    QString islandAutoHideMode() const;
    int islandAutoHideDelayMs() const;
    int islandWidth() const;
    int islandHeight() const;
    int islandExclusiveZone() const;
    int islandTopMargin() const;
    int islandPositionX() const;
    int islandBackgroundOpacity() const;
    bool islandBlurEnabled() const;
    int bodyFontSize() const;
    bool lyricsEnabled() const;
    bool weatherEnabled() const;
    QString weatherLocation() const;
    QString weatherUnits() const;
    int weatherRefreshInterval() const;
    bool colorPaletteEnabled() const;
    QString colorsFilePath() const;
    bool marqueeTrackTitleEnabled() const;
    bool privacyCameraBubbleEnabled() const;
    bool privacyMicBubbleEnabled() const;
    bool clipboardHistoryEnabled() const;
    QString avatarPath() const;
    void setAvatarPath(const QString &path);
    bool doNotDisturb() const;
    void setDoNotDisturb(bool enabled);

    Q_INVOKABLE int mouseButton(const QVariant &button) const;
    Q_INVOKABLE int mouseButtonsMask(const QVariant &buttons) const;
    Q_INVOKABLE void reload();
    // What the move from Tide Island's settings did (see ConfigDir::readUpdateRecord).
    Q_INVOKABLE QVariantMap readUpdateRecord();
    Q_INVOKABLE void markPasswordNoticeShown();
    Q_INVOKABLE void removeUpdateRecord();

signals:
    void configErrorChanged();
    void textFontFamilyChanged();
    void heroFontFamilyChanged();
    void timeFontFamilyChanged();
    void clockFormatChanged();
    void clockSecondsEnabledChanged();
    void tlpPermissionModeChanged();
    void powerProfileDriverChanged();
    void dynamicIslandPrimaryButtonChanged();
    void dynamicIslandPrimaryActionChanged();
    void dynamicIslandSecondaryButtonChanged();
    void dynamicIslandSecondaryActionChanged();
    void dynamicIslandMiddleButtonChanged();
    void dynamicIslandMiddleActionChanged();
    void islandBatteryModeChanged();
    void islandBatteryThresholdChanged();
    void islandAutoHideKeepActivitiesChanged();
    void islandAboveFullscreenChanged();
    void islandOutputsChanged();
    void notificationTimeoutChanged();
    void islandEdgeChanged();
    void notificationTimeoutLowChanged();
    void idleInhibitCommandChanged();
    void lockCommandChanged();
    void hoverExpandActionChanged();
    void islandAutoHideModeChanged();
    void islandAutoHideDelayMsChanged();
    void islandWidthChanged();
    void islandHeightChanged();
    void islandExclusiveZoneChanged();
    void islandTopMarginChanged();
    void islandPositionXChanged();
    void islandBackgroundOpacityChanged();
    void islandBlurEnabledChanged();
    void bodyFontSizeChanged();
    void lyricsEnabledChanged();
    void weatherEnabledChanged();
    void weatherLocationChanged();
    void weatherUnitsChanged();
    void weatherRefreshIntervalChanged();
    void colorPaletteEnabledChanged();
    void colorsFilePathChanged();
    void marqueeTrackTitleEnabledChanged();
    void privacyCameraBubbleEnabledChanged();
    void privacyMicBubbleEnabledChanged();
    void clipboardHistoryEnabledChanged();
    void avatarPathChanged();
    void doNotDisturbChanged();

private:
    void scheduleReload();
    void loadConfig();
    bool writeConfigValue(const QString &key, const QJsonValue &value);
    void updateWatchedPaths();

    QString m_userConfigPath;
    QString m_configError;
    QString m_textFontFamily = ShippedFonts::textFamily();
    QString m_heroFontFamily = ShippedFonts::textFamily();
    QString m_timeFontFamily = ShippedFonts::textFamily();
    QString m_clockFormat = QStringLiteral("24");
    bool m_clockSecondsEnabled = false;
    QString m_tlpPermissionMode = QStringLiteral("skip");
    QString m_powerProfileDriver = QStringLiteral("auto");
    int m_dynamicIslandPrimaryButton = 1;
    QString m_dynamicIslandPrimaryAction = QStringLiteral("toggleControlCenter");
    int m_dynamicIslandSecondaryButton = 3;
    QString m_dynamicIslandSecondaryAction = QStringLiteral("toggleGlance");
    int m_dynamicIslandMiddleButton = 2;
    QString m_dynamicIslandMiddleAction = QStringLiteral("toggleClipboard");
    QString m_islandBatteryMode = QStringLiteral("low");
    int m_islandBatteryThreshold = 40;
    bool m_islandAutoHideKeepActivities = false;
    bool m_islandAboveFullscreen = false;
    QStringList m_islandOutputs;
    int m_notificationTimeout = 8;
    QString m_islandEdge = QStringLiteral("top");
    int m_notificationTimeoutLow = 5;
    QStringList m_idleInhibitCommand;
    QStringList m_lockCommand;
    int m_hoverExpandAction = 0;
    QString m_islandAutoHideMode = QStringLiteral("smart");
    int m_islandAutoHideDelayMs = 1000;
    int m_islandWidth = 80;
    int m_islandBackgroundOpacity = 70;
    bool m_islandBlurEnabled = true;
    int m_islandHeight = 32;
    int m_islandExclusiveZone = 39;
    int m_islandTopMargin = 4;
    int m_islandPositionX = 50;
    int m_bodyFontSize = 14;
    bool m_lyricsEnabled = false;
    bool m_weatherEnabled = false;
    QString m_weatherLocation;
    QString m_weatherUnits = QStringLiteral("metric");
    int m_weatherRefreshInterval = 1800000;
    bool m_colorPaletteEnabled = true;
    QString m_colorsFilePath;
    bool m_marqueeTrackTitleEnabled = true;
    bool m_privacyCameraBubbleEnabled = true;
    bool m_privacyMicBubbleEnabled = true;
    bool m_clipboardHistoryEnabled = true;
    QString m_avatarPath;
    bool m_doNotDisturb = false;

    QFileSystemWatcher m_watcher;
    QTimer m_reloadTimer;
};
