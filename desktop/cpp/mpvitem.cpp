#ifdef __APPLE__
#include "kinora/src/bridge/native.cxx.h"
#include <QtGui/QFileOpenEvent>
#include <QtGui/QSurfaceFormat>
#else
#include "mpvitem.h"
#endif
#include <QtGui/QGuiApplication>
#include <QtGui/QOpenGLContext>
#include <QtOpenGL/QOpenGLFramebufferObject>
#include <QtQml/qqml.h>
#include <QtQuick/QQuickWindow>
#include <clocale>
#include <mpv/client.h>
#include <mpv/render_gl.h>

namespace {
void *get_proc_address(void *, const char *name) {
    QOpenGLContext *ctx = QOpenGLContext::currentContext();
    return ctx ? reinterpret_cast<void *>(ctx->getProcAddress(QByteArray(name))) : nullptr;
}

void on_update(void *item) {
    QMetaObject::invokeMethod(static_cast<MpvItem *>(item), "update", Qt::QueuedConnection);
}

class MpvRenderer : public QQuickFramebufferObject::Renderer {
public:
    explicit MpvRenderer(MpvItem *item) : m_item(item) {}
    ~MpvRenderer() override {
        if (m_ctx) mpv_render_context_free(m_ctx);
    }

    void render() override {
        // The handle can arrive after the first frame, so the context is created lazily.
        if (!m_ctx && m_item->mpv()) {
            mpv_opengl_init_params gl{get_proc_address, nullptr};
            mpv_render_param init[]{
                {MPV_RENDER_PARAM_API_TYPE, const_cast<char *>(MPV_RENDER_API_TYPE_OPENGL)},
                {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl},
                {MPV_RENDER_PARAM_INVALID, nullptr},
            };
            if (mpv_render_context_create(&m_ctx, m_item->mpv(), init) >= 0) {
                mpv_render_context_set_update_callback(m_ctx, on_update, m_item);
                QMetaObject::invokeMethod(m_item, "markReady", Qt::QueuedConnection);
            } else {
                m_ctx = nullptr;
            }
        }
        if (!m_ctx) return;
        QOpenGLFramebufferObject *fbo = framebufferObject();
        mpv_opengl_fbo mfbo{static_cast<int>(fbo->handle()), fbo->width(), fbo->height(), 0};
        int flip = 0;
        mpv_render_param params[]{
            {MPV_RENDER_PARAM_OPENGL_FBO, &mfbo},
            {MPV_RENDER_PARAM_FLIP_Y, &flip},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        mpv_render_context_render(m_ctx, params);
    }

private:
    MpvItem *m_item;
    mpv_render_context *m_ctx = nullptr;
};
} // namespace

MpvItem::MpvItem(QQuickItem *parent) : QQuickFramebufferObject(parent) {}

QQuickFramebufferObject::Renderer *MpvItem::createRenderer() const {
    return new MpvRenderer(const_cast<MpvItem *>(this));
}

void MpvItem::setHandle(quint64 h) {
    if (h == m_handle) return;
    m_handle = h;
    emit handleChanged();
    update();
}

void MpvItem::itemChange(ItemChange change, const ItemChangeData &data) {
    if (change == ItemSceneChange) {
        if (m_window) m_window->removeEventFilter(this);
        m_window = data.window;
        if (m_window) m_window->installEventFilter(this);
    }
    QQuickFramebufferObject::itemChange(change, data);
}

bool MpvItem::eventFilter(QObject *watched, QEvent *event) {
    if (watched == m_window && event->type() == QEvent::Expose && m_window->isExposed() != m_exposed) {
        m_exposed = m_window->isExposed();
        emit exposedChanged();
    }
    return QQuickFramebufferObject::eventFilter(watched, event);
}

void MpvItem::markReady() {
    if (m_ready) return;
    m_ready = true;
    emit readyChanged();
}

void kinora_init_graphics() {
    // mpv renders with OpenGL; Qt would pick Direct3D on Windows otherwise.
    QQuickWindow::setGraphicsApi(QSGRendererInterface::OpenGL);
#ifdef __APPLE__
    auto format = QSurfaceFormat::defaultFormat();
    format.setVersion(3, 2);
    format.setProfile(QSurfaceFormat::CoreProfile);
    QSurfaceFormat::setDefaultFormat(format);
    qputenv("PATH", "/opt/homebrew/bin:/usr/local/bin:" + qgetenv("PATH"));
#endif
    qmlRegisterType<MpvItem>("app.kinora.video", 1, 0, "MpvItem");
}

void kinora_fix_locale() {
    std::setlocale(LC_NUMERIC, "C");
}

void kinora_quit() {
    if (auto app = QCoreApplication::instance())
        QMetaObject::invokeMethod(app, &QCoreApplication::quit, Qt::QueuedConnection);
}

uint64_t kinora_window_id() {
    const auto windows = QGuiApplication::topLevelWindows();
    return windows.isEmpty() ? 0 : uint64_t(windows.first()->winId());
}

#ifdef __APPLE__
namespace {
class FileOpenHandler : public QObject {
public:
    using QObject::QObject;

    bool eventFilter(QObject *, QEvent *event) override {
        if (event->type() != QEvent::FileOpen) return false;
        auto *opened = static_cast<QFileOpenEvent *>(event);
        const auto url = opened->url();
        const auto target = (url.isEmpty() ? opened->file() : url.isLocalFile()
                             ? url.toLocalFile() : url.toString()).toUtf8();
        if (target.isEmpty()) return false;
        kinora_open_from_finder(rust::Str(target.constData(), target.size()));
        return true;
    }
};
}

void kinora_install_file_open_handler() {
    auto *app = QCoreApplication::instance();
    if (app) app->installEventFilter(new FileOpenHandler(app));
}
#endif
