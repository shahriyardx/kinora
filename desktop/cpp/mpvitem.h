#pragma once
#include <QtQuick/QQuickFramebufferObject>
#include <cstdint>

struct mpv_handle;

// Draws mpv's video inside Qt Quick. The mpv core is owned by the Rust Player;
// QML passes its raw handle in through the `handle` property.
class MpvItem : public QQuickFramebufferObject {
    Q_OBJECT
    Q_PROPERTY(quint64 handle READ handle WRITE setHandle NOTIFY handleChanged)
    // True once mpv can draw here. Files must not load before this, or mpv drops the video.
    Q_PROPERTY(bool ready READ ready NOTIFY readyChanged)
    // False while the window is not shown at all (minimized, or on another X11 workspace): Qt then
    // draws nothing, and mpv, waiting for each frame, would stall playback (audio drops out).
    Q_PROPERTY(bool exposed READ exposed NOTIFY exposedChanged)
public:
    explicit MpvItem(QQuickItem *parent = nullptr);
    Renderer *createRenderer() const override;
    quint64 handle() const { return m_handle; }
    void setHandle(quint64 h);
    mpv_handle *mpv() const { return reinterpret_cast<mpv_handle *>(m_handle); }
    bool ready() const { return m_ready; }
    bool exposed() const { return m_exposed; }
    Q_INVOKABLE void markReady();
signals:
    void handleChanged();
    void readyChanged();
    void exposedChanged();
protected:
    void itemChange(ItemChange change, const ItemChangeData &data) override;
    bool eventFilter(QObject *watched, QEvent *event) override;
private:
    quint64 m_handle = 0;
    bool m_ready = false;
    bool m_exposed = true;
    QQuickWindow *m_window = nullptr;
};

// Called from Rust before the QGuiApplication exists.
void kinora_init_graphics();
// mpv refuses to start unless numbers use "C" formatting; Qt changes it on startup.
void kinora_fix_locale();
// Thread-safe QCoreApplication::quit().
void kinora_quit();
// winId() of the first top-level window (the HWND on Windows), 0 when there is none.
uint64_t kinora_window_id();

#ifdef __APPLE__
void kinora_install_file_open_handler();
#endif
