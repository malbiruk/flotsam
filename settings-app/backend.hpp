#pragma once

#include <QFileSystemWatcher>
#include <QJsonObject>
#include <QObject>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariantMap>
#include <QVariantList>

#include <unordered_map>

struct QStringHash {
    std::size_t operator()(const QString &key) const noexcept;
};

using UserConfigMap = std::unordered_map<QString, QVariant, QStringHash>;

class Backend final : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString configDir READ configDir CONSTANT)
    Q_PROPERTY(QString homeDirectory READ homeDirectory CONSTANT)
    Q_PROPERTY(QString errorString READ errorString NOTIFY errorStringChanged)
    Q_PROPERTY(QVariantMap userConfig READ userConfig NOTIFY userConfigChanged)
    Q_PROPERTY(QString colorScheme READ colorScheme WRITE setColorScheme NOTIFY colorSchemeChanged)
    // power-profiles-daemon or tuned-ppd runs or can be started on the system bus. Looked up
    // once; the change signal comes when the lookup is done.
    Q_PROPERTY(bool hasPowerProfiles READ hasPowerProfiles NOTIFY hasPowerProfilesChanged)
    Q_PROPERTY(QStringList installedFontFamilies READ installedFontFamilies CONSTANT)
    Q_PROPERTY(QString shippedTextFamily READ shippedTextFamily CONSTANT)

public:
    explicit Backend(const QStringList &installedFontFamilies = {}, QObject *parent = nullptr);

    // The system's font families, without the generic ones. Call it before the app loads fonts of its own.
    static QStringList systemFontFamilies();
    // Fontconfig's and Qt's names for a default font, such as "sans-serif" and "Sans Serif", in any case.
    static const QStringList &genericFontFamilies();

    QString configDir() const;
    QString homeDirectory() const;
    QString errorString() const;
    QVariantMap userConfig() const;
    QString colorScheme() const;

    Q_INVOKABLE bool save(const QVariantMap &changes, const QStringList &removedKeys = QStringList());
    // Re-reads userconfig.json (also done on every change to it).
    Q_INVOKABLE void reload();
    Q_INVOKABLE void setColorScheme(const QString &colorScheme);
    Q_INVOKABLE bool copyToClipboard(const QString &text);
    bool hasPowerProfiles() const;
    Q_INVOKABLE bool hasTlp() const;
    Q_INVOKABLE QString detectedPowerProfileDriver() const;
    QStringList installedFontFamilies() const;
    QString shippedTextFamily() const;
    // Also true for the generic names.
    Q_INVOKABLE bool fontInstalled(const QString &family) const;

signals:
    void errorStringChanged();
    void colorSchemeChanged();
    void userConfigChanged();
    void hasPowerProfilesChanged();

private:
    void findPowerProfiles(const QString &busMethod);
    void load();
    bool readUserConfigObject(QJsonObject &object);
    void setErrorString(const QString &errorString, bool writeFailed = false);
    QVariantMap toVariantMap() const;
    void setUserConfig(const QVariantMap &userConfig);

    QString m_userConfigPath;
    QString m_errorString;
    bool m_writeFailed = false;
    QString m_colorScheme;
    UserConfigMap m_userConfig;
    QFileSystemWatcher m_watcher;
    QTimer m_reloadTimer;
    bool m_hasPowerProfiles = false;
    QStringList m_installedFontFamilies;
};
