#include "UserConfigBackend.h"
#include "../common/ConfigDir.h"
#include "../common/JsonComments.h"
#include "../common/ProfilePicture.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QJsonParseError>
#include <QJsonValue>
#include <QSet>
#include <QUrl>
#include <QVariant>
#include <Qt>

#include <algorithm>
#include <cmath>

namespace {
// A command line split like a POSIX shell would, without running one: words separated by
// whitespace, '…' taken literally, "…" with \" \\ \$ \` escapes, a backslash outside quotes
// escaping the next character, and an unquoted leading ~ or ~/ in any word meaning the home
// directory. Nothing is expanded or substituted otherwise. An unterminated quote gives no command.
QStringList commandArguments(const QString &command)
{
    QStringList arguments;
    QString word;
    bool inWord = false;
    bool tildeCandidate = false;
    enum { Plain, Single, Double } quote = Plain;
    const auto finishWord = [&]() {
        if (!inWord)
            return;
        if (tildeCandidate && (word == QLatin1String("~") || word.startsWith(QLatin1String("~/"))))
            word.replace(0, 1, QDir::homePath());
        arguments << word;
        word.clear();
        inWord = false;
        tildeCandidate = false;
    };

    for (qsizetype i = 0; i < command.size(); ++i) {
        const QChar c = command.at(i);
        if (quote == Single) {
            if (c == QLatin1Char('\''))
                quote = Plain;
            else
                word += c;
            continue;
        }
        if (quote == Double) {
            if (c == QLatin1Char('"')) {
                quote = Plain;
            } else if (c == QLatin1Char('\\') && i + 1 < command.size()
                       && QStringLiteral("\"\\$`").contains(command.at(i + 1))) {
                word += command.at(++i);
            } else {
                word += c;
            }
            continue;
        }
        if (c.isSpace()) {
            finishWord();
            continue;
        }
        if (!inWord) {
            inWord = true;
            tildeCandidate = c == QLatin1Char('~');
        }
        if (c == QLatin1Char('\'')) {
            quote = Single;
        } else if (c == QLatin1Char('"')) {
            quote = Double;
        } else if (c == QLatin1Char('\\')) {
            if (i + 1 < command.size())
                word += command.at(++i);
        } else {
            word += c;
        }
    }
    if (quote != Plain)
        return {};
    finishWord();
    return arguments;
}

QString jsonString(const QJsonObject &object, QLatin1String key, const QString &fallback)
{
    const QJsonValue value = object.value(key);
    return value.isString() && !value.toString().isEmpty() ? value.toString() : fallback;
}

int jsonInt(const QJsonObject &object, QLatin1String key, int fallback)
{
    const QJsonValue value = object.value(key);
    if (!value.isDouble())
        return fallback;

    const double number = value.toDouble();
    return std::isfinite(number) ? qRound(number) : fallback;
}

int jsonBoundedInt(const QJsonObject &object, QLatin1String key, int fallback, int minimum, int maximum)
{
    return std::clamp(jsonInt(object, key, fallback), minimum, maximum);
}

// A click action: missing uses the button's default; empty means none, and so does the old
// toggleExpandedPlayer (the music section opens the player now).
QString clickAction(const QJsonObject &object, QLatin1String key, const QString &fallback)
{
    const QJsonValue value = object.value(key);
    const QString action = (value.isString() ? value.toString() : fallback).trimmed();
    return action.isEmpty() || action == QLatin1String("toggleExpandedPlayer") ? QStringLiteral("none") : action;
}

double jsonDouble(const QJsonObject &object, QLatin1String key, double fallback)
{
    const QJsonValue value = object.value(key);
    if (!value.isDouble())
        return fallback;

    const double number = value.toDouble();
    return std::isfinite(number) ? number : fallback;
}

bool jsonBool(const QJsonObject &object, QLatin1String key, bool fallback)
{
    const QJsonValue value = object.value(key);
    return value.isBool() ? value.toBool() : fallback;
}

QString autoHideMode(const QJsonValue &value)
{
    const QString text = value.toString();
    if (value == QJsonValue(true) || text == QLatin1String("true") || text == QLatin1String("always"))
        return QStringLiteral("always");
    if (value == QJsonValue(false) || text == QLatin1String("false") || text == QLatin1String("never"))
        return QStringLiteral("never");
    return QStringLiteral("smart");
}

// The non-empty strings of an array; anything else is skipped.
QStringList jsonStringList(const QJsonObject &object, QLatin1String key)
{
    QStringList strings;
    const QJsonArray array = object.value(key).toArray();
    for (const QJsonValue &value : array) {
        const QString string = value.toString().trimmed();
        if (!string.isEmpty())
            strings.append(string);
    }
    return strings;
}

template<typename Owner, typename T, typename Signal>
void updateField(Owner *owner, T &field, T nextValue, Signal signal)
{
    if (field == nextValue)
        return;

    field = std::move(nextValue);
    emit(owner->*signal)();
}
}

UserConfigBackend::UserConfigBackend(QObject *parent)
    : QObject(parent)
    , m_userConfigPath(ConfigDir::path() + QStringLiteral("/userconfig.json"))
{
    m_reloadTimer.setSingleShot(true);
    m_reloadTimer.setInterval(50);

    connect(&m_reloadTimer, &QTimer::timeout, this, &UserConfigBackend::loadConfig);
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, &UserConfigBackend::scheduleReload);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, &UserConfigBackend::scheduleReload);

    loadConfig();
}

QString UserConfigBackend::userConfigPath() const
{
    return m_userConfigPath;
}

QString UserConfigBackend::configDir() const
{
    return QFileInfo(m_userConfigPath).absolutePath();
}

QVariantMap UserConfigBackend::readUpdateRecord()
{
    return ConfigDir::readUpdateRecord();
}

void UserConfigBackend::markPasswordNoticeShown()
{
    ConfigDir::markPasswordNoticeShown();
}

void UserConfigBackend::removeUpdateRecord()
{
    ConfigDir::removeUpdateRecord();
}

QString UserConfigBackend::configError() const
{
    return m_configError;
}














QString UserConfigBackend::textFontFamily() const
{
    return m_textFontFamily;
}

QString UserConfigBackend::heroFontFamily() const
{
    return m_heroFontFamily;
}

QString UserConfigBackend::timeFontFamily() const
{
    return m_timeFontFamily;
}

QString UserConfigBackend::clockFormat() const
{
    return m_clockFormat;
}

bool UserConfigBackend::clockSecondsEnabled() const
{
    return m_clockSecondsEnabled;
}

QString UserConfigBackend::tlpPermissionMode() const
{
    return m_tlpPermissionMode;
}

QString UserConfigBackend::powerProfileDriver() const
{
    return m_powerProfileDriver;
}


int UserConfigBackend::dynamicIslandPrimaryButton() const
{
    return m_dynamicIslandPrimaryButton;
}

QString UserConfigBackend::dynamicIslandPrimaryAction() const
{
    return m_dynamicIslandPrimaryAction;
}

int UserConfigBackend::dynamicIslandSecondaryButton() const
{
    return m_dynamicIslandSecondaryButton;
}

QString UserConfigBackend::dynamicIslandSecondaryAction() const
{
    return m_dynamicIslandSecondaryAction;
}

int UserConfigBackend::dynamicIslandMiddleButton() const
{
    return m_dynamicIslandMiddleButton;
}

QString UserConfigBackend::dynamicIslandMiddleAction() const
{
    return m_dynamicIslandMiddleAction;
}

int UserConfigBackend::hoverExpandAction() const
{
    return m_hoverExpandAction;
}

QString UserConfigBackend::islandAutoHideMode() const
{
    return m_islandAutoHideMode;
}


// Island battery section: "low" (only below islandBatteryThreshold, charging or not), "always"
// or "never".
QString UserConfigBackend::islandBatteryMode() const
{
    return m_islandBatteryMode;
}

int UserConfigBackend::islandBatteryThreshold() const
{
    return m_islandBatteryThreshold;
}

bool UserConfigBackend::islandAutoHideKeepActivities() const
{
    return m_islandAutoHideKeepActivities;
}

bool UserConfigBackend::islandAboveFullscreen() const
{
    return m_islandAboveFullscreen;
}

QStringList UserConfigBackend::islandOutputs() const
{
    return m_islandOutputs;
}

QString UserConfigBackend::islandEdge() const
{
    return m_islandEdge;
}

int UserConfigBackend::notificationTimeout() const
{
    return m_notificationTimeout;
}

int UserConfigBackend::notificationTimeoutLow() const
{
    return m_notificationTimeoutLow;
}

// Command implementing `toggle` and `status` (prints "on"/"off") for idle inhibition;
// empty hides the control.
QStringList UserConfigBackend::idleInhibitCommand() const
{
    return m_idleInhibitCommand;
}

// Screen locker run by the power menu's Lock; empty picks an installed one.
QStringList UserConfigBackend::lockCommand() const
{
    return m_lockCommand;
}

int UserConfigBackend::islandAutoHideDelayMs() const
{
    return m_islandAutoHideDelayMs;
}


int UserConfigBackend::islandWidth() const
{
    return m_islandWidth;
}

int UserConfigBackend::islandBackgroundOpacity() const
{
    return m_islandBackgroundOpacity;
}

bool UserConfigBackend::islandBlurEnabled() const
{
    return m_islandBlurEnabled;
}

int UserConfigBackend::islandHeight() const
{
    return m_islandHeight;
}

int UserConfigBackend::islandExclusiveZone() const
{
    return m_islandExclusiveZone;
}

int UserConfigBackend::islandTopMargin() const
{
    return m_islandTopMargin;
}

int UserConfigBackend::islandPositionX() const
{
    return m_islandPositionX;
}

int UserConfigBackend::bodyFontSize() const
{
    return m_bodyFontSize;
}

bool UserConfigBackend::lyricsEnabled() const
{
    return m_lyricsEnabled;
}

bool UserConfigBackend::weatherEnabled() const
{
    return m_weatherEnabled;
}

QString UserConfigBackend::weatherLocation() const
{
    return m_weatherLocation;
}

QString UserConfigBackend::weatherUnits() const
{
    return m_weatherUnits;
}

int UserConfigBackend::weatherRefreshInterval() const
{
    return m_weatherRefreshInterval;
}

bool UserConfigBackend::colorPaletteEnabled() const
{
    return m_colorPaletteEnabled;
}

QString UserConfigBackend::colorsFilePath() const
{
    return m_colorsFilePath;
}

bool UserConfigBackend::marqueeTrackTitleEnabled() const
{
    return m_marqueeTrackTitleEnabled;
}

bool UserConfigBackend::privacyCameraBubbleEnabled() const
{
    return m_privacyCameraBubbleEnabled;
}

bool UserConfigBackend::privacyMicBubbleEnabled() const
{
    return m_privacyMicBubbleEnabled;
}

bool UserConfigBackend::clipboardHistoryEnabled() const
{
    return m_clipboardHistoryEnabled;
}

QString UserConfigBackend::avatarPath() const
{
    return m_avatarPath;
}

void UserConfigBackend::setAvatarPath(const QString &path)
{
    QString clean = path.trimmed();
    if (clean.startsWith(QLatin1String("file://"))) {
        clean = QUrl(clean).toLocalFile();
    }
    if (clean.startsWith(QLatin1String("~"))) {
        clean.replace(0, 1, QDir::homePath());
    }
    if (m_avatarPath == clean)
        return;

    m_avatarPath = clean;
    emit avatarPathChanged();

    // Persist to userconfig.json
    writeConfigValue(QStringLiteral("avatarPath"), clean.isEmpty() ? QJsonValue(QJsonValue::Undefined) : QJsonValue(clean));
}

bool UserConfigBackend::doNotDisturb() const { return m_doNotDisturb; }
void UserConfigBackend::setDoNotDisturb(bool enabled)
{
    if (m_doNotDisturb == enabled) return;
    m_doNotDisturb = enabled;
    emit doNotDisturbChanged();
    writeConfigValue(QStringLiteral("doNotDisturb"), enabled);
}

int UserConfigBackend::mouseButton(const QVariant &button) const
{
    bool ok = false;
    const int numericButton = button.toInt(&ok);
    if (!ok)
        return Qt::NoButton;

    switch (numericButton) {
    case 1:
        return Qt::LeftButton;
    case 2:
        return Qt::MiddleButton;
    case 3:
        return Qt::RightButton;
    default:
        return numericButton;
    }
}

int UserConfigBackend::mouseButtonsMask(const QVariant &buttons) const
{
    if (!buttons.isValid() || buttons.isNull())
        return Qt::NoButton;

    if (buttons.canConvert<QVariantList>()) {
        int mask = Qt::NoButton;
        const QVariantList buttonList = buttons.toList();
        for (const QVariant &button : buttonList)
            mask |= mouseButton(button);
        return mask;
    }

    return mouseButton(buttons);
}

void UserConfigBackend::reload()
{
    loadConfig();
}

void UserConfigBackend::scheduleReload()
{
    if (!m_reloadTimer.isActive())
        m_reloadTimer.start();
}

// Persist one key: read the current file (comments allowed, like loadConfig), change the key
// (an undefined value removes it) and write atomically. The file is re-serialised, so comments
// in it are not kept. An unreadable or invalid file is never overwritten; the change then only
// lives in memory.
bool UserConfigBackend::writeConfigValue(const QString &key, const QJsonValue &value)
{
    QJsonObject object;
    QFile current(m_userConfigPath);
    if (current.exists()) {
        if (!current.open(QIODevice::ReadOnly)) {
            qWarning().noquote() << QStringLiteral("[UserConfig] Not saving \"%1\": cannot read %2 (%3)")
                .arg(key, m_userConfigPath, current.errorString());
            return false;
        }
        const QByteArray bytes = current.readAll();
        current.close();
        if (!bytes.trimmed().isEmpty()) {
            QJsonParseError error;
            const QJsonDocument document = QJsonDocument::fromJson(JsonComments::strip(bytes), &error);
            if (error.error != QJsonParseError::NoError || !document.isObject()) {
                qWarning().noquote() << QStringLiteral("[UserConfig] Not saving \"%1\": %2 is not a valid JSON object")
                    .arg(key, m_userConfigPath);
                return false;
            }
            object = document.object();
        }
    }

    if (value.isUndefined())
        object.remove(key);
    else
        object.insert(key, value);

    QDir().mkpath(QFileInfo(m_userConfigPath).absolutePath());
    QSaveFile file(m_userConfigPath);
    if (!file.open(QIODevice::WriteOnly)
            || file.write(QJsonDocument(object).toJson(QJsonDocument::Indented)) < 0
            || !file.commit()) {
        qWarning().noquote() << QStringLiteral("[UserConfig] Could not save \"%1\" to %2: %3")
            .arg(key, m_userConfigPath, file.errorString());
        return false;
    }
    return true;
}

void UserConfigBackend::loadConfig()
{
    updateWatchedPaths();

    QJsonObject configObject;
    QString nextConfigError;

    QFile configFile(m_userConfigPath);
    if (configFile.exists()) {
        if (!configFile.open(QIODevice::ReadOnly)) {
            nextConfigError = QStringLiteral("Could not read %1: %2").arg(m_userConfigPath, configFile.errorString());
        } else {
            const QByteArray configBytes = configFile.readAll();
            if (!configBytes.trimmed().isEmpty()) {
                const QByteArray strippedBytes = JsonComments::strip(configBytes);
                QJsonParseError parseError;
                const QJsonDocument document = QJsonDocument::fromJson(strippedBytes, &parseError);
                if (parseError.error != QJsonParseError::NoError) {
                    nextConfigError = QStringLiteral("Invalid JSON in %1 at offset %2: %3")
                        .arg(m_userConfigPath)
                        .arg(parseError.offset)
                        .arg(parseError.errorString());
                } else if (!document.isObject()) {
                    nextConfigError = QStringLiteral("Invalid JSON in %1: root value must be an object").arg(m_userConfigPath);
                } else {
                    configObject = document.object();
                }
            }
        }
    }

    updateField(this, m_configError, nextConfigError, &UserConfigBackend::configErrorChanged);
    // A broken file must not reset everything to defaults; keep the last good values.
    if (!nextConfigError.isEmpty())
        return;

    updateField(this, m_textFontFamily, jsonString(configObject, QLatin1String("textFontFamily"), ShippedFonts::textFamily()), &UserConfigBackend::textFontFamilyChanged);
    updateField(this, m_heroFontFamily, jsonString(configObject, QLatin1String("heroFontFamily"), ShippedFonts::textFamily()), &UserConfigBackend::heroFontFamilyChanged);
    updateField(this, m_timeFontFamily, jsonString(configObject, QLatin1String("timeFontFamily"), ShippedFonts::textFamily()), &UserConfigBackend::timeFontFamilyChanged);
    const QString configuredClockFormat = jsonString(configObject, QLatin1String("clockFormat"), QStringLiteral("24"));
    updateField(this, m_clockFormat, configuredClockFormat == QLatin1String("12") ? QStringLiteral("12") : QStringLiteral("24"), &UserConfigBackend::clockFormatChanged);
    updateField(this, m_clockSecondsEnabled, jsonBool(configObject, QLatin1String("clockSecondsEnabled"), false), &UserConfigBackend::clockSecondsEnabledChanged);
    updateField(this, m_tlpPermissionMode, jsonString(configObject, QLatin1String("tlpPermissionMode"), QStringLiteral("skip")), &UserConfigBackend::tlpPermissionModeChanged);
    updateField(this, m_powerProfileDriver, jsonString(configObject, QLatin1String("powerProfileDriver"), QStringLiteral("auto")), &UserConfigBackend::powerProfileDriverChanged);
    updateField(this, m_dynamicIslandPrimaryButton, jsonInt(configObject, QLatin1String("dynamicIslandPrimaryButton"), 1), &UserConfigBackend::dynamicIslandPrimaryButtonChanged);
    // The expanded player is no longer a click action: missing or legacy values mean "none".
    updateField(this, m_dynamicIslandPrimaryAction,
                clickAction(configObject, QLatin1String("dynamicIslandPrimaryAction"), QStringLiteral("toggleControlCenter")),
                &UserConfigBackend::dynamicIslandPrimaryActionChanged);
    updateField(this, m_dynamicIslandSecondaryButton, jsonInt(configObject, QLatin1String("dynamicIslandSecondaryButton"), 3), &UserConfigBackend::dynamicIslandSecondaryButtonChanged);
    const QString batteryMode = jsonString(configObject, QLatin1String("islandBatteryMode"), QStringLiteral("low")).trimmed().toLower();
    updateField(this, m_islandBatteryMode,
                (batteryMode == QLatin1String("always") || batteryMode == QLatin1String("never")) ? batteryMode : QStringLiteral("low"),
                &UserConfigBackend::islandBatteryModeChanged);
    updateField(this, m_islandBatteryThreshold, jsonBoundedInt(configObject, QLatin1String("islandBatteryThreshold"), 40, 5, 100), &UserConfigBackend::islandBatteryThresholdChanged);
    updateField(this, m_islandAutoHideKeepActivities, jsonBool(configObject, QLatin1String("islandAutoHideKeepActivities"), false), &UserConfigBackend::islandAutoHideKeepActivitiesChanged);
    updateField(this, m_islandAboveFullscreen, jsonBool(configObject, QLatin1String("islandAboveFullscreen"), false), &UserConfigBackend::islandAboveFullscreenChanged);
    updateField(this, m_islandOutputs, jsonStringList(configObject, QLatin1String("islandOutputs")), &UserConfigBackend::islandOutputsChanged);
    updateField(this, m_islandEdge,
                jsonString(configObject, QLatin1String("islandEdge"), QString()).trimmed().toLower() == QLatin1String("bottom")
                    ? QStringLiteral("bottom")
                    : QStringLiteral("top"),
                &UserConfigBackend::islandEdgeChanged);
    updateField(this, m_notificationTimeout, jsonBoundedInt(configObject, QLatin1String("notificationTimeout"), 8, 1, 600), &UserConfigBackend::notificationTimeoutChanged);
    updateField(this, m_notificationTimeoutLow, jsonBoundedInt(configObject, QLatin1String("notificationTimeoutLow"), 5, 1, 600), &UserConfigBackend::notificationTimeoutLowChanged);
    updateField(this, m_idleInhibitCommand,
                commandArguments(jsonString(configObject, QLatin1String("idleInhibitCommand"), QString())),
                &UserConfigBackend::idleInhibitCommandChanged);
    updateField(this, m_lockCommand,
                commandArguments(jsonString(configObject, QLatin1String("lockCommand"), QString())),
                &UserConfigBackend::lockCommandChanged);
    updateField(this, m_dynamicIslandSecondaryAction, clickAction(configObject, QLatin1String("dynamicIslandSecondaryAction"), QStringLiteral("toggleGlance")), &UserConfigBackend::dynamicIslandSecondaryActionChanged);
    updateField(this, m_dynamicIslandMiddleButton, jsonInt(configObject, QLatin1String("dynamicIslandMiddleButton"), 2), &UserConfigBackend::dynamicIslandMiddleButtonChanged);
    updateField(this, m_dynamicIslandMiddleAction, clickAction(configObject, QLatin1String("dynamicIslandMiddleAction"), QStringLiteral("toggleClipboard")), &UserConfigBackend::dynamicIslandMiddleActionChanged);
    // Hover opens only the control center (2); anything else, including the old 1 (expanded
    // player), means off.
    updateField(this, m_hoverExpandAction,
                jsonInt(configObject, QLatin1String("hoverExpandAction"), 0) == 2 ? 2 : 0,
                &UserConfigBackend::hoverExpandActionChanged);
    updateField(this, m_islandAutoHideMode, autoHideMode(configObject.value(QLatin1String("islandAutoHideEnabled"))), &UserConfigBackend::islandAutoHideModeChanged);
    updateField(this, m_islandAutoHideDelayMs, jsonBoundedInt(configObject, QLatin1String("islandAutoHideDelayMs"), 1000, 100, 10000), &UserConfigBackend::islandAutoHideDelayMsChanged);
    updateField(this, m_islandWidth, jsonBoundedInt(configObject, QLatin1String("islandWidth"), 80, 1, 1000), &UserConfigBackend::islandWidthChanged);
    updateField(this, m_islandBackgroundOpacity, jsonBoundedInt(configObject, QLatin1String("islandBackgroundOpacity"), 70, 0, 100), &UserConfigBackend::islandBackgroundOpacityChanged);
    updateField(this, m_islandBlurEnabled, jsonBool(configObject, QLatin1String("islandBlurEnabled"), true), &UserConfigBackend::islandBlurEnabledChanged);
    updateField(this, m_islandHeight, jsonBoundedInt(configObject, QLatin1String("islandHeight"), 32, 1, 1000), &UserConfigBackend::islandHeightChanged);
    updateField(this, m_islandExclusiveZone, jsonBoundedInt(configObject, QLatin1String("islandExclusiveZone"), 39, 0, 1000), &UserConfigBackend::islandExclusiveZoneChanged);
    updateField(this, m_islandTopMargin, jsonBoundedInt(configObject, QLatin1String("islandTopMargin"), 4, 0, 1000), &UserConfigBackend::islandTopMarginChanged);
    updateField(this, m_islandPositionX, jsonBoundedInt(configObject, QLatin1String("islandPositionX"), 50, 0, 100), &UserConfigBackend::islandPositionXChanged);
    updateField(this, m_bodyFontSize, jsonInt(configObject, QLatin1String("bodyFontSize"), 14), &UserConfigBackend::bodyFontSizeChanged);
    updateField(this, m_lyricsEnabled, jsonBool(configObject, QLatin1String("lyricsEnabled"), false), &UserConfigBackend::lyricsEnabledChanged);
    updateField(this, m_weatherEnabled, jsonBool(configObject, QLatin1String("weatherEnabled"), false), &UserConfigBackend::weatherEnabledChanged);
    updateField(this, m_weatherLocation, jsonString(configObject, QLatin1String("weatherLocation"), QString()), &UserConfigBackend::weatherLocationChanged);
    updateField(this, m_weatherUnits, jsonString(configObject, QLatin1String("weatherUnits"), QStringLiteral("metric")), &UserConfigBackend::weatherUnitsChanged);
    updateField(this, m_weatherRefreshInterval, jsonBoundedInt(configObject, QLatin1String("weatherRefreshInterval"), 1800000, 60000, 86400000), &UserConfigBackend::weatherRefreshIntervalChanged);
    updateField(this, m_colorPaletteEnabled, jsonBool(configObject, QLatin1String("colorPaletteEnabled"), true), &UserConfigBackend::colorPaletteEnabledChanged);
    updateField(this, m_colorsFilePath, jsonString(configObject, QLatin1String("colorsFilePath"), QString()), &UserConfigBackend::colorsFilePathChanged);
    updateField(this, m_marqueeTrackTitleEnabled, jsonBool(configObject, QLatin1String("marqueeTrackTitleEnabled"), true), &UserConfigBackend::marqueeTrackTitleEnabledChanged);
    updateField(this, m_privacyCameraBubbleEnabled, jsonBool(configObject, QLatin1String("privacyCameraBubbleEnabled"), true), &UserConfigBackend::privacyCameraBubbleEnabledChanged);
    updateField(this, m_privacyMicBubbleEnabled, jsonBool(configObject, QLatin1String("privacyMicBubbleEnabled"), true), &UserConfigBackend::privacyMicBubbleEnabledChanged);
    updateField(this, m_clipboardHistoryEnabled, jsonBool(configObject, QLatin1String("clipboardHistoryEnabled"), true), &UserConfigBackend::clipboardHistoryEnabledChanged);

    QString nextAvatarPath = jsonString(configObject, QLatin1String("avatarPath"), jsonString(configObject, QLatin1String("displayPicture"), QString())).trimmed();
    const QString home = QDir::homePath();
    if (nextAvatarPath.startsWith(QLatin1String("~"))) {
        nextAvatarPath.replace(0, 1, home);
    }
    if (nextAvatarPath.startsWith(QLatin1String("file://"))) {
        nextAvatarPath = QUrl(nextAvatarPath).toLocalFile();
    }
    if (!nextAvatarPath.isEmpty() && !QFileInfo::exists(nextAvatarPath)) {
        nextAvatarPath.clear();
    }
    if (nextAvatarPath.isEmpty()) {
        // Check ChillPill-Shell config for fallback
        QFile cpFile(home + QStringLiteral("/.config/chillpill-shell/config.jsonc"));
        if (cpFile.open(QIODevice::ReadOnly | QIODevice::Text)) {
            const QJsonDocument cpDoc = QJsonDocument::fromJson(JsonComments::strip(cpFile.readAll()));
            if (cpDoc.isObject()) {
                QString cpPic = cpDoc.object().value(QStringLiteral("displayPicture")).toString().trimmed();
                if (!cpPic.isEmpty()) {
                    if (cpPic.startsWith(QLatin1String("~"))) {
                        cpPic.replace(0, 1, home);
                    }
                    if (cpPic.startsWith(QLatin1String("file://"))) {
                        cpPic = QUrl(cpPic).toLocalFile();
                    }
                    if (QFileInfo::exists(cpPic)) {
                        nextAvatarPath = cpPic;
                    }
                }
            }
        }
    }
    if (nextAvatarPath.isEmpty())
        nextAvatarPath = ProfilePicture::find(configDir());
    updateField(this, m_avatarPath, nextAvatarPath, &UserConfigBackend::avatarPathChanged);

    updateField(this, m_doNotDisturb, jsonBool(configObject, QLatin1String("doNotDisturb"), false), &UserConfigBackend::doNotDisturbChanged);

    updateWatchedPaths();
}

void UserConfigBackend::updateWatchedPaths()
{
    const QString configDirectory = QFileInfo(m_userConfigPath).absolutePath();
    const QString configParentDirectory = QFileInfo(configDirectory).absolutePath();
    const QSet<QString> wantedFiles = QFileInfo::exists(m_userConfigPath)
        ? QSet<QString>{m_userConfigPath}
        : QSet<QString>{};
    QSet<QString> wantedDirectories;
    if (QFileInfo::exists(configParentDirectory))
        wantedDirectories.insert(configParentDirectory);
    if (QFileInfo::exists(configDirectory))
        wantedDirectories.insert(configDirectory);

    const QStringList currentFiles = m_watcher.files();
    for (const QString &path : currentFiles) {
        if (!wantedFiles.contains(path))
            m_watcher.removePath(path);
    }

    const QStringList currentDirectories = m_watcher.directories();
    for (const QString &path : currentDirectories) {
        if (!wantedDirectories.contains(path))
            m_watcher.removePath(path);
    }

    for (const QString &path : wantedFiles) {
        if (!m_watcher.files().contains(path))
            m_watcher.addPath(path);
    }

    for (const QString &path : wantedDirectories) {
        if (!m_watcher.directories().contains(path))
            m_watcher.addPath(path);
    }
}

