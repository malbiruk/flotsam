import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import IslandBackend
import "qml/common"
import "qml/common/NotificationText.js" as NotificationText
import "qml/island"

Scope {
    id: shellRoot

    readonly property bool screenRecordingActive: SystemServices.screenRecordingActive
    readonly property bool micActive: SystemServices.micActive
    readonly property bool cameraActive: SystemServices.cameraActive
    readonly property bool privacyActive: SystemServices.privacyActive
    readonly property var activePrivacyApps: SystemServices.activePrivacyApps
    // Do-not-disturb, persisted in userconfig.json ("doNotDisturb").
    readonly property bool focusEnabled: UserConfig.doNotDisturb
    property bool shuttingDown: false
    property bool islandAutoHideRuntimeEnabled: true

    readonly property var userConfig: UserConfig
    // Using the singleton starts the tray's watcher (org.kde.StatusNotifierWatcher) at login.
    readonly property var trayItems: SystemTray.items
    readonly property string clipboardHelperScriptPath: {
        const candidate = Qt.resolvedUrl("scripts/cliphist-helper.sh").toString();
        return candidate.startsWith("file://")
            ? decodeURIComponent(candidate.substring(7))
            : "/usr/share/flotsam/scripts/cliphist-helper.sh";
    }

    // Keep clipboard history recording for the lifetime of the shell, even
    // while the clipboard panel is closed. The helper ends with the shell, also when that is killed.
    Process {
        command: ["setpriv", "--pdeathsig", "TERM", "bash", shellRoot.clipboardHelperScriptPath, "watch"]
        running: UserConfig.clipboardHistoryEnabled
    }

    WeatherService {
        id: globalWeatherService
    }
    readonly property var weatherService: globalWeatherService

    // Without voxtype this stays idle: no state file, and the audio bridge never starts.
    readonly property string voxtypeRuntimeDir: {
        const xdg = Quickshell.env("XDG_RUNTIME_DIR");
        return xdg && xdg.length > 0 ? xdg + "/voxtype" : "";
    }
    property string dictationState: "idle"
    readonly property bool dictationRecording: dictationState === "recording"
    // Mic level per column (0..1), oldest first. Kept while transcribing, cleared when the
    // next recording starts.
    readonly property int dictationColumns: 32
    readonly property int dictationColumnMs: 94
    property var dictationWaveform: new Array(dictationColumns).fill(0)
    // Bumped with every new column, so the layer restarts its scroll.
    property int dictationWaveformSerial: 0
    property real dictationColumnPeak: 0
    property bool dictationStateMissing: false
    // The session's start (epoch ms) and voxtype's limit (0 = unknown), from recording.json. The
    // start outlives the session: its outcome is matched against it.
    property real dictationStartedAtMs: 0
    property int dictationLimitSecs: 0
    property bool dictationSessionLoaded: false
    property real dictationFinalSecs: 0
    // {chars, limit} of a successful dictation while flashed; failures are left to voxtype's notifications.
    property var dictationResult: null
    // An outcome that came before voxtype went idle: {ok, chars, limit}.
    property var dictationHeldOutcome: null
    // Just after a session, while its outcome may still be on its way.
    property bool dictationGrace: false
    property real dictationOutcomeAt: 0
    property bool dictationOutcomeSeeded: false
    property bool dictationOutcomeMissing: false
    readonly property bool dictationShowing: dictationState !== "idle" || dictationResult !== null || dictationGrace

    FileView {
        id: dictationStateFile
        path: shellRoot.voxtypeRuntimeDir !== "" ? shellRoot.voxtypeRuntimeDir + "/state" : ""
        watchChanges: true
        printErrors: false

        onLoaded: {
            shellRoot.dictationStateMissing = false;
            // The daemon rewrites the file in place, so a read can land in between and see nothing.
            const word = (text() || "").trim();
            if (word === "")
                return;
            shellRoot.setDictationState(word === "recording" || word === "streaming" ? "recording"
                : word === "transcribing" ? "transcribing" : "idle");
        }
        onLoadFailed: {
            shellRoot.dictationStateMissing = true;
            shellRoot.setDictationState("idle");
        }
        onFileChanged: reload()
    }

    // The watch sees the file appear only while its folder exists: voxtype makes both when it
    // starts, so this poll is for that folder.
    Timer {
        interval: 5000
        repeat: true
        running: shellRoot.dictationStateMissing
        onTriggered: dictationStateFile.reload()
    }

    // Exists only while a session runs, so it is usually created after the last load failed.
    FileView {
        id: dictationSessionFile
        path: shellRoot.voxtypeRuntimeDir !== "" ? shellRoot.voxtypeRuntimeDir + "/recording.json" : ""
        watchChanges: true
        printErrors: false

        onLoaded: shellRoot.takeDictationSession(text())
        // Start and limit stay until the next recording: the outcome is matched against the start.
        onLoadFailed: shellRoot.dictationSessionLoaded = false
        onFileChanged: reload()
    }

    Timer {
        interval: 250
        repeat: true
        running: shellRoot.dictationRecording && !shellRoot.dictationSessionLoaded
        onTriggered: dictationSessionFile.reload()
    }

    // Rewritten as each session ends; absent until the first one does.
    FileView {
        id: dictationOutcomeFile
        path: shellRoot.voxtypeRuntimeDir !== "" ? shellRoot.voxtypeRuntimeDir + "/outcome.json" : ""
        watchChanges: true
        printErrors: false

        onLoaded: {
            shellRoot.dictationOutcomeMissing = false;
            shellRoot.takeDictationOutcome(text());
        }
        onLoadFailed: {
            shellRoot.dictationOutcomeMissing = true;
            shellRoot.dictationOutcomeSeeded = true;
        }
        onFileChanged: reload()
    }

    // Also through the grace: voxtype replaces the file, which can leave the watch on the old one.
    Timer {
        interval: 250
        repeat: true
        running: (shellRoot.dictationShowing && shellRoot.dictationOutcomeMissing) || shellRoot.dictationGrace
        onTriggered: dictationOutcomeFile.reload()
    }

    // Keeps the capsule up as voxtype goes idle, until the outcome says how the session went; with
    // no outcome (a cancel on an older daemon, a lost write) it just leaves a moment later.
    Timer {
        id: dictationGraceTimer
        interval: 800
        onTriggered: shellRoot.dictationGrace = false
    }

    Timer {
        id: dictationFlashTimer
        onTriggered: shellRoot.dictationResult = null
    }

    // Whatever keeps the capsule up after the session is set before the state turns idle, so
    // dictationShowing never dips in between (the island would start to leave and come back).
    function setDictationState(next) {
        const prev = dictationState;
        if (next === prev)
            return;
        // recording.json may be gone by the time the clock needs this.
        if (prev === "recording")
            dictationFinalSecs = Math.max(0, Date.now() - dictationStartedAtMs) / 1000;
        if (next === "idle") {
            const held = dictationHeldOutcome;
            dictationHeldOutcome = null;
            if (!held)
                startDictationGrace();
            else if (held.ok)
                showDictationResult(held.chars, held.limit);
        }
        dictationState = next;
        // Look for the outcome right away, the watch may be stale. After the assignment: read while
        // still active, it would be held past the point where held outcomes are applied.
        if (dictationGrace)
            dictationOutcomeFile.reload();
    }

    function parseDictationJson(raw) {
        try {
            const value = JSON.parse(raw || "null");
            return value && typeof value === "object" ? value : null;
        } catch (e) {
            return null;
        }
    }

    // Checked against the clock rather than the moment recording began, so a session already
    // running when the island starts is timed right too.
    function takeDictationSession(raw) {
        if (!dictationRecording)
            return;
        const session = parseDictationJson(raw);
        if (!session || !(session.started_at_ms > 0))
            return;
        const maxSecs = Number(session.max_duration_secs);
        const limit = maxSecs > 0 ? maxSecs : 0;
        const age = Date.now() - session.started_at_ms;
        if (age < 0 || age > (limit > 0 ? limit + 10 : 3600) * 1000)
            return;
        dictationStartedAtMs = session.started_at_ms;
        dictationLimitSecs = limit;
        dictationSessionLoaded = true;
    }

    // Only a fresh outcome of the session just seen counts, once. The first read (island start)
    // is whatever an earlier session left.
    function takeDictationOutcome(raw) {
        const first = !dictationOutcomeSeeded;
        dictationOutcomeSeeded = true;
        const outcome = parseDictationJson(raw);
        if (!outcome || !(outcome.at_ms > 0))
            return;
        if (first) {
            dictationOutcomeAt = outcome.at_ms;
            return;
        }
        if (outcome.at_ms === dictationOutcomeAt
                || !(outcome.session_started_at_ms > 0)
                || outcome.session_started_at_ms < dictationStartedAtMs - 2000
                || Date.now() - outcome.at_ms > 3000)
            return;
        dictationOutcomeAt = outcome.at_ms;
        const ending = { ok: outcome.outcome === "ok", chars: Number(outcome.chars) || 0, limit: !!outcome.limit_reached };
        if (dictationState !== "idle") {
            dictationHeldOutcome = ending;
        } else if (dictationGrace) {
            // Past the grace it is too late: the capsule doesn't come back for it.
            if (ending.ok)
                showDictationResult(ending.chars, ending.limit);
            else
                endDictationGrace();
        }
    }

    // The result goes up before the grace ends, so dictationShowing never dips between them.
    function showDictationResult(chars, limit) {
        dictationResult = { chars: chars, limit: limit };
        dictationFlashTimer.interval = limit ? 2600 : 1000;
        dictationFlashTimer.restart();
        endDictationGrace();
    }

    function startDictationGrace() {
        dictationGrace = true;
        dictationGraceTimer.restart();
    }

    function endDictationGrace() {
        dictationGraceTimer.stop();
        dictationGrace = false;
    }

    onDictationRecordingChanged: {
        if (dictationRecording) {
            // New session: clear the last result; time from now until recording.json says otherwise.
            dictationFlashTimer.stop();
            dictationResult = null;
            dictationHeldOutcome = null;
            endDictationGrace();
            // Whatever outcome.json holds now is an earlier session's.
            const loaded = parseDictationJson(dictationOutcomeFile.text());
            if (loaded && loaded.at_ms > 0)
                dictationOutcomeAt = loaded.at_ms;
            dictationStartedAtMs = Date.now();
            dictationLimitSecs = 0;
            dictationSessionLoaded = false;
            dictationSessionFile.reload();
            dictationBridgeStopTimer.stop();
            dictationColumnPeak = 0;
            dictationWaveform = new Array(dictationColumns).fill(0);
            dictationAudioBridge.running = true;
        } else {
            dictationBridgeStopTimer.restart();
        }
    }

    // NDJSON mic levels (~100 frames/s) from the daemon; runs only while recording.
    Process {
        id: dictationAudioBridge
        command: ["voxtype-audio-bridge"]

        stdout: SplitParser {
            onRead: data => shellRoot.foldDictationFrame(data)
        }
    }

    // Quick stop/start toggles reuse the running bridge.
    Timer {
        id: dictationBridgeStopTimer
        interval: 300
        onTriggered: dictationAudioBridge.running = false
    }

    Timer {
        interval: shellRoot.dictationColumnMs
        repeat: true
        running: shellRoot.dictationRecording
        onTriggered: shellRoot.publishDictationColumn()
    }

    // Status and malformed lines are dropped silently: at this rate a log line each would flood
    // the journal.
    function foldDictationFrame(line) {
        if (!dictationRecording)
            return;
        try {
            const frame = JSON.parse(line);
            if (frame && typeof frame.peak === "number" && frame.peak > dictationColumnPeak)
                dictationColumnPeak = frame.peak;
        } catch (e) {
        }
    }

    // Loudest peak of the column on a decibel scale: room noise (up to about -36 dBFS on this
    // mic) stays at 0, speech peaks (typically -30..-8 dBFS) fill the height.
    function dictationLevel(peak) {
        if (!(peak > 0))
            return 0;
        return Math.max(0, Math.min(1, (20 * Math.log10(peak) + 32) / 24));
    }

    function publishDictationColumn() {
        const next = dictationWaveform.slice(1);
        next.push(dictationLevel(dictationColumnPeak));
        dictationColumnPeak = 0;
        dictationWaveform = next;
        dictationWaveformSerial++;
    }

    function forEachWindow(callback) {
        const windows = panelVariants.instances ? panelVariants.instances : [];
        for (let index = 0; index < windows.length; index++) {
            const window = windows[index];
            if (window)
                callback(window);
        }
    }

    function dismissOutsideClickPanels() {
        forEachWindow((window) => {
            if (window.outsideClickDismissActive)
                window.dismissOutsideClickPanel();
        });
    }

    // True if an island on another screen is dismiss-active and this one has none of its own.
    function outsideClickCatcherNeeded(screenName) {
        const windows = panelVariants.instances ? panelVariants.instances : [];
        let otherActive = false;
        for (let index = 0; index < windows.length; index++) {
            const window = windows[index];
            if (!window || !window.outsideClickDismissActive)
                continue;
            if (window.screen && window.screen.name === screenName)
                return false;
            otherActive = true;
        }
        return otherActive;
    }

    // flotsam owns org.freedesktop.Notifications. Every notification stays tracked (and in
    // the history) until it is dismissed in tide or closed by the sending app; a popup timing
    // out only hides the popup. Transient notifications only pop up and then expire.
    readonly property int maxTrackedNotifications: 50
    readonly property int transientNotificationLifetimeMs: 15000
    property var trackedNotifications: ({})
    property var notificationUpdatedAt: ({})
    property var transientNotificationShownAt: ({})
    property int internalNotificationSerial: 0
    // Action key per notification id, waiting for its activation token.
    property var pendingNotificationActions: ({})
    // Unread: notifications that reached the history while no notification list was open (on any
    // screen) and are still around. Transient ones don't count; ones held back by
    // do-not-disturb do, and flotsam's own notices only when a panel, or having no island, kept them from popping up.
    property var unreadNotificationIds: ({})
    property int unreadNotificationCount: 0

    NotificationServer {
        id: notificationServer

        bodySupported: true
        // Markup is reduced to plain text (links stay clickable) before display.
        bodyMarkupSupported: true
        actionsSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: function(notification) {
            shellRoot.receiveNotification(notification);
        }
    }

    Timer {
        interval: 3000
        running: true
        onTriggered: SystemServices.checkNotificationDaemonOwner()
    }

    Timer {
        id: transientNotificationExpiry
        interval: 2000
        repeat: true
        onTriggered: shellRoot.expireTransientNotifications()
    }

    Connections {
        target: NotificationActivation

        function onTokenReady(notificationId, token) {
            const actionKey = shellRoot.pendingNotificationActions[notificationId];
            if (actionKey === undefined)
                return;
            delete shellRoot.pendingNotificationActions[notificationId];
            const action = shellRoot.notificationAction(notificationId, actionKey);
            if (action)
                action.invoke();
        }
    }

    NotificationLog {
        id: globalNotificationLog
        onDisplaced: (id) => shellRoot.setNotificationUnread(id, false)
    }

    function setNotificationUnread(id, unread) {
        if (unread)
            unreadNotificationIds[id] = true;
        else
            delete unreadNotificationIds[id];
        unreadNotificationCount = Object.keys(unreadNotificationIds).length;
    }

    function markNotificationsRead() {
        unreadNotificationIds = ({});
        unreadNotificationCount = 0;
    }

    // Ids for tide's own feedback notices; negative so they never collide with daemon ids.
    function nextInternalNotificationId() {
        internalNotificationSerial += 1;
        return -internalNotificationSerial;
    }

    // The list first, then the pop-ups. Returns whether an island shows one.
    function presentRecord(record, mode) {
        if (!record.transient) {
            if (mode === "update")
                globalNotificationLog.update(record);
            else
                globalNotificationLog.add(record);
        }
        let shown = false;
        shellRoot.forEachWindow((window) => {
            if (window.presentNotificationRecord(record, mode))
                shown = true;
        });
        return shown;
    }

    // flotsam's own feedback (e.g. the recorder's), not as a pop-up during Do Not Disturb unless
    // urgent (shown as critical, like a failed screen lock).
    function showInternalNotice(appName, summary, body, urgent) {
        const record = NotificationText.normalizeNotification({
            id: nextInternalNotificationId(), appName: appName, summary: summary, body: body,
            urgency: urgent ? NotificationUrgency.Critical : NotificationUrgency.Normal });
        const popup = urgent || !focusEnabled;
        // Behind a panel or without an island the pop-up does not show: the notice is then unread,
        // as a daemon one is.
        if (!presentRecord(record, popup ? "popup" : "history") && popup)
            setNotificationUnread(record.id, true);
    }

    // Once after the move from Tide Island's settings (common/ConfigDir.h). One notice at a time,
    // at rest: a new pop-up replaces the one on screen. During Do Not Disturb only the urgent
    // one, the others would only reach the history. The record goes after the last notice, so a
    // crash shows them again; the password notice is marked shown at once.
    Timer {
        property var notices: null
        running: panelVariants.instances.length > 0
        interval: 1500
        repeat: true
        onTriggered: {
            if (notices === null)
                notices = shellRoot.updateNotices(UserConfig.readUpdateRecord());
            let resting = true;
            shellRoot.forEachWindow((window) => resting = resting && window.autoHideRestingState);
            if (resting && notices.length > 0 && (notices[0][2] || !shellRoot.focusEnabled)) {
                const notice = notices.shift();
                shellRoot.showInternalNotice("flotsam", ...notice);
                if (notice[2])
                    UserConfig.markPasswordNoticeShown();
            }
            if (notices.length === 0) {
                UserConfig.removeUpdateRecord();
                stop();
            }
        }
    }

    function updateNotices(update) {
        if (!update.password)
            return [];
        const home = Quickshell.env("HOME");
        const dir = UserConfig.configDir.startsWith(home + "/")
            ? "~" + UserConfig.configDir.substring(home.length) : UserConfig.configDir;
        const oldDir = dir.replace(/flotsam$/, "tide-island");
        const notices = [];
        if (update.password !== "none") {
            notices.push(["Your sudo password was saved in plain text",
                "Tide Island kept it in its settings file. "
                + (update.password === "deleted" ? "It is deleted now. Copies in backups or dotfiles remain, so "
                    : "Delete the tlpSudoPassword line from " + oldDir + "/userconfig.json and " + dir
                      + "/userconfig.json. Copies in backups or dotfiles remain too, so ")
                + "change the password if others can read them.", true]);
        }
        // Only what is on.
        const lyrics = UserConfig.lyricsEnabled;
        const weather = UserConfig.weatherEnabled;
        const sends = [];
        if (lyrics)
            sends.push("each track's title, artist, album and length go to lrclib.net and lrc.cx, and its title and artist "
                       + "may also go to NetEase, QQ Music and Kugou");
        if (weather)
            sends.push("weather comes from wttr.in, which sees your IP address and the town you set");
        const online = !lyrics && !weather ? ""
            : (lyrics && weather ? "Lyrics and weather stay on: " : lyrics ? "Lyrics stay on: " : "Weather stays on: ")
              + sends.join("; ") + ". Turn " + (weather && !lyrics ? "it" : "them") + " off in the settings app, under "
              + (lyrics && weather ? "Synced Lyrics and Weather." : lyrics ? "Synced Lyrics." : "Weather.");
        notices.push(["Tide Island is now flotsam",
            "Your settings were copied to " + dir + ". The old folder is no longer used. "
            + (update.linked ? "Linked files were copied as plain files. " : "")
            + "A key binding is now: flotsam toggleControlCenter." + (online ? " " + online : "")]);
        return notices;
    }

    IslandTimer {
        id: globalIslandTimer
        onFinished: {
            const audible = SystemServices.findExecutable(timerAlarmSound.command[0]) !== ""
                && SystemServices.isRegularFile(timerAlarmSound.command[1]);
            shellRoot.showInternalNotice("Timer", "Time is up!", audible ? "Timer countdown finished"
                : "No sound: pw-play or the freedesktop sound theme is missing.");
            timerAlarmSound.running = audible;
        }
    }

    // Rings even during Do Not Disturb: the user set the timer themselves.
    Process {
        id: timerAlarmSound
        command: ["pw-play", "/usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga"]
    }

    Connections {
        target: ScreenRecorder

        function onNotificationRequested(title, message) {
            shellRoot.showInternalNotice("Screen Recorder", title, message);
        }
    }

    // E.g. a screen locker that failed, reported even when the control center is long closed.
    Connections {
        target: SystemServices

        function onNoticeRequested(appName, summary, body, urgent) {
            shellRoot.showInternalNotice(appName, summary, body, urgent);
        }
    }

    // The app's expire_timeout (D-Bus milliseconds; -1 = server default, 0 = never).
    function notificationExpireTimeoutMs(notification) {
        const value = Number(notification.expireTimeout);
        return Number.isFinite(value) ? Math.round(value) : -1;
    }

    // Local image paths only when they are regular files; image:// and icon names stay, unless the
    // theme has no such icon. Anything else with a scheme (http(s), data, …) is never loaded: no
    // remote fetches for a sender.
    function notificationImageSource(value) {
        const source = value || "";
        if (source.startsWith("/") || source.startsWith("file://"))
            return SystemServices.isRegularFile(source) ? source : "";
        if (source.startsWith("image://icon/"))
            return Quickshell.iconPath(source.substring(13), true) !== "" ? source : "";
        if (source.startsWith("image://"))
            return source;
        return /^[a-z][a-z0-9+.-]*:/i.test(source) ? "" : source;
    }

    function notificationRecord(notification) {
        const actions = [];
        const notificationActions = notification.actions || [];
        for (let i = 0; i < notificationActions.length; i++)
            actions.push({ id: notificationActions[i].identifier, text: notificationActions[i].text });

        return {
            id: notification.id,
            appName: notification.appName,
            appIcon: notificationImageSource(notification.appIcon),
            summary: notification.summary,
            body: notification.body,
            actions: actions,
            imagePath: notificationImageSource(notification.image),
            urgency: Number(notification.urgency),
            expireTimeoutMs: notificationExpireTimeoutMs(notification),
            transient: !!notification.transient
        };
    }

    function receiveNotification(notification) {
        notification.tracked = true;
        const id = notification.id;
        trackedNotifications[id] = notification;
        notificationUpdatedAt[id] = Date.now();

        notification.closed.connect(function() {
            shellRoot.forgetNotification(id);
        });

        // replaces_id updates the same object in place. Each notification gets its own closure,
        // so Qt.callLater coalesces one notification's burst of changes without dropping others.
        let shownUrgency = Number(notification.urgency);
        const update = function() {
            if (!shellRoot.trackedNotifications[id])
                return;
            shellRoot.notificationUpdatedAt[id] = Date.now();
            const urgency = Number(notification.urgency);
            const escalated = urgency > shownUrgency;
            shownUrgency = Math.max(shownUrgency, urgency);
            shellRoot.presentNotification(notification, escalated ? "popup" : "update");
        };
        const scheduleUpdate = function() {
            Qt.callLater(update);
        };
        notification.summaryChanged.connect(scheduleUpdate);
        notification.bodyChanged.connect(scheduleUpdate);
        notification.imageChanged.connect(scheduleUpdate);
        notification.actionsChanged.connect(scheduleUpdate);
        notification.urgencyChanged.connect(scheduleUpdate);
        notification.appIconChanged.connect(scheduleUpdate);
        notification.appNameChanged.connect(scheduleUpdate);

        // Notifications re-emitted after a Quickshell reload go to the history only, read: the
        // unread state is not kept across reloads.
        presentNotification(notification, notification.lastGeneration ? "history" : "popup");
        if (!notification.lastGeneration) {
            supersedeDuplicates(notification);
            if (!notification.transient)
                setNotificationUnread(id, true);
        }
        trimTrackedNotifications();
    }

    // mode: "popup" (new or escalated), "update" (content changed: refresh in place, no new
    // popup), "history" (record only).
    function presentNotification(notification, mode) {
        if (!trackedNotifications[notification.id])
            return;

        const record = NotificationText.normalizeNotification(notificationRecord(notification));
        // Do-not-disturb: no popups except critical ones; everything still goes to the history.
        if (mode === "popup" && focusEnabled && record.urgency !== NotificationUrgency.Critical)
            mode = "history";

        if (record.transient) {
            // Transient: a popup only, never history.
            if (mode === "history") {
                notification.expire();
                // Quickshell reports no close for one that expires while it is being received.
                forgetNotification(record.id);
                return;
            }
            if (mode === "popup") {
                transientNotificationShownAt[record.id] = Date.now();
                transientNotificationExpiry.start();
            }
        }

        presentRecord(record, mode);
    }

    function expireTransientNotifications() {
        const now = Date.now();
        const ids = Object.keys(transientNotificationShownAt);
        for (let i = 0; i < ids.length; i++) {
            if (now - transientNotificationShownAt[ids[i]] < transientNotificationLifetimeMs)
                continue;
            const notification = trackedNotifications[ids[i]];
            delete transientNotificationShownAt[ids[i]];
            if (notification)
                notification.expire();
        }
        if (Object.keys(transientNotificationShownAt).length === 0)
            transientNotificationExpiry.stop();
    }

    // A new notification with the same content as older ones replaces them in the history
    // (counted there), so close the superseded ones for their senders too, as expired: the
    // user did not dismiss them.
    function supersedeDuplicates(notification) {
        if (notification.transient)
            return;
        const ids = Object.keys(trackedNotifications);
        for (let i = 0; i < ids.length; i++) {
            const other = trackedNotifications[ids[i]];
            if (!other || other.id === notification.id || other.transient)
                continue;
            // A more urgent one stays: a critical held behind a panel must not go with its quieter copy.
            if (other.appName === notification.appName && other.summary === notification.summary
                    && other.body === notification.body && Number(other.urgency) <= Number(notification.urgency))
                other.expire();
        }
    }

    function forgetNotification(id) {
        delete trackedNotifications[id];
        delete notificationUpdatedAt[id];
        delete transientNotificationShownAt[id];
        delete pendingNotificationActions[id];
        if (unreadNotificationIds[id])
            setNotificationUnread(id, false);
        globalNotificationLog.drop(id);
        shellRoot.forEachWindow((window) => window.removeNotification(id));
    }

    // Keep at most maxTrackedNotifications (transient ones don't count); the least recently
    // updated go first.
    function trimTrackedNotifications() {
        const ids = Object.keys(trackedNotifications)
            .filter((key) => !trackedNotifications[key].transient)
            .sort((a, b) => notificationUpdatedAt[a] - notificationUpdatedAt[b]);
        for (let i = 0; i < ids.length - maxTrackedNotifications; i++)
            expireNotification(Number(ids[i]));
    }

    // Closed by tide without the user (reason 1, expired); removed everywhere.
    function expireNotification(id) {
        const notification = trackedNotifications[id];
        if (notification)
            notification.expire();
        else
            forgetNotification(id);
    }

    // Dismiss in tide: tells the sender (NotificationClosed) and removes it everywhere.
    function dismissNotification(id) {
        const notification = trackedNotifications[id];
        if (notification)
            notification.dismiss();
        else
            forgetNotification(id);
    }

    function clearAllNotifications() {
        const ids = Object.keys(trackedNotifications);
        for (let i = 0; i < ids.length; i++)
            dismissNotification(Number(ids[i]));
        globalNotificationLog.clear();
        // Also flotsam's own notices, which no daemon dismissal reaches.
        shellRoot.forEachWindow((window) => window.clearNotificationPopup());
        markNotificationsRead();
    }

    function notificationAction(id, actionKey) {
        const notification = trackedNotifications[id];
        const notificationActions = notification ? notification.actions || [] : [];
        for (let i = 0; i < notificationActions.length; i++) {
            if (notificationActions[i].identifier === actionKey)
                return notificationActions[i];
        }
        return null;
    }

    // Runs an action once an xdg-activation token for `window` (the clicked island) has been
    // sent to the app, so the compositor lets the app raise its window. Returns whether the
    // notification has that action; the action itself runs a moment later.
    function invokeNotificationAction(id, actionKey, window) {
        if (!notificationAction(id, actionKey))
            return false;
        if (pendingNotificationActions[id] === undefined) {
            pendingNotificationActions[id] = actionKey;
            NotificationActivation.requestToken(window || null, id);
        }
        return true;
    }

    function notificationIsResident(id) {
        const notification = trackedNotifications[id];
        return !!(notification && notification.resident);
    }

    function anyIslandShown() {
        const windows = panelVariants.instances ? panelVariants.instances : [];
        for (let index = 0; index < windows.length; index++) {
            const window = windows[index];
            if (window && window.autoHideTargetVisible)
                return true;
        }

        return false;
    }

    function showIslandAll() {
        shellRoot.forEachWindow((window) => {
            if (window && window.showIslandWindow)
                window.showIslandWindow();
        });
    }

    function hideIslandAll() {
        shellRoot.forEachWindow((window) => {
            if (window && window.hideIslandWindow)
                window.hideIslandWindow();
        });
    }

    function toggleIslandAll() {
        if (shellRoot.anyIslandShown())
            shellRoot.hideIslandAll();
        else
            shellRoot.showIslandAll();
    }

    function refreshIslandAutoHideAll() {
        shellRoot.forEachWindow((window) => {
            if (window && window.refreshAutoHideWindow)
                window.refreshAutoHideWindow();
        });
    }

    // The shell can't learn the focused output from the compositor, so panels opened by IPC go to the first island.
    function forFocusedWindow(callback) {
        const windows = panelVariants.instances ? panelVariants.instances : [];
        for (let index = 0; index < windows.length; index++) {
            if (windows[index]) {
                callback(windows[index]);
                return;
            }
        }
    }

    IpcHandler {
        target: "island"

        function show() {
            shellRoot.showIslandAll();
        }

        function open() {
            shellRoot.showIslandAll();
        }

        function reveal() {
            shellRoot.showIslandAll();
        }

        function hide() {
            shellRoot.hideIslandAll();
        }

        function toggle() {
            shellRoot.toggleIslandAll();
        }

        function enableAutoHide() {
            shellRoot.islandAutoHideRuntimeEnabled = true;
            shellRoot.refreshIslandAutoHideAll();
        }

        function disableAutoHide() {
            shellRoot.islandAutoHideRuntimeEnabled = false;
            shellRoot.showIslandAll();
        }
    }

    IpcHandler {
        target: "tide"

        function showClock() {
            shellRoot.forFocusedWindow((window) => window.showClockWindow());
        }

        function showTimer() {
            shellRoot.forFocusedWindow((window) => window.showTimerWindow());
        }

        function togglePlayer() {
            shellRoot.forFocusedWindow((window) => window.togglePlayerWindow());
        }

        function showPlayer() {
            shellRoot.forFocusedWindow((window) => window.togglePlayerWindow());
        }

        function toggleControlCenter() {
            shellRoot.forFocusedWindow((window) => window.toggleControlCenterWindow());
        }

        function showControlCenter() {
            shellRoot.forFocusedWindow((window) => window.toggleControlCenterWindow());
        }

        function togglePowerMenu() {
            shellRoot.forFocusedWindow((window) => window.togglePowerMenuWindow());
        }

        function showPowerMenu() {
            shellRoot.forFocusedWindow((window) => window.togglePowerMenuWindow());
        }

        function toggleNotificationCenter() {
            shellRoot.forFocusedWindow((window) => window.toggleNotificationCenterWindow());
        }

        function showNotificationCenter() {
            shellRoot.forFocusedWindow((window) => window.toggleNotificationCenterWindow());
        }

        function toggleFileShelf() {
            shellRoot.forFocusedWindow((window) => window.toggleFileShelfWindow());
        }

        function showFileShelf() {
            shellRoot.forFocusedWindow((window) => window.toggleFileShelfWindow());
        }

        function togglePrivacyHud() {
            shellRoot.forFocusedWindow((window) => window.togglePrivacyHudWindow());
        }

        function showPrivacyHud() {
            shellRoot.forFocusedWindow((window) => window.showPrivacyHudWindow());
        }

        function toggleRecording() {
            ScreenRecorder.toggleRecording();
        }

        function toggleRecorderMic() {
            ScreenRecorder.toggleMic();
        }

        function toggleClipboard() {
            shellRoot.forFocusedWindow((window) => window.toggleClipboardWindow());
        }

        function showClipboard() {
            shellRoot.forFocusedWindow((window) => window.showClipboardWindow ? window.showClipboardWindow() : window.toggleClipboardWindow());
        }

        function openClipboard() {
            shellRoot.forFocusedWindow((window) => window.showClipboardWindow ? window.showClipboardWindow() : window.toggleClipboardWindow());
        }

        function closeClipboard() {
            shellRoot.forFocusedWindow((window) => window.closeClipboardWindow ? window.closeClipboardWindow() : window.toggleClipboardWindow());
        }

        function toggleWeather() {
            shellRoot.forFocusedWindow((window) => window.toggleWeatherWindow());
        }

        function showWeather() {
            shellRoot.forFocusedWindow((window) => window.showWeatherWindow ? window.showWeatherWindow() : window.toggleWeatherWindow());
        }

        function openWeather() {
            shellRoot.forFocusedWindow((window) => window.showWeatherWindow ? window.showWeatherWindow() : window.toggleWeatherWindow());
        }

        function closeWeather() {
            shellRoot.forFocusedWindow((window) => window.closeWeatherWindow ? window.closeWeatherWindow() : window.toggleWeatherWindow());
        }

        function toggleCalendar() {
            shellRoot.forFocusedWindow((window) => window.toggleCalendarWindow());
        }

        function showCalendar() {
            shellRoot.forFocusedWindow((window) => window.showCalendarWindow ? window.showCalendarWindow() : window.toggleCalendarWindow());
        }

        function openCalendar() {
            shellRoot.forFocusedWindow((window) => window.showCalendarWindow ? window.showCalendarWindow() : window.toggleCalendarWindow());
        }

        function closeCalendar() {
            shellRoot.forFocusedWindow((window) => window.closeCalendarWindow ? window.closeCalendarWindow() : window.toggleCalendarWindow());
        }

        function togglePrivacy() {
            shellRoot.forFocusedWindow((window) => window.togglePrivacyHudWindow());
        }

        function showPrivacy() {
            shellRoot.forFocusedWindow((window) => window.showPrivacyHudWindow());
        }

        function openPrivacy() {
            shellRoot.forFocusedWindow((window) => window.showPrivacyHudWindow());
        }

        function closePrivacy() {
            shellRoot.forFocusedWindow((window) => window.closePrivacyHudWindow ? window.closePrivacyHudWindow() : window.togglePrivacyHudWindow());
        }

        function toggleGlance() {
            shellRoot.forFocusedWindow((window) => window.toggleGlanceWindow ? window.toggleGlanceWindow() : null);
        }

        function showGlance() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function openGlance() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function closeGlance() {
            shellRoot.forFocusedWindow((window) => window.closeGlanceWindow ? window.closeGlanceWindow() : null);
        }

        function toggleDashboard() {
            shellRoot.forFocusedWindow((window) => window.toggleGlanceWindow ? window.toggleGlanceWindow() : null);
        }

        function showDashboard() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function openDashboard() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function closeDashboard() {
            shellRoot.forFocusedWindow((window) => window.closeGlanceWindow ? window.closeGlanceWindow() : null);
        }

        function reloadTheme() {
            StyleTokens.reload();
        }

        function reloadColors() {
            StyleTokens.reload();
        }
    }

    IpcHandler {
        target: "theme"

        function reload() {
            StyleTokens.reload();
        }
    }

    IpcHandler {
        target: "clipboard"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleClipboardWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showClipboardWindow ? window.showClipboardWindow() : window.toggleClipboardWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showClipboardWindow ? window.showClipboardWindow() : window.toggleClipboardWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.closeClipboardWindow ? window.closeClipboardWindow() : window.toggleClipboardWindow());
        }
    }

    IpcHandler {
        target: "weather"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleWeatherWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showWeatherWindow ? window.showWeatherWindow() : window.toggleWeatherWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showWeatherWindow ? window.showWeatherWindow() : window.toggleWeatherWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.closeWeatherWindow ? window.closeWeatherWindow() : window.toggleWeatherWindow());
        }

        function refresh() {
            if (shellRoot.weatherService)
                shellRoot.weatherService.refresh();
        }
    }

    IpcHandler {
        target: "calendar"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleCalendarWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showCalendarWindow ? window.showCalendarWindow() : window.toggleCalendarWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showCalendarWindow ? window.showCalendarWindow() : window.toggleCalendarWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.closeCalendarWindow ? window.closeCalendarWindow() : window.toggleCalendarWindow());
        }
    }

    IpcHandler {
        target: "privacy"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.togglePrivacyHudWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showPrivacyHudWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showPrivacyHudWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.closePrivacyHudWindow ? window.closePrivacyHudWindow() : window.togglePrivacyHudWindow());
        }
    }

    IpcHandler {
        target: "glance"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleGlanceWindow ? window.toggleGlanceWindow() : null);
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.closeGlanceWindow ? window.closeGlanceWindow() : null);
        }
    }

    IpcHandler {
        target: "dashboard"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleGlanceWindow ? window.toggleGlanceWindow() : null);
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showGlanceWindow ? window.showGlanceWindow() : null);
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.closeGlanceWindow ? window.closeGlanceWindow() : null);
        }
    }

    IpcHandler {
        target: "recorder"

        function toggle() {
            ScreenRecorder.toggleRecording();
        }

        function start() {
            ScreenRecorder.startRecording();
        }

        function stop() {
            ScreenRecorder.stopRecording();
        }

        function toggleMic() {
            ScreenRecorder.toggleMic();
        }

        function openRecordings() {
            ScreenRecorder.openRecordingsFolder();
        }
    }

    IpcHandler {
        target: "controlCenter"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleControlCenterWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.toggleControlCenterWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.toggleControlCenterWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.toggleControlCenterWindow());
        }
    }

    IpcHandler {
        target: "player"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.togglePlayerWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.togglePlayerWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.togglePlayerWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.togglePlayerWindow());
        }
    }

    IpcHandler {
        target: "powerMenu"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.togglePowerMenuWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.togglePowerMenuWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.togglePowerMenuWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.togglePowerMenuWindow());
        }
    }

    IpcHandler {
        target: "notificationCenter"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleNotificationCenterWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.toggleNotificationCenterWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.toggleNotificationCenterWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.toggleNotificationCenterWindow());
        }
    }

    IpcHandler {
        target: "fileShelf"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.toggleFileShelfWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.toggleFileShelfWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.toggleFileShelfWindow());
        }

        function close() {
            shellRoot.forFocusedWindow((window) => window.toggleFileShelfWindow());
        }
    }

    IpcHandler {
        target: "clock"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.showClockWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showClockWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showClockWindow());
        }
    }

    IpcHandler {
        target: "timer"

        function toggle() {
            shellRoot.forFocusedWindow((window) => window.showTimerWindow());
        }

        function show() {
            shellRoot.forFocusedWindow((window) => window.showTimerWindow());
        }

        function open() {
            shellRoot.forFocusedWindow((window) => window.showTimerWindow());
        }
    }

    Component.onDestruction: {
        shuttingDown = true;
    }

    Component.onCompleted: {
        SystemServices.ensureUserConfigAvailable();
        SystemServices.requestScreenRecordingSnapshot();
    }

    Variants {
        id: panelVariants

        // islandOutputs limits the islands to the named outputs, and with them every popup, OSD
        // and notification. When none of them is connected, every output gets one.
        // While no output is connected, Qt reports a placeholder screen without a name.
        model: {
            // Registers flotsam's fonts before the windows exist: TextMetrics doesn't follow fonts added later.
            ShellFonts.textFamily;
            const screens = Array.from(Quickshell.screens).filter((screen) => screen.name !== "");
            const wanted = UserConfig.islandOutputs;
            const matched = [];
            for (let index = 0; index < screens.length; index++) {
                if (wanted.indexOf(screens[index].name) !== -1)
                    matched.push(screens[index]);
            }
            return matched.length > 0 ? matched : screens;
        }

        DynamicIslandWindow {
            required property var modelData

            screen: modelData
            shellRootController: shellRoot
            notificationLog: globalNotificationLog
            islandTimer: globalIslandTimer
        }
    }

    // Wayland delivers presses only to a client's own surfaces, so an outside click on an
    // island-less output needs a transparent catcher there.
    Variants {
        model: Quickshell.screens

        PanelWindow {
            required property var modelData

            screen: modelData
            visible: shellRoot.outsideClickCatcherNeeded(modelData.name)
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            WlrLayershell.namespace: "flotsam-outside-click"

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                onPressed: shellRoot.dismissOutsideClickPanels()
            }
        }
    }
}
