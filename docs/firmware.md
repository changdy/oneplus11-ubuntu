# 为 USB-C 主机模式准备原厂 ADSP 固件

一加 11 的 USB-C 主机供电由 ADSP 和 PMIC GLINK 控制，USB 角色由 UCSI 设置。从外置根文件系统启动时，这组依赖需要在挂载根文件系统之前就绪。

已从 OPPO 更新服务器上的 `PHB110_15.0.0.831(CN01)` 更新包提取 ADSP 固件。提取过程使用这台手机的 OTA 公钥证书验证 payload 元数据签名，并校验每个数据块和生成的分区镜像。重建的 `modem.img` SHA-256 为 `ae9c2fef1df72e46a3a9ead3eda34ee9d1a7333787bfa21f829b4c13bbc21bb1`。提取出的 ADSP 固件留在本地构建目录，早期启动接入和真机验证待完成。

## 复现提取

从这台设备的安卓系统执行 `adb pull /system/etc/security/otacerts.zip`，将证书放到 Linux 或 WSL 的工作目录中，命名为 `phone-otacerts.zip`。需要 `curl`、`openssl`、`protobuf-compiler`、`python3-protobuf` 和 `mtools`。

在仓库根目录执行。

```bash
work="$(pwd)/build/firmware-cos15"
mkdir -p "$work"
test -s "$work/phone-otacerts.zip"
set -o pipefail
curl -fsSL 'https://android.googlesource.com/platform/system/update_engine/+/dc84c2552b2d4cf00d2a843cb1c091d99d0499f1/update_metadata.proto?format=TEXT' |
    base64 -d > "$work/update_metadata.proto"
(
    cd "$work"
    printf '%s  %s\n' 09da1556e3edb9197ca88103b22ea07230a634c004605d4aa1efee6a6ed6e60d update_metadata.proto |
        sha256sum -c -
    protoc --python_out=. update_metadata.proto
)
PYTHONPATH="$work" python3 -B scripts/extract-stock-modem.py "$work"
mkdir "$work/adsp"
mcopy -i "$work/modem.img" \
    '::/image/adsp.mdt' '::/image/adsp.b*' \
    '::/image/adsp_dtb.mdt' '::/image/adsp_dtb.b*' "$work/adsp/"
(cd "$work" && sha256sum adsp/* > ADSP-SHA256SUMS)
```
