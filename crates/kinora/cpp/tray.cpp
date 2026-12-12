#include "kinora/src/bridge/native.cxx.h"
#include <QtCore/QFile>
#include <QtGui/QIcon>
#include <QtWidgets/QApplication>
#include <QtWidgets/QMenu>
#include <QtWidgets/QSystemTrayIcon>
#include <string>
#include <vector>

namespace {
// QApplication keeps argc and argv: they must outlive it.
std::vector<std::string> args;
std::vector<char *> argv;
int argc = 0;

QSystemTrayIcon *tray = nullptr;
QAction *sharingAction = nullptr;
QAction *watchingAction = nullptr;

void makeTray() {
    tray = new QSystemTrayIcon(QIcon::fromTheme("kinora", QIcon(":/qt/qml/app/kinora/qml/icons/kinora.png")), qApp);
    tray->setToolTip("Kinora");
    auto *menu = new QMenu();
    menu->addAction("Open Kinora", [] { kinora_tray_open(); });
    sharingAction = menu->addAction("Sharing", [] { kinora_tray_sharing(sharingAction->isChecked()); });
    sharingAction->setCheckable(true);
    watchingAction = menu->addAction(QString());
    watchingAction->setEnabled(false);
    menu->addSeparator();
    menu->addAction("Quit Kinora", [] { kinora_quit(); });
    tray->setContextMenu(menu);
    QObject::connect(tray, &QSystemTrayIcon::activated, [](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Trigger) kinora_tray_open();
    });
}
} // namespace

void kinora_create_app(const rust::Vec<rust::String> &list) {
    for (const auto &a : list) args.emplace_back(std::string(a));
    for (auto &a : args) argv.push_back(a.data());
    argv.push_back(nullptr);
    argc = int(args.size());
    auto *app = new QApplication(argc, argv.data());
    // With sharing on, closing the window only hides it; Main.qml quits in the other cases.
    app->setQuitOnLastWindowClosed(false);
}

int kinora_exec() {
    return QApplication::exec();
}

bool kinora_move_to_trash(rust::Str path) {
    return QFile::moveToTrash(QString::fromUtf8(path.data(), static_cast<qsizetype>(path.size())));
}

bool kinora_tray_available() {
    return QSystemTrayIcon::isSystemTrayAvailable();
}

void kinora_tray_update(bool sharing, rust::Str watching) {
    if (!sharing && !tray) return;
    if (!QSystemTrayIcon::isSystemTrayAvailable()) return;
    if (!tray) makeTray();
    sharingAction->setChecked(sharing);
    watchingAction->setText(QString::fromUtf8(watching.data(), int(watching.size())));
    watchingAction->setVisible(watching.size() > 0);
    tray->setVisible(sharing);
}
