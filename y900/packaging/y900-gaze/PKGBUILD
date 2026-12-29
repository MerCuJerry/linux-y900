# SPDX-License-Identifier: GPL-2.0-only
pkgname=y900-gaze
epoch=2
pkgver=1.0.0
pkgrel=1
pkgdesc='Lenovo Y900 gaze-based screen inhibition'
depends=(y900-aon-cam systemd python python-dbus)
arch=(aarch64)
url='https://github.com/KIDult2226/y900-porting'
license=(GPL-2.0-only)
options=(!strip !debug)
source=(
    tb522fu-gaze-awake
    tb522fu-gaze-awake.service
)
sha256sums=(
    fbbbbe68e1f1c9d9af223c4ed8fcd533af1082fe351a114919fc062f4ea9baca
    1dd410b2e51c17f3acbc5f2d35384c4522b73c83341a6de9a35e9e94c2efe77f
)

package() {
    install -Dm755 -t "$pkgdir/usr/lib" tb522fu-gaze-awake
    install -Dm644 -t "$pkgdir/usr/lib/systemd/user" tb522fu-gaze-awake.service
}
