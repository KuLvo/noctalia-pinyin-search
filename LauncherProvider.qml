import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

Item {
    id: root

    property var pluginApi: null
    property var launcher: null

    property string name: "Pinyin Apps"
    property bool handleSearch: false
    property string supportedLayouts: "list"
    property bool supportsAutoPaste: false
    property bool ignoreDensity: false

    property bool loaded: false
    property bool loading: false
    property var database: []

    property string prefix: (pluginApi?.pluginSettings?.prefix
                             || pluginApi?.manifest?.metadata?.defaultSettings?.prefix
                             || "py")
    property string pythonCommand: (pluginApi?.pluginSettings?.pythonCommand
                                    || pluginApi?.manifest?.metadata?.defaultSettings?.pythonCommand
                                    || "python3")
    property int minQueryLength: (pluginApi?.pluginSettings?.minQueryLength
                                  ?? pluginApi?.manifest?.metadata?.defaultSettings?.minQueryLength
                                  ?? 1)
    property int maxResults: (pluginApi?.pluginSettings?.maxResults
                              ?? pluginApi?.manifest?.metadata?.defaultSettings?.maxResults
                              ?? 60)

    Process {
        id: appIndexer
        command: [root.pythonCommand, pluginApi?.pluginDir + "/index_apps.py"]
        stdout: StdioCollector {}
        stderr: StdioCollector {}

        onExited: (exitCode) => {
            root.loading = false;

            if (exitCode !== 0) {
                Logger.e("PinyinAppProvider", "index_apps.py failed:", appIndexer.stderr.text);
                root.loaded = false;
                root.database = [];
                if (launcher && launcher.activeProvider === root) {
                    launcher.updateResults();
                }
                return;
            }

            try {
                const parsed = JSON.parse(appIndexer.stdout.text || "[]");
                root.database = Array.isArray(parsed) ? parsed : [];
                root.loaded = true;
                Logger.i("PinyinAppProvider", "Loaded apps:", root.database.length);
            } catch (e) {
                Logger.e("PinyinAppProvider", "JSON parse failed:", e);
                root.loaded = false;
                root.database = [];
            }

            if (launcher && launcher.activeProvider === root) {
                launcher.updateResults();
            }
        }
    }

    function init() {
        name = "Pinyin Apps";
        handleSearch = pluginApi?.pluginSettings?.includeInSearch
                       ?? pluginApi?.manifest?.metadata?.defaultSettings?.includeInSearch
                       ?? true;

        refreshIndex();
    }

    function refreshIndex() {
        if (appIndexer.running) {
            return;
        }

        loaded = false;
        loading = true;
        appIndexer.command = [pythonCommand, pluginApi.pluginDir + "/index_apps.py"];
        appIndexer.running = true;
    }

    function handleCommand(searchText) {
        const t = (searchText || "").trim();
        return t.startsWith(">" + prefix);
    }

    function commands() {
        return [{
            "name": ">" + prefix,
            "description": "按中文 / 全拼 / 首字母搜索应用",
            "icon": "search",
            "isTablerIcon": true,
            "isImage": false,
            "onActivate": function() {
                launcher.setSearchText(">" + prefix + " ");
            }
        }];
    }

    function getResults(searchText) {
        const raw = (searchText || "");
        const trimmed = raw.trim();
        const inCommandMode = trimmed.startsWith(">" + prefix);

        if (loading) {
            return [{
                "name": "正在建立应用索引…",
                "description": "首次加载或刷新时会稍等一下",
                "icon": "refresh",
                "isTablerIcon": true,
                "isImage": false,
                "onActivate": function() {}
            }];
        }

        if (!loaded) {
            return [{
                "name": "应用索引未就绪",
                "description": "点我重试",
                "icon": "alert-circle",
                "isTablerIcon": true,
                "isImage": false,
                "onActivate": function() { refreshIndex(); }
            }];
        }

        let query = trimmed;

        if (inCommandMode) {
            query = trimmed.slice((">" + prefix).length).trim();
            if (!query) {
                return database.slice(0, maxResults).map(formatEntry);
            }
            return searchApps(query);
        }

        if (!handleSearch) {
            return [];
        }

        if (!query || query.length < minQueryLength) {
            return [];
        }

        return searchApps(query);
    }

    function normalize(s) {
        return (s || "").toString().toLowerCase().trim();
    }

    function isSubsequence(needle, haystack) {
        needle = normalize(needle);
        haystack = normalize(haystack);

        if (!needle) return true;
        if (!haystack) return false;

        let i = 0;
        for (let j = 0; j < haystack.length && i < needle.length; ++j) {
            if (haystack[j] === needle[i]) {
                i++;
            }
        }
        return i === needle.length;
    }

    function scoreEntry(query, entry) {
        const q = normalize(query);
        if (!q) return -1;

        const name = normalize(entry.name);
        const comment = normalize(entry.comment);
        const keywords = normalize((entry.keywords || []).join(" "));
        const pinyin = normalize(entry.pinyin);
        const initials = normalize(entry.initials);

        let score = -1;

        if (name === q) score = Math.max(score, 1200);
        if (pinyin === q) score = Math.max(score, 1150);
        if (initials === q) score = Math.max(score, 1120);

        if (name.startsWith(q)) score = Math.max(score, 1000 - (name.length - q.length));
        if (pinyin.startsWith(q)) score = Math.max(score, 980 - (pinyin.length - q.length));
        if (initials.startsWith(q)) score = Math.max(score, 960 - (initials.length - q.length));

        if (name.includes(q)) score = Math.max(score, 900 - name.indexOf(q));
        if (pinyin.includes(q)) score = Math.max(score, 880 - pinyin.indexOf(q));
        if (initials.includes(q)) score = Math.max(score, 860 - initials.indexOf(q));
        if (keywords.includes(q)) score = Math.max(score, 820 - keywords.indexOf(q));
        if (comment.includes(q)) score = Math.max(score, 780 - comment.indexOf(q));

        if (isSubsequence(q, initials)) score = Math.max(score, 720);
        if (isSubsequence(q, pinyin)) score = Math.max(score, 700);

        return score;
    }

    function searchApps(query) {
        const scored = [];

        for (let i = 0; i < database.length; ++i) {
            const entry = database[i];
            const score = scoreEntry(query, entry);
            if (score >= 0) {
                scored.push({
                    entry: entry,
                    score: score
                });
            }
        }

        scored.sort((a, b) => {
            if (b.score !== a.score) return b.score - a.score;
            return (a.entry.name || "").localeCompare(b.entry.name || "");
        });

        return scored.slice(0, maxResults).map(x => formatEntry(x.entry));
    }

    function formatEntry(entry) {
        return {
            "name": entry.name || entry.desktopId,
            "description": entry.comment || entry.exec || entry.desktopId,
            "icon": entry.icon || "apps",
            "isTablerIcon": false,
            "isImage": false,
            "hideIcon": false,
            "singleLine": false,
            "provider": root,
            "onActivate": function() {
                root.activateEntry(entry);
                launcher.close();
            }
        };
    }

    function activateEntry(entry) {
        if (!entry || !entry.desktopId) {
            return;
        }
        Logger.i("PinyinAppProvider", "Launching:", entry.desktopId);
        Quickshell.execDetached(["gtk-launch", entry.desktopId]);
    }
}
