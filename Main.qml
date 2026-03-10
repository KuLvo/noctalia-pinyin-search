import QtQuick
import Quickshell.Io

Item {
    property var pluginApi: null

    IpcHandler {
        target: "plugin:pinyin-app-provider"

        function toggle() {
            pluginApi.withCurrentScreen(screen => {
                pluginApi.toggleLauncher(screen);
            });
        }

        function refresh() {
            if (pluginApi.launcherProvider && pluginApi.launcherProvider.refreshIndex) {
                pluginApi.launcherProvider.refreshIndex();
            }
        }
    }
}
