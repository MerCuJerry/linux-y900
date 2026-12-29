# SPDX-License-Identifier: GPL-2.0-only
pkgname=y900-aon-cam
epoch=2
pkgver=1.0.0
pkgrel=1
pkgdesc='Lenovo Y900 always-on camera setup'
depends=(kmod systemd)
arch=(aarch64)
url='https://github.com/KIDult2226/y900-porting'
license=(GPL-2.0-only)
options=(!strip !debug)
source=(
    70-tb522fu-aon-cam.rules
    tb522fu-aon-cam.service
)
sha256sums=(
    69e4973408bb002c720226f24d6ee020936cd8dd54878f08d30430187cfe557b
    9a329f915dc9591737326c2b307f099fe427c5b481195d8fe42dfdd2af4c1723
)

package() {
    install -Dm644 -t "$pkgdir/usr/lib/udev/rules.d" 70-tb522fu-aon-cam.rules
    install -Dm644 -t "$pkgdir/usr/lib/systemd/system" tb522fu-aon-cam.service
}
