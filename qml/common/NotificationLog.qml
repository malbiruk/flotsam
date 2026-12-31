import QtQuick

// The notification list, newest first: one for every island, so it outlives their windows.
// Records come from NotificationText.normalizeNotification.
ListModel {
    id: log

    // A row merged into a newer one or pushed out by the caps, not dismissed.
    signal displaced(int id)

    function entry(record, count) {
        return {
            id: record.id,
            appName: record.appName,
            appIcon: record.appIcon,
            summary: record.summary,
            body: record.body,
            actions: record.actions,
            imagePath: record.imagePath,
            urgency: record.urgency,
            timestamp: new Date(),
            count: count
        };
    }

    // An update of the same id replaces its entry; identical content is aggregated with a count,
    // unless the older one is more urgent.
    function add(record) {
        let existingIndex = -1;
        let count = 1;
        for (let i = 0; i < log.count; i++) {
            const item = log.get(i);
            if (record.id !== 0 && item.id === record.id) {
                existingIndex = i;
                count = item.count || 1;
                break;
            }
            if (existingIndex === -1 && item.appName === record.appName
                    && item.summary === record.summary && item.body === record.body
                    && item.urgency <= record.urgency) {
                existingIndex = i;
                count = (item.count || 1) + 1;
            }
        }
        if (existingIndex !== -1) {
            const mergedId = log.get(existingIndex).id;
            log.remove(existingIndex);
            if (mergedId !== record.id)
                log.displaced(mergedId);
        }

        log.insert(0, entry(record, count));
        trim();
    }

    // replaces_id update: refresh the entry in place.
    function update(record) {
        for (let i = 0; i < log.count; i++) {
            const item = log.get(i);
            if (item.id === record.id) {
                log.set(i, entry(record, item.count || 1));
                break;
            }
        }
    }

    function drop(id) {
        for (let i = log.count - 1; i >= 0; i--) {
            if (log.get(i).id === id)
                log.remove(i);
        }
    }

    // Real notifications and flotsam's own notices have separate caps, so feedback never
    // pushes real notifications out.
    function trim() {
        let real = 0;
        let internal = 0;
        for (let i = 0; i < log.count; i++) {
            const id = log.get(i).id;
            const kept = id < 0 ? ++internal <= 10 : ++real <= 50;
            if (kept)
                continue;
            log.remove(i);
            i--;
            log.displaced(id);
        }
    }
}
