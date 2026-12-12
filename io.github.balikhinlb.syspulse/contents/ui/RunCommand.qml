import QtQuick
import org.kde.plasma.plasma5support as P5Support

/// Обёртка над data-движком "executable": одна команда → один вызов колбэка.
/// (тот же проверенный паттерн, что и в Plasma 6 applet'ах типа panel-colorizer)
P5Support.DataSource {
    id: engine

    property var callbacks: ({})

    signal exited(string cmd, int exitCode, int exitStatus, string stdout, string stderr)

    function exec(cmd, callback) {
        if (callback && typeof callback === "function") {
            callbacks[cmd] = callback;
        }
        connectSource(cmd);
    }

    onExited: (cmd, exitCode, exitStatus, stdout, stderr) => {
        if (cmd in callbacks) {
            if (typeof callbacks[cmd] === "function") {
                callbacks[cmd]({ cmd, exitCode, exitStatus, stdout, stderr });
            }
            delete callbacks[cmd];
        }
    }

    engine: "executable"
    connectedSources: []

    onNewData: function (source, data) {
        const exitCode = data["exit code"] ?? data["exitCode"] ?? 0;
        const exitStatus = data["exit status"] ?? 0;
        const stdout = data["stdout"] ?? "";
        const stderr = data["stderr"] ?? "";
        exited(source, exitCode, exitStatus, stdout, stderr);
        disconnectSource(source);
    }
}
