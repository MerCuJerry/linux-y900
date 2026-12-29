# SPDX-License-Identifier: GPL-2.0-only
pkgname=y900-camera
epoch=2
pkgver=1.0.0
pkgrel=2
pkgdesc='Lenovo Y900 camera service and ICP rules'
depends=(kmod systemd v4l-utils)
backup=(etc/udev/rules.d/60-persistent-v4l.rules)
arch=(aarch64)
url='https://github.com/KIDult2226/y900-porting'
license=(GPL-2.0-only)
options=(!strip !debug)
source=(
    60-persistent-v4l.rules
    71-y900-cam-icp-no-uaccess.rules
    90-y900-cam-icp.rules
    90-y900-cam-icp.conf
    tb522fu-camera-loom10.service
)
sha256sums=(
    745ea3b024377ada0c9e2f3d9282d09abe190bb887b083a00edf2d745c614256
    0285b0058d0ed0c0ff6c0cce0257160ebc554267020694f0a9e2131c9acd5492
    913d7f51cc1c64db92e7bc42f66f6be271aa306617eaeb8ba833253a08bddadc
    1beea874fd889988936a31a5e7e501cbff5b20f63adc3d744114d36e598fb32b
    0a045651100b81a67069337c721e62b5aa037950fddbc9ed72d6ef01fdc227b0
)

package() {
    install -Dm644 -t "$pkgdir/etc/udev/rules.d" 60-persistent-v4l.rules
    install -Dm644 -t "$pkgdir/usr/lib/udev/rules.d" \
        71-y900-cam-icp-no-uaccess.rules 90-y900-cam-icp.rules
    install -Dm644 -t "$pkgdir/usr/lib/modprobe.d" 90-y900-cam-icp.conf
    install -Dm644 -t "$pkgdir/usr/lib/systemd/system" tb522fu-camera-loom10.service
}
