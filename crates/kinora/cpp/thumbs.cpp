#include "thumbs.h"
#include <QtCore/QMutex>
#include <QtGui/QImage>
#include <QtQml/QQmlApplicationEngine>
#include <QtQuick/QQuickImageProvider>

namespace {
QMutex lock;
QImage current;

class ThumbProvider : public QQuickImageProvider {
public:
    ThumbProvider() : QQuickImageProvider(QQuickImageProvider::Image) {}
    // The id only busts QML's cache; the newest picture is always returned.
    QImage requestImage(const QString &, QSize *size, const QSize &) override {
        QMutexLocker l(&lock);
        if (size) *size = current.size();
        return current;
    }
};
} // namespace

void kinora_register_thumbs(QQmlApplicationEngine &engine) {
    engine.addImageProvider(QStringLiteral("thumbs"), new ThumbProvider);
}

void kinora_set_thumb(int32_t w, int32_t h, int32_t stride, rust::Slice<const uint8_t> data) {
    QImage img(data.data(), w, h, stride, QImage::Format_RGB32);
    QMutexLocker l(&lock);
    // mpv leaves the padding byte at 0; Qt Quick would read it as alpha. RGB888 drops it.
    current = img.convertToFormat(QImage::Format_RGB888);
}

void kinora_clear_thumb() {
    QMutexLocker l(&lock);
    current = QImage();
}
